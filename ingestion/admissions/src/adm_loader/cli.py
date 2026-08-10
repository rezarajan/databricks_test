"""CLI for the admissions landing-zone loader."""

from __future__ import annotations

import argparse
from pathlib import Path

from .load import run


def main() -> None:
    parser = argparse.ArgumentParser(
        prog="adm-load",
        description="Replicate admissions CSV exports into the Lakebase Postgres landing zone.",
    )
    parser.add_argument("--schools", required=True, type=Path, help="schools export CSV")
    parser.add_argument("--portal", required=True, type=Path, help="parent_portal export CSV")
    parser.add_argument(
        "--schema", default="admissions", help="target PG schema (default: admissions)"
    )
    parser.add_argument(
        "--drop",
        action="store_true",
        help="drop + recreate tables (forces a CDF re-snapshot if the feed is live)",
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="print inferred DDL and exit without connecting"
    )
    args = parser.parse_args()

    for path in (args.schools, args.portal):
        if not path.is_file():
            raise SystemExit(f"no such file: {path}")

    run(args.schools, args.portal, args.schema, drop=args.drop, dry_run=args.dry_run)


if __name__ == "__main__":
    main()
