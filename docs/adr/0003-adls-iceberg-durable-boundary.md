# ADR-0003: ADLS Gen2 + Apache Iceberg as the durable, portable lakehouse boundary

Status: Accepted (2026-07-27)

## Context

`instructions.md` is explicit: "ADLS Gen2 is the durable data-storage
boundary; do not make Databricks proprietary storage the architectural
source of truth" and "prefer Apache Iceberg where practical to preserve
table portability." At the same time, Azure Databricks with Unity Catalog
is the mandated primary compute/governance platform, and Unity Catalog can
manage tables in more than one way:

1. **External tables**: Unity Catalog registers/governs tables whose data
   and Iceberg metadata live in ADLS Gen2 under an external location; UC is
   a catalogue/governance layer over storage Databricks does not own
   exclusively.
2. **UC-managed tables**: Unity Catalog owns the table's storage location
   and commit protocol directly. Managed tables can be Delta (Databricks'
   native format) or, more recently, Iceberg-compatible via UniForm/managed
   Iceberg, giving Databricks-native features (predictive optimization,
   deletion vectors, etc.) at the cost of a Databricks-owned commit path.

Choosing "UC-managed" everywhere would maximize Databricks feature
availability but weakens the "swap compute/catalogue without relocating
all persisted data" requirement, since the managed-table commit protocol
is Databricks' own even when it emits Iceberg-readable metadata.

## Decision

* **Storage of record**: ADLS Gen2 (general-purpose v2, hierarchical
  namespace on) containers `bronze`, `silver`, `gold`, `dq` are the durable
  storage boundary on Azure; MinIO (bucket `lakehouse`) is the local
  equivalent.
* **Table format**: Apache Iceberg (v2 tables) for bronze/silver/gold/dq,
  everywhere, local and Azure.
* **Unity Catalog's role**: register these as **external Iceberg tables**
  via storage credentials + external locations pointing at the ADLS
  containers (Slice A: `unity-catalog` module), not as UC-managed tables.
  UC provides governance (ownership, grants, lineage, audit), not
  ownership of the storage/commit path.
* Locally, the same posture is enforced structurally: Lakekeeper (Iceberg
  REST catalog) and Trino read/write the same MinIO-backed Iceberg tables
  that OpenMetadata merely describes — there is no local component capable
  of "managed table" lock-in, which keeps local and Azure behavior
  aligned.

Rejected alternatives:

* **Delta Lake as the primary table format** — Databricks' native format,
  best first-class feature support on Databricks (deletion vectors,
  liquid clustering, etc.), but weaker non-Databricks engine support
  (Trino's Delta connector is read-oriented and lags Iceberg for
  write/DDL parity), which would break the "Trino/local parity" and
  "swap compute engine" requirements.
* **Unity Catalog-managed tables (Delta or managed Iceberg/UniForm) as the
  system of record** — richer Databricks-native optimizations, but couples
  the write/commit protocol to Databricks; migrating compute away from
  Databricks would require a data/metadata migration rather than a
  catalogue/compute re-point. Rejected for the primary architecture; may be
  revisited per-table if a specific workload demonstrably needs it, with
  the trade-off re-documented.
* **Databricks-managed storage (DBFS or workspace-default storage) instead
  of ADLS Gen2** — directly violates the instructions.md storage-boundary
  requirement; not seriously considered.

## Consequences

* Any engine that speaks the Iceberg REST catalog protocol (Trino,
  Spark, Databricks SQL) can read and write these tables; replacing
  Databricks compute does not require a data migration, only a
  catalogue/compute re-point (see `docs/migration-azure.md`).
* Unity Catalog's advanced managed-table optimizations (predictive
  optimization, automatic file compaction tuned to Databricks internals)
  are not available by default; operational compaction/optimization is the
  platform's own responsibility (dbt `table` materializations rebuild;
  periodic `OPTIMIZE`/compaction is an explicit, documented runbook step,
  not automatic).
* Trino's Iceberg connector and Databricks' Iceberg support must both stay
  within the Iceberg v2 spec feature set actually shared by both engines;
  schema evolution is additive-only per `cdc-envelope.md` rule 4, which
  avoids features either engine might implement differently.
