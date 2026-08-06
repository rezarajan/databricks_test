# System overview — education data platform (demo architecture)

One page to understand the whole system: what runs where, how data flows
from a school's SIS entry to a District Supervisor's dashboard, and where
governance is enforced. Companion docs: `docs/analytics-catalog.md` (what
the platform answers, for whom), `docs/lakebase-runbook.md` (how to view/
query the Lakebase source + CDF), `docs/demo/deck.md` (the demo walk),
`docs/validation/` (evidence).

## Systems & data flow diagram

```mermaid
flowchart LR
    subgraph SRC["Source of record — Lakebase (managed Postgres 17 on Databricks)"]
        DG["edu-datagen\n(seeded T&T SIS data:\n8 districts, ~60 real schools,\nstudents w/ gender, attendance,\nassessments, named interventions)"]
        PG[("databricks_postgres\nschema sis\n11 tables\nREPLICA IDENTITY FULL")]
        DG -- "psql wire protocol\n(OAuth DB credential)" --> PG
    end

    subgraph ING["Ingestion — Lakebase Change Data Feed (built-in)"]
        W2D["wal2delta extension\n(runs inside Lakebase compute,\nWAL logical decoding,\n~15s flush)"]
    end

    subgraph LH["Lakehouse — Azure Databricks + Unity Catalog (catalog: lakehouse)"]
        BR[("bronze_lb\nlb_&lt;table&gt;_history\nappend-only change feed\n(_pg_change_type, _pg_lsn, ...)")]
        SIL[("silver\nstaging views:\nlatest-state reconstruction,\ntyping, DQ flagging")]
        GOLD[("gold\ndims, facts, metric marts,\nrankings, gender equity,\nstudent watchlist,\nintervention impact\n+ ROW FILTERS (district/school)")]
        DQ[("dq\ncheck results, freshness,\ninjected-vs-found\n(admin-only)")]
        PUB[("pub\nsuppressed public aggregates\n(parents / public)")]
        RT[["rt_* live views\n(minutes-fresh, straight\noff the change feed)"]]
    end

    subgraph TR["Transform — dbt Core (dbt-databricks)"]
        DBT["dbt build\nall business logic + tests\n+ metric definitions (meta)"]
    end

    subgraph BI["Analytics UIs — Azure Container Apps"]
        LD["Lightdash ★\nproduction candidate\ngoverned self-serve BI\n(dbt-native semantic layer)"]
        SS["Superset\n(bake-off reference)"]
    end

    DBD["Databricks AI/BI dashboards\n(11 Lakeview mirrors + School\nAccess Map, viewer-credentialed,\n100% tofu)"]

    subgraph GOV["Governance — Unity Catalog"]
        GRP["Persona groups:\nedu-admins\nedu-district-supervisors\nedu-principals\nedu-public"]
        RF["Row filter UDFs\n+ gold.access_scope"]
    end

    PG --> W2D --> BR
    BR --> SIL --> GOLD
    SIL --> DQ
    GOLD --> PUB
    BR --> RT
    DBT -.builds.-> SIL & GOLD & DQ & PUB & RT
    GOLD & DQ & PUB & RT --> WH["Databricks SQL\nserverless warehouse"]
    WH --> LD & SS & DBD
    GRP --> RF -.enforced on.-> GOLD
    GRP -.schema grants.-> DQ & PUB
```

## Component breakdown

| Layer | Component | Technology | Where | Notes |
|---|---|---|---|---|
| Source | SIS system-of-record | **Lakebase Autoscaling** (managed Postgres 17, serverless, scale-to-zero) | Databricks workspace | Replaces the Azure PG Flexible Server `sis` DB + external CDC. Branch `main`, endpoint `primary` (0.5–2 CU) |
| Source | Data generator | `datagen/` (uv/Python, deterministic `--seed`) | operator/CI | Real T&T districts + schools, gender-aware, prestige→top-performance realism, named interventions, injected DQ defects, `--tick` incremental mode |
| Ingestion | Change Data Feed | Lakebase CDF (`wal2delta`) | inside Lakebase compute | Zero-infra CDC: WAL → `lakehouse.bronze_lb.lb_<t>_history` Delta tables, ~15 s flush; snapshot on first sync |
| Transform | dbt Core 1.9 + dbt-databricks | `transform/dbt/` | serverless SQL warehouse | ALL business logic; staging reconstructs current state from the change feed; contracts + ~230 tests; metrics defined once in model `meta` |
| Serving | SQL warehouse | Databricks SQL serverless | workspace | Shared by all BI tools + persona demo queries |
| Governance | Unity Catalog | metastore `lakehouse` catalog | account/workspace | Schema grants per persona; row-filter UDFs on gold reading `gold.access_scope`; `dq` admin-only; `pub` public-safe aggregates |
| BI (promote) | **Lightdash** | Container App `ca-…-lightdash` (+MinIO sidecars) | Azure Container Apps | dbt-native semantic layer; dashboards-as-code (`reporting/lightdash/`); production-promotion candidate |
| BI | Databricks AI/BI (Lakeview) | `databricks_dashboard` resources, `/Shared/edu-dashboards` | Databricks | 10 mirrors of the Lightdash suite + School Access Map (symbol maps); viewer credentials → UC row filters bind per viewer |
| Retired | Briefer | — | — | Retired 2026-08-06: content not configurable through IaC (no export/import API) |
| BI (reference) | Superset | Container App `…-superset` | Azure | Kept as bake-off reference |
| Retired | dashapp (bespoke Next.js/DaisyUI) | — | — | Retired 2026-08-06: off-the-shelf tools won; hand-rolling a BI frontend isn't worth the build+security burden |
| Metadata DBs | BI app metadata | Azure PG Flexible Server | Azure | Superset/Lightdash app state only — **no SIS data** |
| Secrets | Key Vault `kv-edu-dev-eus-01` | Azure | Azure | All app + demo-SP credentials |
| IaC | OpenTofu | `infra/azure/` | local state (dev) | Modules + `envs/dev` composition; Lakebase + access model + BI runtimes all declared |

## Data flow, step by step

1. **Write** — `edu-datagen seed`/`tick` writes SIS rows (T&T schools,
   students, attendance, assessments, interventions) into Lakebase Postgres
   over the ordinary Postgres wire protocol (OAuth database credential from
   `/api/2.0/postgres/credentials`).
2. **Capture** — the `wal2delta` extension decodes the WAL and appends every
   insert/update/delete to `lakehouse.bronze_lb.lb_<table>_history`
   (~15 s cadence). No CDC service, no connectors, no cursors.
3. **Reconstruct** — dbt staging views compute current row state per table
   (latest `_sort_by` per PK, drop deletes/preimages), preserving source
   fidelity — injected defects flow through untouched.
4. **Model** — dbt builds silver → gold: conformed dims, governed metric
   marts (attendance, participation, performance, gender equity, rankings,
   student watchlist, intervention impact) + `dq.*` + suppressed `pub.*`.
5. **Enforce** — row-filter UDFs bind gold marts to `gold.access_scope`:
   admins see all; a District Supervisor's queries return only their
   district; a Principal only their school; the public group can't touch
   `gold`/`dq` at all — only `pub`.
6. **Serve** — Lightdash explores every governed metric (self-serve "explore
   from here"); Briefer notebooks/SQL for analysts; real-time `rt_*` views
   read the change feed directly, so Live Operations dashboards are
   minutes-fresh after any source write.

## Real-time path

`lb_attendance_events_history` receives the morning's attendance marks
continuously; `gold.rt_attendance_today` (a plain view over the feed) shows
capture-rate-by-school for *today* the moment the warehouse queries it — no
pipeline run needed. A demo `--tick` visibly moves the Live Operations
dashboard within ~15–30 s.

## Environments

* **Local** (`infra/local/`): kind cluster (MinIO/Trino/Postgres/…) — used
  for datagen verification and dbt `--target local`; unchanged by the
  Lakebase migration (local keeps vanilla Postgres).
* **Azure dev** (`infra/azure/envs/dev`): everything above; local tofu
  state; bootstrap-open dev posture documented in
  `docs/azure-deploy-unblock.md` and memory notes.
