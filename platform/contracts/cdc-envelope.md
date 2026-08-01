# CDC envelope contract

Every bronze table row carries the full source-column payload plus these
envelope columns. All ingestion implementations (local CDC service, Airbyte,
Databricks Lakeflow Connect) must produce exactly this shape; dbt staging
models depend on it.

| Column | Type | Meaning |
|---|---|---|
| `_cdc_op` | string | `r` = snapshot read, `c` = insert, `u` = update, `d` = delete |
| `_cdc_lsn` | bigint | Monotonic source position (Postgres LSN as int; 0 for snapshot rows) |
| `_cdc_extracted_at` | timestamp(6) with time zone | When the ingestion service captured the row |
| `_cdc_source_table` | string | `sis.<table>` |

Rules:

1. Bronze is **append-only**. Updates/deletes append new rows with the
   corresponding `_cdc_op`; no in-place mutation. Source fidelity: values are
   copied verbatim (invalid statuses, NULL identifiers, duplicates included).
2. The latest state of a row = greatest (`_cdc_lsn`, `_cdc_extracted_at`) per
   source primary key. Silver models resolve this ("current view") and drop
   rows whose latest op is `d`.
3. Source PK columns are never altered by ingestion.
4. Schema drift: additive columns are allowed and must be appended to the
   Iceberg schema; renames/drops are breaking and require a contract change.
5. Bronze tables: Iceberg v2, partitioned by `days(_cdc_extracted_at)` only if
   volume warrants; small tables unpartitioned.
6. `sis.interventions` (added for the intervention-impact showcase, see
   `docs/plans/phase-next.md`) streams like every other `sis.*` table: it
   carries a monotonic `updated_at` (per rule below) and lands as
   `bronze.interventions` with the same envelope columns above. It is
   reference/dimension-like (low volume, rarely updated after insert) so it
   is not partitioned and is excluded from freshness monitoring in
   `sources.yml`, the same treatment given `districts`/`assessments`.
7. Cursor-column requirement (query-based ingestion, e.g. Lakeflow Connect):
   every `sis.*` table, including `interventions`, carries a monotonic
   `updated_at TIMESTAMPTZ NOT NULL` column (see
   `platform/contracts/source-schema.sql`) so a cursor-based connector can
   incrementally pull new/changed rows without logical decoding.
