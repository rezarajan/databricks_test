# Platform contract

Single source of truth for names, endpoints, and interfaces shared by every
component (datagen, `ingestion/admissions`, dbt, quality, IaC). Sub-projects
MUST read values from here rather than inventing their own.

Status: reflects the post-consolidation architecture
(ADR-0011, 2026-08-10). Lakebase Postgres is the canonical database source
and the only ingestion mechanism is its Change Data Feed. There is no local
kind/Trino/MinIO/Lakekeeper stack, no `ingestion/cdc`, no OpenMetadata, no
Superset — see ADR-0011 for what was removed and why.

## Data layers

| Layer  | Purpose                                               | Owner                        | Storage |
|--------|--------------------------------------------------------|-------------------------------|---------|
| source | Operational data landing zone (Postgres)                | `datagen` (`sis`) / `ingestion/admissions` (`admissions`) | Lakebase Postgres, database `databricks_postgres`, schemas `sis` and `admissions` |
| bronze | Raw Change Data Feed landing, full source fidelity, append-only | Lakebase CDF (`wal2delta`) | Unity Catalog schemas `bronze_lb` (sis domain) and `bronze_adm` (admissions domain); Delta tables named `lb_<table>_history` |
| silver | Conformed, typed, deduplicated, DQ-flagged (admins-only, may carry PII) | `transform/dbt` | Unity Catalog schema `silver` |
| gold   | Reporting marts + governed metric tables (PII-free by construction) | `transform/dbt` | Unity Catalog schema `gold` |
| pub    | Public/parent-safe aggregate views (k-suppressed, no PII) | `transform/dbt`          | Unity Catalog schema `pub` |
| dq     | Data-quality results and monitoring (admin-only)      | `quality/`                   | Unity Catalog schema `dq` |

Two domains land in the same layer model on independent PG schemas / bronze
schemas, so their table names (both define `schools`) never collide:

* **`sis`** — synthetic SIS data from `datagen/` (districts, schools,
  students, attendance, assessments, interventions).
* **`admissions`** — real parent-portal exports (`priv/`, gitignored) loaded
  by `ingestion/admissions` (`just admissions-load`). Landing contract:
  `platform/contracts/admissions-landing.md`.

## Components (current — Databricks/Azure; no local parity stack)

| Component | Implementation | Notes |
|---|---|---|
| Operational database | **Lakebase** (Databricks-managed, autoscaling Postgres 17) | Project `edu-sis-dev`, database `databricks_postgres`; see `docs/lakebase-runbook.md` |
| Table storage | ADLS Gen2 + Delta Lake, governed by Unity Catalog | Catalog `lakehouse` |
| CDC / ingestion | Lakebase Change Data Feed (`wal2delta`, built into Lakebase compute) | No external CDC service; ~15s flush; see "Ingestion contract" below |
| Compute | Databricks SQL serverless warehouse + dbt-databricks | `transform/dbt/`, target `databricks` |
| Catalogue / lineage | Unity Catalog | dbt `persist_docs` pushes model/column descriptions to UC comments; lineage auto-captured from the query/model graph — no separate metadata-catalogue product |
| BI | Databricks AI/BI (Lakeview) — 11 dashboards | `reporting/databricks/dashboards/*.serialized.json`, provisioned by `databricks_dashboard` resources (`infra/azure/envs/dev/databricks_dashboards.tf`) |
| Secrets | Azure Key Vault | No local `.env`/k8s-Secret path remains |

datagen and `ingestion/admissions` are ordinary Python CLIs that connect to
Lakebase over the Postgres wire protocol from an operator machine or CI —
that is the only thing that runs "locally". Everything downstream (CDF →
bronze → dbt → gold/pub/dq → Lakeview) runs on Databricks; there is no
local stand-in for it to keep in parity. See ADR-0011 for the retired local
kind stack, `ingestion/cdc` (wal2json), OpenMetadata, and the
Superset/Lightdash/Briefer/dashapp bake-off.

## Ingestion contract

**Lakebase Change Data Feed (`wal2delta`)** is the only ingestion
mechanism. Every table in a replicated PG schema needs a primary key and
`REPLICA IDENTITY FULL`; empty tables are skipped by the feed until they
hold at least one row. The feed produces, per source table, an append-only
`lakehouse.<bronze_schema>.lb_<source_table>_history` Delta table with
system columns `_pg_change_type` (`insert` / `update_preimage` /
`update_postimage` / `delete`), `_pg_lsn`, `_pg_xid`, `_timestamp`,
`_sort_by` (monotonic total order).

`transform/dbt/macros/bronze_source.sql`'s `bronze_source()` macro (mode
`lakebase_cdf`) is the ONE place that maps this shape onto the CDC-envelope
contract every staging model reads (`platform/contracts/cdc-envelope.md`):
`insert`→`c`, `update_postimage`→`u`, `delete`→`d` (preimages filtered out);
`_sort_by`→`_cdc_lsn`; `_timestamp`→`_cdc_extracted_at`. Staging models
depend only on the macro's mapped output, never on the raw `lb_*_history`
columns directly — so the envelope contract, not the physical CDF shape, is
what every downstream model is written against.

Two independent feeds exist, gated by separate tofu variables
(`infra/azure/envs/dev/lakebase.tf`):

* `databricks_postgres_cdf_config.sis` — PG schema `sis` → `bronze_lb`,
  gated by `lakebase_enable_cdf`.
* `databricks_postgres_cdf_config.admissions` — PG schema `admissions` →
  `bronze_adm`, gated by `lakebase_enable_admissions_cdf`. A separate
  destination schema is mandatory: CDF destination table names carry no
  PG-schema prefix, and both `sis` and `admissions` define a `schools`
  table.

**Historical note (retired, see ADR-0011):** earlier iterations of this
platform used a local kind-based Postgres plus a custom `wal2json` CDC
service (`ingestion/cdc`), and later a GA Lakeflow Connect query-based
Postgres connector landing into a schema `bronze_current` (no true CDC
envelope; mapped by the same `bronze_source()` macro under a now-removed
`lakeflow_query` mode). Both were destroyed in the live environment and
removed from the repo (2026-08-06 and 2026-08-10 respectively);
`bronze_source()` now only has the `lakebase_cdf` mode.

## PII posture

* Bronze and silver may carry PII (admissions domain: DOB, home address,
  precise geolocation) and are admins-only.
* Gold and `pub` are PII-free **by construction** — no registry-listed
  column is selected into any gold/pub model.
* Enforced at build time: `transform/dbt/seeds/pii_registry.csv` lists every
  known PII/sensitive column; an `on-run-end` hook
  (`assert_no_pii_leaks()`, `transform/dbt/macros/pii_guard.sql`) queries
  `information_schema` after every build and **fails the build** if a
  registry-named column landed in `gold`/`pub`. `just pii-leak-demo` runs a
  deliberate "forgot to strip PII" simulation to prove the guard trips.
* Enforced at query time: Unity Catalog row-filter UDFs scope district/
  school/student-grained gold marts to the querying principal's
  `gold.access_scope`; geo marts additionally k-suppress any cell with
  fewer than 5 students (`docs/analytics-catalog.md` §1 and §9).
* Landing-zone specifics (admissions domain):
  `platform/contracts/admissions-landing.md`.

## Identity/ownership conventions

* Every dbt model has `meta.owner` (team slug, e.g. `data-platform`,
  `education-analytics`) and a description; `persist_docs` pushes
  descriptions to Unity Catalog column comments so they're visible in the
  Catalog Explorer, not just in dbt docs.
* Domains: `education` (SIS business data), `admissions` (real parent-portal
  domain), `platform-quality` (dq schema).

## Command surface (justfile at repo root — thin wrappers only)

`just bootstrap · lakebase-seed · lakebase-tick · admissions-load ·
pii-leak-demo · dbt-build · test · quality · azure-plan · azure-apply ·
azure-destroy · azure-validate`
