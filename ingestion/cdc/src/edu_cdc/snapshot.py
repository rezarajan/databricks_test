"""`edu-cdc snapshot`: initial bulk load of sis.* tables into bronze Iceberg
tables, plus creation of the `edu_cdc` logical replication slot so that
changes during/after the snapshot are retained in the WAL for `stream`.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import UTC, datetime

import psycopg2
import pyarrow as pa

from edu_cdc.catalog import bronze_identifier, ensure_bronze_namespace, get_catalog
from edu_cdc.config import Settings
from edu_cdc.constants import (
    REPLICATION_SLOT_NAME,
    SIS_SCHEMA,
    TABLE_ALLOWLIST,
    WAL2JSON_PLUGIN,
    source_table_name,
)
from edu_cdc.lsn import lsn_str_to_int
from edu_cdc.schema import SourceColumn, build_iceberg_schema, introspect_table_columns

logger = logging.getLogger(__name__)

SNAPSHOT_BATCH_SIZE = 10_000


@dataclass(frozen=True)
class SnapshotResult:
    table: str
    skipped: bool
    rows_written: int


def connect_postgres(settings: Settings):
    pg = settings.postgres
    return psycopg2.connect(
        host=pg.host, port=pg.port, user=pg.user, password=pg.password, dbname=pg.database
    )


def ensure_replication_slot(
    conn, slot_name: str = REPLICATION_SLOT_NAME, plugin: str = WAL2JSON_PLUGIN
) -> int:
    """Create the `edu_cdc` wal2json logical replication slot if it doesn't
    already exist. Returns the slot's confirmed_flush_lsn as an int, whether
    freshly created or pre-existing (idempotent).
    """
    with conn.cursor() as cur:
        cur.execute("SELECT 1 FROM pg_replication_slots WHERE slot_name = %s", (slot_name,))
        already_exists = cur.fetchone() is not None

        if not already_exists:
            cur.execute(
                "SELECT lsn FROM pg_create_logical_replication_slot(%s, %s)",
                (slot_name, plugin),
            )
            lsn_text = cur.fetchone()[0]
            logger.info("created replication slot %s at LSN %s", slot_name, lsn_text)
            return lsn_str_to_int(lsn_text)

        cur.execute(
            "SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = %s",
            (slot_name,),
        )
        lsn_text = cur.fetchone()[0]
        logger.info("replication slot %s already exists, confirmed LSN %s", slot_name, lsn_text)
        return lsn_str_to_int(lsn_text)


def _resolve_tables(requested: list[str] | None) -> list[str]:
    if not requested:
        return list(TABLE_ALLOWLIST)
    unknown = sorted(set(requested) - set(TABLE_ALLOWLIST))
    if unknown:
        raise ValueError(
            f"unknown table(s) not in allowlist: {', '.join(unknown)}; "
            f"allowlist is {', '.join(TABLE_ALLOWLIST)}"
        )
    requested_set = set(requested)
    return [t for t in TABLE_ALLOWLIST if t in requested_set]


def _table_has_snapshot_rows(iceberg_table) -> bool:
    from pyiceberg.expressions import EqualTo

    scan = iceberg_table.scan(
        row_filter=EqualTo("_cdc_op", "r"), selected_fields=("_cdc_op",), limit=1
    )
    return scan.to_arrow().num_rows > 0


def _row_to_record(
    values: tuple, column_names: list[str], source_table: str, extracted_at: datetime
) -> dict:
    record = dict(zip(column_names, values, strict=True))
    record["_cdc_op"] = "r"
    record["_cdc_lsn"] = 0
    record["_cdc_extracted_at"] = extracted_at
    record["_cdc_source_table"] = source_table
    return record


def _bulk_copy(read_conn, table: str, columns: list[SourceColumn], iceberg_table) -> int:
    column_names = [c.name for c in columns]
    col_list_sql = ", ".join(f'"{name}"' for name in column_names)
    source_table = source_table_name(table)
    arrow_schema = iceberg_table.schema().as_arrow()

    total = 0
    with read_conn.cursor(name=f"edu_cdc_snapshot_{table}") as cur:
        cur.itersize = SNAPSHOT_BATCH_SIZE
        cur.execute(f"SELECT {col_list_sql} FROM {SIS_SCHEMA}.{table}")  # noqa: S608 (allowlisted)
        while True:
            rows = cur.fetchmany(SNAPSHOT_BATCH_SIZE)
            if not rows:
                break
            extracted_at = datetime.now(UTC)
            records = [_row_to_record(r, column_names, source_table, extracted_at) for r in rows]
            batch = pa.Table.from_pylist(records, schema=arrow_schema)
            iceberg_table.append(batch)
            total += len(records)
    read_conn.commit()
    return total


def _snapshot_one_table(catalog, ctrl_conn, read_conn, table: str, force: bool) -> SnapshotResult:
    identifier = bronze_identifier(table)
    exists = catalog.table_exists(identifier)

    if exists and force:
        logger.info("--force: dropping existing bronze.%s before re-snapshot", table)
        catalog.drop_table(identifier)
        exists = False

    iceberg_table = None
    if exists:
        iceberg_table = catalog.load_table(identifier)
        if _table_has_snapshot_rows(iceberg_table) and not force:
            logger.info("skip %s: snapshot rows already present (rerun with --force)", table)
            return SnapshotResult(table=table, skipped=True, rows_written=0)

    columns = introspect_table_columns(ctrl_conn, table)
    if iceberg_table is None:
        iceberg_schema = build_iceberg_schema(columns)
        iceberg_table = catalog.create_table(identifier, schema=iceberg_schema)

    rows_written = _bulk_copy(read_conn, table, columns, iceberg_table)
    logger.info("snapshot %s: wrote %d rows", table, rows_written)
    return SnapshotResult(table=table, skipped=False, rows_written=rows_written)


def run_snapshot(
    settings: Settings, tables: list[str] | None = None, force: bool = False
) -> list[SnapshotResult]:
    target_tables = _resolve_tables(tables)

    catalog = get_catalog(settings.iceberg)
    ensure_bronze_namespace(catalog)

    ctrl_conn = connect_postgres(settings)
    ctrl_conn.autocommit = True
    try:
        slot_lsn = ensure_replication_slot(ctrl_conn)
        logger.info("replication slot %s ready at LSN %d", REPLICATION_SLOT_NAME, slot_lsn)

        read_conn = connect_postgres(settings)
        read_conn.autocommit = False
        try:
            return [
                _snapshot_one_table(catalog, ctrl_conn, read_conn, table, force)
                for table in target_tables
            ]
        finally:
            read_conn.close()
    finally:
        ctrl_conn.close()
