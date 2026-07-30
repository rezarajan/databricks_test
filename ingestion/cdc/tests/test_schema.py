from __future__ import annotations

import pyarrow as pa
from pyiceberg.types import (
    BooleanType,
    DateType,
    DecimalType,
    LongType,
    StringType,
    TimestamptzType,
)

from edu_cdc.constants import ENVELOPE_COLUMNS
from edu_cdc.schema import (
    SourceColumn,
    build_arrow_schema,
    build_iceberg_schema,
    source_column_names,
)

STUDENTS_LIKE = [
    SourceColumn("student_id", "bigint", None, None),
    SourceColumn("student_code", "text", None, None),
    SourceColumn("date_of_birth", "date", None, None),
    SourceColumn("is_active", "boolean", None, None),
    SourceColumn("created_at", "timestamp with time zone", None, None),
    SourceColumn("gpa", "numeric", 6, 2),
]


def test_source_column_names_order_preserved():
    assert source_column_names(STUDENTS_LIKE) == [
        "student_id",
        "student_code",
        "date_of_birth",
        "is_active",
        "created_at",
        "gpa",
    ]


def test_build_iceberg_schema_maps_source_columns():
    schema = build_iceberg_schema(STUDENTS_LIKE)
    by_name = {f.name: f for f in schema.fields}

    assert by_name["student_id"].field_type == LongType()
    assert by_name["student_code"].field_type == StringType()
    assert by_name["date_of_birth"].field_type == DateType()
    assert by_name["is_active"].field_type == BooleanType()
    assert by_name["created_at"].field_type == TimestamptzType()
    assert by_name["gpa"].field_type == DecimalType(6, 2)


def test_build_iceberg_schema_source_columns_are_optional():
    schema = build_iceberg_schema(STUDENTS_LIKE)
    by_name = {f.name: f for f in schema.fields}
    for col in STUDENTS_LIKE:
        assert by_name[col.name].required is False, (
            f"{col.name} must be optional so delete/partial-update CDC rows can carry NULL"
        )


def test_build_iceberg_schema_appends_envelope_columns():
    schema = build_iceberg_schema(STUDENTS_LIKE)
    names = [f.name for f in schema.fields]
    assert names[-4:] == list(ENVELOPE_COLUMNS)

    by_name = {f.name: f for f in schema.fields}
    assert by_name["_cdc_op"].field_type == StringType()
    assert by_name["_cdc_lsn"].field_type == LongType()
    assert by_name["_cdc_extracted_at"].field_type == TimestamptzType()
    assert by_name["_cdc_source_table"].field_type == StringType()
    for name in ENVELOPE_COLUMNS:
        assert by_name[name].required is True


def test_build_iceberg_schema_field_ids_are_sequential_and_unique():
    schema = build_iceberg_schema(STUDENTS_LIKE)
    ids = [f.field_id for f in schema.fields]
    assert ids == list(range(1, len(ids) + 1))


def test_build_arrow_schema_maps_source_columns():
    schema = build_arrow_schema(STUDENTS_LIKE)
    by_name = {f.name: f for f in schema}

    assert by_name["student_id"].type == pa.int64()
    assert by_name["student_code"].type == pa.string()
    assert by_name["date_of_birth"].type == pa.date32()
    assert by_name["is_active"].type == pa.bool_()
    assert by_name["created_at"].type == pa.timestamp("us", tz="UTC")
    assert by_name["gpa"].type == pa.decimal128(6, 2)


def test_build_arrow_schema_source_columns_are_nullable():
    schema = build_arrow_schema(STUDENTS_LIKE)
    by_name = {f.name: f for f in schema}
    for col in STUDENTS_LIKE:
        assert by_name[col.name].nullable is True, (
            f"{col.name} must be nullable so delete/partial-update CDC rows can carry NULL"
        )


def test_build_arrow_schema_appends_envelope_columns():
    schema = build_arrow_schema(STUDENTS_LIKE)
    names = [f.name for f in schema]
    assert names[-4:] == list(ENVELOPE_COLUMNS)

    by_name = {f.name: f for f in schema}
    assert by_name["_cdc_op"].type == pa.string()
    assert by_name["_cdc_lsn"].type == pa.int64()
    assert by_name["_cdc_extracted_at"].type == pa.timestamp("us", tz="UTC")
    assert by_name["_cdc_source_table"].type == pa.string()
    for name in ENVELOPE_COLUMNS:
        assert by_name[name].nullable is False
