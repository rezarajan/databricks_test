"""Pluggable write-sink abstraction for bronze CDC tables.

`snapshot.py` and `stream.py` write bronze rows through a `Sink` instead of
talking to a specific catalog/table format directly. This lets the same CDC
engine (wal2json parsing, LSN handling, replication feedback) target either
the local Iceberg/Lakekeeper catalog (`sink_iceberg.IcebergSink`, the
default) or Databricks Unity Catalog Delta tables (`sink_delta.SparkDeltaSink`)
with no changes to the engine itself.

This module is intentionally minimal and pure: it imports only `pyarrow` and
`edu_cdc.schema.SourceColumn`, never pyiceberg or pyspark, so that merely
importing `edu_cdc.sink` never pulls in either heavyweight runtime.
"""

from __future__ import annotations

from typing import Protocol, runtime_checkable

import pyarrow as pa

from edu_cdc.schema import SourceColumn


@runtime_checkable
class Sink(Protocol):
    """Write target for bronze CDC tables.

    Implementations must be idempotent: `ensure_ready`/`create` are safe to
    call repeatedly, and `append` is the only method that adds rows.
    """

    def ensure_ready(self) -> None:
        """Perform any one-time setup (namespace/schema creation) needed
        before tables can be created or written to."""
        ...

    def exists(self, table: str) -> bool:
        """Return whether the bronze table for `table` already exists."""
        ...

    def create(self, table: str, columns: list[SourceColumn]) -> None:
        """Create the bronze table for `table` from its source columns (the
        implementation appends the 4 envelope columns internally)."""
        ...

    def drop(self, table: str) -> None:
        """Drop the bronze table for `table`, if it exists."""
        ...

    def arrow_schema(self, table: str) -> pa.Schema:
        """Return the pyarrow schema that `append` batches for `table` must
        be built against. Available after `create()`, or immediately for a
        pre-existing table."""
        ...

    def append(self, table: str, batch: pa.Table) -> None:
        """Durably append `batch` (built against `arrow_schema(table)`) to
        the bronze table for `table`."""
        ...

    def has_snapshot_rows(self, table: str) -> bool:
        """Return whether the bronze table for `table` already has at least
        one row with `_cdc_op = 'r'` (i.e. a prior snapshot has run)."""
        ...
