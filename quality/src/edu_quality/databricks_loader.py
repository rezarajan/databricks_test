"""Databricks SQL warehouse DDL/DML: writes the same `dq.check_results`,
`dq.asset_freshness`, `dq.run_summary` tables as trino_loader.py, but as
managed Delta tables in Unity Catalog (`lakehouse.dq` on Azure), via
`databricks-sql-connector`. Mirrors trino_loader.py's function surface
(`connect`, `ensure_schema`, `ensure_tables`, `replace_invocation`) so
runner.py can dispatch on config type without branching on engine elsewhere.

Two things differ from trino_loader.py, both confirmed against a live
warehouse before writing this module:

* Databricks DDL rejects a bare `varchar` (`DATATYPE_MISSING_SIZE`) -- the
  DDL below uses `string` instead. `bigint`/`double` are unchanged.
* databricks-sql-connector 3.7.5's default paramstyle is PEP-249 `named`
  (`databricks.sql.paramstyle == "named"`), i.e. `:name` markers bound from a
  dict -- NOT Trino's positional `?`. DML below binds parameters by name.
"""

from __future__ import annotations

import logging
from collections.abc import Sequence
from dataclasses import fields
from typing import Any

import databricks.sql

from edu_quality.config import DatabricksConfig

logger = logging.getLogger(__name__)

_DDL: dict[str, str] = {
    "check_results": """
        CREATE TABLE IF NOT EXISTS {catalog}.dq.check_results (
            invocation_id     string,
            run_started_at    string,
            node_id           string,
            node_name         string,
            resource_type     string,
            test_severity     string,
            status            string,
            failures          bigint,
            execution_time_s  double,
            model_refs        string,
            column_name       string,
            owner             string,
            layer             string
        ) USING DELTA
    """,
    "asset_freshness": """
        CREATE TABLE IF NOT EXISTS {catalog}.dq.asset_freshness (
            invocation_id  string,
            checked_at     string,
            source_name    string,
            table_name     string,
            max_loaded_at  string,
            age_seconds    double,
            status         string
        ) USING DELTA
    """,
    "run_summary": """
        CREATE TABLE IF NOT EXISTS {catalog}.dq.run_summary (
            invocation_id   string,
            run_started_at  string,
            total           bigint,
            passed          bigint,
            warned          bigint,
            failed          bigint,
            skipped         bigint,
            models_built    bigint,
            models_failed   bigint
        ) USING DELTA
    """,
}


def connect(config: DatabricksConfig) -> Any:
    return databricks.sql.connect(
        server_hostname=config.host,
        http_path=config.http_path,
        access_token=config.token,
        catalog=config.catalog,
    )


def _execute(cur: Any, sql: str, params: dict[str, Any] | None = None) -> None:
    logger.debug("SQL: %s params=%s", sql, params)
    if params:
        cur.execute(sql, params)
    else:
        cur.execute(sql)
    cur.fetchall()


def ensure_schema(cur: Any, config: DatabricksConfig) -> None:
    _execute(cur, f"CREATE SCHEMA IF NOT EXISTS {config.catalog}.dq")


def ensure_tables(cur: Any, config: DatabricksConfig) -> None:
    for ddl in _DDL.values():
        _execute(cur, ddl.format(catalog=config.catalog))


def replace_invocation(
    cur: Any,
    config: DatabricksConfig,
    table: str,
    invocation_id: str,
    rows: Sequence[Any],
) -> None:
    """Deletes any existing rows for invocation_id, then inserts `rows` --
    makes re-running the loader for the same dbt invocation idempotent."""
    _execute(
        cur,
        f"DELETE FROM {config.catalog}.dq.{table} WHERE invocation_id = :invocation_id",
        {"invocation_id": invocation_id},
    )
    if not rows:
        return
    columns = [f.name for f in fields(rows[0])]
    placeholders = ", ".join(f":{col}" for col in columns)
    insert_sql = (
        f"INSERT INTO {config.catalog}.dq.{table} ({', '.join(columns)}) "
        f"VALUES ({placeholders})"
    )
    param_dicts = [{col: getattr(row, col) for col in columns} for row in rows]
    logger.debug("SQL: %s params=%s", insert_sql, param_dicts)
    cur.executemany(insert_sql, param_dicts)
