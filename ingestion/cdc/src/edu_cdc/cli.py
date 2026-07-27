"""`edu-cdc` command-line entry point (argparse-based)."""

from __future__ import annotations

import argparse
import logging
import sys

from edu_cdc import netshim
from edu_cdc.config import load_settings
from edu_cdc.constants import TABLE_ALLOWLIST


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="edu-cdc",
        description=(
            "Postgres wal2json logical replication -> Iceberg bronze CDC "
            "ingestion for the edu data platform."
        ),
    )
    parser.add_argument(
        "-v", "--verbose", action="store_true", help="enable debug logging"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    snapshot_parser = subparsers.add_parser(
        "snapshot", help="bulk-load sis.* tables into bronze and create the replication slot"
    )
    snapshot_parser.add_argument(
        "--force",
        action="store_true",
        help="re-snapshot tables even if bronze already has snapshot rows (replaces the table)",
    )
    snapshot_parser.add_argument(
        "--tables",
        type=str,
        default=None,
        help=f"comma-separated subset of the allowlist ({', '.join(TABLE_ALLOWLIST)})",
    )

    stream_parser = subparsers.add_parser(
        "stream", help="consume the edu_cdc replication slot and append changes to bronze"
    )
    stream_parser.add_argument(
        "--once",
        action="store_true",
        help="drain outstanding changes until idle for --idle-timeout seconds, then exit 0",
    )
    stream_parser.add_argument(
        "--idle-timeout",
        type=float,
        default=10.0,
        help="seconds of inactivity before --once exits (default: 10)",
    )

    subparsers.add_parser(
        "status", help="per-table bronze row counts by _cdc_op, max LSN, and slot lag"
    )

    return parser


def _parse_tables(raw: str | None) -> list[str] | None:
    if raw is None:
        return None
    return [t.strip() for t in raw.split(",") if t.strip()]


def _cmd_snapshot(args: argparse.Namespace) -> int:
    from edu_cdc.snapshot import run_snapshot

    settings = load_settings()
    results = run_snapshot(settings, tables=_parse_tables(args.tables), force=args.force)
    for result in results:
        if result.skipped:
            print(f"{result.table}: skipped (snapshot rows already present)")
        else:
            print(f"{result.table}: wrote {result.rows_written} row(s)")
    return 0


def _cmd_stream(args: argparse.Namespace) -> int:
    from edu_cdc.stream import run_stream

    settings = load_settings()
    stats = run_stream(settings, once=args.once, idle_timeout=args.idle_timeout)
    if not stats.rows_by_table:
        print("no changes consumed")
    for table, count in stats.rows_by_table.items():
        print(f"{table}: appended {count} row(s)")
    if stats.last_lsn is not None:
        print(f"last acknowledged LSN: {stats.last_lsn}")
    return 0


def _cmd_status(_args: argparse.Namespace) -> int:
    from edu_cdc.status import run_status

    settings = load_settings()
    report = run_status(settings)
    for table_status in report.tables:
        if not table_status.exists:
            print(f"{table_status.table}: bronze table does not exist")
            continue
        counts = ", ".join(f"{op}={n}" for op, n in sorted(table_status.op_counts.items()))
        print(f"{table_status.table}: {counts or '(empty)'} max_lsn={table_status.max_lsn}")

    slot = report.slot
    if not slot.exists:
        print("slot: does not exist (run 'edu-cdc snapshot' to create it)")
    else:
        print(
            f"slot: active={slot.active} confirmed_flush_lsn={slot.confirmed_flush_lsn} "
            f"current_wal_lsn={slot.current_wal_lsn} lag_bytes={slot.lag_bytes}"
        )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    aliases = netshim.install()
    if aliases:
        logging.getLogger(__name__).debug("host alias shim active: %s", aliases)

    handlers = {
        "snapshot": _cmd_snapshot,
        "stream": _cmd_stream,
        "status": _cmd_status,
    }
    return handlers[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
