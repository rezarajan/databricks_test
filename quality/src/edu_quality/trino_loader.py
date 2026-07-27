"""Trino DDL/DML: ensures the lakehouse.dq schema/tables exist and writes
rows idempotently (delete-then-insert per invocation_id). Isolated from
artifacts.py so the parsing logic stays unit-testable without a live Trino.
"""

from __future__ import annotations

import logging
from collections.abc import Sequence
from dataclasses import fields
from typing import Any

import trino
import trino.dbapi

from edu_quality.config import TrinoConfig

logger = logging.getLogger(__name__)

_DDL: dict[str, str] = {
    "check_results": """
        CREATE TABLE IF NOT EXISTS {catalog}.dq.check_results (
            invocation_id     varchar,
            run_started_at    varchar,
            node_id           varchar,
            node_name         varchar,
            resource_type     varchar,
            test_severity     varchar,
            status            varchar,
            failures          bigint,
            execution_time_s  double,
            model_refs        varchar,
            column_name       varchar,
            owner             varchar,
            layer             varchar
        )
    """,
    "asset_freshness": """
        CREATE TABLE IF NOT EXISTS {catalog}.dq.asset_freshness (
            invocation_id  varchar,
            checked_at     varchar,
            source_name    varchar,
            table_name     varchar,
            max_loaded_at  varchar,
            age_seconds    double,
            status         varchar
        )
    """,
    "run_summary": """
        CREATE TABLE IF NOT EXISTS {catalog}.dq.run_summary (
            invocation_id   varchar,
            run_started_at  varchar,
            total           bigint,
            passed          bigint,
            warned          bigint,
            failed          bigint,
            skipped         bigint,
            models_built    bigint,
            models_failed   bigint
        )
    """,
}


def connect(config: TrinoConfig) -> trino.dbapi.Connection:
    return trino.dbapi.connect(
        host=config.host,
        port=config.port,
        user=config.user,
        catalog=config.catalog,
        http_scheme="http",
    )


def _execute(cur: Any, sql: str, params: Sequence[Any] | None = None) -> None:
    logger.debug("SQL: %s params=%s", sql, params)
    if params:
        cur.execute(sql, params)
    else:
        cur.execute(sql)
    cur.fetchall()


def ensure_schema(cur: Any, config: TrinoConfig) -> None:
    _execute(cur, f"CREATE SCHEMA IF NOT EXISTS {config.catalog}.dq")


def ensure_tables(cur: Any, config: TrinoConfig) -> None:
    for ddl in _DDL.values():
        _execute(cur, ddl.format(catalog=config.catalog))


def replace_invocation(
    cur: Any,
    config: TrinoConfig,
    table: str,
    invocation_id: str,
    rows: Sequence[Any],
) -> None:
    """Deletes any existing rows for invocation_id, then inserts `rows` --
    makes re-running the loader for the same dbt invocation idempotent."""
    _execute(
        cur,
        f"DELETE FROM {config.catalog}.dq.{table} WHERE invocation_id = ?",
        (invocation_id,),
    )
    if not rows:
        return
    columns = [f.name for f in fields(rows[0])]
    placeholders = ", ".join("?" for _ in columns)
    insert_sql = (
        f"INSERT INTO {config.catalog}.dq.{table} ({', '.join(columns)}) "
        f"VALUES ({placeholders})"
    )
    tuples = [tuple(getattr(row, col) for col in columns) for row in rows]
    cur.executemany(insert_sql, tuples)
    cur.fetchall()
