"""Pure wal2json (format-version 2) message parsing and envelope-row mapping.

No I/O here: this module turns already-decoded JSON payloads (one change per
message, as wal2json format-version 2 emits) into CDC envelope rows, per
platform/contracts/cdc-envelope.md. It is exercised directly by unit tests
against captured sample JSON fixtures.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from typing import Any

from edu_cdc.coerce import coerce_wal2json_value
from edu_cdc.typemap import PgColumnType, parse_wal2json_column_type

# wal2json action codes -> CDC envelope op codes.
ACTION_TO_CDC_OP: dict[str, str] = {"I": "c", "U": "u", "D": "d"}

# Non-row control messages we intentionally ignore (transaction begin/commit,
# generic logical decoding messages, truncate).
_IGNORED_ACTIONS = {"B", "C", "M", "T"}


@dataclass(frozen=True)
class ChangeEvent:
    """A single decoded wal2json row-change message."""

    action: str  # raw wal2json action: "I", "U", or "D"
    schema: str
    table: str
    columns: dict[str, Any] = field(default_factory=dict)
    identity: dict[str, Any] = field(default_factory=dict)
    column_types: dict[str, PgColumnType] = field(default_factory=dict)

    @property
    def cdc_op(self) -> str:
        return ACTION_TO_CDC_OP[self.action]


class UnknownWal2jsonActionError(ValueError):
    pass


def parse_wal2json_message(payload: dict[str, Any]) -> ChangeEvent | None:
    """Parse one decoded wal2json (format-version 2) JSON payload.

    Returns None for begin/commit/message/truncate control payloads, which
    the stream command ignores. Raises for any action code outside the
    documented I/U/D/B/C/M/T set (schema drift in the plugin's protocol).
    """
    action = payload.get("action")
    if action in _IGNORED_ACTIONS:
        return None
    if action not in ACTION_TO_CDC_OP:
        raise UnknownWal2jsonActionError(f"unrecognized wal2json action: {action!r}")

    columns: dict[str, Any] = {}
    column_types: dict[str, PgColumnType] = {}
    for col in payload.get("columns", []) or []:
        pg_type = parse_wal2json_column_type(col["type"])
        column_types[col["name"]] = pg_type
        columns[col["name"]] = coerce_wal2json_value(col["value"], pg_type)

    identity: dict[str, Any] = {}
    for col in payload.get("identity", []) or []:
        pg_type = parse_wal2json_column_type(col["type"])
        column_types.setdefault(col["name"], pg_type)
        identity[col["name"]] = coerce_wal2json_value(col["value"], pg_type)

    return ChangeEvent(
        action=action,
        schema=payload["schema"],
        table=payload["table"],
        columns=columns,
        identity=identity,
        column_types=column_types,
    )


def to_envelope_row(
    event: ChangeEvent,
    table_columns: list[str],
    lsn: int,
    extracted_at: datetime,
    source_table: str,
) -> dict[str, Any]:
    """Build a full CDC envelope row from a decoded change event.

    `table_columns` is the complete, ordered list of source column names for
    `event.table` (from Postgres introspection) — needed because delete
    events (REPLICA IDENTITY DEFAULT) only carry primary-key columns in
    `identity`; every other source column must be filled with NULL, and
    update events fall back to `identity` for any key column not repeated in
    `columns`.
    """
    row: dict[str, Any] = {}
    for name in table_columns:
        if name in event.columns:
            row[name] = event.columns[name]
        elif name in event.identity:
            row[name] = event.identity[name]
        else:
            row[name] = None

    row["_cdc_op"] = event.cdc_op
    row["_cdc_lsn"] = lsn
    row["_cdc_extracted_at"] = extracted_at
    row["_cdc_source_table"] = source_table
    return row
