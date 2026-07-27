"""Value coercion for wal2json payloads.

wal2json (and JSON in general) has no native date/timestamp/decimal types.
Empirically (verified against a live wal2json 2.x replication stream, see
docs/validation/agent-reports/D-cdc-ingestion.md): dates and timestamptz
values are always quoted JSON strings (e.g. "2012-05-14",
"2026-07-27 17:49:56.987973+00"), while `numeric` values are frequently
emitted as *unquoted* JSON numbers (e.g. 88.5) rather than strings -
contradicting a naive reading of "wal2json emits numerics as strings". This
module accepts either representation for numeric (going through `str()`
first) so it is robust to both. Booleans and integers arrive as native JSON
types already. This turns a raw wal2json column value into the Python-native
value expected for the corresponding Iceberg column (per
typemap.pg_type_to_iceberg), so snapshot and stream produce identical Python
types for the same logical value.
"""

from __future__ import annotations

import re
from datetime import date, datetime
from decimal import Decimal, InvalidOperation

from edu_cdc.typemap import PgColumnType, UnsupportedPgTypeError

_OFFSET_NEEDS_MINUTES_RE = re.compile(r"[+-]\d{2}$")


def _parse_timestamptz(value: str) -> datetime:
    """Parse wal2json's timestamptz text, e.g. '2024-01-15 10:30:00.5+00'."""
    s = value.strip()
    if " " in s and "T" not in s:
        s = s.replace(" ", "T", 1)
    if _OFFSET_NEEDS_MINUTES_RE.search(s):
        s = s + ":00"
    return datetime.fromisoformat(s)


def _parse_date(value: str) -> date:
    return date.fromisoformat(value.strip())


def _parse_bool(value: bool | str | int) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, int):
        return bool(value)
    normalized = str(value).strip().lower()
    if normalized in ("t", "true", "1", "yes"):
        return True
    if normalized in ("f", "false", "0", "no"):
        return False
    raise ValueError(f"cannot parse boolean value {value!r}")


def coerce_wal2json_value(value: object, pg_type: PgColumnType):
    """Coerce a single raw wal2json value to the Python type matching
    `pg_type` (as produced by typemap.parse_wal2json_column_type).

    None passes through unchanged (SQL NULL, or a non-key column absent from
    a DEFAULT-replica-identity delete's `identity` payload).
    """
    if value is None:
        return None

    data_type = pg_type.data_type
    if data_type == "date":
        return _parse_date(value) if isinstance(value, str) else value
    if data_type == "timestamp with time zone":
        return _parse_timestamptz(value) if isinstance(value, str) else value
    if data_type == "numeric":
        try:
            return Decimal(str(value))
        except InvalidOperation as exc:
            raise ValueError(f"cannot parse numeric value {value!r}") from exc
    if data_type == "bigint":
        return int(value)
    if data_type == "integer":
        return int(value)
    if data_type == "boolean":
        return _parse_bool(value)
    if data_type in ("text", "character varying", "varchar", "character", "char"):
        return str(value)

    raise UnsupportedPgTypeError(f"no coercion rule for Postgres type {data_type!r}")
