"""`edu-quality` command-line entry point (argparse-based)."""

from __future__ import annotations

import argparse
import logging
import sys
from pathlib import Path

from edu_quality.config import load_databricks_config, load_engine_name
from edu_quality.runner import EngineConfig, LoadReport, run_load

DEFAULT_TARGET_DIR = Path("../transform/dbt/target")


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="edu-quality",
        description=(
            "Loads dbt run-results/manifest/source-freshness artifacts into "
            "the lakehouse.dq quality schema via the Databricks SQL warehouse."
        ),
    )
    parser.add_argument("-v", "--verbose", action="store_true", help="enable debug logging")
    subparsers = parser.add_subparsers(dest="command", required=True)

    load_parser = subparsers.add_parser(
        "load",
        help=(
            "parse manifest.json/run_results.json[/sources.json] and write "
            "dq.check_results, dq.asset_freshness, dq.run_summary"
        ),
    )
    load_parser.add_argument(
        "--target-dir",
        type=Path,
        default=DEFAULT_TARGET_DIR,
        help=f"dbt target directory to read artifacts from (default: {DEFAULT_TARGET_DIR})",
    )

    return parser


def _print_summary(report: LoadReport) -> None:
    s = report.summary
    print(f"invocation_id:  {s.invocation_id}")
    print(f"run_started_at: {s.run_started_at}")
    print("--- run_summary --------------------------------------------")
    print(
        f"  total={s.total}  passed={s.passed}  warned={s.warned}  "
        f"failed={s.failed}  skipped={s.skipped}"
    )
    print(f"  models_built={s.models_built}  models_failed={s.models_failed}")
    print("--- rows written ---------------------------------------------")
    print(f"  dq.check_results:    {len(report.check_rows)}")
    if report.has_sources:
        print(f"  dq.asset_freshness:  {len(report.freshness_rows)}")
    else:
        print("  dq.asset_freshness:  skipped (no sources.json found)")
    print("  dq.run_summary:      1")


def _load_config_for_engine(engine: str) -> EngineConfig:
    assert engine == "databricks"  # load_engine_name() already validated
    return load_databricks_config()


def _cmd_load(args: argparse.Namespace) -> int:
    engine = load_engine_name()
    config = _load_config_for_engine(engine)
    logging.getLogger(__name__).info("engine=%s catalog=%s", engine, config.catalog)
    report = run_load(target_dir=args.target_dir, config=config)
    _print_summary(report)
    # Loading results is the job -- test/model failures are data, not loader
    # errors, so this always exits 0 once the load itself succeeds.
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    handlers = {"load": _cmd_load}
    return handlers[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
