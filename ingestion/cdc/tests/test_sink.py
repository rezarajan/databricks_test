"""Tests for the `Sink` protocol wiring in snapshot.py/stream.py, exercised
against an in-memory fake sink (no pyiceberg/pyspark, no live Postgres).
"""

from __future__ import annotations

from datetime import UTC, datetime

import pyarrow as pa

from edu_cdc.schema import SourceColumn, build_arrow_schema
from edu_cdc.sink import Sink
from edu_cdc.snapshot import _bulk_copy, _snapshot_one_table
from edu_cdc.stream import _StreamState


class InMemorySink:
    """A pure in-memory `Sink` implementation for tests."""

    def __init__(self) -> None:
        self.schemas: dict[str, pa.Schema] = {}
        self.batches: dict[str, list[pa.Table]] = {}
        self.ensure_ready_calls = 0
        self.calls: list[str] = []

    def ensure_ready(self) -> None:
        self.ensure_ready_calls += 1

    def exists(self, table: str) -> bool:
        return table in self.schemas

    def create(self, table: str, columns: list[SourceColumn]) -> None:
        self.schemas[table] = build_arrow_schema(columns)
        self.batches[table] = []

    def drop(self, table: str) -> None:
        self.schemas.pop(table, None)
        self.batches.pop(table, None)

    def arrow_schema(self, table: str) -> pa.Schema:
        return self.schemas[table]

    def append(self, table: str, batch: pa.Table) -> None:
        self.calls.append("append")
        self.batches[table].append(batch)

    def has_snapshot_rows(self, table: str) -> bool:
        for batch in self.batches.get(table, []):
            if "r" in batch.column("_cdc_op").to_pylist():
                return True
        return False


class _FakeServerCursor:
    """Mimics psycopg2's named (server-side) cursor used by `_bulk_copy`."""

    def __init__(self, rows: list[tuple]) -> None:
        self._rows = list(rows)
        self.itersize = None

    def __enter__(self) -> _FakeServerCursor:
        return self

    def __exit__(self, *exc_info) -> bool:
        return False

    def execute(self, _sql: str) -> None:
        pass

    def fetchmany(self, size: int) -> list[tuple]:
        batch, self._rows = self._rows[:size], self._rows[size:]
        return batch


class _FakeReadConn:
    def __init__(self, rows: list[tuple]) -> None:
        self._rows = rows
        self.committed = False

    def cursor(self, name: str | None = None) -> _FakeServerCursor:
        return _FakeServerCursor(self._rows)

    def commit(self) -> None:
        self.committed = True


STUDENTS_COLUMNS = [
    SourceColumn("student_id", "bigint", None, None),
    SourceColumn("student_code", "text", None, None),
]


def test_in_memory_sink_satisfies_sink_protocol():
    assert isinstance(InMemorySink(), Sink)


def test_bulk_copy_appends_records_via_sink():
    sink = InMemorySink()
    sink.create("students", STUDENTS_COLUMNS)
    read_conn = _FakeReadConn(rows=[(1, "S-001"), (2, "S-002")])

    total = _bulk_copy(read_conn, "students", STUDENTS_COLUMNS, sink)

    assert total == 2
    assert read_conn.committed is True
    appended = sink.batches["students"]
    assert sum(b.num_rows for b in appended) == 2
    combined = pa.concat_tables(appended)
    assert combined.column("student_id").to_pylist() == [1, 2]
    assert combined.column("_cdc_op").to_pylist() == ["r", "r"]
    assert combined.column("_cdc_source_table").to_pylist() == ["sis.students", "sis.students"]
    assert sink.has_snapshot_rows("students") is True


def test_snapshot_one_table_skips_when_snapshot_rows_already_present():
    sink = InMemorySink()
    sink.create("students", STUDENTS_COLUMNS)
    schema = sink.arrow_schema("students")
    seed = pa.Table.from_pylist(
        [
            {
                "student_id": 1,
                "student_code": "S-001",
                "_cdc_op": "r",
                "_cdc_lsn": 0,
                "_cdc_extracted_at": datetime.now(UTC),
                "_cdc_source_table": "sis.students",
            }
        ],
        schema=schema,
    )
    sink.append("students", seed)

    # ctrl_conn is never touched on the skip path (introspection only runs
    # after the has_snapshot_rows check), so `None` is a valid stand-in.
    result = _snapshot_one_table(
        sink, ctrl_conn=None, read_conn=_FakeReadConn(rows=[]), table="students", force=False
    )

    assert result.skipped is True
    assert result.rows_written == 0


def test_stream_state_flush_appends_before_sending_feedback():
    sink = InMemorySink()
    sink.create("students", STUDENTS_COLUMNS)

    state = _StreamState(sink, ctrl_conn=None)
    state.buffer_row(
        "students",
        {
            "student_id": 1,
            "student_code": "S-001",
            "_cdc_op": "c",
            "_cdc_lsn": 100,
            "_cdc_extracted_at": datetime.now(UTC),
            "_cdc_source_table": "sis.students",
        },
    )
    state.max_lsn_seen = 100

    class FakeCursor:
        def __init__(self, calls: list[str]) -> None:
            self._calls = calls

        def send_feedback(self, write_lsn: int, flush_lsn: int, reply: bool) -> None:
            assert write_lsn == 100
            assert flush_lsn == 100
            assert reply is True
            self._calls.append("feedback")

    state.flush(FakeCursor(sink.calls))

    # At-least-once ordering: the batch must be durably appended before the
    # replication feedback (flush LSN) is sent.
    assert sink.calls == ["append", "feedback"]
    assert sink.batches["students"][0].num_rows == 1
    assert state.stats.rows_by_table["students"] == 1
    assert state.stats.last_lsn == 100


def test_stream_state_flush_creates_table_when_missing(monkeypatch):
    sink = InMemorySink()
    assert sink.exists("students") is False

    # `_ensure_table` introspects columns via `ctrl_conn` only when the sink
    # doesn't already have the table; stub introspection so this stays
    # Postgres-free while still exercising the create-on-first-flush path.
    monkeypatch.setattr(
        "edu_cdc.stream.introspect_table_columns", lambda _conn, _table: STUDENTS_COLUMNS
    )

    state = _StreamState(sink, ctrl_conn=None)
    state.buffer_row(
        "students",
        {
            "student_id": 2,
            "student_code": "S-002",
            "_cdc_op": "u",
            "_cdc_lsn": 200,
            "_cdc_extracted_at": datetime.now(UTC),
            "_cdc_source_table": "sis.students",
        },
    )
    state.max_lsn_seen = 200

    class FakeCursor:
        def send_feedback(self, **_kwargs) -> None:
            pass

    state.flush(FakeCursor())

    assert sink.exists("students") is True
    assert sink.batches["students"][0].num_rows == 1
