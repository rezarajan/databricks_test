# Lightdash content-as-code

Lightdash dashboards for this platform are version-controlled the same way
Superset's are (`reporting/superset/`) -- **as code, never hand-configured in
the UI** -- but the mechanism is different because Lightdash is dbt-native:
metrics/dimensions/joins are defined **in dbt** (`transform/dbt/models/**/*.yml`
`meta:` blocks), and Lightdash reads them straight off the dbt manifest.
Charts and dashboards are still separate YAML, pushed with the `lightdash`
CLI (`lightdash deploy` for the semantic layer, `lightdash upload` for
charts/dashboards) instead of a REST-API import script.

This is the "all business logic lives in dbt" rule applied to the BI layer:
there is no metric math anywhere under `reporting/lightdash/` -- every rate,
ratio, and aggregation a chart references is a `meta.metrics` entry in
`transform/dbt/models/marts/_marts.yml` / `models/dq/_dq.yml`, computed with
the exact same formula `macros/metrics.sql` uses for the physical
`gold.mart_metrics_*` tables (see the comment block at the top of
`_marts.yml`).

## Layout

```
reporting/lightdash/
  lightdash/
    charts/*.yml           # one file per chart (17 total)
    dashboards/*.yml        # one file per dashboard (4)
  scripts/
    set_warehouse_connection.sh   # best-effort: pushes Databricks creds to a project
  README.md                 # this file
```

The `lightdash/` subfolder name is not arbitrary -- it is the CLI's own
`lightdash download`/`lightdash upload` default folder name, so
`reporting/lightdash/` is the CLI's working directory (`--project-dir`
points the CLI at `transform/dbt/` separately; see below).

## The dbt-metric approach

Every dashboard here queries a dbt **explore** -- an existing gold mart or a
Lightdash-only pass-through view -- never raw SQL:

| Explore (dbt model)              | Lightdash gets its fields from                                  |
|-----------------------------------|-------------------------------------------------------------------|
| `mart_metrics_overall`            | `meta.metrics` (MAX pass-through aliases of governed rates)      |
| `mart_metrics_attendance_school`  | + `meta.joins` -> `dim_school`                                    |
| `mart_metrics_attendance_district`| + `meta.joins` -> `dim_district`                                  |
| `agg_attendance_{school,district,grade}_daily` | `meta.metrics` (SUM-based `attendance_rate_pct` ratio metrics, grain-correct rollups -- never `AVG(attendance_rate)`) |
| `mart_student_participation`      | `meta.metrics` (`enrolled_students`, `chronic_absentee_count`, `chronic_absenteeism_rate_pct`, ...) + joins to `dim_school`/`dim_district` |
| `dq_source_defect_summary`        | `meta.metrics` (`total_injected_defects`, `total_found_defects`) |
| `rpt_dq_check_results` / `rpt_dq_run_summary` / `rpt_dq_asset_freshness` | Lightdash-only pass-through **views** over the `quality/`-loader-owned `dq.check_results`/`dq.run_summary`/`dq.asset_freshness` tables -- Lightdash only turns dbt **models** into explores, not raw `sources:`, so these thin `select *` views exist purely so Lightdash has something to read `meta:` off of. See `transform/dbt/models/dq/_dq_sources.yml` for the full rationale. |
| `mart_intervention_impact`        | STUB (0 rows) pending Stream B -- see the "Intervention Impact" dashboard below |

`dbt` is pinned to `1.9.10` (`transform/dbt/pyproject.toml`), so every
`meta:` block uses the dbt-v1.9-and-earlier nesting Lightdash documents
(`meta.dimension` / `meta.metrics` / `meta.joins` directly, not nested under
`config.meta` -- that nesting only applies on dbt v1.10+).

### Field ID convention used in these chart YAMLs

Lightdash generates field IDs as `{explore}_{column}` for dimensions and
`{explore}_{column}_{metric_key}` for metrics defined under a column's
`meta.metrics` block (confirmed against Lightdash's own
`lightdash-templates` reference repo, e.g. `big_query_jobs_job_id_count_of_jobs`
= explore `big_query_jobs`, column `job_id`, metric key `count_of_jobs`).
Every field reference in `lightdash/charts/*.yml` was cross-checked
programmatically against the `meta.metrics`/columns declared in
`_marts.yml`/`_dq.yml` -- see "Verification performed" below.

## Dashboards (4, 17 charts)

- **Executive** (`lightdash/dashboards/executive.yml`): 4 big-number KPI
  tiles (attendance rate, avg assessment score, assessment participation,
  enrolled students, all from `mart_metrics_overall`) + 1 bar chart
  (district comparison, `mart_metrics_attendance_district` joined to
  `dim_district`) + a markdown tile explaining the self-serve story.
- **Attendance Operations** (`lightdash/dashboards/attendance_operations.yml`):
  1 timeseries (national daily attendance trend, `agg_attendance_district_daily`),
  1 bar chart (attendance by grade, `agg_attendance_grade_daily`), 2 tables
  (school comparison joined to `dim_school`; chronic absenteeism by district
  joined to `dim_district`).
- **Data Quality** (`lightdash/dashboards/data_quality.yml`): 2 bar charts
  (checks by layer; injected-vs-found defects), 1 table (source freshness,
  with conditional formatting on `error` status), 1 timeseries (run summary
  trend, passed/warned/failed over time).
- **Intervention Impact** (`lightdash/dashboards/intervention_impact.yml`):
  1 big number (treated schools), 2 bar charts (attendance rate by
  pre/post/control period; assessment score by period -- the
  difference-in-differences visual), 1 table (school-profile x period
  detail), + a markdown tile flagging this dashboard is STUB data pending
  Stream B. Frozen signature: `docs/plans/phase-next.md`'s "SHARED
  INTERFACE" section.

All 4 mirror Superset's dashboard set 1:1 by intent (Executive, Attendance
Operations, Data Quality + the new Intervention Impact showcase) so the
bake-off compares the same underlying story across UIs -- the differentiator
is that every metric here is one click away from "Explore from here": a
user can drag any other governed dimension/metric onto a chart without
writing SQL or waiting on a dashboard PR.

## Deploy (operator, once Lightdash + warehouse credentials exist)

```bash
# 1. Install the CLI (pinned; matches nothing else in this repo's Python/uv
#    tooling since it's a Node package -- npx keeps it out of any lockfile).
npx --yes @lightdash/cli@1.58.0 --version

# 2. Point the CLI at this dbt project + a running Lightdash instance.
export LIGHTDASH_URL="https://<lightdash_fqdn from \`tofu output lightdash_fqdn\`>"
npx @lightdash/cli@1.58.0 login "$LIGHTDASH_URL"   # interactive; or set LIGHTDASH_API_KEY

# 3. First deploy: compile transform/dbt/ (--target databricks, using the
#    existing DBT_DATABRICKS_* env vars) and CREATE the Lightdash project,
#    WITHOUT warehouse credentials (those are set separately, step 4).
npx @lightdash/cli@1.58.0 deploy --create \
  --project-dir ../../transform/dbt \
  --target databricks \
  --no-warehouse-credentials
# note the printed projectUuid.

# 4. Set the Databricks warehouse connection on that project (best-effort
#    script; see its header for the UNTESTED caveat + the UI fallback).
export LIGHTDASH_API_KEY=...            # Lightdash personal access token
export LIGHTDASH_PROJECT_UUID=...       # from step 3
export DATABRICKS_HOST=adb-7405615494492878.18.azuredatabricks.net
export DATABRICKS_HTTP_PATH=/sql/1.0/warehouses/e62e2fe023b9a49b
./scripts/set_warehouse_connection.sh

# 5. Subsequent deploys (metrics/dimensions/joins changed in dbt):
npx @lightdash/cli@1.58.0 deploy --project-dir ../../transform/dbt --target databricks --no-warehouse-credentials

# 6. Push the dashboards/charts in THIS directory (content-as-code):
npx @lightdash/cli@1.58.0 upload --path ./lightdash --force

# Verify:
npx @lightdash/cli@1.58.0 download --path /tmp/lightdash-verify   # diff against ./lightdash
```

`lightdash deploy` never touches warehouse credentials (`--no-warehouse-credentials`
is the default-safe flag per Lightdash's own CLI reference) -- only step 4
does, and only once per project (re-run it if the PAT rotates).

## PRODUCTION note (Databricks auth)

Step 4 above uses a **demo-shortcut Databricks PAT** (`databricks-lightdash-pat`
in Key Vault, minted out-of-band exactly like `databricks-superset-pat` --
see `envs/dev/main.tf`'s comment on `data.azurerm_key_vault_secret.databricks_pat`).
**Production** should use Databricks **OAuth machine-to-machine**
(client-credentials grant) against the runner service principal already
provisioned in `infra/azure/envs/dev/databricks_runner.tf`
(`azuread_application.runner`, appId `333ec9ea-6c95-49e0-ad0e-336ba0f89819`),
which already holds `USE_CATALOG`/`USE_SCHEMA`/`SELECT`/`MODIFY`/`CREATE_TABLE`/
`CREATE_SCHEMA` on the `lakehouse` catalog (`databricks_grants.runner_catalog`).
Lightdash's Databricks connector supports OAuth M2M (client id/secret) as a
first-class authentication method alongside personal access tokens -- swap
`set_warehouse_connection.sh`'s `personalAccessToken` field for the
client-credentials fields and source the secret from
`azurerm_key_vault_secret.runner_client_secret` instead of the PAT.

## Verification performed (offline, this branch)

1. **`dbt parse --target local` and `--target databricks`**: both pass
   (0 errors) with `mart_intervention_impact` + the 3 `rpt_dq_*` views +
   the new `meta:` blocks in place -- see `docs/validation/` for the exact
   commands/output.
2. **Every chart YAML round-trips through `python yaml.safe_load` cleanly.**
3. **Every `fieldId` referenced in `lightdash/charts/*.yml`** (dimensions,
   metrics, `xField`/`yField`, `selectedField`, sort fields, `columnOrder`)
   was cross-checked programmatically against the `{model}_{column}` /
   `{model}_{column}_{metric_key}` field IDs derivable from
   `_marts.yml`/`_dq.yml`'s `meta.metrics`/columns -- 48/48 references
   matched, 0 mismatches.
4. **`tofu fmt` + `tofu validate`** pass for the new `lightdash-runtime`
   module and the updated `envs/dev` composition (see
   `docs/validation/lightdash.md`).
5. **Live read-only queries** against the real shared Databricks warehouse
   (AAD token, `lakehouse.gold`/`lakehouse.dq`) confirmed: the exact column
   names/types declared in `transform/dbt/models/dq/_dq_sources.yml` for
   `dq.check_results`/`dq.run_summary`/`dq.asset_freshness` match the live
   tables exactly (0 corrections needed); `gold.mart_intervention_impact`
   does not exist yet (confirms the stub is correctly "pending Stream B");
   and the real academic_year values (`2025`, `2026`) were used to correct
   `exec_bar_district_comparison.yml`'s filter literal from an initial guess.
   See `docs/validation/lightdash.md`.

## UNTESTED / best-effort areas

1. **No live Lightdash instance exists** (Container App IaC is
   validate-only per this branch's constraints -- deploy is orchestrated
   centrally). Nothing above was run against a real Lightdash server: the
   chart/dashboard YAML schema (verified against Lightdash's own
   `lightdash-templates` GitHub repo's real exported examples for
   `big_number`/`table`/`cartesian`/`pie` chart types and dashboard tile
   layout) should be structurally correct, but has not round-tripped
   through a real `lightdash upload`.
2. **`set_warehouse_connection.sh`'s payload shape** (`serverHostName` /
   `httpPath` / `catalog` / `personalAccessToken` under `warehouseConnection`,
   `PATCH /api/v1/projects/:projectUuid`) is a best-effort reconstruction
   from Lightdash's documented conventions, not confirmed against a live
   API response. Fallback: set it once via the UI (Project settings ->
   Warehouse connection).
3. **Auto-space-creation on `lightdash upload`**: every chart/dashboard here
   sets `spaceSlug: education`. Lightdash's content-as-code templates
   (`lightdash-templates` repo) ship the same pattern (`spaceSlug: templates`)
   without a separate space-definition file, implying `upload` creates a
   missing space automatically -- not independently confirmed here.
4. **Filter literal values** (`exec_bar_district_comparison.yml`'s
   `academic_year = "2026"`) were live-verified against the real
   `lakehouse.gold.mart_metrics_overall` table on the shared Databricks
   warehouse (read-only `SELECT`, see `docs/validation/lightdash.md`) --
   `2025` and `2026` are the only two academic years currently loaded;
   `2026` is the latest. Re-check once more data lands.
5. **`mart_intervention_impact` is a stub** (0 rows, `where 1 = 0`) pending
   Stream B -- the Intervention Impact dashboard's charts are schema-correct
   but will render empty until that mart is real.
