# ADR-0011: Lakebase Postgres is the canonical database source; legacy stack retired

Status: Accepted (2026-08-10)

## Context

The platform originally ran two parallel tracks: a local kind-based parity
stack (Postgres + wal2json edu-cdc + MinIO/Lakekeeper Iceberg + Trino +
Superset + OpenMetadata, ADR-0004/0005/0008) and an Azure track that
migrated through Postgres Flexible Server + Lakeflow ingestion before
settling on **Databricks Lakebase** (managed, wire-compatible Postgres 17
with a native Change Data Feed into Unity Catalog Delta tables). By
2026-08-06 the Azure track was demo-complete on Lakebase CDF and the
legacy ingestion (Lakeflow connector, edu-cdc job, seed job) plus the
retired BI runtimes (Superset, Briefer, dashapp, Lightdash) had already
been destroyed in the live environment — but their code, manifests,
modules, and dbt branches remained in the repo.

Separately, real operational data arrived (the admissions parent-portal
exports in `priv/`), and the operational teams agreed they will dump raw
operational data into a Postgres landing zone with exactly the export
schema.

## Decision

1. **Lakebase Postgres is the canonical database source** for the PoC and
   the default going forward. Operational data lands in Lakebase PG
   schemas (`sis` for the synthetic SIS domain, `admissions` for the real
   parent-portal domain) inside the mandatory `databricks_postgres`
   database; Lakebase CDF replicates each schema to Unity Catalog bronze
   (`bronze_lb`, `bronze_adm`) as append-only `lb_<table>_history` Delta
   tables. dbt on Databricks owns everything from bronze onward.
2. **Everything non-Lakebase is removed from the repo**, not just from the
   live environment: the local kind stack (`infra/local/`), edu-cdc
   (`ingestion/cdc/`), OpenMetadata (`catalog/`), the retired BI assets
   (`reporting/superset|lightdash|briefer|dashapp`), the Azure
   postgres-flexible/redis/viz-runtime modules, the Trino dbt target and
   cross-engine compatibility shims, and the legacy `bronze`/
   `bronze_current` dbt sources with their `bronze_source()` dispatch
   branches.

## Consequences

* One ingestion mechanism (CDF), one compute engine (Databricks), one
  catalogue (Unity Catalog, supersedes the OpenMetadata half of
  ADR-0007). Substantially less surface to keep runnable.
* The portability posture of `instructions.md` changes: engine
  portability is no longer maintained as working code. The remaining
  portability seams are architectural — business logic stays in dbt
  models, contracts stay engine-neutral, and bronze remains raw history —
  but re-targeting another engine would now require re-adding an adapter
  and cross-db macros rather than flipping a target.
* Supersedes ADR-0004, ADR-0005, and ADR-0008 (their subjects no longer
  exist in the repo). ADR-0003's durable-boundary argument carries over
  with ADLS/Delta in place of Iceberg.
* The landing-zone contract is now "whatever the operational export
  schema is": landing DDL is inferred from the data (pandas-based, all-
  NULL redacted columns land as `text`), preserving source fidelity —
  including its defects — for bronze, per the layered-DQ posture of
  ADR-0010.
