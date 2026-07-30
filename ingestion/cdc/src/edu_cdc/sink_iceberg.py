"""Iceberg/Lakekeeper implementation of the `Sink` protocol.

Reimplements the Iceberg REST catalog interactions that `snapshot.py` and
`stream.py` used to perform directly (see `edu_cdc.catalog`), behind the
`Sink` interface, so the CDC engine no longer needs to know it's talking to
Iceberg. `edu_cdc.catalog` itself is left untouched -- `status.py` still
depends on it directly for read-only reporting.

pyiceberg is a hard dependency of the whole `edu-cdc` package already, but
imports are still kept lazy (inside `__init__`/methods, not at module top)
as defense-in-depth: importing `edu_cdc.sink_iceberg` should not by itself
require pyiceberg to be resolvable, mirroring the module-import discipline
used for `sink_delta`/pyspark.
"""

from __future__ import annotations

from typing import TYPE_CHECKING

import pyarrow as pa

from edu_cdc.config import IcebergConfig
from edu_cdc.schema import SourceColumn

if TYPE_CHECKING:
    from pyiceberg.catalog import Catalog
    from pyiceberg.table import Table as IcebergTable


class IcebergSink:
    """Sink implementation writing bronze tables to Iceberg via Lakekeeper."""

    def __init__(self, iceberg_config: IcebergConfig) -> None:
        self._config = iceberg_config
        self._catalog: Catalog | None = None
        self._tables: dict[str, IcebergTable] = {}

    def _get_catalog(self) -> Catalog:
        if self._catalog is None:
            from edu_cdc.catalog import get_catalog

            self._catalog = get_catalog(self._config)
        return self._catalog

    def ensure_ready(self) -> None:
        from edu_cdc.catalog import ensure_bronze_namespace

        ensure_bronze_namespace(self._get_catalog())

    def _identifier(self, table: str) -> tuple[str, str]:
        from edu_cdc.catalog import bronze_identifier

        return bronze_identifier(table)

    def exists(self, table: str) -> bool:
        if table in self._tables:
            return True
        return self._get_catalog().table_exists(self._identifier(table))

    def create(self, table: str, columns: list[SourceColumn]) -> None:
        from edu_cdc.schema import build_iceberg_schema

        iceberg_schema = build_iceberg_schema(columns)
        iceberg_table = self._get_catalog().create_table(
            self._identifier(table), schema=iceberg_schema
        )
        self._tables[table] = iceberg_table

    def drop(self, table: str) -> None:
        self._get_catalog().drop_table(self._identifier(table))
        self._tables.pop(table, None)

    def _table(self, table: str) -> IcebergTable:
        if table not in self._tables:
            self._tables[table] = self._get_catalog().load_table(self._identifier(table))
        return self._tables[table]

    def arrow_schema(self, table: str) -> pa.Schema:
        return self._table(table).schema().as_arrow()

    def append(self, table: str, batch: pa.Table) -> None:
        self._table(table).append(batch)

    def has_snapshot_rows(self, table: str) -> bool:
        from pyiceberg.expressions import EqualTo

        scan = self._table(table).scan(
            row_filter=EqualTo("_cdc_op", "r"), selected_fields=("_cdc_op",), limit=1
        )
        return scan.to_arrow().num_rows > 0
