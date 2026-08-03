"""Read-only connectivity smoke test for edu_lakehouse.py against the real
serverless warehouse -- no Briefer instance required. Authenticates with an
AAD user access token (same mechanism `az account get-access-token` gives
you) rather than a Databricks PAT, since `databricks-sql-connector` accepts
any bearer token via `access_token`; this is exactly the read-only
verification path the Stream D brief calls out.

Usage:
    az login   # if not already authenticated
    cd reporting/briefer
    uv run python validate_connectivity.py

Exits non-zero (and prints why) if any check fails. Prints nothing sensitive
(no token value, ever).
"""

from __future__ import annotations

import json
import os
import subprocess
import sys

DATABRICKS_HOST = "adb-7405615494492878.18.azuredatabricks.net"
DATABRICKS_HTTP_PATH = "/sql/1.0/warehouses/e62e2fe023b9a49b"
AAD_DATABRICKS_RESOURCE_ID = "2ff814a6-3304-4ab8-85cb-cd0e6f879c1d"

# Real gold/dq tables as of 2026-07-31 (from `SHOW TABLES IN lakehouse.gold`,
# `SHOW TABLES IN lakehouse.dq`) -- mart_intervention_impact deliberately
# excluded, see content/03_intervention_impact_stub.py.
GOLD_TABLES_TO_CHECK = ["mart_metrics_overall", "mart_metrics_attendance_district", "dim_district"]
DQ_TABLES_TO_CHECK = ["check_results", "dq_source_defect_summary", "asset_freshness"]


def _aad_token() -> str:
    out = subprocess.check_output(
        ["az", "account", "get-access-token", "--resource", AAD_DATABRICKS_RESOURCE_ID],
        text=True,
    )
    return json.loads(out)["accessToken"]


def main() -> int:
    os.environ.setdefault("DATABRICKS_SERVER_HOSTNAME", DATABRICKS_HOST)
    os.environ.setdefault("DATABRICKS_HTTP_PATH", DATABRICKS_HTTP_PATH)
    os.environ.setdefault("DATABRICKS_TOKEN", os.environ.get("DATABRICKS_TOKEN") or _aad_token())

    from edu_lakehouse import dq, gold, sql

    failures: list[str] = []

    print(f"Connecting to {DATABRICKS_HOST}{DATABRICKS_HTTP_PATH} ...")
    who = sql("SELECT current_catalog() AS cat, current_date() AS today")
    print(f"  current_catalog={who.iloc[0]['cat']!r} today={who.iloc[0]['today']}")

    for name in GOLD_TABLES_TO_CHECK:
        try:
            df = gold(name, limit=3)
            print(f"  OK  gold.{name}: {df.shape[0]} row(s) sampled, {df.shape[1]} column(s)")
        except Exception as exc:  # noqa: BLE001
            failures.append(f"gold.{name}: {exc}")
            print(f"  FAIL gold.{name}: {exc}")

    for name in DQ_TABLES_TO_CHECK:
        try:
            df = dq(name, limit=3)
            print(f"  OK  dq.{name}: {df.shape[0]} row(s) sampled, {df.shape[1]} column(s)")
        except Exception as exc:  # noqa: BLE001
            failures.append(f"dq.{name}: {exc}")
            print(f"  FAIL dq.{name}: {exc}")

    # mart_intervention_impact is EXPECTED to fail on this branch (Stream B
    # pending) -- verify the expected failure mode, not treat it as a bug.
    try:
        sql("SELECT * FROM lakehouse.gold.mart_intervention_impact LIMIT 1")
        print("  NOTE gold.mart_intervention_impact: EXISTS (Stream B has landed -- update content/03_intervention_impact_stub.py's assumptions)")
    except Exception as exc:  # noqa: BLE001
        if "TABLE_OR_VIEW_NOT_FOUND" in str(exc):
            print("  OK  gold.mart_intervention_impact: absent as expected (pending Stream B)")
        else:
            failures.append(f"gold.mart_intervention_impact: unexpected error shape: {exc}")

    print()
    if failures:
        print(f"{len(failures)} check(s) failed:")
        for f in failures:
            print(f"  - {f}")
        return 1

    print("All connectivity checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
