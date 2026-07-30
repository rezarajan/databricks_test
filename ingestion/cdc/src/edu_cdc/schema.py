"""Postgres information_schema introspection -> Iceberg schema construction.

Builds the bronze Iceberg schema for a `sis.<table>` as: every source column
(nullable, so delete/partial-update CDC rows can carry NULLs even for
NOT NULL source columns) followed by the 4 envelope columns from
platform/contracts/cdc-envelope.md.
"""

from __future__ import annotations

from dataclasses import dataclass

import pyarrow as pa
from pyiceberg.schema import Schema
from pyiceberg.types import LongType, NestedField, StringType, TimestamptzType

from edu_cdc.constants import ENVELOPE_COLUMNS, SIS_SCHEMA
from edu_cdc.typemap import pg_type_to_iceberg, pg_type_to_pyarrow

_INTROSPECT_COLUMNS_SQL = """
    SELECT column_name, data_type, numeric_precision, numeric_scale, ordinal_position
    FROM information_schema.columns
    WHERE table_schema = %s AND table_name = %s
    ORDER BY ordinal_position
"""


@dataclass(frozen=True)
class SourceColumn:
    name: str
    data_type: str
    numeric_precision: int | None
    numeric_scale: int | None


def introspect_table_columns(conn, table: str, schema: str = SIS_SCHEMA) -> list[SourceColumn]:
    """Fetch a table's columns, in ordinal order, via information_schema."""
    with conn.cursor() as cur:
        cur.execute(_INTROSPECT_COLUMNS_SQL, (schema, table))
        rows = cur.fetchall()
    if not rows:
        raise ValueError(
            f"table {schema}.{table} not found (or has no columns) in information_schema"
        )
    return [
        SourceColumn(
            name=row[0],
            data_type=row[1],
            numeric_precision=row[2],
            numeric_scale=row[3],
        )
        for row in rows
    ]


def source_column_names(columns: list[SourceColumn]) -> list[str]:
    return [c.name for c in columns]


def build_iceberg_schema(columns: list[SourceColumn]) -> Schema:
    """Build the bronze Iceberg schema: source columns (optional) + envelope
    columns (required), per cdc-envelope.md.
    """
    fields: list[NestedField] = []
    field_id = 1
    for col in columns:
        iceberg_type = pg_type_to_iceberg(col.data_type, col.numeric_precision, col.numeric_scale)
        fields.append(
            NestedField(field_id=field_id, name=col.name, field_type=iceberg_type, required=False)
        )
        field_id += 1

    envelope_types = {
        "_cdc_op": StringType(),
        "_cdc_lsn": LongType(),
        "_cdc_extracted_at": TimestamptzType(),
        "_cdc_source_table": StringType(),
    }
    for name in ENVELOPE_COLUMNS:
        fields.append(
            NestedField(
                field_id=field_id, name=name, field_type=envelope_types[name], required=True
            )
        )
        field_id += 1

    return Schema(*fields)


def build_arrow_schema(columns: list[SourceColumn]) -> pa.Schema:
    """Build the bronze pyarrow schema: source columns (nullable) + envelope
    columns (non-nullable), per cdc-envelope.md.

    This mirrors `build_iceberg_schema` but returns a pyarrow `Schema`
    directly (no pyiceberg/pyspark involved), for sinks -- namely
    `sink_delta.SparkDeltaSink` -- that build/append pyarrow batches without
    a round trip through a table-format-specific schema object.
    """
    fields: list[pa.Field] = []
    for col in columns:
        arrow_type = pg_type_to_pyarrow(col.data_type, col.numeric_precision, col.numeric_scale)
        fields.append(pa.field(col.name, arrow_type, nullable=True))

    envelope_types = {
        "_cdc_op": pa.string(),
        "_cdc_lsn": pa.int64(),
        "_cdc_extracted_at": pa.timestamp("us", tz="UTC"),
        "_cdc_source_table": pa.string(),
    }
    for name in ENVELOPE_COLUMNS:
        fields.append(pa.field(name, envelope_types[name], nullable=False))

    return pa.schema(fields)
