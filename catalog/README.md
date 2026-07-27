# catalog — OpenMetadata catalogue & lineage (slice I)

Registers the education data platform in OpenMetadata: the SIS Postgres
source, the `lakehouse` Trino/Iceberg warehouse (bronze/silver/gold/dq), dbt's
model descriptions/owners/lineage/test results, and Superset's dashboards —
plus domains, teams, and PII/Tier tags assigned to the assets that matter.
See `platform/contracts/platform-contract.md` for the names/endpoints this
project reads from, and `docs/validation/agent-briefs/I-openmetadata.md` for
the brief this component implements.

## Layout

```
catalog/
  pyproject.toml            uv project, Python 3.12, openmetadata-ingestion 1.10.14.7
  bootstrap.py               domains, teams, PII/Tier tags, domain+owner assignment (REST API)
  sync.sh                    runs bootstrap.py + all recipes in dependency order
  recipes/
    postgres-source.yaml      register sis-postgres (schema `sis`)
    trino-lakehouse.yaml      register lakehouse (bronze/silver/gold/dq) + gold row-count profiling
    dbt.yaml                  dbt descriptions/owners/lineage/test results
    superset.yaml             dashboards + dataset->chart->dashboard lineage
```

## Why this openmetadata-ingestion version

The deployed server is `openmetadata/server:1.10.14`
(`infra/local/k8s/base/openmetadata/deployment.yaml`). `openmetadata-ingestion`
is pinned to `1.10.14.7` — the newest patch release on that exact minor at the
time of writing — so the ingestion framework's generated Pydantic schemas
match what the server understands. The `[postgres,trino,dbt,superset]` extras
cover the four connectors this project uses; `cachetools` is pinned explicitly
because `openmetadata-ingestion`'s base (no-extras) dependency set omits a
module (`metadata/ingestion/lineage/masker.py`) that's imported unconditionally
at CLI startup regardless of which connector you use — adding just that one
package avoids pulling in the much larger `slim` extra (which drags in
spacy/great_expectations/etc. for connectors this project never touches).

Python is pinned to `3.12` (`requires-python = ">=3.12,<3.13"`,
`.python-version`) via `uv python install 3.12` — `openmetadata-ingestion`
1.10.x's dependency set (e.g. `pyiceberg==0.5.1`, `numpy<2`) does not resolve
cleanly on the newer interpreter this host defaults to (3.14), matching the
same interpreter ceiling `transform/dbt` already pins for `dbt-trino`.

## Running it

```sh
cd catalog
uv sync                          # first time / after pulling changes

export OM_JWT_TOKEN=<bot-or-personal-access-token-from-the-OM-server>
# everything else has local-dev defaults matching .env.example at repo root;
# override any of them if your environment differs.

./sync.sh                        # or: just catalog-sync (from repo root)
```

`sync.sh` runs, in order: `bootstrap.py` (creates domains/teams/tags) →
`postgres-source.yaml` → `trino-lakehouse.yaml` (metadata, then gold
profiling) → `dbt.yaml` → `superset.yaml` → `bootstrap.py` again (assigns
domain/owner/tags to the tables and dashboards the recipes just registered).
Each step fails loudly (banner + the tool's own error output) but the script
keeps going, and exits non-zero if any step failed — so a broken connector
doesn't hide problems in the others, and a partial environment (e.g. Superset
up but dbt not yet built) still gets you as much of the catalogue as possible.

`recipes/trino-lakehouse.yaml` is a two-document YAML file (metadata ingestion
+ gold-only profiler) because OpenMetadata models those as separate workflow
types the `metadata` CLI loads one document at a time; `sync.sh` splits it
into two temp single-document files before invoking `metadata ingest` and
`metadata profile` respectively (see the comment at the top of that recipe).

## Definition-of-done evidence (this environment)

The kind cluster's `catalog` profile (OpenSearch + OpenMetadata) was not
running while this was built (`kubectl get pods -n data-platform` showed no
`openmetadata*` pods, and `curl localhost:8585/api/v1/system/version` did not
respond) — it's RAM-gated per `infra/local/k8s/base/openmetadata/deployment.yaml`
and was intentionally left alone (another agent was stabilizing `infra/local/`
at the time). **Live sync is therefore UNTESTED end-to-end.**

What *was* verified in this environment, with `openmetadata-ingestion`
1.10.14.7 actually installed:

* All four recipes and both `trino-lakehouse.yaml` documents parse and build
  successfully via `MetadataWorkflow.create(...)` / `ProfilerWorkflow.create(...)`
  (the same call `metadata ingest` / `metadata profile` make) — i.e. every
  field name, enum value, and nested config shape is valid for this exact
  ingestion version. Confirmed by running each recipe for real
  (`uv run metadata ingest -c recipes/<file>.yaml`, and the split
  `trino-lakehouse` documents) against the local, unreachable OM endpoint: all
  of them get past YAML parsing and Pydantic model construction and fail only
  at the OM client's connection attempt (`ConnectionResetError` /
  `RemoteDisconnected`) — a schema error would instead raise before any
  network call is attempted.
* `./sync.sh` end-to-end: `OM_JWT_TOKEN` precondition check, the health-check
  banner, all 7 steps (bootstrap x2, postgres-source, trino-lakehouse
  metadata + profiler, dbt, superset) running in order, per-step failure
  isolation (each logs and continues), and a non-zero final exit with a
  correct failed-step summary — all confirmed against the unreachable local
  OM endpoint.
* `bootstrap.py`: the `OM_JWT_TOKEN` precondition, per-step try/except
  isolation, and non-zero exit with a summary were exercised directly the
  same way. `ruff check` / `ruff format --check` are clean
  (`[tool.ruff] select = ["E","F","I","UP","B","SIM"]`, matching
  `datagen`/`quality`'s convention).
* `uv lock` / `uv sync` succeed cleanly and `metadata --version` reports
  `1.10.14.7`.

Not verified (needs a live OM server, and for the dbt step, dbt artifacts that
don't exist yet in this checkout): actual entity creation/ownership
assignment via the REST API, actual connector runs against live
Postgres/Trino/Superset, and the dbt step specifically (`transform/dbt/target`
has `manifest.json` but not `catalog.json` / `run_results.json` yet — those
need `dbt build` and `dbt docs generate` against a live Trino, which is
slice E/K's job, not this one's).

## Lineage: how the chain demonstrates attendance rate

The requested example, traced end-to-end through the actual dbt SQL in this
repo (`transform/dbt/models/`):

1. **Source**: `sis.attendance_events.status` (`platform/contracts/source-schema.sql`)
   — raw per-event status code (`P`/`A`/`L`/`E`, with invalid codes injected
   on purpose as a DQ case).
2. **Bronze**: `bronze.attendance_events.status` — landed verbatim, no
   cleansing (`transform/dbt/models/staging/sources.yml`).
3. **Silver**: `silver.stg_sis__attendance_events.is_present` — derived
   boolean (`status_code` is `P` or `L`; see `models/staging/stg_sis__attendance_events.sql`).
4. **Gold (fact)**: `gold.fct_attendance.is_present` carries the flag through
   the fact grain (`models/marts/fct_attendance.sql`).
5. **Gold (agg)**: `gold.agg_attendance_school_daily.present_count` and
   `.attendance_rate` — `metric_present_count(is_present)` /
   `metric_attendance_rate(...)` (`models/marts/agg_attendance_school_daily.sql`,
   `macros/metrics.sql`), grain school x date.
6. **Gold (rollup metric)**: rolled up through `gold.mart_student_participation`
   into `gold.mart_metrics_overall.attendance_rate` (national, per academic
   year; `models/marts/mart_metrics_overall.sql`).
7. **BI**: the Superset dataset `mart_metrics_overall`
   (`reporting/superset/assets/datasets/mart_metrics_overall.yaml`) feeds the
   `exec_big_attendance_rate` chart (`viz_type: big_number_total`, metric
   `attendance_rate`), which sits on the **Executive Overview** dashboard.

`recipes/dbt.yaml` supplies the silver/gold table+column lineage (steps 3-6,
via dbt's compiled `manifest.json`/`catalog.json` `depends_on` graph plus
column-level lineage where dbt can resolve it) and attaches dbt test results
(schema tests on `status`/`is_present` etc.) to those tables as OM data-quality
test cases. `recipes/superset.yaml` supplies the last hop (step 7) via
`sourceConfig.config.lineageInformation.dbServicePrefixes: [lakehouse]`, which
tells OpenMetadata to resolve each Superset dataset's underlying SQL table
against the already-ingested `lakehouse` service. The result in OM's lineage
graph is one continuous chain from the raw source column to the Executive
dashboard's headline number — the same question "why does this dashboard
number look wrong" can be answered by walking backwards through OM regardless
of which of the four systems (Postgres, dbt, Trino, Superset) is actually at
fault.

**On Azure**, this same chain is provided natively by **Unity Catalog**
(table + column lineage is captured automatically from Databricks SQL/Spark
query execution, no separate ingestion recipes needed) plus dbt's own
lineage/docs artifacts for the transformation layer — OpenMetadata is a
local-only substitute for the catalogue+lineage concern, matching the
Azure-mapping table in `platform/contracts/platform-contract.md`.

## PII and Tier tags

* `PII.Sensitive` is applied to `sis-postgres.sis.students`
  (`first_name`/`last_name`/`date_of_birth`) and to `lakehouse` gold's
  `dim_student` (same three columns) — the only columns in the platform that
  carry student PII.
* `Tier.Gold` is applied to every table in the `gold` schema (the governed
  reporting marts and metric tables under `transform/dbt/models/marts`,
  `+schema: gold`).

## Domains and ownership

Matches `platform/contracts/platform-contract.md`'s "Identity/ownership
conventions": domain `education` (owner team `education-analytics`) on the
`gold` tables and the Executive Overview / Attendance Operations dashboards;
domain `platform-quality` (owner team `data-platform`) on the `dq` tables
(`dq_source_defect_summary` plus the three tables
`quality/src/edu_quality/trino_loader.py` writes directly —
`check_results`/`asset_freshness`/`run_summary` — which are not dbt models, so
`dbt.yaml`'s ingestion never sets their owner) and the Data Quality dashboard.

## Env vars

All read from the environment with local-dev defaults matching
`.env.example` at the repo root (`sync.sh` sources `.env` if present and
falls back to these defaults otherwise):

| Var | Default | Used by |
|---|---|---|
| `SIS_DB_HOST` / `_PORT` / `_NAME` / `_USER` / `_PASSWORD` | `localhost` / `5433` / `sis` / `sis` / `sis_dev_password` | postgres-source.yaml |
| `TRINO_HOST` / `_PORT` / `_CATALOG` / `_USER` | `localhost` / `8080` / `lakehouse` / `dbt` | trino-lakehouse.yaml |
| `DBT_ARTIFACTS_DIR` | `transform/dbt/target` | dbt.yaml |
| `SUPERSET_URL` / `_ADMIN_USERNAME` / `_ADMIN_PASSWORD` | `http://localhost:8088` / `admin` / `admin_dev_password` | superset.yaml |
| `OPENMETADATA_URL` | `http://localhost:8585` | all recipes + bootstrap.py |
| `OM_JWT_TOKEN` | *(none — required)* | all recipes + bootstrap.py |
