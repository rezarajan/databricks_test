# Architecture

Status: living document — describes the target Azure architecture and the
local kind-based parity stack as defined by `platform/contracts/` and the
Phase 1 agent briefs (`docs/validation/agent-briefs/`). Where a component is
still under construction, this document describes the **contract** it must
satisfy rather than an implementation that may still change; see
`TASK_PROGRESS.md` for build status.

## 1. Purpose and scope

This is a hybrid Azure data-platform reference implementation for an
education-reporting domain (districts, schools, students, enrolments,
attendance, assessments). It demonstrates the full path:

```
operational source → CDC/ingestion → lakehouse (bronze/silver/gold) →
dbt transformation → governed/catalogued data → quality checks →
governed metrics → Superset dashboards
```

Two environments implement the same contracts:

* **Azure** — the target production architecture (Databricks + Unity
  Catalog + ADLS Gen2 + Superset on Azure Container Apps), authored in
  OpenTofu (`infra/azure/`). No Azure credentials are available in this
  build environment, so Azure IaC is authored and `tofu validate`d, not
  applied.
* **Local (kind)** — an open-source parity stack (`infra/local/`) that
  exercises the identical bronze/silver/gold layering, CDC contract,
  catalogue/lineage workflow, quality model, and metric definitions on a
  single developer machine, without emulating Databricks internals.

## 2. Data layers

| Layer | Purpose | Owner | Storage (local) | Storage (Azure) |
|---|---|---|---|---|
| source | Operational SIS (PostgreSQL) | `datagen/` | Postgres `sis` db, schema `sis` | Same (or Azure-hosted Postgres for the demo source) |
| bronze | Raw CDC landing, full source fidelity, append-only | `ingestion/cdc/` | Iceberg schema `bronze` via Lakekeeper (MinIO) | Iceberg schema `bronze` via Unity Catalog (ADLS Gen2) |
| silver | Conformed, typed, deduplicated, DQ-flagged | `transform/dbt/` | Iceberg schema `silver` | Iceberg schema `silver` |
| gold | Reporting marts + governed metric tables | `transform/dbt/` | Iceberg schema `gold` | Iceberg schema `gold` |
| dq | Data-quality results and monitoring | `quality/` | Iceberg schema `dq` | Iceberg schema `dq` |
| metrics | Governed metric definitions (semantic layer) | `transform/dbt/models/semantics/` | dbt semantic_models + metrics YAML, materialized into `gold.mart_metrics_*` | Same dbt project, same YAML |
| dashboards | Reporting/BI | `reporting/superset/` | Superset (k8s), reads `gold`/`dq` via Trino | Superset (Azure Container Apps), reads `gold`/`dq` via Databricks SQL |

Bronze is **never mutated** — updates and deletes append new rows carrying
the CDC envelope (`_cdc_op`, `_cdc_lsn`, `_cdc_extracted_at`,
`_cdc_source_table`; see `platform/contracts/cdc-envelope.md`). Source
fidelity is preserved verbatim, including injected defects (invalid
statuses, NULL identifiers, duplicates) — these are surfaced by dbt tests
in silver, never silently corrected.

## 3. Governance overlay

Catalogue, ownership, lineage, and data-quality state are not an
afterthought layered on top of reporting — every asset from bronze onward
is registered, described, owned, and quality-checked:

* **Catalogue**: Unity Catalog (Azure) / OpenMetadata (local). Both index
  the same physical Iceberg tables; neither is the source of truth for
  table *data* (that is ADLS Gen2 / MinIO + Iceberg metadata).
* **Ownership**: every dbt model declares `meta.owner` (`data-platform` for
  bronze/staging/dq, `education-analytics` for gold marts and metrics) per
  `platform/contracts/platform-contract.md`.
* **Lineage**: table- and column-level, derived from dbt's `manifest.json`
  (model `ref()`/`source()` graph) and ingested into the catalogue alongside
  Trino/Databricks SQL query lineage and Superset dataset lineage.
* **Data quality**: dbt tests (schema contracts, nullability, uniqueness,
  referential integrity, accepted values, freshness, business invariants)
  plus a loader (`quality/`) that persists `dbt` run/test results into
  `dq.check_results` and `dq.asset_freshness`, which the catalogue and the
  Data Quality Superset dashboard both read. See ADR-0010.

## 4. The ingestion substitution boundary

The single hardest architectural requirement is that ingestion be
swappable (Databricks Lakeflow Connect, Airbyte, or the local custom
service) **without changing any downstream dbt model**. The contract that
makes this possible (`platform/contracts/platform-contract.md`,
`platform/contracts/cdc-envelope.md`):

* Any CDC implementation lands exactly one bronze table per source table,
  named `bronze.<source_table>`.
* Every bronze row carries all source columns, verbatim, plus exactly four
  envelope columns (`_cdc_op`, `_cdc_lsn`, `_cdc_extracted_at`,
  `_cdc_source_table`).
* dbt reads **only** `bronze.*` and resolves "current state" itself
  (latest row per source PK by `(_cdc_lsn, _cdc_extracted_at)`, dropping
  rows whose latest op is `d`). No ingestion tool is trusted to produce an
  already-deduplicated view.
* Locally this is implemented by `ingestion/cdc` (`edu-cdc`): a snapshot
  pass over `information_schema` + bulk read, followed by logical
  replication slot consumption (`wal2json` format) — see ADR-0005. On
  Azure the same envelope is produced by Databricks Lakeflow Connect (or
  Airbyte, if Lakeflow Connect does not cover a required source type)
  landing into Unity Catalog-governed Iceberg/Delta tables.

## 5. Local parity stack topology

Local stack runs in a single kind cluster (`edu-platform`, namespace
`data-platform`); see `platform/contracts/platform-contract.md` for the
authoritative endpoint table and `infra/local/` for manifests.

| Component | Implementation | Purpose |
|---|---|---|
| Object storage | MinIO | ADLS Gen2 stand-in; bucket `lakehouse` |
| Iceberg REST catalog | Lakekeeper | Table format/catalog protocol stand-in for Unity Catalog's Iceberg REST endpoint |
| Query engine | Trino | Databricks SQL/cluster stand-in; dbt's `local` target |
| Source DB | PostgreSQL 16, `wal_level=logical` | Operational SIS; wal2json plugin for CDC |
| CDC service | `edu-cdc` (custom Python) | Snapshot + logical replication → bronze |
| Transformation | dbt Core + dbt-trino | Same dbt project as Azure |
| Quality loader | `quality/` | Persists dbt results into `dq.*` |
| Catalogue | OpenMetadata (+ OpenSearch) | Unity Catalog stand-in; separate resource profile (RAM) |
| BI | Superset (k8s), Postgres + Redis backing | Same dashboards-as-code as Azure |

The two-profile split (`profiles/core` vs `profiles/catalog`) exists purely
for the 8 GiB memory budget of the development host — it is not an
architectural boundary; both profiles are part of the same logical stack.

## 6. Azure target topology

Authored in `infra/azure/modules/` + `infra/azure/envs/dev/` (see Slice A
brief for the full module list). Core resources:

* **Networking**: VNet with delegated subnets for Databricks (host +
  container, vnet-injected/secure cluster connectivity), private endpoints,
  and Container Apps; private DNS zones for storage, Key Vault, Postgres,
  Redis, ACR.
* **Storage**: ADLS Gen2 (hierarchical namespace on) with containers
  `bronze`, `silver`, `gold`, `dq`, `uc-metastore`, private-endpoint only.
* **Compute/governance**: Azure Databricks workspace (premium tier,
  vnet-injected) + Unity Catalog (access connector, metastore, storage
  credential, external locations per container, catalog `lakehouse` with
  schemas `bronze/silver/gold/dq`) + a Databricks SQL warehouse
  (serverless where available, small default, `auto_stop_mins` set).
* **Identity**: user-assigned managed identities and RBAC role assignments
  (Storage Blob Data Contributor scoped per container, ACR pull, Key Vault
  Secrets User) — no long-lived secrets for platform-to-platform auth
  where a managed identity suffices.
* **Secrets**: Key Vault (RBAC mode), private endpoint.
* **Reporting**: Superset on Azure Container Apps (Consumption workload
  profile), backed by PostgreSQL Flexible Server (`superset` db, private
  access) and Azure Cache for Redis; container image from ACR.
* **Observability**: Log Analytics workspace + diagnostic settings wired
  from every module that supports them.

## 7. Databricks-specific dependencies and portability boundaries

Per `instructions.md`'s portability requirement, three subsystems are
explicitly designed as swap points. The rule that makes each swap possible
is stated alongside it.

### Compute swap: Databricks SQL/clusters → Spark/Trino/another engine

* **Databricks-specific today**: Databricks SQL warehouse, Databricks
  cluster runtime, any Databricks-only SQL functions or Photon-specific
  behavior.
* **Portability boundary**: dbt owns all transformation logic and targets
  Iceberg tables through a REST catalog contract (Lakekeeper locally,
  Unity Catalog's Iceberg REST endpoint on Azure). The `dbt-trino` and
  `dbt-databricks` adapters both compile the same dbt project; models
  avoid engine-proprietary SQL so the compiled SQL is portable across
  adapters. Swapping compute means changing the dbt `target`/profile, not
  rewriting models.

### Catalog swap: Unity Catalog → another catalogue/governance system

* **Databricks-specific today**: Unity Catalog metastore, storage
  credentials, external locations, grants; Databricks-native lineage UI.
* **Portability boundary**: the catalogue is a governance/discovery layer
  *over* Iceberg tables in ADLS Gen2 — it is not the source of truth for
  table data or schema (that is Iceberg's own metadata + ADLS). dbt's
  `manifest.json`/`catalog.json` are the catalogue-agnostic description of
  ownership, lineage, and documentation; both Unity Catalog and
  OpenMetadata ingest from the same dbt artifacts, not from each other.
* **Noted trade-off (see ADR-0003)**: Unity Catalog *can* also manage
  Iceberg tables directly (UC-managed tables with UniForm), which adds
  Databricks-native optimization features but couples the write/commit
  path to Databricks' own protocol. This platform deliberately targets
  Unity Catalog as an external-table registration layer over
  ADLS-resident Iceberg tables (not UC-managed tables as the system of
  record) specifically to keep the storage/commit path portable.

### Orchestration swap: Databricks Lakeflow Jobs → an external orchestrator

* **Databricks-specific today**: Lakeflow Jobs scheduling of
  ingestion/dbt/quality steps.
* **Portability boundary**: the orchestrator only sequences invocations of
  already-portable CLIs (`edu-cdc`, `dbt build`, `edu-quality load`, a
  Superset import script, catalogue sync) — no business logic lives in job
  definitions. Replacing Lakeflow Jobs with Airflow/Dagster/another
  scheduler is a matter of re-wiring triggers, not touching models or
  ingestion code. See ADR-0009 for the criteria that would justify adding
  an external orchestrator at all.

## 8. Diagrams

### 8.1 Layered architecture (local + Azure component mapping)

Standalone source: `docs/diagrams/architecture.mmd`.

```mermaid
flowchart TB
    subgraph SRC["Source systems"]
        SIS[("PostgreSQL: sis schema<br/>districts / schools / students /<br/>enrollments / attendance / assessments")]
    end

    subgraph ING["Ingestion — substitution boundary"]
        direction LR
        CDCLOCAL["Local: edu-cdc<br/>(wal2json logical decoding)"]
        CDCAZ["Azure: Lakeflow Connect<br/>or Airbyte OSS"]
    end

    subgraph LAKE["Lakehouse — Apache Iceberg on object storage"]
        direction TB
        BRONZE[("bronze.*<br/>append-only, full source fidelity,<br/>CDC envelope columns")]
        SILVER[("silver.*<br/>conformed, typed, deduplicated,<br/>DQ-flagged (defects never dropped)")]
        GOLD[("gold.*<br/>dims, facts, aggregates,<br/>governed metric marts")]
    end

    subgraph XFORM["Transformation — dbt Core"]
        DBT["dbt models, contracts, tests,<br/>semantic metrics, exposures<br/>(dbt-trino local / dbt-databricks Azure)"]
    end

    subgraph QUALITY["Data quality"]
        DQLOAD["quality/ loader<br/>(parses dbt run_results + manifest)"]
        DQSCHEMA[("dq.*<br/>check_results, asset_freshness")]
    end

    subgraph GOV["Governance & catalogue overlay"]
        CATLOCAL["Local: OpenMetadata<br/>(+ OpenSearch index)"]
        CATAZ["Azure: Unity Catalog"]
    end

    subgraph BI["Reporting"]
        SS["Apache Superset<br/>dashboards on gold + dq only"]
    end

    SIS --> CDCLOCAL
    SIS --> CDCAZ
    CDCLOCAL --> BRONZE
    CDCAZ --> BRONZE
    BRONZE --> DBT
    DBT --> SILVER
    DBT --> GOLD
    DBT --> DQLOAD
    DQLOAD --> DQSCHEMA
    GOLD --> SS
    DQSCHEMA --> SS

    BRONZE -. registered/described .-> CATLOCAL
    SILVER -. registered/described .-> CATLOCAL
    GOLD -. registered/described .-> CATLOCAL
    DQSCHEMA -. registered/described .-> CATLOCAL
    SS -. registered .-> CATLOCAL

    BRONZE -. registered/described .-> CATAZ
    SILVER -. registered/described .-> CATAZ
    GOLD -. registered/described .-> CATAZ
    DQSCHEMA -. registered/described .-> CATAZ
    SS -. registered .-> CATAZ

    classDef local fill:#eef,stroke:#446;
    classDef azure fill:#efe,stroke:#464;
    class CDCLOCAL,CATLOCAL local;
    class CDCAZ,CATAZ azure;
```

### 8.2 Worked lineage example

Standalone source: `docs/diagrams/dataflow.mmd`. This traces the attendance
`status` column from source to dashboard, per `instructions.md`'s example
lineage. Note: `instructions.md` illustrates the bronze column as already
renamed (`status_code`); the actual contract keeps bronze verbatim
(`cdc-envelope.md` rule 1 — "values are copied verbatim") and performs the
rename plus derived flags in the silver staging model instead (Slice E
brief). The diagram below reflects the contract, not the illustrative name.

```mermaid
flowchart LR
    A["source<br/>sis.attendance_events.status<br/>(PostgreSQL text: P / A / L / E<br/>+ deliberately invalid values)"]
    B["bronze<br/>bronze.attendance_events.status<br/>(Iceberg, verbatim copy<br/>+ _cdc_op/_cdc_lsn/_cdc_extracted_at/_cdc_source_table)"]
    C["silver<br/>stg_sis__attendance_events<br/>.status_code (typed + renamed)<br/>.is_present (derived: status_code in P,L)"]
    D["gold<br/>agg_attendance_school_daily<br/>.present_count (daily aggregate)"]
    E["metric<br/>mart_metrics_attendance_school<br/>.attendance_rate (macros/metrics.sql)"]
    F["Superset<br/>Attendance Operations dashboard"]

    A --> B --> C --> D --> E --> F
```

## 9. Related documents

* ADRs: `docs/adr/` — one consequential decision per file.
* Operations: `docs/runbook.md`.
* Migration: `docs/migration-azure.md`.
* Cost guidance: `docs/azure-cost-guidance.md`.
* Contracts (authoritative, do not contradict): `platform/contracts/`.
