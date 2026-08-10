"""Pandas-based Postgres schema inference for the admissions CSV exports.

The landing zone must mirror the operational dumps column-for-column, so the
schema is inferred from the CSV itself rather than hand-written. Mapping:

    int64            -> bigint
    float64          -> double precision
    bool             -> boolean
    object, parses fully as datetime -> timestamp (date if no time component)
    object (anything else)           -> text
    all-NULL column                  -> text

All-NULL columns are the deliberately redacted PII fields in the export;
pandas types them float64, which would reject future dumps that carry real
string values, so they fall back to text (documented inference limitation).

Inference is chunked so the 100MB+ parent_portal export never loads whole.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

import pandas as pd

CHUNK_ROWS = 50_000
# How many non-null values per column to keep for datetime probing.
SAMPLE_VALUES = 1_000


@dataclass
class ColumnEvidence:
    """Dtype evidence accumulated for one column across chunks."""

    dtypes: set[str] = field(default_factory=set)  # pandas dtype kinds seen on non-null data
    sample: list[str] = field(default_factory=list)  # non-null values (object cols only)
    non_null: int = 0


@dataclass
class TableSchema:
    columns: list[tuple[str, str]]  # (name, pg_type) in CSV order
    row_count: int

    def ddl(self, schema: str, table: str, primary_key: str) -> str:
        cols = ",\n".join(
            f'    "{name}" {pg_type}' + (" not null" if name == primary_key else "")
            for name, pg_type in self.columns
        )
        return (
            f'create table if not exists "{schema}"."{table}" (\n{cols}\n)'
        )


def _merge_kind(kinds: set[str]) -> str:
    """Collapse the pandas dtype kinds seen across chunks into one pg type."""
    if "object" in kinds:
        return "text"
    if "float" in kinds:
        # int chunks + float chunks (ints with NULL gaps) promote to float,
        # exactly as pandas would on a whole-file read.
        return "double precision"
    if "int" in kinds:
        return "bigint"
    if "bool" in kinds:
        return "boolean"
    return "text"


def _datetime_type(sample: list[str]) -> str | None:
    """Return timestamp/date if every sampled value parses as a datetime."""
    if not sample:
        return None
    try:
        parsed = pd.to_datetime(pd.Series(sample), format="ISO8601", errors="raise")
    except (ValueError, TypeError):
        return None
    has_time = bool((parsed != parsed.dt.normalize()).any())
    return "timestamp" if has_time else "date"


def infer_table_schema(csv_path: str | Path) -> TableSchema:
    csv_path = Path(csv_path)
    evidence: dict[str, ColumnEvidence] = {}
    order: list[str] = []
    rows = 0

    for chunk in pd.read_csv(csv_path, chunksize=CHUNK_ROWS, low_memory=False):
        if not order:
            order = list(chunk.columns)
            evidence = {c: ColumnEvidence() for c in order}
        rows += len(chunk)
        for col in order:
            ev = evidence[col]
            series = chunk[col].dropna()
            if series.empty:
                continue
            ev.non_null += len(series)
            kind = series.dtype.name
            if kind.startswith("int"):
                ev.dtypes.add("int")
            elif kind.startswith("float"):
                ev.dtypes.add("float")
            elif kind == "bool":
                ev.dtypes.add("bool")
            else:
                ev.dtypes.add("object")
                if len(ev.sample) < SAMPLE_VALUES:
                    take = SAMPLE_VALUES - len(ev.sample)
                    ev.sample.extend(str(v) for v in series.head(take))

    columns: list[tuple[str, str]] = []
    for col in order:
        ev = evidence[col]
        if ev.non_null == 0:
            # Redacted/all-NULL export column: land as text so future dumps
            # carrying real (string) values still load.
            columns.append((col, "text"))
            continue
        pg_type = _merge_kind(ev.dtypes)
        if pg_type == "text":
            dt = _datetime_type(ev.sample)
            if dt is not None:
                pg_type = dt
        columns.append((col, pg_type))

    return TableSchema(columns=columns, row_count=rows)
