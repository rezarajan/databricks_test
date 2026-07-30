"""Databricks Unity Catalog Delta implementation of the `Sink` protocol.

Used when running `edu-cdc` as a continuous job on Databricks (see
`infra/azure/databricks/cdc_stream.py`), writing bronze rows to Delta tables
instead of Iceberg/Lakekeeper. pyspark is provided by the Databricks runtime
and is deliberately NOT a dependency of this package (`pyproject.toml`), so
every pyspark import here is lazy (inside methods), never at module top --
importing `edu_cdc.sink_delta` itself must not require pyspark to be
importable.
"""

from __future__ import annotations

import re
from typing import Any

import pyarrow as pa

from edu_cdc.schema import SourceColumn, build_arrow_schema
from edu_cdc.typemap import pg_type_to_spark_ddl

_DECIMAL_DDL_RE = re.compile(r"^DECIMAL\((\d+),(\d+)\)$")


def _spark_type_for_ddl(ddl: str) -> Any:
    """Translate a `pg_type_to_spark_ddl` string into a `pyspark.sql.types`
    instance. Lazy pyspark import; kept as a thin translation layer so the
    single source of truth for "which Postgres types are supported" stays in
    `typemap.pg_type_to_spark_ddl` (testable without pyspark installed).
    """
    from pyspark.sql.types import (
        BooleanType,
        DateType,
        DecimalType,
        IntegerType,
        LongType,
        StringType,
        TimestampType,
    )

    if ddl == "BIGINT":
        return LongType()
    if ddl == "INT":
        return IntegerType()
    if ddl == "STRING":
        return StringType()
    if ddl == "DATE":
        return DateType()
    if ddl == "TIMESTAMP":
        return TimestampType()
    if ddl == "BOOLEAN":
        return BooleanType()
    m = _DECIMAL_DDL_RE.match(ddl)
    if m:
        return DecimalType(int(m.group(1)), int(m.group(2)))
    raise ValueError(f"unmapped Spark DDL type: {ddl!r}")  # pragma: no cover (defensive)


def _pyarrow_type_from_spark_type(spark_type: Any) -> pa.DataType:
    """Map a live `pyspark.sql.types.DataType` instance -- as read back from
    a Delta table's *actual* schema via `spark.table(fqn).schema`, not one we
    constructed ourselves -- to the corresponding pyarrow type. Mirrors the
    same fixed type set as `pg_type_to_pyarrow`/`pg_type_to_spark_ddl`.

    Dispatches on `type(spark_type).__name__` rather than `isinstance`
    against an imported `pyspark.sql.types` class, so this stays unit
    testable with a plain stub object standing in for a real pyspark type
    (no pyspark install required to exercise it) while still working
    correctly against genuine pyspark instances at runtime, whose class
    names are exactly these strings.
    """
    type_name = type(spark_type).__name__
    if type_name == "LongType":
        return pa.int64()
    if type_name == "IntegerType":
        return pa.int32()
    if type_name == "StringType":
        return pa.string()
    if type_name == "DateType":
        return pa.date32()
    if type_name == "TimestampType":
        return pa.timestamp("us", tz="UTC")
    if type_name == "BooleanType":
        return pa.bool_()
    if type_name == "DecimalType":
        return pa.decimal128(spark_type.precision, spark_type.scale)
    raise ValueError(f"unmapped Spark type for live-schema arrow conversion: {spark_type!r}")


class SparkDeltaSink:
    """Sink implementation writing bronze tables to Delta via a SparkSession
    (Databricks Unity Catalog `<catalog>.<schema>.<table>`).
    """

    def __init__(self, spark: Any, catalog: str = "lakehouse", schema: str = "bronze") -> None:
        self._spark = spark
        self._catalog = catalog
        self._schema_name = schema
        # arrow_schema()/append() prefer the source columns cached here from
        # create() (avoids a Spark round trip) -- but create() only runs when
        # the table didn't already exist *in this process*. On any restart,
        # or whenever run_snapshot() skips an already-snapshotted table,
        # create() never runs, so this cache must NOT be required: every
        # method below falls back to the table's live Delta schema
        # (`spark.table(fqn).schema`) when a table isn't cached.
        self._columns: dict[str, list[SourceColumn]] = {}

    def _fqn(self, table: str) -> str:
        return f"{self._catalog}.{self._schema_name}.{table}"

    def ensure_ready(self) -> None:
        self._spark.sql(f"CREATE SCHEMA IF NOT EXISTS {self._catalog}.{self._schema_name}")

    def exists(self, table: str) -> bool:
        if table in self._columns:
            return True
        return bool(self._spark.catalog.tableExists(self._fqn(table)))

    def create(self, table: str, columns: list[SourceColumn]) -> None:
        column_ddls = [
            f"`{col.name}` "
            f"{pg_type_to_spark_ddl(col.data_type, col.numeric_precision, col.numeric_scale)}"
            for col in columns
        ]
        envelope_ddls = [
            "`_cdc_op` STRING NOT NULL",
            "`_cdc_lsn` BIGINT NOT NULL",
            "`_cdc_extracted_at` TIMESTAMP NOT NULL",
            "`_cdc_source_table` STRING NOT NULL",
        ]
        columns_sql = ",\n    ".join(column_ddls + envelope_ddls)
        self._spark.sql(
            f"CREATE TABLE IF NOT EXISTS {self._fqn(table)} (\n    {columns_sql}\n) USING DELTA"
        )
        self._columns[table] = columns

    def drop(self, table: str) -> None:
        self._spark.sql(f"DROP TABLE IF EXISTS {self._fqn(table)}")
        self._columns.pop(table, None)

    def _live_struct_type(self, table: str) -> Any:
        """The table's actual Delta schema, read back via Spark -- used
        whenever `create()` hasn't cached source columns for `table` in this
        process (i.e. the table already existed before this sink instance
        ran, which is the normal case on every restart)."""
        return self._spark.table(self._fqn(table)).schema

    def arrow_schema(self, table: str) -> pa.Schema:
        if table in self._columns:
            return build_arrow_schema(self._columns[table])
        struct_type = self._live_struct_type(table)
        fields = [
            pa.field(f.name, _pyarrow_type_from_spark_type(f.dataType), nullable=f.nullable)
            for f in struct_type.fields
        ]
        return pa.schema(fields)

    def _struct_type(self, table: str) -> Any:
        """Build a Spark StructType from the source columns cached by
        create(). Only valid when `table in self._columns`; callers must
        fall back to `_live_struct_type` otherwise (see `append`)."""
        from pyspark.sql.types import StructField, StructType

        columns = self._columns[table]
        fields = [
            StructField(
                col.name,
                _spark_type_for_ddl(
                    pg_type_to_spark_ddl(col.data_type, col.numeric_precision, col.numeric_scale)
                ),
                True,
            )
            for col in columns
        ]
        fields += [
            StructField("_cdc_op", _spark_type_for_ddl("STRING"), False),
            StructField("_cdc_lsn", _spark_type_for_ddl("BIGINT"), False),
            StructField("_cdc_extracted_at", _spark_type_for_ddl("TIMESTAMP"), False),
            StructField("_cdc_source_table", _spark_type_for_ddl("STRING"), False),
        ]
        return StructType(fields)

    def append(self, table: str, batch: pa.Table) -> None:
        struct_type = (
            self._struct_type(table) if table in self._columns else self._live_struct_type(table)
        )
        pandas_df = batch.to_pandas()
        spark_df = self._spark.createDataFrame(pandas_df, schema=struct_type)
        spark_df.write.format("delta").mode("append").option("mergeSchema", "true").saveAsTable(
            self._fqn(table)
        )

    def has_snapshot_rows(self, table: str) -> bool:
        if not self.exists(table):
            return False
        try:
            rows = self._spark.sql(
                f"SELECT 1 FROM {self._fqn(table)} WHERE _cdc_op = 'r' LIMIT 1"
            ).take(1)
        except Exception:  # noqa: BLE001 -- table may not exist yet (race), treat as no rows
            return False
        return len(rows) > 0
