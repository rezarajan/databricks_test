"""`edu-cdc stream`: consume the `edu_cdc` wal2json logical replication slot
and append changes to bronze Iceberg tables.

At-least-once delivery: replication feedback (flush LSN) is only sent to
Postgres *after* the corresponding batch has been durably appended to
Iceberg, so a crash/restart re-reads (never silently drops) unacknowledged
changes.
"""

from __future__ import annotations

import json
import logging
import select
import time
from dataclasses import dataclass, field
from datetime import UTC, datetime

import psycopg2
import pyarrow as pa
from psycopg2.extras import LogicalReplicationConnection

from edu_cdc.catalog import bronze_identifier, ensure_bronze_namespace, get_catalog
from edu_cdc.config import Settings
from edu_cdc.constants import REPLICATION_SLOT_NAME, SIS_SCHEMA, TABLE_ALLOWLIST, source_table_name
from edu_cdc.schema import build_iceberg_schema, introspect_table_columns, source_column_names
from edu_cdc.wal2json import parse_wal2json_message, to_envelope_row

logger = logging.getLogger(__name__)

# Flush a table's buffered rows to Iceberg once this many rows have
# accumulated across all tables, bounding memory use during replay of a
# large backlog.
STREAM_FLUSH_ROW_THRESHOLD = 1_000

# How often (seconds) to poll the replication socket / send a keepalive when
# idle, independent of --idle-timeout.
KEEPALIVE_INTERVAL_SECONDS = 5.0


@dataclass
class StreamStats:
    rows_by_table: dict[str, int] = field(default_factory=dict)
    last_lsn: int | None = None

    def record(self, table: str, count: int) -> None:
        self.rows_by_table[table] = self.rows_by_table.get(table, 0) + count


class _StreamState:
    """Mutable per-run state: buffered rows, table metadata, Iceberg handles."""

    def __init__(self, catalog, ctrl_conn) -> None:
        self.catalog = catalog
        self.ctrl_conn = ctrl_conn
        self.buffers: dict[str, list[dict]] = {t: [] for t in TABLE_ALLOWLIST}
        self.pending_rows = 0
        self.max_lsn_seen: int | None = None
        self._iceberg_tables: dict[str, object] = {}
        self._column_names: dict[str, list[str]] = {}
        self.stats = StreamStats()

    def column_names(self, table: str) -> list[str]:
        if table not in self._column_names:
            columns = introspect_table_columns(self.ctrl_conn, table)
            self._column_names[table] = source_column_names(columns)
        return self._column_names[table]

    def iceberg_table(self, table: str):
        if table not in self._iceberg_tables:
            identifier = bronze_identifier(table)
            if self.catalog.table_exists(identifier):
                self._iceberg_tables[table] = self.catalog.load_table(identifier)
            else:
                columns = introspect_table_columns(self.ctrl_conn, table)
                schema = build_iceberg_schema(columns)
                self._iceberg_tables[table] = self.catalog.create_table(identifier, schema=schema)
        return self._iceberg_tables[table]

    def buffer_row(self, table: str, row: dict) -> None:
        self.buffers[table].append(row)
        self.pending_rows += 1

    def flush(self, cur) -> None:
        for table, rows in self.buffers.items():
            if not rows:
                continue
            iceberg_table = self.iceberg_table(table)
            arrow_schema = iceberg_table.schema().as_arrow()
            batch = pa.Table.from_pylist(rows, schema=arrow_schema)
            iceberg_table.append(batch)
            self.stats.record(table, len(rows))
            logger.info("stream: appended %d row(s) to bronze.%s", len(rows), table)
            self.buffers[table] = []
        self.pending_rows = 0

        # Feedback is safe to send now: everything buffered up to
        # max_lsn_seen is durably committed to Iceberg above.
        if self.max_lsn_seen is not None:
            cur.send_feedback(write_lsn=self.max_lsn_seen, flush_lsn=self.max_lsn_seen, reply=True)
            self.stats.last_lsn = self.max_lsn_seen


def connect_replication(settings: Settings):
    pg = settings.postgres
    return psycopg2.connect(
        host=pg.host,
        port=pg.port,
        user=pg.user,
        password=pg.password,
        dbname=pg.database,
        connection_factory=LogicalReplicationConnection,
    )


def connect_postgres(settings: Settings):
    pg = settings.postgres
    return psycopg2.connect(
        host=pg.host, port=pg.port, user=pg.user, password=pg.password, dbname=pg.database
    )


def _handle_message(state: _StreamState, msg) -> None:
    state.max_lsn_seen = msg.data_start if state.max_lsn_seen is None else max(
        state.max_lsn_seen, msg.data_start
    )

    payload = json.loads(msg.payload)
    event = parse_wal2json_message(payload)
    if event is None:
        return
    if event.schema != SIS_SCHEMA or event.table not in TABLE_ALLOWLIST:
        return

    table_columns = state.column_names(event.table)
    row = to_envelope_row(
        event,
        table_columns,
        lsn=msg.data_start,
        extracted_at=datetime.now(UTC),
        source_table=source_table_name(event.table),
    )
    state.buffer_row(event.table, row)

    if state.pending_rows >= STREAM_FLUSH_ROW_THRESHOLD:
        state.flush(msg.cursor)


def run_stream(settings: Settings, once: bool = False, idle_timeout: float = 10.0) -> StreamStats:
    catalog = get_catalog(settings.iceberg)
    ensure_bronze_namespace(catalog)

    ctrl_conn = connect_postgres(settings)
    ctrl_conn.autocommit = True

    repl_conn = connect_replication(settings)
    try:
        cur = repl_conn.cursor()
        cur.start_replication(
            slot_name=REPLICATION_SLOT_NAME,
            options={"format-version": "2", "include-timestamp": "true"},
            decode=True,
        )

        state = _StreamState(catalog, ctrl_conn)
        last_activity = time.monotonic()
        last_keepalive = time.monotonic()

        while True:
            msg = cur.read_message()
            now = time.monotonic()
            if msg is not None:
                last_activity = now
                _handle_message(state, msg)
                continue

            idle_for = now - last_activity
            if once and idle_for >= idle_timeout:
                break

            wait = KEEPALIVE_INTERVAL_SECONDS
            if once:
                wait = min(wait, max(0.1, idle_timeout - idle_for))
            select.select([repl_conn], [], [], wait)

            if now - last_keepalive >= KEEPALIVE_INTERVAL_SECONDS:
                cur.send_feedback()
                last_keepalive = now

        # Final flush so nothing buffered is lost/unacknowledged on exit.
        state.flush(cur)
        return state.stats
    finally:
        repl_conn.close()
        ctrl_conn.close()
