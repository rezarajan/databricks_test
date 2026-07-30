from __future__ import annotations

import pyarrow as pa
import pytest
from pyiceberg.types import (
    BooleanType,
    DateType,
    DecimalType,
    IntegerType,
    LongType,
    StringType,
    TimestamptzType,
)

from edu_cdc.typemap import (
    UnsupportedPgTypeError,
    parse_wal2json_column_type,
    pg_type_to_iceberg,
    pg_type_to_pyarrow,
    pg_type_to_spark_ddl,
)


@pytest.mark.parametrize(
    ("pg_type", "expected"),
    [
        ("bigint", LongType()),
        ("integer", IntegerType()),
        ("text", StringType()),
        ("date", DateType()),
        ("timestamp with time zone", TimestamptzType()),
        ("boolean", BooleanType()),
        ("BIGINT", LongType()),  # case-insensitive
        ("  text  ", StringType()),  # tolerant of whitespace
    ],
)
def test_pg_type_to_iceberg_scalar_types(pg_type, expected):
    assert pg_type_to_iceberg(pg_type) == expected


def test_pg_type_to_iceberg_numeric_requires_precision_scale():
    assert pg_type_to_iceberg("numeric", 6, 2) == DecimalType(6, 2)


def test_pg_type_to_iceberg_numeric_without_precision_raises():
    with pytest.raises(UnsupportedPgTypeError):
        pg_type_to_iceberg("numeric")


def test_pg_type_to_iceberg_unmapped_type_raises():
    with pytest.raises(UnsupportedPgTypeError):
        pg_type_to_iceberg("jsonb")


def test_parse_wal2json_column_type_numeric_modifier():
    parsed = parse_wal2json_column_type("numeric(6,2)")
    assert parsed.data_type == "numeric"
    assert parsed.numeric_precision == 6
    assert parsed.numeric_scale == 2


def test_parse_wal2json_column_type_numeric_modifier_spaced():
    parsed = parse_wal2json_column_type("numeric(10, 4)")
    assert parsed.numeric_precision == 10
    assert parsed.numeric_scale == 4


@pytest.mark.parametrize(
    "pg_type", ["bigint", "text", "date", "timestamp with time zone", "boolean"]
)
def test_parse_wal2json_column_type_scalar(pg_type):
    parsed = parse_wal2json_column_type(pg_type)
    assert parsed.data_type == pg_type
    assert parsed.numeric_precision is None
    assert parsed.numeric_scale is None


@pytest.mark.parametrize(
    ("pg_type", "expected"),
    [
        ("bigint", pa.int64()),
        ("integer", pa.int32()),
        ("text", pa.string()),
        ("date", pa.date32()),
        ("timestamp with time zone", pa.timestamp("us", tz="UTC")),
        ("boolean", pa.bool_()),
        ("BIGINT", pa.int64()),  # case-insensitive
        ("  text  ", pa.string()),  # tolerant of whitespace
    ],
)
def test_pg_type_to_pyarrow_scalar_types(pg_type, expected):
    assert pg_type_to_pyarrow(pg_type) == expected


def test_pg_type_to_pyarrow_numeric_requires_precision_scale():
    assert pg_type_to_pyarrow("numeric", 6, 2) == pa.decimal128(6, 2)


def test_pg_type_to_pyarrow_numeric_without_precision_raises():
    with pytest.raises(UnsupportedPgTypeError):
        pg_type_to_pyarrow("numeric")


def test_pg_type_to_pyarrow_unmapped_type_raises():
    with pytest.raises(UnsupportedPgTypeError):
        pg_type_to_pyarrow("jsonb")


@pytest.mark.parametrize(
    ("pg_type", "expected"),
    [
        ("bigint", "BIGINT"),
        ("integer", "INT"),
        ("text", "STRING"),
        ("date", "DATE"),
        ("timestamp with time zone", "TIMESTAMP"),
        ("boolean", "BOOLEAN"),
        ("BIGINT", "BIGINT"),  # case-insensitive
        ("  text  ", "STRING"),  # tolerant of whitespace
    ],
)
def test_pg_type_to_spark_ddl_scalar_types(pg_type, expected):
    assert pg_type_to_spark_ddl(pg_type) == expected


def test_pg_type_to_spark_ddl_numeric_requires_precision_scale():
    assert pg_type_to_spark_ddl("numeric", 6, 2) == "DECIMAL(6,2)"


def test_pg_type_to_spark_ddl_numeric_without_precision_raises():
    with pytest.raises(UnsupportedPgTypeError):
        pg_type_to_spark_ddl("numeric")


def test_pg_type_to_spark_ddl_unmapped_type_raises():
    with pytest.raises(UnsupportedPgTypeError):
        pg_type_to_spark_ddl("jsonb")
