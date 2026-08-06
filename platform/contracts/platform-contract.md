# Platform contract

Single source of truth for names, endpoints, and interfaces shared by every
component (datagen, ingestion, dbt, quality, catalogue, Superset, IaC).
Sub-projects MUST read values from here rather than inventing their own.

## Data layers

| Layer  | Purpose                                   | Owner      | Storage |
|--------|-------------------------------------------|------------|---------|
| source | Operational SIS (PostgreSQL)              | datagen    | Postgres `sis` db, schema `sis` |
| bronze | Raw CDC landing, full source fidelity     | ingestion  | Iceberg schema `bronze` |
| silver | Conformed, typed, deduplicated, validated | dbt        | Iceberg schema `silver` |
| gold   | Reporting marts + governed metric tables  | dbt        | Iceberg schema `gold` |
| dq     | Data-quality results and monitoring       | quality    | Iceberg schema `dq` |

## Local stack (kind cluster `edu-platform`, namespace `data-platform`)

| Component | Implementation | In-cluster endpoint | Localhost (port-forward / NodePort) |
|---|---|---|---|
| Object storage | MinIO | `http://minio:9000` | `http://localhost:9000` (console 9001) |
| Iceberg catalog | Lakekeeper (Iceberg REST) | `http://lakekeeper:8181/catalog` | `http://localhost:8181` |
| Query engine | Trino | `http://trino:8080` | `http://localhost:8080` |
| Source DB | PostgreSQL 16 (wal_level=logical) | `postgres-source:5432` db `sis` | `localhost:5433` |
| Superset metadata DB | PostgreSQL 16 | `postgres-superset:5432` db `superset` | — |
| Cache | Redis | `redis:6379` | — |
| BI | Superset | `http://superset:8088` | `http://localhost:8088` |
| Catalogue | OpenMetadata | `http://openmetadata:8585` | `http://localhost:8585` |

* MinIO bucket: `lakehouse` (warehouse root `s3://lakehouse/`).
* Lakekeeper warehouse name: `lakehouse`.
* Trino catalog name: `lakehouse` (Iceberg connector → Lakekeeper REST).
* Trino schemas: `bronze`, `silver`, `gold`, `dq`.
* dbt profile target `local`: `trino` adapter, host `localhost`, port 8080,
  catalog `lakehouse`, user `dbt`, no auth (local only).
* Local credentials are development-only defaults, kept in k8s Secrets and
  `.env` (gitignored); `.env.example` documents them. Never hard-code in code.

## Azure mapping (same contracts, different implementations)

| Concept | Local | Azure |
|---|---|---|
| Object storage | MinIO | ADLS Gen2 |
| Iceberg/lakehouse catalog | Lakekeeper REST | Unity Catalog |
| Compute | Trino | Databricks SQL / clusters |
| CDC ingestion | `ingestion/cdc` (wal2json → Iceberg) | Lakeflow Connect (or Airbyte) — same bronze envelope |
| Catalogue/lineage | OpenMetadata | Unity Catalog (+ dbt docs) |
| BI | Superset (k8s) | Superset (Azure Container Apps) |
| Secrets | k8s Secrets | Azure Key Vault |

## Ingestion contract (the substitution boundary)

Any CDC implementation (local Python CDC, Airbyte, Lakeflow Connect CDC) MUST
land one bronze table per source table, named `bronze.<source_table>`,
containing ALL source columns (fidelity-preserving, no renames, no cleansing)
plus the envelope columns in `cdc-envelope.md`. dbt reads ONLY `bronze.*`;
swapping the ingestion tool must not change any dbt model.

**Exception — query-based ingestion (Azure, `feat/ingestion-lakeflow-query`):**
the GA Lakeflow Connect QUERY-BASED Postgres connector (as opposed to its
still-Public-Preview CDC/gateway sibling) cannot physically produce the
`r/c/u/d` envelope above — it only ever observes current-row state per
primary key, not discrete change events. It lands into a SEPARATE schema,
`bronze_current.<source_table>` (raw source columns only, no envelope), and
`transform/dbt/macros/bronze_source.sql` is the ONE place that normalizes
both shapes back to what every staging model expects, selected by the dbt var
`lakeflow_ingestion_mode` (`cdc` default / `lakeflow_query`). dbt models still
never read `bronze_current.*` directly, so the "no dbt model changes when the
ingestion tool is swapped" guarantee holds at the model level even though it
required one shared macro to hold at the source-shape level. Fidelity
(injected DQ defects copied verbatim, nothing "fixed" in bronze) is preserved
in both shapes. The accepted trade-off — no hard-delete capture, no
intermediate-state capture between scheduled runs — is documented in
`docs/lakeflow-query-ingestion-runbook.md`, along with the full rationale and
the fallback procedure (`edu_cdc_job.tf`, kept paused).

**CURRENT (2026-08-06) — Lakebase Change Data Feed (Azure, the live path):**
the SIS system-of-record moved to a Databricks **Lakebase Autoscaling**
project (`edu-sis-dev`, wire-compatible Postgres 17; tables in the mandatory
`databricks_postgres` database, schema `sis`, contract otherwise unchanged).
Its built-in Change Data Feed (`wal2delta`) captures every insert/update/
delete from the WAL and appends it to
`lakehouse.bronze_lb.lb_<source_table>_history` (~15 s flush) with system
columns `_pg_change_type` (`insert`/`update_preimage`/`update_postimage`/
`delete`), `_pg_lsn`, `_pg_xid`, `_timestamp`, `_sort_by` (monotonic total
order). This is the RICHEST shape — true c/u/d semantics *and* hard-delete
capture — and `bronze_source()` mode `lakebase_cdf` maps it exactly onto the
`cdc-envelope.md` contract (insert→`c`, update_postimage→`u`, delete→`d`,
preimages filtered; `_sort_by`→`_cdc_lsn`; `_timestamp`→`_cdc_extracted_at`).
Requirements: every source table has `REPLICA IDENTITY FULL` (datagen sets
this on create) and empty tables are skipped by the feed until first insert.
The retired paths (Lakeflow query connector, wal2json edu-cdc job) were
destroyed 2026-08-06 — see the stub headers in
`infra/azure/envs/dev/{lakeflow_ingestion,edu_cdc_job}.tf`. The local kind
stack still runs vanilla Postgres + mode `cdc`.

## Identity/ownership conventions

* Every dbt model has `meta.owner` (team slug, e.g. `data-platform`,
  `education-analytics`) and a description.
* Domains: `education` (business data), `platform-quality` (dq schema).

## Command surface (justfile at repo root — thin wrappers only)

`just bootstrap · local-up · local-down · seed · ingest · dbt-build · test ·
quality · catalog-sync · superset-init · endpoints · validate · azure-plan ·
azure-apply · azure-destroy`
