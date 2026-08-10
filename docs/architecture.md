# Architecture

Status: living document, describes the current Azure/Databricks
architecture as actually deployed and defined by `platform/contracts/`.
Historical design decisions (why the local kind stack existed, why it was
removed, why Lakebase replaced the earlier ingestion paths) live in
`docs/adr/`; this document describes what exists today, not the history of
how it got here. See `TASK_PROGRESS.md` for build status and
`docs/adr/0011-lakebase-postgres-canonical-source.md` in particular for the
consolidation this document reflects.

## 1. Purpose and scope

This is an Azure/Databricks data-platform reference implementation for an
education-reporting domain, covering two independently-landed domains:

* **SIS** — synthetic, seeded operational data (districts, schools,
  students, enrolments, attendance, assessments, interventions), generated
  by `datagen/`.
* **Admissions** — real parent-portal application data, replicated from
  gitignored CSV exports (`priv/`) by `ingestion/admissions`.

It demonstrates the full path for both domains:

```
Lakebase Postgres (landing zone) → Lakebase Change Data Feed →
bronze (Unity Catalog Delta) → dbt (silver/gold/pub/dq) →
governed metrics + PII guard → 11 Databricks AI/BI (Lakeview) dashboards
```

Everything runs on Databricks/Azure (OpenTofu, `infra/azure/`). There is no
local parity stack — see ADR-0011 for the local kind cluster, `wal2json`
CDC service, OpenMetadata, and BI bake-off that were removed from the repo.
The only things that run outside Databricks are the two landing-zone
clients (`datagen/`, `ingestion/admissions`), which are ordinary Python
CLIs any operator machine or CI runner can invoke against Lakebase over
the Postgres wire protocol.

## 2. Data layers

| Layer | Purpose | Owner | Storage |
|---|---|---|---|
| source | Operational data landing zone (Postgres) | `datagen` (`sis`) / `ingestion/admissions` (`admissions`) | Lakebase Postgres, database `databricks_postgres`, schemas `sis` and `admissions` |
| bronze | Raw CDF landing, full source fidelity, append-only | Lakebase CDF (`wal2delta`) | Unity Catalog schemas `bronze_lb` (sis) and `bronze_adm` (admissions), Delta tables `lb_<table>_history` |
| silver | Conformed, typed, deduplicated, DQ-flagged; admins-only, may hold PII | `transform/dbt/` | Unity Catalog schema `silver` |
| gold | Reporting marts + governed metric tables; PII-free by construction | `transform/dbt/` | Unity Catalog schema `gold` |
| pub | Public/parent-safe aggregate views, k-suppressed | `transform/dbt/` | Unity Catalog schema `pub` |
| dq | Data-quality results and monitoring; admin-only | `quality/` | Unity Catalog schema `dq` |
| metrics | Governed metric definitions (semantic layer) | `transform/dbt/models/semantics/` | dbt semantic_models + metrics YAML, materialized into `gold.mart_metrics_*` |
| dashboards | Reporting/BI | `reporting/databricks/` | Databricks AI/BI (Lakeview), reads `gold`/`dq`/`pub` via the Databricks SQL serverless warehouse |

Bronze is **never mutated** — the Change Data Feed is itself append-only
(`_pg_change_type` of `insert`/`update_preimage`/`update_postimage`/
`delete`), and dbt's `bronze_source()` macro maps that shape onto the
CDC-envelope contract (`_cdc_op`, `_cdc_lsn`, `_cdc_extracted_at`,
`_cdc_source_table`; see `platform/contracts/cdc-envelope.md`). Source
fidelity is preserved verbatim into bronze/silver, including injected
synthetic DQ defects (invalid statuses, NULL identifiers, duplicates) and
real-world dirty data (e.g. 34 malformed admissions date-of-birth values)
— these are surfaced by dbt tests, never silently corrected.

## 3. Governance overlay

Catalogue, ownership, lineage, and data-quality state are not an
afterthought layered on top of reporting — every asset from bronze onward
is registered, described, owned, and quality-checked, entirely through
Unity Catalog and dbt (no separate metadata-catalogue product):

* **Catalogue**: Unity Catalog is the sole catalogue and the source of
  truth for both governance metadata and the physical Delta tables (no
  external Iceberg-catalog indirection). dbt's `persist_docs` config pushes
  every model and column description into the corresponding UC table/
  column comment on every `dbt build`, so Catalog Explorer reflects the
  same documentation as the dbt project — one source, two views.
* **Ownership**: every dbt model declares `meta.owner` (`data-platform` for
  bronze/staging/dq, `education-analytics` for gold marts and metrics) per
  `platform/contracts/platform-contract.md`.
* **Lineage**: Unity Catalog captures table- and column-level lineage
  automatically from the query graph (dbt model runs, dashboard queries);
  dbt's `manifest.json` (model `ref()`/`source()` graph) is the
  model-level, catalogue-agnostic description of the same lineage.
* **Data quality**: dbt tests (schema contracts, nullability, uniqueness,
  referential integrity, accepted values, freshness, business invariants)
  plus a loader (`quality/`) that persists `dbt` run/test results into
  `dq.check_results` and `dq.asset_freshness`, read by the Data Quality
  Lakeview dashboard. See ADR-0010.
* **PII guard**: a build-time control specific to this platform's
  PII posture — `transform/dbt/seeds/pii_registry.csv` names every known
  PII/sensitive column across both domains, and an `on-run-end` hook
  (`assert_no_pii_leaks()`) fails the dbt build if any registry-named
  column landed in `gold`/`pub`. `just pii-leak-demo` is a standing
  regression test that deliberately breaches the guard to prove it trips.

## 4. Ingestion

The only ingestion mechanism is **Lakebase Change Data Feed**
(`wal2delta`), built into Lakebase compute — there is no external CDC
service, connector, or cursor-based puller to operate. Two independent CDF
configs (`infra/azure/envs/dev/lakebase.tf`) replicate PG schema `sis` into
`bronze_lb` and PG schema `admissions` into `bronze_adm` (kept in separate
UC schemas because CDF destination table names carry no PG-schema prefix,
and both PG schemas define a `schools` table).

Every replicated table needs a primary key and `REPLICA IDENTITY FULL`;
both `datagen` and `ingestion/admissions` set this at table-creation time.
`transform/dbt/macros/bronze_source.sql`'s `bronze_source()` macro maps the
feed's `_pg_change_type`/`_sort_by`/`_timestamp` columns onto the CDC
envelope every staging model reads (`insert`→`c`, `update_postimage`→`u`,
`delete`→`d`, preimages filtered; see `platform/contracts/platform-contract.md`
for the full mapping) — dbt models depend on that envelope, not on the raw
feed shape.

**Historical note (ADR-0011):** the platform previously supported swapping
ingestion implementations (`ingestion/cdc`'s `wal2json`-based service on a
local kind Postgres cluster, then a GA Lakeflow Connect query-based
connector) behind the same envelope contract via a dispatch var in
`bronze_source()`. Both were destroyed and removed once Lakebase CDF
proved to be the richest available shape (true c/u/d semantics *and*
hard-delete capture) — the dispatch is gone, and `bronze_source()` now has
a single mode.

## 5. Azure/Databricks topology

Authored in `infra/azure/modules/` + `infra/azure/envs/dev/`. Core
resources:

* **Networking**: VNet with delegated subnets for Databricks (host +
  container, vnet-injected/secure cluster connectivity), private
  endpoints, and Container Apps; private DNS zones for storage, Key Vault,
  ACR.
* **Storage**: ADLS Gen2 (hierarchical namespace on), private-endpoint
  only, backing the Unity Catalog external locations.
* **Operational database**: **Lakebase** (`databricks_postgres_project`,
  autoscaling 0.5–2 CU, `edu-sis-dev`) — managed, wire-compatible
  Postgres 17 inside the Databricks workspace; see
  `docs/lakebase-runbook.md`.
* **Compute/governance**: Azure Databricks workspace (premium tier,
  vnet-injected) + Unity Catalog (access connector, metastore, storage
  credential, external locations, catalog `lakehouse` with schemas
  `bronze_lb`/`bronze_adm`/`silver`/`gold`/`dq`/`pub`) + a Databricks SQL
  warehouse (serverless, `auto_stop_mins` set).
* **Orchestration**: a `databricks_job` (`dbt_job.tf`) runs `dbt build` as
  a native dbt task on serverless job compute, scheduled daily plus
  on-demand for demo ticks — the dbt build is a first-class, observable
  Databricks workload, not an operator-shell-only invocation.
* **Reporting**: 11 `databricks_dashboard` (Lakeview) resources
  (`databricks_dashboards.tf`), viewer-credentialed so Unity Catalog row
  filters apply per viewer; see `reporting/databricks/README.md`.
* **Identity**: user-assigned managed identities and RBAC role assignments
  (Storage Blob Data Contributor scoped per container, ACR pull, Key Vault
  Secrets User) — no long-lived secrets for platform-to-platform auth
  where a managed identity suffices.
* **Secrets**: Key Vault (RBAC mode), private endpoint.
* **Observability**: Log Analytics workspace + diagnostic settings wired
  from every module that supports them.

## 6. Databricks-specific dependencies and portability boundaries

Per `instructions.md`'s original portability requirement, three subsystems
were designed as swap points. ADR-0011 changed the posture here: engine
portability is **no longer maintained as working code** (there is one
compute engine, one catalogue, one ingestion mechanism), but the
architectural seams that would let someone re-add portability still exist.

### Compute: Databricks SQL (was: swappable Databricks SQL/clusters ↔ Trino)

* **Current**: all transformation runs on Databricks SQL serverless via
  `dbt-databricks`; no other adapter is wired or tested.
* **Remaining seam**: dbt still owns all transformation logic, and models
  avoid Databricks-only SQL where practical, so retargeting another
  Delta/Iceberg-capable engine would mean re-adding an adapter and
  re-validating any Databricks-specific SQL, not rewriting the model
  graph. This is weaker than the previous claim (dual-adapter, dual-target
  `dbt parse`/`build` used to be a standing check); it is not exercised
  today.

### Catalogue: Unity Catalog (was: swappable catalogue over external Iceberg tables)

* **Current**: Unity Catalog is both the governance layer and the storage/
  commit path for the Delta tables it manages — the earlier design
  deliberately kept Unity Catalog as an external-table registration layer
  over Iceberg to preserve a portable storage/commit path (ADR-0003); that
  boundary is no longer load-bearing now that Lakebase CDF writes
  Delta natively and there is no second catalogue product to keep in sync.
* **Remaining seam**: dbt's `manifest.json`/`catalog.json` are still the
  catalogue-agnostic description of ownership, lineage, and documentation
  — a different catalogue could ingest from the same dbt artifacts without
  a dbt-model change, per ADR-0011's consequences.

### Orchestration: Databricks Jobs (Lakeflow Jobs)

* **Current**: a `databricks_job` runs the dbt build on a schedule plus
  on-demand triggers (`dbt_job.tf`) — this is live, not just a documented
  swap point.
* **Remaining seam**: the job only sequences a CLI invocation (`dbt
  build`) — no business logic lives in the job definition, so replacing
  Databricks Jobs with an external orchestrator (Airflow/Dagster) is a
  matter of re-wiring the trigger, not touching models or ingestion code.

## 7. Diagrams

### 7.1 Layered architecture and data flow

Standalone source: `docs/diagrams/architecture.mmd`.

```mermaid
flowchart TB
    subgraph SRC["Source — Lakebase Postgres (databricks_postgres)"]
        SIS[("schema sis<br/>districts / schools / students /<br/>enrollments / attendance / assessments")]
        ADMS[("schema admissions<br/>real parent-portal exports<br/>(schools, parent_portal)")]
    end

    subgraph ING["Ingestion — Lakebase Change Data Feed (wal2delta)"]
        CDF["2 independent CDF configs<br/>sis -> bronze_lb<br/>admissions -> bronze_adm"]
    end

    subgraph LAKE["Lakehouse — Delta Lake on ADLS Gen2, Unity Catalog-governed"]
        direction TB
        BRONZE[("bronze_lb / bronze_adm<br/>lb_&lt;table&gt;_history, append-only,<br/>full source fidelity")]
        SILVER[("silver.*<br/>conformed, typed, deduplicated,<br/>DQ-flagged; admins-only")]
        GOLD[("gold.*<br/>dims, facts, aggregates,<br/>governed metric marts;<br/>PII-free by construction")]
        PUB[("pub.*<br/>k-suppressed public aggregates")]
    end

    subgraph XFORM["Transformation — dbt Core (dbt-databricks)"]
        DBT["dbt models, contracts, tests,<br/>semantic metrics, exposures,<br/>on-run-end PII guard"]
    end

    subgraph QUALITY["Data quality"]
        DQLOAD["quality/ loader<br/>(parses dbt run_results + manifest)"]
        DQSCHEMA[("dq.*<br/>check_results, asset_freshness")]
    end

    subgraph GOV["Governance & catalogue — Unity Catalog"]
        CAT["persist_docs -> UC column comments<br/>+ auto lineage capture"]
    end

    subgraph BI["Reporting"]
        LV["11 Databricks AI/BI (Lakeview)<br/>dashboards on gold/dq/pub, viewer-credentialed"]
    end

    SIS --> CDF
    ADMS --> CDF
    CDF --> BRONZE
    BRONZE --> DBT
    DBT --> SILVER
    DBT --> GOLD
    DBT --> PUB
    DBT --> DQLOAD
    DQLOAD --> DQSCHEMA
    GOLD --> LV
    PUB --> LV
    DQSCHEMA --> LV

    BRONZE -. registered/described .-> CAT
    SILVER -. registered/described .-> CAT
    GOLD -. registered/described .-> CAT
    DQSCHEMA -. registered/described .-> CAT
    LV -. registered .-> CAT
```

### 7.2 Worked lineage example

Standalone source: `docs/diagrams/dataflow.mmd`. This traces the attendance
`status` column from source to dashboard.

```mermaid
flowchart LR
    A["source<br/>sis.attendance_events.status<br/>(PostgreSQL text: P / A / L / E<br/>+ deliberately invalid values)"]
    B["bronze<br/>bronze_lb.lb_attendance_events_history<br/>(Delta, verbatim copy via CDF<br/>+ _pg_change_type/_pg_lsn/_sort_by/_timestamp,<br/>mapped by bronze_source() to _cdc_op/_cdc_lsn/...)"]
    C["silver<br/>stg_sis__attendance_events<br/>.status_code (typed + renamed)<br/>.is_present (derived: status_code in P,L)"]
    D["gold<br/>agg_attendance_school_daily<br/>.present_count (daily aggregate)"]
    E["metric<br/>mart_metrics_attendance_school<br/>.attendance_rate (macros/metrics.sql)"]
    F["Lakeview<br/>Attendance Operations dashboard"]

    A --> B --> C --> D --> E --> F
```

## 8. Related documents

* ADRs: `docs/adr/` — one consequential decision per file; ADR-0011 is the
  consolidation this document reflects.
* Operations: `docs/runbook.md`, `docs/lakebase-runbook.md`.
* Analytics: `docs/analytics-catalog.md`.
* Migration: `docs/migration-azure.md`.
* Cost guidance: `docs/azure-cost-guidance.md`.
* Contracts (authoritative, do not contradict): `platform/contracts/`.
