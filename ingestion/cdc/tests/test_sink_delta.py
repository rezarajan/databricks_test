"""Regression tests for `SparkDeltaSink`'s not-cached-this-session code
paths.

The bug this guards against: `arrow_schema()`/`append()` used to hard-require
`table in self._columns`, a cache populated ONLY by `create()`. But both
`snapshot.py` (`_snapshot_one_table` skips `create()` whenever the table
already has snapshot rows -- the normal steady-state case) and `stream.py`
(`_StreamState._ensure_table` skips `create()` whenever `sink.exists(table)`
is already True) never call `create()` for a table that already existed
before this process started. On any restart of the continuous Databricks
job, or simply re-running the notebook after the first successful snapshot,
this crashed on the very first flush for every already-snapshotted table.

The fix: fall back to the table's *live* Delta schema
(`spark.table(fqn).schema`) whenever `self._columns` isn't warmed. These
tests exercise exactly that fallback path.

No real pyspark session is available in this dev environment (pyspark is a
Databricks-runtime-provided dependency, deliberately not installed here --
see pyproject.toml), so these tests use minimal stand-ins for
`pyspark.sql.types` classes (matching class *names* only, since
`sink_delta._pyarrow_type_from_spark_type` dispatches on
`type(x).__name__` rather than `isinstance` against a real pyspark import --
see that function's docstring) and a fake `spark` object exposing just the
surface `SparkDeltaSink` touches.
"""

from __future__ import annotations

from datetime import UTC, datetime

import pyarrow as pa

from edu_cdc.schema import SourceColumn
from edu_cdc.sink_delta import SparkDeltaSink


class LongType:
    pass


class StringType:
    pass


class TimestampType:
    pass


class _StubField:
    def __init__(self, name: str, data_type, nullable: bool) -> None:
        self.name = name
        self.dataType = data_type
        self.nullable = nullable


class _StubStructType:
    def __init__(self, fields: list[_StubField]) -> None:
        self.fields = fields


class _StubTableHandle:
    def __init__(self, schema: _StubStructType) -> None:
        self.schema = schema


class _StubWriter:
    def __init__(self, calls: list[tuple]) -> None:
        self._calls = calls
        self._format: str | None = None
        self._mode: str | None = None
        self._options: dict[str, str] = {}

    def format(self, fmt: str) -> _StubWriter:
        self._format = fmt
        return self

    def mode(self, mode: str) -> _StubWriter:
        self._mode = mode
        return self

    def option(self, key: str, value: str) -> _StubWriter:
        self._options[key] = value
        return self

    def saveAsTable(self, fqn: str) -> None:
        self._calls.append(("saveAsTable", fqn, self._format, self._mode, dict(self._options)))


class _StubDataFrame:
    def __init__(self, schema, calls: list[tuple]) -> None:
        self.schema = schema
        self.write = _StubWriter(calls)


class _FakeSpark:
    """Stands in for a SparkSession: only the surface SparkDeltaSink touches."""

    def __init__(self, live_schema_by_table: dict[str, _StubStructType]) -> None:
        self._live_schema_by_table = live_schema_by_table
        self.calls: list[tuple] = []
        self.created_with_schema: object | None = None
        self.sql_statements: list[str] = []

    def table(self, fqn: str) -> _StubTableHandle:
        table_name = fqn.rsplit(".", 1)[-1]
        return _StubTableHandle(self._live_schema_by_table[table_name])

    def createDataFrame(self, _pandas_df, schema) -> _StubDataFrame:
        self.created_with_schema = schema
        return _StubDataFrame(schema, self.calls)

    def sql(self, statement: str) -> None:
        self.sql_statements.append(statement)


LIVE_STUDENTS_SCHEMA = _StubStructType(
    [
        _StubField("student_id", LongType(), True),
        _StubField("student_code", StringType(), True),
        _StubField("_cdc_op", StringType(), False),
        _StubField("_cdc_lsn", LongType(), False),
        _StubField("_cdc_extracted_at", TimestampType(), False),
        _StubField("_cdc_source_table", StringType(), False),
    ]
)


def _fake_spark() -> _FakeSpark:
    return _FakeSpark({"students": LIVE_STUDENTS_SCHEMA})


def test_arrow_schema_derives_from_live_delta_schema_when_not_cached():
    sink = SparkDeltaSink(_fake_spark(), catalog="lakehouse", schema="bronze")

    # create() was never called on this sink instance -- e.g. a fresh
    # process picking up a table snapshotted by a *previous* run. Must not
    # raise (this is the regression: it used to raise RuntimeError here).
    schema = sink.arrow_schema("students")
    by_name = {f.name: f for f in schema}

    assert by_name["student_id"].type == pa.int64()
    assert by_name["student_id"].nullable is True
    assert by_name["student_code"].type == pa.string()
    assert by_name["_cdc_op"].type == pa.string()
    assert by_name["_cdc_op"].nullable is False
    assert by_name["_cdc_lsn"].type == pa.int64()
    assert by_name["_cdc_extracted_at"].type == pa.timestamp("us", tz="UTC")
    assert by_name["_cdc_source_table"].nullable is False


class _FakeArrowBatch:
    """Stands in for a `pa.Table` batch. `SparkDeltaSink.append` only calls
    `.to_pandas()` on it before handing the result to `spark.createDataFrame`
    (which our fake spark ignores) -- pandas itself is a Databricks-runtime
    dependency not installed in this dev sandbox (like pyspark), so this
    avoids exercising the real pyarrow->pandas conversion, which is outside
    what this regression test needs to cover.
    """

    def to_pandas(self) -> list[dict]:
        return [
            {
                "student_id": 1,
                "student_code": "S-001",
                "_cdc_op": "u",
                "_cdc_lsn": 42,
                "_cdc_extracted_at": datetime.now(UTC),
                "_cdc_source_table": "sis.students",
            }
        ]


def test_append_falls_back_to_live_schema_when_not_cached():
    spark = _fake_spark()
    sink = SparkDeltaSink(spark, catalog="lakehouse", schema="bronze")

    # Must NOT raise: this is exactly the "restart after snapshot already ran
    # in a prior process" scenario -- create() never ran on this sink
    # instance, so append() must derive its Spark schema from the live Delta
    # table instead of requiring a create()-populated cache.
    sink.append("students", _FakeArrowBatch())

    assert spark.created_with_schema is LIVE_STUDENTS_SCHEMA
    assert spark.calls == [
        ("saveAsTable", "lakehouse.bronze.students", "delta", "append", {"mergeSchema": "true"})
    ]


def test_arrow_schema_prefers_cache_once_create_has_run_this_session():
    spark = _fake_spark()
    sink = SparkDeltaSink(spark, catalog="lakehouse", schema="bronze")

    sink.create(
        "students",
        [
            SourceColumn("student_id", "bigint", None, None),
            SourceColumn("student_code", "text", None, None),
        ],
    )
    assert spark.sql_statements  # create() issued a CREATE TABLE statement

    schema = sink.arrow_schema("students")
    by_name = {f.name: f for f in schema}

    assert by_name["student_id"].type == pa.int64()
    assert by_name["_cdc_op"].type == pa.string()
    assert by_name["_cdc_op"].nullable is False
