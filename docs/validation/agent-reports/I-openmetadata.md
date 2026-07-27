# Slice I — Catalogue & lineage (OpenMetadata) report

Scope executed per `docs/validation/agent-briefs/I-openmetadata.md`,
`.claude/agents/data-engineer.md`, `platform/contracts/platform-contract.md`,
slice C's OpenMetadata deployment (`infra/local/k8s/base/openmetadata/`),
slice E's dbt project (`transform/dbt/`), and slice H's Superset assets
(`reporting/superset/assets/`). Only `catalog/` and this report were touched.

## What was built

| Deliverable | Path |
|---|---|
| uv project, Python 3.12, `openmetadata-ingestion` pinned to server minor | `catalog/pyproject.toml`, `.python-version`, `uv.lock` |
| Postgres source registration recipe | `catalog/recipes/postgres-source.yaml` |
| Lakehouse (Trino) registration + gold profiling recipe | `catalog/recipes/trino-lakehouse.yaml` |
| dbt artifacts recipe (descriptions/owners/lineage/tests) | `catalog/recipes/dbt.yaml` |
| Superset dashboards + lineage recipe | `catalog/recipes/superset.yaml` |
| Idempotent domain/team/tag/ownership bootstrap (REST API) | `catalog/bootstrap.py` |
| Dependency-ordered runner | `catalog/sync.sh` |
| Lineage narrative + operating docs | `catalog/README.md` |

## Version pinning

Deployed server: `openmetadata/server:1.10.14`
(`infra/local/k8s/base/openmetadata/deployment.yaml`). Pinned
`openmetadata-ingestion==1.10.14.7` (the newest 1.10.14.x patch on PyPI at
build time) with extras `[postgres,trino,dbt,superset]`, plus an explicit
`cachetools` dependency — the package's base (no-extras) requirement set
omits it even though `metadata/ingestion/lineage/masker.py` imports it
unconditionally at CLI startup for every connector; adding just that one
package avoided pulling in the much larger `slim` extra (spacy,
great_expectations, etc. for connectors this project never touches). Python
pinned to `3.12` (`requires-python = ">=3.12,<3.13"`) via
`uv python install 3.12` — this host's default interpreter is 3.14, and
`openmetadata-ingestion` 1.10.x's dependency set (`pyiceberg==0.5.1`,
`numpy<2`, etc.) does not resolve on it. `uv lock` / `uv sync` succeed
cleanly on 160 resolved packages.

## Definition of done — recipe validation evidence

The kind cluster's `catalog` profile (OpenSearch + OpenMetadata) was **not
running** in this environment: `kubectl get pods -n data-platform` showed no
`openmetadata*` pods, and `curl -s localhost:8585/api/v1/system/version`
timed out/failed to connect. It's RAM-gated per the deployment's own comment
and was intentionally left alone (another agent was stabilizing
`infra/local/` concurrently, per this task's constraints). **Live sync is
therefore UNTESTED end-to-end.**

What *was* verified, with `openmetadata-ingestion` 1.10.14.7 actually
installed and `metadata --version` confirming `1.10.14.7`:

- **Schema validity of all four recipes**, including both YAML documents in
  `trino-lakehouse.yaml`: ran `MetadataWorkflow.create(...)` /
  `ProfilerWorkflow.create(...)` directly (the same calls `metadata ingest` /
  `metadata profile` make internally) against each parsed+env-expanded
  document. Also ran the real CLI end-to-end for real
  (`uv run metadata ingest -c recipes/<file>.yaml`, and the split
  `trino-lakehouse` documents) against the unreachable local OM endpoint —
  every one gets past YAML parsing and Pydantic model construction and fails
  only at the OM client's connection attempt (`ConnectionResetError(104)` /
  `RemoteDisconnected`); a schema/field-name error would instead raise
  *before* any network call, so this is solid evidence the recipes are valid
  for this exact ingestion version (field names, enum values like
  `DatabaseMetadata`/`Profiler`/`DBT`/`DashboardMetadata`, and nested shapes
  like `authType.password`, `dbtConfigSource.dbtConfigType: local`,
  `lineageInformation.dbServicePrefixes` were all cross-checked against the
  installed package's generated Pydantic schemas and its bundled
  `metadata/examples/workflows/*.yaml` reference recipes, not guessed from
  memory alone).
- **`./sync.sh` end-to-end**: ran it for real (dummy `OM_JWT_TOKEN`, no live
  OM). Confirmed: the `OM_JWT_TOKEN` precondition check, the health-check
  banner (correctly reports OM unreachable and continues rather than
  aborting), all 7 steps running in the documented order (bootstrap x2,
  postgres-source, trino-lakehouse metadata + profiler via the multidoc
  split, dbt, superset), per-step failure isolation (every step logs and the
  script continues to the next), and a non-zero final exit (`1`) with a
  correct 7-item failed-step summary. The multidoc split
  (`split_multidoc` in `sync.sh`, using `yaml.safe_load_all` since the
  `metadata` CLI itself only loads one YAML document per file) was confirmed
  working: both `trino-lakehouse.0.yaml` (metadata) and `.1.yaml` (profiler)
  were produced and run as separate CLI invocations.
- **`bootstrap.py` standalone**: ran it directly against the unreachable OM
  endpoint — the `OM_JWT_TOKEN` guard (both "unset" and "set but
  unreachable" paths), per-step try/except isolation (33 steps attempted,
  each logged individually, script did not crash), and non-zero exit (`1`)
  with a correct summary were all exercised. `uv run ruff check` and
  `uv run ruff format --check` are clean on `bootstrap.py`
  (`[tool.ruff] select = ["E","F","I","UP","B","SIM"]`, matching the
  `datagen`/`quality` slices' convention).

Not verified (needs a live OM server, and for the dbt step, dbt artifacts
that don't exist yet in this checkout): actual entity creation and
ownership/domain/tag assignment via the REST API, actual connector runs
against live Postgres/Trino/Superset, and the dbt recipe specifically end to
end — `transform/dbt/target/` currently has `manifest.json` but not
`catalog.json` (needs `dbt docs generate`) or `run_results.json` (needs
`dbt build`/`dbt test`) against a live Trino, which is slice E/K's job. Once
those artifacts and a live OM server exist, `sync.sh` requires no changes to
pick them up.

## Design notes / interpretation calls

- **`${VAR}` substitution needs no preprocessing**: `metadata`'s own config
  loader (`metadata/config/common.py`) runs `os.path.expandvars()` on the raw
  YAML text before parsing, so the recipes' `${SIS_DB_HOST}` etc. are
  expanded natively by the CLI — no `envsubst` step was needed in `sync.sh`.
- **`trino-lakehouse.yaml` is one file, two YAML documents.** OpenMetadata
  models "ingest metadata" and "profile a table" as distinct workflow types
  (`sourceConfig.config.type: DatabaseMetadata` vs `Profiler`) that the CLI
  loads one document at a time (`yaml.safe_load`, not `safe_load_all`).
  Splitting a document per file would mean either two separate recipe files
  (deviating from the brief's exact 4-file deliverable list) or this
  approach: one file, two `---`-separated documents, split by `sync.sh` at
  run time into temp single-document files. Documented at the top of the
  recipe and in `catalog/README.md`.
- **Postgres "with descriptions"**: `platform/contracts/source-schema.sql`
  carries no native `COMMENT ON` metadata for `postgres-source.yaml`'s
  ingestion to pick up automatically (OM's SQL connectors do this
  automatically when comments exist — there simply aren't any here, and
  adding them was out of scope, `source-schema.sql` is outside `catalog/`).
  `bootstrap.py` instead PATCHes curated table + column descriptions onto
  the ingested `sis-postgres` tables via the REST API, adapted from the
  bronze-layer descriptions already written in
  `transform/dbt/models/staging/sources.yml` (reworded for the operational
  source table rather than "raw CDC feed of ...").
- **FQN shape for the Trino connector**: `<service>.<database>.<schema>.<table>`,
  where "database" is the Trino *catalog* name — since the catalog is also
  named `lakehouse`, gold/dq table FQNs look like
  `lakehouse.lakehouse.gold.dim_student` (not a typo/duplication bug;
  documented in `bootstrap.py`).
- **Dashboard identification by title, not id/slug**: OM's Superset connector
  entity name is the dashboard's Superset-assigned numeric id, which doesn't
  exist yet in `reporting/superset/assets/dashboards/*.yaml` (those are
  pre-import definitions). `bootstrap.py` looks dashboards up by
  `displayName` (`GET /api/v1/dashboards?service=superset`) rather than
  hardcoding a guessed FQN, so it stays correct regardless of the id Superset
  assigns at import time.
- **PII/Tier tag targets**: `PII.Sensitive` → `sis-postgres.sis.students`
  and `lakehouse` gold's `dim_student`, both on
  `first_name`/`last_name`/`date_of_birth` (the only columns in the platform
  carrying student PII, confirmed against `transform/dbt/models/marts/_marts.yml`).
  `Tier.Gold` → every table in the `gold` schema (16 tables).
- **Domain/owner mapping**: `education` domain / `education-analytics` team
  owner on all 16 `gold` tables + the Executive Overview and Attendance
  Operations dashboards; `platform-quality` domain / `data-platform` team
  owner on all 4 `dq` tables (`dq_source_defect_summary` — the one actual dbt
  model in `dq` — plus `check_results`/`asset_freshness`/`run_summary`, which
  `quality/src/edu_quality/trino_loader.py` writes directly and are therefore
  never touched by `dbt.yaml`'s ownership ingestion) + the Data Quality
  dashboard. Matches `platform/contracts/platform-contract.md`'s stated
  domain split exactly (`education` = business data, `platform-quality` = dq
  schema).
- **Lineage narrative** (`catalog/README.md`): traced the requested example
  through the actual dbt SQL rather than assuming the brief's shorthand chain
  — real path is
  `sis.attendance_events.status` → `bronze.attendance_events.status` →
  `silver.stg_sis__attendance_events.is_present` →
  `gold.fct_attendance.is_present` →
  `gold.agg_attendance_school_daily.present_count`/`.attendance_rate` →
  rolled up through `gold.mart_student_participation` into
  `gold.mart_metrics_overall.attendance_rate` → Superset dataset
  `mart_metrics_overall` → chart `exec_big_attendance_rate` → **Executive
  Overview** dashboard. Confirmed the dataset/chart linkage by matching
  `exec_big_attendance_rate.yaml`'s `dataset_uuid` to
  `datasets/mart_metrics_overall.yaml`'s `uuid` (`c880d842-...`) directly.

## Files

- `catalog/pyproject.toml`, `.python-version`, `uv.lock` — uv project
- `catalog/recipes/postgres-source.yaml`
- `catalog/recipes/trino-lakehouse.yaml`
- `catalog/recipes/dbt.yaml`
- `catalog/recipes/superset.yaml`
- `catalog/bootstrap.py`
- `catalog/sync.sh`
- `catalog/README.md`
