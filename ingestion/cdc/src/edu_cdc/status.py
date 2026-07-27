"""`edu-cdc status`: per-table bronze row counts by _cdc_op, max LSN, and
replication slot lag.
"""

from __future__ import annotations

from collections import Counter
from dataclasses import dataclass

import psycopg2

from edu_cdc.catalog import bronze_identifier, get_catalog
from edu_cdc.config import Settings
from edu_cdc.constants import REPLICATION_SLOT_NAME, TABLE_ALLOWLIST
from edu_cdc.lsn import lsn_str_to_int


@dataclass(frozen=True)
class TableStatus:
    table: str
    exists: bool
    op_counts: dict[str, int]
    max_lsn: int | None


@dataclass(frozen=True)
class SlotStatus:
    exists: bool
    active: bool | None
    confirmed_flush_lsn: int | None
    current_wal_lsn: int | None

    @property
    def lag_bytes(self) -> int | None:
        if self.confirmed_flush_lsn is None or self.current_wal_lsn is None:
            return None
        return self.current_wal_lsn - self.confirmed_flush_lsn


@dataclass(frozen=True)
class StatusReport:
    tables: list[TableStatus]
    slot: SlotStatus


def _fetch_slot_status(conn) -> SlotStatus:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT active, confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = %s",
            (REPLICATION_SLOT_NAME,),
        )
        row = cur.fetchone()
        cur.execute("SELECT pg_current_wal_lsn()")
        current_wal_lsn_text = cur.fetchone()[0]

    current_wal_lsn = lsn_str_to_int(current_wal_lsn_text)
    if row is None:
        return SlotStatus(
            exists=False, active=None, confirmed_flush_lsn=None, current_wal_lsn=current_wal_lsn
        )
    active, confirmed_flush_lsn_text = row
    confirmed_flush_lsn = (
        lsn_str_to_int(confirmed_flush_lsn_text) if confirmed_flush_lsn_text else None
    )
    return SlotStatus(
        exists=True,
        active=active,
        confirmed_flush_lsn=confirmed_flush_lsn,
        current_wal_lsn=current_wal_lsn,
    )


def _table_status(catalog, table: str) -> TableStatus:
    identifier = bronze_identifier(table)
    if not catalog.table_exists(identifier):
        return TableStatus(table=table, exists=False, op_counts={}, max_lsn=None)

    iceberg_table = catalog.load_table(identifier)
    arrow = iceberg_table.scan(selected_fields=("_cdc_op", "_cdc_lsn")).to_arrow()
    op_counts = dict(Counter(arrow.column("_cdc_op").to_pylist()))
    lsn_values = arrow.column("_cdc_lsn").to_pylist()
    max_lsn = max(lsn_values) if lsn_values else None
    return TableStatus(table=table, exists=True, op_counts=op_counts, max_lsn=max_lsn)


def run_status(settings: Settings) -> StatusReport:
    catalog = get_catalog(settings.iceberg)
    tables = [_table_status(catalog, table) for table in TABLE_ALLOWLIST]

    pg = settings.postgres
    conn = psycopg2.connect(
        host=pg.host, port=pg.port, user=pg.user, password=pg.password, dbname=pg.database
    )
    conn.autocommit = True
    try:
        slot = _fetch_slot_status(conn)
    finally:
        conn.close()

    return StatusReport(tables=tables, slot=slot)
