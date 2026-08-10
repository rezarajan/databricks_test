# System overview — education data platform

One page to understand the whole system: what runs where, how data flows
from source to dashboard, and where governance is enforced. Companion docs:
`docs/analytics-catalog.md` (what the platform answers, for whom),
`docs/lakebase-runbook.md` (how to view/query Lakebase + CDF),
`platform/contracts/` (authoritative names/endpoints/envelope),
`docs/adr/0011-lakebase-postgres-canonical-source.md` (why the local kind
stack, Trino, edu-cdc, OpenMetadata, and the Superset/Lightdash/Briefer/
dashapp bake-off were removed), `docs/validation/` (evidence).

Two independent domains land in the same Lakebase instance and flow through
the same layer model, never colliding because each gets its own PG schema
and its own bronze schema:

* **SIS** (synthetic, seeded) — `datagen/` → Lakebase schema `sis` →
  `bronze_lb`.
* **Admissions** (real parent-portal data) — `ingestion/admissions`
  (`just admissions-load`, reading gitignored `priv/` CSV exports) →
  Lakebase schema `admissions` → `bronze_adm`.

## Systems & data flow diagram

```mermaid
flowchart LR
    subgraph SRC["Source of record — Lakebase (managed Postgres 17 on Databricks)"]
        DG["edu-datagen\n(seeded T&T SIS data:\n8 districts, ~60 real schools,\nstudents w/ gender, attendance,\nassessments, named interventions)"]
        ADM["ingestion/admissions\n(adm-load: replicates priv/\nparent-portal CSV exports,\npandas-inferred DDL)"]
        PGSIS[("schema sis\n11 tables\nREPLICA IDENTITY FULL")]
        PGADM[("schema admissions\n2 tables (schools, parent_portal)\nREPLICA IDENTITY FULL")]
        DG -- "psql wire protocol\n(OAuth DB credential)" --> PGSIS
        ADM -- "psql wire protocol\nTRUNCATE+COPY reload" --> PGADM
    end

    subgraph ING["Ingestion — Lakebase Change Data Feed (built-in, 2 independent configs)"]
        W2D["wal2delta extension\n(runs inside Lakebase compute,\nWAL logical decoding,\n~15s flush)"]
    end

    subgraph LH["Lakehouse — Azure Databricks + Unity Catalog (catalog: lakehouse)"]
        BRLB[("bronze_lb\nlb_&lt;table&gt;_history\nsis domain, append-only")]
        BRADM[("bronze_adm\nlb_&lt;table&gt;_history\nadmissions domain, append-only\n(separate schema: both PG schemas\ndefine 'schools')")]
        SIL[("silver\nlatest-state reconstruction,\ntyping, DQ flagging\nADMINS-ONLY (may hold PII)")]
        GOLD[("gold\ndims, facts, metric marts,\nrankings, gender equity, watchlist,\nintervention impact, admissions marts\nPII-FREE BY CONSTRUCTION\n+ ROW FILTERS (district/school)")]
        DQ[("dq\ncheck results, freshness,\ninjected-vs-found\n(admin-only)")]
        PUB[("pub\nk-suppressed public aggregates\n(parents / public)")]
        RT[["rt_* live views\n(minutes-fresh, straight\noff the change feed)"]]
    end

    subgraph TR["Transform — dbt Core (dbt-databricks)"]
        DBT["dbt build\nall business logic + ~230+ tests\n+ metric definitions (meta)\n+ on-run-end PII guard"]
    end

    subgraph GOV["Governance — Unity Catalog"]
        UC["persist_docs: dbt column\ndescriptions -> UC comments\n(catalogue + lineage, no\nseparate metadata product)"]
        GRP["Persona groups:\nedu-admins\nedu-district-supervisors\nedu-principals\nedu-public"]
        RF["Row filter UDFs\n+ gold.access_scope"]
        PIIG["pii_registry.csv +\nassert_no_pii_leaks()\nFAILS build on any\nregistry column in gold/pub"]
    end

    DBD["11 Databricks AI/BI (Lakeview)\ndashboards, /Shared/edu-dashboards,\nviewer-credentialed, 100% tofu"]

    PGSIS --> W2D --> BRLB
    PGADM --> W2D --> BRADM
    BRLB --> SIL
    BRADM --> SIL
    SIL --> GOLD
    SIL --> DQ
    GOLD --> PUB
    BRLB --> RT
    DBT -.builds.-> SIL & GOLD & DQ & PUB & RT
    DBT -.persist_docs.-> UC
    DBT -.on-run-end.-> PIIG
    PIIG -.checks.-> GOLD & PUB
    GOLD & DQ & PUB & RT --> WH["Databricks SQL\nserverless warehouse"]
    WH --> DBD
    GRP --> RF -.enforced on.-> GOLD
    GRP -.schema grants.-> DQ & PUB
    GRP -.CAN_READ per dashboard.-> DBD
```

## Component breakdown

| Layer | Component | Technology | Where | Notes |
|---|---|---|---|---|
| Source | SIS system-of-record | **Lakebase Autoscaling** (managed Postgres 17, serverless, scale-to-zero) | Databricks workspace | Project `edu-sis-dev`, database `databricks_postgres`, schema `sis`. Branch `main`, endpoint `primary` (0.5–2 CU) |
| Source | Data generator | `datagen/` (uv/Python, deterministic `--seed`) | operator/CI | Real T&T districts + schools, gender-aware, prestige→top-performance realism, named interventions, injected DQ defects, `--tick` incremental mode |
| Source | Admissions landing loader | `ingestion/admissions` (`just admissions-load`) | operator/CI | Replicates gitignored `priv/` parent-portal CSV exports into Lakebase schema `admissions`, pandas-inferred DDL, `TRUNCATE`+`COPY` idempotent reload |
| Ingestion | Change Data Feed | Lakebase CDF (`wal2delta`), 2 independent configs (`sis`→`bronze_lb`, `admissions`→`bronze_adm`) | inside Lakebase compute | Zero-infra CDC: WAL → `lakehouse.<schema>.lb_<t>_history` Delta tables, ~15 s flush; snapshot on first sync |
| Transform | dbt Core 1.9 + dbt-databricks | `transform/dbt/` | serverless SQL warehouse | ALL business logic; staging reconstructs current state from the change feed via `bronze_source()`; contracts + tests; metrics defined once in model `meta`; on-run-end PII guard |
| Serving | SQL warehouse | Databricks SQL serverless | workspace | Shared by dbt, dashboards, and ad-hoc queries |
| Governance | Unity Catalog | metastore `lakehouse` catalog | account/workspace | Schema grants per persona; row-filter UDFs on gold reading `gold.access_scope`; `dq` admin-only; `pub` public-safe aggregates; `persist_docs` pushes dbt descriptions into UC column comments (the catalogue/lineage layer — no separate product) |
| BI | Databricks AI/BI (Lakeview) | `databricks_dashboard` resources, `/Shared/edu-dashboards` | Databricks | 11 dashboards (`reporting/databricks/`); viewer credentials → UC row filters bind per viewer; the platform's only BI layer |
| Secrets | Key Vault `kv-edu-dev-eus-01` | Azure | Azure | All app + demo-SP credentials |
| IaC | OpenTofu | `infra/azure/` | local state (dev) | Modules + `envs/dev` composition; Lakebase + access model + Lakeview dashboards all declared |

**Retired** (ADR-0011, removed from the repo, not just the live environment):
the local kind-based parity stack (`infra/local/`), `ingestion/cdc`
(wal2json CDC service), OpenMetadata (`catalog/`), and the
Superset/Lightdash/Briefer/dashapp BI bake-off
(`reporting/{superset,lightdash,briefer,dashapp}`) plus their Azure modules
(Postgres Flexible Server, Redis, the viz-runtime Container Apps). None of
these exist in the repo or in the live Azure environment.

## Data flow, step by step

1. **Write** — `edu-datagen seed`/`tick` writes SIS rows into Lakebase
   schema `sis`; `just admissions-load` replicates the parent-portal
   exports into Lakebase schema `admissions`. Both go over the ordinary
   Postgres wire protocol (OAuth database credential from
   `/api/2.0/postgres/credentials`).
2. **Capture** — the `wal2delta` extension decodes the WAL and appends
   every insert/update/delete to `lakehouse.bronze_lb.lb_<table>_history`
   (sis) or `lakehouse.bronze_adm.lb_<table>_history` (admissions), ~15 s
   cadence. No CDC service, no connectors, no cursors.
3. **Reconstruct** — dbt staging views (`bronze_source()` macro) compute
   current row state per table (latest `_sort_by` per PK, drop deletes/
   preimages), preserving source fidelity — injected defects and dirty
   real-world values (e.g. 34 malformed admissions DOBs) flow through
   untouched into silver, surfaced by tests rather than silently fixed.
4. **Model** — dbt builds silver → gold: conformed dims, governed metric
   marts (attendance, participation, performance, gender equity, rankings,
   student watchlist, intervention impact, geo coverage, admissions
   applications) + `dq.*` + k-suppressed `pub.*`. `persist_docs` pushes
   every model/column description into Unity Catalog.
5. **Guard** — an `on-run-end` hook checks `information_schema` against
   `seeds/pii_registry.csv` and fails the build if any registry-named PII
   column landed in `gold`/`pub`. `just pii-leak-demo` proves the guard
   trips on a deliberate accident.
6. **Enforce** — row-filter UDFs bind gold marts to `gold.access_scope`:
   admins see all; a District Supervisor's queries return only their
   district; a Principal only their school; the public group can't touch
   `gold`/`dq` at all — only `pub`.
7. **Serve** — 11 Databricks AI/BI (Lakeview) dashboards query
   `gold`/`dq`/`pub`/`rt_*` directly over the serverless SQL warehouse,
   with viewer credentials so Unity Catalog's row filters apply per
   viewer; real-time `rt_*` views read the change feed directly, so the
   Live Operations dashboard is minutes-fresh after any source write.

## Real-time path

`lb_attendance_events_history` receives the morning's attendance marks
continuously; `gold.rt_attendance_today` (a plain view over the feed) shows
capture-rate-by-school for *today* the moment the warehouse queries it — no
pipeline run needed. A demo `--tick` visibly moves the Live Operations
dashboard within ~15–30 s.

## Environments

* **Azure dev** (`infra/azure/envs/dev`): the only environment — Lakebase,
  Unity Catalog, the dbt job, and the Lakeview dashboards all run on
  Databricks/Azure. Local tofu state; bootstrap-open dev posture documented
  in `docs/azure-deploy-unblock.md`. There is no separate local runtime
  stack: datagen and `ingestion/admissions` are ordinary CLIs any operator
  or CI runner can invoke against Lakebase over the wire protocol.
