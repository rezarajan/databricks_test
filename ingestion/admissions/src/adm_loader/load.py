"""Load the admissions CSV exports into the Lakebase Postgres landing zone.

Landing contract: op teams dump raw operational data with exactly this
schema, so tables are created from pandas-inferred DDL (see infer.py) and
data is replicated verbatim via COPY — no cleaning here (bronze fidelity).

CDF readiness (mirrors datagen's sis tables):
  * primary key on the natural unique column, and
  * REPLICA IDENTITY FULL so update/delete old-row images reach the feed.

Idempotency: CREATE SCHEMA/TABLE IF NOT EXISTS + TRUNCATE + COPY inside one
transaction. TRUNCATE (not DROP) keeps the table identity stable so a live
CDF feed sees a reload as ordinary changes instead of needing a re-snapshot.
`--drop` recreates tables (use only before the CDF feed is armed, or when a
re-snapshot is acceptable).
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

import psycopg

from .infer import TableSchema, infer_table_schema

COPY_CHUNK_BYTES = 1 << 20  # 1MB

TABLES = {
    # table name -> (csv kwarg key, primary key column)
    "schools": "id",
    "parent_portal": "applications_id",
}


@dataclass
class PgConfig:
    host: str
    port: int
    user: str
    password: str
    dbname: str

    @property
    def dsn(self) -> str:
        return (
            f"host={self.host} port={self.port} user={self.user} "
            f"password={self.password} dbname={self.dbname} sslmode=require"
        )


def config_from_env() -> PgConfig:
    def env(name: str, default: str | None = None) -> str:
        # ADM_PG_* preferred; SIS_PG_* accepted so the existing Lakebase
        # OAuth wrapper conventions carry over unchanged.
        val = os.environ.get(f"ADM_PG_{name}") or os.environ.get(f"SIS_PG_{name}") or default
        if val is None:
            raise SystemExit(f"missing env var ADM_PG_{name} (or SIS_PG_{name})")
        return val

    return PgConfig(
        host=env("HOST"),
        port=int(env("PORT", "5432")),
        user=env("USER"),
        password=env("PASSWORD"),
        dbname=env("DATABASE", "databricks_postgres"),
    )


def _copy_csv(cur: psycopg.Cursor, schema: str, table: str, csv_path: Path) -> None:
    sql = f'copy "{schema}"."{table}" from stdin (format csv, header true)'
    with open(csv_path, "rb") as fh, cur.copy(sql) as copy:
        while chunk := fh.read(COPY_CHUNK_BYTES):
            copy.write(chunk)


def _has_primary_key(cur: psycopg.Cursor, schema: str, table: str) -> bool:
    cur.execute(
        """
        select 1 from pg_constraint c
        join pg_class t on t.oid = c.conrelid
        join pg_namespace n on n.oid = t.relnamespace
        where c.contype = 'p' and n.nspname = %s and t.relname = %s
        """,
        (schema, table),
    )
    return cur.fetchone() is not None


def load_table(
    conn: psycopg.Connection,
    schema: str,
    table: str,
    csv_path: Path,
    inferred: TableSchema,
    drop: bool = False,
) -> int:
    pk = TABLES[table]
    with conn.cursor() as cur:
        if drop:
            cur.execute(f'drop table if exists "{schema}"."{table}"')
        cur.execute(inferred.ddl(schema, table, pk))
        if not _has_primary_key(cur, schema, table):
            cur.execute(f'alter table "{schema}"."{table}" add primary key ("{pk}")')
        cur.execute(f'alter table "{schema}"."{table}" replica identity full')
        cur.execute(f'truncate table "{schema}"."{table}"')
        _copy_csv(cur, schema, table, csv_path)
        cur.execute(f'select count(*) from "{schema}"."{table}"')
        loaded = cur.fetchone()[0]
    if loaded != inferred.row_count:
        raise RuntimeError(
            f"{schema}.{table}: loaded {loaded} rows, CSV has {inferred.row_count}"
        )
    return loaded


def run(schools_csv: Path, portal_csv: Path, schema: str, drop: bool, dry_run: bool) -> None:
    sources = {"schools": schools_csv, "parent_portal": portal_csv}
    inferred: dict[str, TableSchema] = {}
    for table, path in sources.items():
        print(f"inferring schema for {table} from {path} ...")
        inferred[table] = infer_table_schema(path)
        print(f"  {len(inferred[table].columns)} columns, {inferred[table].row_count} rows")

    if dry_run:
        for table in sources:
            print(f"\n-- {schema}.{table}")
            print(inferred[table].ddl(schema, table, TABLES[table]) + ";")
        return

    cfg = config_from_env()
    with psycopg.connect(cfg.dsn) as conn:
        with conn.cursor() as cur:
            cur.execute(f'create schema if not exists "{schema}"')
        for table, path in sources.items():
            loaded = load_table(conn, schema, table, path, inferred[table], drop=drop)
            pk = TABLES[table]
            print(f"loaded {schema}.{table}: {loaded} rows (pk={pk}, replica identity full)")
        conn.commit()
    print("done.")
