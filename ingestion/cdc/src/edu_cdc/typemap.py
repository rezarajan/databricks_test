"""Postgres -> Iceberg type mapping, shared by snapshot (schema introspection)
and stream (wal2json value coercion).

Per the slice D brief, the supported map is:
    bigint            -> long
    integer            -> int
    text                -> string
    date                -> date
    timestamptz         -> timestamptz
    numeric(p, s)       -> decimal(p, s)
    boolean             -> boolean
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from pyiceberg.types import (
    BooleanType,
    DateType,
    DecimalType,
    IcebergType,
    IntegerType,
    LongType,
    StringType,
    TimestamptzType,
)

# information_schema.columns.data_type values we accept, normalized (lowercased).
_BIGINT = "bigint"
_INTEGER = "integer"
_TEXT_TYPES = {"text", "character varying", "varchar", "character", "char"}
_DATE = "date"
_TIMESTAMPTZ = "timestamp with time zone"
_NUMERIC = "numeric"
_BOOLEAN = "boolean"


class UnsupportedPgTypeError(ValueError):
    """Raised when a Postgres column type has no entry in the type map."""


@dataclass(frozen=True)
class PgColumnType:
    """A Postgres column type as reported by information_schema, normalized."""

    data_type: str
    numeric_precision: int | None = None
    numeric_scale: int | None = None


def _normalize(data_type: str) -> str:
    return data_type.strip().lower()


def pg_type_to_iceberg(
    data_type: str,
    numeric_precision: int | None = None,
    numeric_scale: int | None = None,
) -> IcebergType:
    """Map a Postgres `information_schema.columns.data_type` (+ numeric
    precision/scale, when relevant) to the corresponding Iceberg type.

    Raises UnsupportedPgTypeError for any type outside the documented map.
    """
    normalized = _normalize(data_type)

    if normalized == _BIGINT:
        return LongType()
    if normalized == _INTEGER:
        return IntegerType()
    if normalized in _TEXT_TYPES:
        return StringType()
    if normalized == _DATE:
        return DateType()
    if normalized == _TIMESTAMPTZ:
        return TimestamptzType()
    if normalized == _BOOLEAN:
        return BooleanType()
    if normalized == _NUMERIC:
        if numeric_precision is None or numeric_scale is None:
            raise UnsupportedPgTypeError(
                f"numeric column requires precision and scale, got "
                f"precision={numeric_precision!r} scale={numeric_scale!r}"
            )
        return DecimalType(numeric_precision, numeric_scale)

    raise UnsupportedPgTypeError(f"no Iceberg type mapping for Postgres type {data_type!r}")


# --- wal2json column-type-string parsing -----------------------------------
#
# wal2json reports each column's Postgres type as a free-form string, e.g.
# "bigint", "text", "date", "timestamp with time zone", "numeric(6,2)",
# "boolean". This strips any `(p,s)` / `(n)` modifier so the base type can be
# looked up the same way as information_schema.columns.data_type, and
# extracts precision/scale for numeric.

_NUMERIC_MODIFIER_RE = re.compile(r"^numeric\((\d+)\s*,\s*(\d+)\)$")


def parse_wal2json_column_type(type_str: str) -> PgColumnType:
    """Parse a wal2json column `type` string into a normalized PgColumnType."""
    normalized = _normalize(type_str)
    m = _NUMERIC_MODIFIER_RE.match(normalized)
    if m:
        precision, scale = int(m.group(1)), int(m.group(2))
        return PgColumnType(data_type=_NUMERIC, numeric_precision=precision, numeric_scale=scale)
    # Strip any other bare `(...)` modifier (e.g. character varying(255)).
    base = re.sub(r"\(.*\)$", "", normalized).strip()
    return PgColumnType(data_type=base)
