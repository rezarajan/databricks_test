"""edu-datagen console script: seed / tick / summary."""

from __future__ import annotations

import argparse
import sys

from edu_datagen import __version__
from edu_datagen.config import load_pg_config


def _cmd_seed(args: argparse.Namespace) -> int:
    from edu_datagen import db
    from edu_datagen.generate import generate_dataset

    ds, defect_counts = generate_dataset(
        seed=args.seed, scale=args.scale, start_year=args.start_year
    )
    print(
        f"Generated in-memory dataset: seed={args.seed} scale={args.scale} "
        f"start_year={args.start_year}"
    )
    for table, n in ds.row_counts().items():
        print(f"  {table:<24} {n:>8,}")
    print("Defects injected (in-memory):")
    for defect_type, n in sorted(defect_counts.items()):
        print(f"  {defect_type:<28} {n:>8,}")

    cfg = load_pg_config()
    print(f"\nConnecting to Postgres {cfg.host}:{cfg.port}/{cfg.dbname} as {cfg.user} ...")
    conn = db.connect(cfg)
    try:
        db.ensure_schema(conn, drop=args.drop)
        print("Schema ensured (platform/contracts/source-schema.sql executed).")
        inserted = db.insert_dataset(conn, ds)
        print("Inserted:")
        for table, n in inserted.items():
            print(f"  {table:<24} {n:>8,}")
    finally:
        conn.close()
    return 0


def _cmd_tick(args: argparse.Namespace) -> int:
    from edu_datagen import db
    from edu_datagen.tick import run_tick

    cfg = load_pg_config()
    conn = db.connect(cfg)
    try:
        result = run_tick(conn, seed=args.seed, days=args.days)
    finally:
        conn.close()

    if result.note:
        print(result.note)
        return 1

    print(f"Advanced academic_year={result.academic_year}")
    print(f"  days added:            {[d.isoformat() for d in result.days_added]}")
    print(f"  attendance rows added: {result.attendance_rows_inserted}")
    print(f"  student updates:       {result.student_updates}")
    print(f"  new enrollments:       {result.new_enrollments}")
    print(f"  withdrawals:           {result.withdrawals}")
    print("  new defects logged:")
    for defect_type, n in sorted(result.new_defects.items()):
        print(f"    {defect_type:<26} {n:>6,}")
    return 0


def _cmd_summary(args: argparse.Namespace) -> int:
    from edu_datagen import db
    from edu_datagen.summary import format_summary

    cfg = load_pg_config()
    conn = db.connect(cfg)
    try:
        counts = db.row_counts(conn)
        defects = db.defect_counts(conn)
    finally:
        conn.close()
    print(format_summary(counts, defects))
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="edu-datagen",
        description="Seeded, deterministic operational data generator for the SIS domain "
        "(platform/contracts/source-schema.sql).",
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    sub = parser.add_subparsers(dest="command", required=True)

    p_seed = sub.add_parser(
        "seed", help="Create the sis schema and generate the baseline dataset."
    )
    p_seed.add_argument("--seed", type=int, default=42, help="RNG seed (default: 42).")
    p_seed.add_argument(
        "--scale", type=float, default=1.0, help="Population scale factor (default: 1.0)."
    )
    p_seed.add_argument(
        "--start-year",
        type=int,
        default=2025,
        dest="start_year",
        help="First academic year to generate (default: 2025); "
        "start_year+1 is generated in-progress.",
    )
    p_seed.add_argument(
        "--drop", action="store_true", help="Drop and recreate the sis schema first."
    )
    p_seed.set_defaults(func=_cmd_seed)

    p_tick = sub.add_parser("tick", help="Advance the simulation by one or more school days.")
    p_tick.add_argument("--seed", type=int, default=42, help="RNG seed (default: 42).")
    p_tick.add_argument(
        "--days", type=int, default=1, help="Number of school days to advance (default: 1)."
    )
    p_tick.set_defaults(func=_cmd_tick)

    p_summary = sub.add_parser("summary", help="Print row counts and defect counts.")
    p_summary.set_defaults(func=_cmd_summary)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
