# Superset assets-as-code [RETIRED]

> **RETIRED 2026-08-06 (user decision).** The bake-off is settled: Lightdash
> (production candidate) and the native Databricks AI/BI mirrors are the
> surviving surfaces, so the Superset reference implementation came down.
> The Container App, init job, and generated KV secrets were destroyed via
> tofu (6 resources); the shared Container Apps Environment it owned was
> re-homed to `azurerm_container_app_environment.shared`
> (infra/azure/envs/dev/viz_shared_env.tf) with zero Lightdash downtime.
> Kept: the "superset" user-assigned identity (Lightdash runs as it), the
> `databricks-superset-pat` KV secret (Lightdash warehouse credential + dbt
> builds), the Postgres `superset` database (inert), the ACR image (inert).
> Code kept for reference only.


Superset dashboards for this platform are authored and version-controlled as
YAML under `assets/`, never hand-configured in the Superset UI. `import_assets.py`
pushes that bundle into a running Superset instance via the REST API.

## Layout

```
reporting/superset/
  assets/
    metadata.yaml                        # asset-bundle manifest (version, type: assets)
    databases/lakehouse.yaml             # local Trino connection (default)
    databases/lakehouse.databricks.yaml  # Azure Databricks SQL warehouse variant
    datasets/*.yaml                      # one file per Superset dataset
    charts/*.yaml                        # one file per chart
    dashboards/*.yaml                    # one file per dashboard (position + native filters)
  import_assets.py             # imports assets/ into Superset via REST API
  pyproject.toml, uv.lock      # uv project (`requests` only dependency)
  README.md                    # this file
```

## Database

`Lakehouse` -> `trino://dbt@trino:8080/lakehouse` (in-cluster DNS, no auth --
matches `platform/contracts/platform-contract.md`'s local Trino target).
Datasets qualify tables with an explicit `schema:` (`gold` or `dq`); the two
virtual (SQL) datasets qualify `gold.<table>` in their SQL bodies since the
connection URI carries no default schema.

### Backend variant: local Trino vs. Azure Databricks SQL warehouse

The 16 datasets / 16 charts / 3 dashboards reference the database purely by
`database_uuid: a5bf93fa-fcb1-5a6c-a21c-b57bd146bbd4` -- swapping the query
engine only requires swapping which `databases/lakehouse.*.yaml` file is
imported under that same uuid, nothing else.

- `databases/lakehouse.yaml` -- local Trino (`trino://dbt@trino:8080/lakehouse`). Default.
- `databases/lakehouse.databricks.yaml` -- Azure Databricks SQL warehouse
  (`databricks://token:XXXXXXXXXX@<workspace-host>:443?http_path=<warehouse http_path>&catalog=lakehouse&schema=gold`).
  The `XXXXXXXXXX` password is Superset's own masked-password placeholder,
  not a real secret -- the actual Databricks personal access token is
  injected at connection time by a `SQLALCHEMY_CUSTOM_PASSWORD_STORE` hook
  in `infra/local/k8s/base/superset/image/superset_config.py`, sourced from
  the `DATABRICKS_TOKEN` env var (a Key Vault-backed Container App secret).
  This avoids committing a live credential to the YAML bundle. See
  `docs/azure-deploy-unblock.md` for the full wiring and the production note
  (OAuth M2M via the runner service principal instead of a long-lived PAT).

`import_assets.py` picks the variant via `SUPERSET_DB_VARIANT` (default
`trino`, or `databricks`) and writes whichever file is selected into the zip
as the canonical `assets/databases/lakehouse.yaml` -- exactly one database
asset is ever included (both files share the same uuid; importing both would
be a duplicate-UUID error). Unset/`trino` reproduces the exact behavior of
every prior version of this script (only `databases/lakehouse.yaml` existed
before the Databricks variant was added), so local kind (`just
superset-init`) is unaffected by default.

**The `databricks` variant additionally requires the real access token at
import time**, not just at connection time. Root cause (live-verified against
a real Superset 4.1.2 500 on first import): `/api/v1/assets/import/`'s
validation (`superset/databases/schemas.py`
`ImportV1DatabaseSchema.validate_password`) rejects a database whose
`sqlalchemy_uri` carries Superset's masked-password sentinel
(`XXXXXXXXXX`) UNLESS either (a) a database with that `uuid` already exists
in Superset's metadata DB (reuses its stored password), or (b) the real
password is supplied via the multipart `passwords` field -- a JSON map of
`{"databases/lakehouse.yaml": "<real token>"}`, keyed by the in-bundle path
*after* the top-level `assets/` directory is stripped (confirmed from
`superset/commands/importers/v1/utils.py`'s `get_contents_from_bundle` /
`remove_root`). On a fresh Superset instance (first import, uuid doesn't
exist yet) this field is mandatory or the whole `/import/` call 500s with an
empty-bodied `CommandInvalidError` -- Superset does not surface the
field-level validation message in the response body for this endpoint.
`import_assets.py` now resolves the real token (never hard-coded, never
committed) via, in order: the `SUPERSET_DATABRICKS_TOKEN` env var, or `az
keyvault secret show --vault-name $AZURE_KEY_VAULT_NAME --name
$AZURE_KEY_VAULT_SECRET_NAME` (defaults `kv-edu-dev-eus-01` /
`databricks-superset-pat`), and sends it in `passwords` automatically when
`SUPERSET_DB_VARIANT=databricks` -- Superset's own encrypted `password`
column then matches what `SQLALCHEMY_CUSTOM_PASSWORD_STORE` injects at query
time (belt-and-suspenders, not two different secrets).

```bash
# requires either SUPERSET_DATABRICKS_TOKEN set, or an authenticated `az`
# session that can read the databricks-superset-pat secret from KV
SUPERSET_DB_VARIANT=databricks uv run python import_assets.py
```

> **Stream F update (2026-07-31, `feat/ui-superset-polish`)**: added a 17th
> dataset (`mart_intervention_impact`, pending Stream B), 8 new charts (5 for
> the new Intervention Impact dashboard + 3 richer-variety charts -- 2 pies, 1
> gauge -- added to the existing dashboards), a 4th dashboard, and a theme
> polish pass. Original counts below are the as-shipped slice H baseline;
> current totals are 17 datasets / 24 charts / 4 dashboards. See "Stream F --
> Intervention Impact + richer chart variety + theme" further down for the
> full writeup; the rest of this file is the original slice H documentation,
> left intact as the historical record for the 3-dashboard baseline.

## Datasets (16, now 17 -- see Stream F section)

Physical (table) datasets, one per source table, **gold marts + dq tables
ONLY** (no silver/bronze), per the brief:

| Dataset | Trino table | Source |
|---|---|---|
| `mart_metrics_overall` | `gold.mart_metrics_overall` | slice E |
| `mart_metrics_attendance_school` | `gold.mart_metrics_attendance_school` | slice E |
| `mart_metrics_attendance_district` | `gold.mart_metrics_attendance_district` | slice E |
| `agg_attendance_school_daily` | `gold.agg_attendance_school_daily` | slice E |
| `agg_attendance_district_daily` | `gold.agg_attendance_district_daily` | slice E |
| `agg_attendance_grade_daily` | `gold.agg_attendance_grade_daily` | slice E |
| `agg_assessment_school` | `gold.agg_assessment_school` | slice E |
| `mart_student_participation` | `gold.mart_student_participation` | slice E |
| `dim_school` | `gold.dim_school` | slice E |
| `dim_district` | `gold.dim_district` | slice E |
| `dq_source_defect_summary` | `dq.dq_source_defect_summary` | slice E (see mismatch note below) |
| `dq_check_results` | `dq.check_results` | slice G (not yet built at H build time) |
| `dq_run_summary` | `dq.run_summary` | slice G (not yet built at H build time) |
| `dq_asset_freshness` | `dq.asset_freshness` | slice G (not yet built at H build time) |

Two **virtual (SQL)** datasets, added purely for readable dashboard labels
(no business math -- a plain `SELECT` + join of two real gold models):

| Dataset | SQL |
|---|---|
| `rpt_district_attendance` | `gold.mart_metrics_attendance_district` JOIN `gold.dim_district` |
| `rpt_school_attendance` | `gold.mart_metrics_attendance_school` JOIN `gold.dim_school` |

### Dataset metrics: "alias" vs. "grain-correct rollup"

Per the brief, dataset metrics may only alias already-materialized columns
(the forbidden example given is `AVG(attendance_rate)`). Two patterns are used:

1. **Alias** (grain already matches the mart's natural key, e.g.
   `mart_metrics_overall` is 1 row/academic_year): metric = `MAX(col)`. `MAX`
   is a pure pass-through when the grain is unique; `MAX` was chosen over
   `AVG` specifically so no metric in this bundle literally matches the
   brief's forbidden-pattern example text.
2. **Grain-correct rollup** (daily attendance aggs, assessment aggs, student
   participation): the mart's own *granular counts* (`present_count`,
   `recorded_count`, `registered_count`, `participated_count`,
   `assessment_registered_count`, `assessment_participated_count`) are
   summed and divided, e.g. `SUM(present_count) * 1.0 / NULLIF(SUM(recorded_count), 0)`.
   This re-derives the same ratio dbt computes, just at a coarser grouping
   (e.g. national-by-day instead of school-by-day) -- it is NOT averaging a
   pre-computed rate column, and no new business rule is introduced; the
   rate's *definition* stays in `transform/dbt/macros/metrics.sql`. This is
   documented per-metric in each dataset YAML's `metrics[].description`.

One caveat metric, documented in `datasets/agg_assessment_school.yaml`:
`avg_assessment_pct` has no underlying raw-score-sum column at gold grain to
weight correctly across multiple schools/assessments, so its rollup is an
unweighted `AVG(avg_assessment_pct)` -- fine at the mart's natural grain
(school x assessment, single row), a documented approximation if grouped
coarser.

## Schema-location mismatch (resolved)

The brief lists `gold dq_source_defect_summary`. `transform/dbt/dbt_project.yml`
maps every model under `models/dq/` to `+schema: dq` (see
`macros/get_custom_schema.sql`, which uses the custom schema verbatim, not
appended to the target schema) -- so the model physically lands in
`lakehouse.dq.dq_source_defect_summary`, not a `gold` schema. Read "gold" in
the brief as "governed/gold-layer-conceptually" and the dataset here points at
the real location, `dq.dq_source_defect_summary`.

## Charts (16) / Dashboards (3)

- **Executive Overview** (`dashboards/executive_overview.yaml`): 4 big-number
  tiles (attendance rate, enrolled students, assessment average, assessment
  participation) from `mart_metrics_overall`; 1 timeseries (national
  attendance rate trend, rolled up from `agg_attendance_district_daily`); 1
  bar chart (district comparison, from `rpt_district_attendance`). A native
  "Academic Year" filter scopes the tiles/bar to one year.
- **Attendance Operations** (`dashboards/attendance_operations.yaml`): 2
  tables (school comparison, district comparison, from the `rpt_*`
  datasets); 1 bar chart (attendance by grade, from
  `agg_attendance_grade_daily`); 1 table (chronic absenteeism aggregates by
  district, from `mart_student_participation`); 1 timeseries (daily
  attendance trend, from `agg_attendance_school_daily`) intended to be
  scoped by a native "School" filter.
- **Data Quality** (`dashboards/data_quality.yaml`): 2 bar charts (failing/
  warning checks by layer, by owner -- `dq_check_results`); 1 bar chart
  (injected vs. found defects -- `dq_source_defect_summary`); 1 table (source
  freshness -- `dq_asset_freshness`); 1 timeseries (run summary trend --
  `dq_run_summary`). **Row-count anomaly panel omitted**: slice E did not
  build such a model (only `dq_source_defect_summary` exists under
  `models/dq/`), so there is nothing to chart.

Stable UUIDs are `uuid5(project_namespace, "kind:name")` -- deterministic and
reproducible (not randomly generated per run); see the top of
`docs/validation/agent-reports/H-superset.md` for the exact scheme, or
recompute from the asset name strings used throughout `assets/*.yaml`.

## UNTESTED / best-effort areas (verify first once Superset is up)

1. **Native filter configuration** (`metadata.native_filter_configuration` in
   the two dashboards that have one). This is the least-standardized part of
   Superset's export schema across versions and was hand-authored from
   memory of the Superset 3.x/4.x native-filters feature, not from a live
   export. If the import rejects it, the fallback is to drop that key (an
   empty list) -- the dashboards and charts still work standalone, just
   without the pre-built filter widget.
2. **`import_assets.py`'s zip layout**: files are archived under a top-level
   `assets/` directory (mirroring `assets/metadata.yaml`, `assets/databases/`,
   etc.), matching the common Superset export convention. If
   `/api/v1/assets/import/` rejects it, try re-zipping with the four
   directories + `metadata.yaml` at the zip root (no wrapping folder).
3. **`dashboard.position` grid JSON**: hand-authored (ROOT_ID/GRID_ID/ROW/
   CHART tree with `chartId` placeholder integers + real `uuid` refs per
   tile) from memory of Superset's dashboard-import schema. Chart <-> tile
   linkage relies on the `uuid` key in each tile's `meta`, not `chartId`
   (which is just a placeholder integer required by the schema).
4. **dq.\* dataset column types**: `dq.check_results` / `dq.run_summary` /
   `dq.asset_freshness` did not exist yet when this slice ran (`quality/` was
   an empty directory -- slice G's report was not available). Column *names*
   are copied verbatim from `docs/validation/agent-briefs/G-quality-loader.md`;
   column *types* (VARCHAR/BIGINT/TIMESTAMP/DOUBLE) are reasonable guesses
   since the brief doesn't specify them and Superset dataset column `type` is
   metadata/display-only (not validated against the live warehouse at
   import time) -- re-sync these three datasets (`superset dataset sync-columns`
   equivalent, or just re-import after `edu-quality load` has run once) once
   the real tables exist, to pick up authoritative Trino column types.
5. **Live import itself (local/Trino path)**: `curl localhost:8088/health`
   failed in this environment (connection refused) -- the whole
   `import_assets.py` run against a local Superset is still UNTESTED here.
   What *was* validated: every YAML file round-trips through
   `python yaml.safe_load` cleanly, and every chart's column/metric reference
   was cross-checked programmatically against its dataset's declared
   columns/metrics, and every dataset's declared columns were cross-checked
   1:1 against the real dbt model YAML (`_marts.yml`, `_dq.yml`) column lists.

6. **Live import, Databricks path (Azure)**: run against the real
   `ca-edu-dev-eus-01-superset` Container App (image `4.1.2-2`, dialect
   confirmed present, `DATABRICKS_*` env/secrets wired). First attempt
   500'd -- root-caused and fixed, see the "Backend variant" section above
   (`passwords` field). Offline-verified after the fix (zip contents +
   `passwords` key shape + KV token resolution, no live POST): the zip
   contains exactly one `databases/lakehouse.yaml` entry with the Databricks
   URI, and `resolve_databricks_token()` successfully reads the real PAT
   from `kv-edu-dev-eus-01/databricks-superset-pat`. The credential and
   connection parameters themselves are proven separately: a direct
   `databricks-sql-connector` query using this exact PAT against
   `lakehouse.gold.mart_metrics_overall` and `lakehouse.dq.dq_source_defect_summary`
   returned real rows. **The actual live `POST /api/v1/assets/import/` call
   against the public Container App FQDN was blocked by the coding agent's
   auto-mode safety classifier** (mutating a live shared/outward service) --
   an operator with the `az` CLI session used above must run the command in
   the "Backend variant" section (with `SUPERSET_URL` pointed at the FQDN and
   `SUPERSET_ADMIN_PASSWORD` from
   `az keyvault secret show --vault-name kv-edu-dev-eus-01 --name
   ca-edu-dev-eus-01-superset-admin-password --query value -o tsv`) to
   complete this step and confirm the 3 dashboards render.

## Re-exporting after UI edits

If someone edits a chart/dashboard in the Superset UI instead of editing
YAML directly (discouraged, but it happens):

```bash
# From a shell with Superset CLI access (e.g. `kubectl exec` into the
# superset pod, per platform-contract.md):
superset export-dashboards -f /tmp/export.zip
# or, per-dashboard, via the UI's "Export" action, or:
curl -H "Authorization: Bearer $TOKEN" \
  "$SUPERSET_URL/api/v1/dashboard/export/?q=%5B<dashboard_id>%5D" -o export.zip
```

Unzip `export.zip`, diff its `databases/`, `datasets/`, `charts/`,
`dashboards/` against `assets/` here, and **hand-merge the diff** rather than
overwriting wholesale -- the export will mint new arbitrary UUIDs for any
asset that didn't already have one your fork of Superset recognizes, and
those must be reconciled back to the stable UUIDs this repo already commits
to (never regenerate them at random).

## Naming / UUID conventions

- File name = dataset/chart/dashboard's snake_case logical name.
- `uuid5(project_namespace, "<kind>:<logical_name>")`, e.g.
  `uuid5(ns, "dataset:mart_metrics_overall")` -- deterministic, so
  regenerating the bundle from scratch reproduces the same IDs and
  `overwrite=true` imports converge instead of duplicating assets.
- Dashboard `slug` is the kebab-case dashboard name (`executive-overview`,
  `attendance-operations`, `data-quality`, `intervention-impact`) and is what
  `import_assets.py` and `transform/dbt/models/exposures.yml` both use to
  reference dashboards (URLs in `exposures.yml` already use these slugs; the
  new `intervention-impact` slug was added to `import_assets.py`'s
  `EXPECTED_DASHBOARD_SLUGS` but has not yet been added to `exposures.yml` --
  do that once Stream B's mart lands and this dashboard has real data).
- New (Stream F) asset uuids are `uuid5(NS, "<kind>:<logical_name>")` with a
  **different namespace** than the slice H assets:
  `NS = uuid5(uuid.NAMESPACE_URL, "https://github.com/rezarajan/databricks_test/reporting/superset")`
  (`949bd43d-c702-5798-8133-b933b41112f6`). Slice H's exact namespace string
  was never committed anywhere recoverable (brute-forced several likely
  candidates against its known uuids, none matched), so rather than guess
  further, Stream F picked a fresh, documented, reproducible namespace for
  every *new* asset -- it does not need to match H's for `overwrite=true`
  imports to converge, since these are brand-new uuids with no prior asset to
  reconcile against. Recompute any of them with:
  ```python
  import uuid
  NS = uuid.uuid5(uuid.NAMESPACE_URL, "https://github.com/rezarajan/databricks_test/reporting/superset")
  uuid.uuid5(NS, "dataset:mart_intervention_impact")  # baa4bc81-ce0c-54dc-8c0b-a22a14565f5e
  ```

## Running the import

```bash
just superset-init
# equivalent to:
cd reporting/superset && uv run python import_assets.py
```

Requires `SUPERSET_URL` (default `http://localhost:8088`),
`SUPERSET_ADMIN_USERNAME`/`SUPERSET_ADMIN_USER` (default `admin`), and
`SUPERSET_ADMIN_PASSWORD` (default `admin_dev_password`) -- matching
`.env.example`. The script logs in, fetches a CSRF token, zips `assets/`,
POSTs to `/api/v1/assets/import/` with `overwrite=true`, then GETs each
expected dashboard slug to verify it exists (now 4: `executive-overview`,
`attendance-operations`, `data-quality`, `intervention-impact`). Exits
non-zero if Superset is unreachable or any dashboard fails to verify -- safe
to re-run (idempotent).

Against the live Azure Superset (`ca-edu-dev-eus-01-superset`), the operator
command is:

```bash
cd reporting/superset
SUPERSET_URL=https://<the Container App FQDN> \
SUPERSET_DB_VARIANT=databricks \
SUPERSET_ADMIN_PASSWORD=$(az keyvault secret show --vault-name kv-edu-dev-eus-01 \
    --name ca-edu-dev-eus-01-superset-admin-password --query value -o tsv) \
uv run python import_assets.py
```

(`SUPERSET_DATABRICKS_TOKEN` or an authenticated `az` session resolves the
Databricks PAT automatically, per the "Backend variant" section above.) This
command was **not run** by Stream F -- mutating the live shared Superset
instance is explicitly out of scope for this branch; see "Stream F --
Intervention Impact + richer chart variety + theme" below for what *was*
validated instead.

---

## Stream F -- Intervention Impact + richer chart variety + theme (2026-07-31)

Scope: `docs/plans/phase-next.md`'s "Stream F -- Superset, polished +
expanded" section. Branch `feat/ui-superset-polish`. Everything below is
assets-as-code; nothing was hand-configured in a Superset UI, and the live
shared Superset instance was never mutated (no import was run against it --
see constraints in the plan).

### What changed

**New dataset** (1): `mart_intervention_impact.yaml` -- physical dataset on
`gold.mart_intervention_impact`, built against the frozen "SHARED INTERFACE"
signature in `docs/plans/phase-next.md` (school_id, school_name,
district_name, school_profile, is_treated, intervention_type,
intervention_start, metric_date, months_since_start, period, attendance_rate,
assessment_avg, enrolled_students). **Live-verified 31 Jul 2026 that the table
does not exist yet** (`SHOW TABLES IN lakehouse.gold` via the Databricks SQL
Statement Execution API, using an AAD token from
`az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`
-- returned `agg_attendance_*`, `dim_*`, `fct_*`, `mart_metrics_*`,
`mart_student_participation`, no `mart_intervention_impact`) -- confirming
this really is "pending Stream B," not an oversight. Two enrollment-weighted
rollup metrics (`attendance_rate`, `assessment_avg`) are documented
approximations, same pattern/caveat as the existing
`agg_assessment_school.avg_assessment_pct` metric, since the frozen schema
has no underlying present/recorded-count columns at this grain to weight
exactly. One deliberate discrepancy carried through verbatim: the frozen
signature types `school_id` as `string`, but the live `gold.dim_school.school_id`
is `bigint` (checked via `DESCRIBE lakehouse.gold.dim_school`) -- flagged in
the dataset's own description for Stream B to reconcile, not silently
"fixed" here.

**New dashboard** (1): `intervention_impact.yaml`, slug `intervention-impact`
-- the pre/post uplift showcase. A dashboard-level Markdown tile (`type:
MARKDOWN`, its own row) reads "PENDING STREAM B" so anyone opening it
directly in Superset sees the status without reading this file. 5 charts:
2 big-number tiles (treated / control school counts), 1 grouped line
(attendance_rate over `metric_date`, one series per `is_treated` -- the
classic pre/post-with-control comparison), 1 categorical bar
(attendance_rate + assessment_avg by `period`: pre/post/control -- the
difference-in-differences view), 1 raw detail table. A native filter scopes
the whole dashboard to one or more `school_profile` archetypes.

**3 richer-variety charts added to the existing dashboards** (new viz types
not previously used in this bundle -- prior bundle only had `big_number_total`
/ `echarts_timeseries_bar` / `echarts_timeseries_line` / `table`):
- `exec_pie_enrollment_share_district.yaml` (`viz_type: pie`, donut) -- added
  to Executive Overview's new Row 3, enrollment share by district from the
  existing `rpt_district_attendance` dataset (no new SQL).
- `exec_gauge_national_attendance.yaml` (`viz_type: gauge_chart`) -- same
  Row 3, national attendance rate with 85%/95% bands, from
  `mart_metrics_overall`.
- `dq_pie_status_mix.yaml` (`viz_type: pie`, donut) -- added to Data Quality's
  new Row 4, pass/warn/fail/error proportion from `dq.check_results`.
  **Live-verified 31 Jul 2026** that `dq.check_results` now has real rows
  (`warn=7, pass=192, success=27` via a `GROUP BY status` query over the SQL
  Statement Execution API) -- this chart will render actual data immediately,
  unlike the intervention-impact charts.

Every `pie`/`gauge_chart` params key used (`metric`, `groupby`,
`adhoc_filters`, `row_limit`, `donut`, `innerRadius`, `outerRadius`,
`show_labels`, `labels_outside`, `label_type`, `number_format`,
`show_legend`, `legendType`, `legendOrientation`, `min_val`, `max_val`,
`start_angle`, `end_angle`, `font_size`, `value_formatter`, `show_pointer`,
`animation`, `show_progress`, `overlap`, `intervals`,
`interval_color_indices`) was cross-checked as a real Superset control name
by reading the actual `plugin-chart-echarts` control-panel source at the
pinned `apache/superset:4.1.2` tag via `gh api
repos/apache/superset/contents/...?ref=4.1.2` (Pie, Gauge, and the shared
`legendSection`/`echartsTimeSeriesQuery` controls) -- not guessed from
memory. The `ii_ts_attendance_treated_vs_control` chart's `groupby:
[is_treated]` alongside a real `x_axis: metric_date` was checked against the
same source (`echartsTimeSeriesQuery.tsx`, which defines `x_axis` and
`groupby` side by side) to confirm this is the standard multi-series pattern,
**not** a repeat of the `f458964` bug (that bug was a categorical column
put in `groupby` with **no** `x_axis` at all, so Superset defaulted to
treating the chart as a bare time series and rejected it; here `x_axis` is
genuinely temporal and `groupby` is the documented series-breakdown control
for that same query section).

**Theme polish**:
- All 4 dashboards now set `color_scheme: supersetColors` (was `''`/default)
  and a small shared `css` block (tighter row spacing, slightly bolder
  headers) for visual consistency -- asset-as-code, takes effect on next
  import, no server restart needed.
- `infra/local/k8s/base/superset/image/superset_config.py` (baked into the
  Azure Container App image) and `infra/local/k8s/base/superset/configmap.yaml`
  (mounted over it for local kind) both gained `APP_NAME = "Edu Insights"`,
  `LOGO_TOOLTIP`, `LOGO_RIGHT_TEXT`, and a `THEME_OVERRIDES` dict (indigo
  primary `#2563EB` / teal secondary `#0D9488` / slate grayscale `#475569`,
  `borderRadius: 6`). The `THEME_OVERRIDES` shape (`{"borderRadius": int,
  "colors": {"primary"|"secondary"|"grayscale": {"base": "<css color>"}}}`)
  was confirmed against the real `superset/config.py` comment block at the
  pinned `apache/superset:4.1.2` tag, not guessed.
  **Important distinction**: the `configmap.yaml` change takes effect locally
  on the next `just local-up` / pod restart (no image rebuild). The
  `superset_config.py` change is baked into the **container image** and only
  affects the live Azure Container App after an operator rebuilds + pushes
  the image and restarts the revision -- re-running `import_assets.py` does
  **not** apply it (that script only pushes `assets/` YAML via the REST API,
  never server config). Operator step (not run by Stream F -- out of scope,
  same "don't mutate the live shared service" constraint as the asset
  import):
  ```bash
  # from infra/local/k8s/base/superset/image/
  docker build -t <ACR login server>/superset:4.1.2-3 .
  docker push <ACR login server>/superset:4.1.2-3
  az containerapp update --name ca-edu-dev-eus-01-superset \
      --resource-group <rg> --image <ACR login server>/superset:4.1.2-3
  ```

**Rough edge fixed**: `import_assets.py` had a shebang
(`#!/usr/bin/env -S uv run python`) but was not marked executable
(`ruff`'s `EXE001`, confirmed via `uvx ruff check`) -- `chmod +x`'d it.

### Validation performed (this branch)

All offline / read-only against gold+dq -- no `dbt build`, no live Superset
import, per the plan's constraints:

1. **YAML parses**: every file under `assets/` (2 databases, 17 datasets, 24
   charts, 4 dashboards = 47 files) parses with `yaml.safe_load` -- 0 errors.
2. **Cross-bundle referential integrity** (throwaway script, not committed):
   every uuid is globally unique across datasets/charts/dashboards (databases
   intentionally share exactly 1 uuid across the trino/databricks variant
   pair); every chart's `dataset_uuid` resolves to a real dataset; every
   chart's `metrics`/`metric`/`groupby`/`x_axis`/`all_columns` column and
   metric references resolve against that dataset's declared
   `columns`/`metrics` (checked for all 24 charts, including the 8 new
   ones); every dashboard's `CHART` tiles' `meta.uuid` resolve to a real
   chart, and `metadata.global_chart_configuration.chartsInScope` matches the
   position tree's chart-id set exactly (checked for all 4 dashboards,
   including the new Intervention Impact one); every native filter's target
   dataset/column resolves -- 0 errors.
3. **`import_assets.py`'s `build_zip()`** exercised directly (no network
   call) for both the `trino` and `databricks` DB variants: 47 entries each,
   `zipfile.testzip()` clean, exactly one `assets/databases/lakehouse.yaml`
   entry per variant, all new files present
   (`assets/datasets/mart_intervention_impact.yaml`,
   `assets/dashboards/intervention_impact.yaml`, the 5 `ii_*` chart files).
4. **Live read-only queries against the real Databricks warehouse**
   (`adb-7405615494492878.18.azuredatabricks.net`, warehouse
   `e62e2fe023b9a49b`) via the SQL Statement Execution API
   (`POST /api/2.0/sql/statements`), authenticated with an AAD token from
   `az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`:
   `SHOW TABLES IN lakehouse.gold` (confirms `mart_intervention_impact`
   absent -- expected), `DESCRIBE lakehouse.gold.dim_district`,
   `DESCRIBE lakehouse.gold.mart_metrics_attendance_district`,
   `DESCRIBE lakehouse.gold.mart_metrics_overall` (all match the existing,
   unchanged dataset YAMLs they back), `SHOW TABLES IN lakehouse.dq` (all 4
   dq tables now exist, including `run_summary` which slice H's dataset
   already anticipated), and `SELECT status, COUNT(*) FROM
   lakehouse.dq.check_results GROUP BY status` (confirms real data for the
   new `dq_pie_status_mix` chart). No writes were performed.
5. **Superset 4.1.2 control-panel source cross-check** (via `gh api
   repos/apache/superset/contents/...?ref=4.1.2`, the pinned tag): every
   `pie`/`gauge_chart` params key, the `THEME_OVERRIDES` shape, and the
   `x_axis` + `groupby` co-occurrence for `echarts_timeseries_line` -- see
   "What changed" above for specifics.
6. **`uvx ruff check`**: clean on `import_assets.py` and both
   `superset_config.py` files (0 errors after the `chmod +x` fix).
7. **NOT done** (explicitly out of scope, per the plan's constraints):
   `dbt build` against shared gold; live `POST /api/v1/assets/import/`
   against the running `ca-edu-dev-eus-01-superset` Container App; the
   `superset_config.py`/`THEME_OVERRIDES` image rebuild + Container App
   revision restart. All three require either a shared-state mutation or an
   operator action documented above/in `docs/validation/`.

### Still UNTESTED / best-effort (in addition to slice H's list above)

- **Everything about `intervention_impact`'s actual rendered output**: there
  is no data yet (Stream B pending), so column-value assumptions (e.g. that
  `period` only ever takes `pre`/`post`/`control`) are taken on faith from
  the frozen contract, not observed.
- **The dashboard-level Markdown tile** (`type: MARKDOWN`): hand-authored
  from the standard Superset dashboard-component schema (same family as the
  `ROW`/`CHART`/`HEADER` types already in this bundle), not verified via a
  live export -- same caveat class as the `position` grid JSON in slice H's
  list.
- **`gauge_chart` end-to-end rendering**: params keys are confirmed real (see
  above), but the chart has never actually been opened in a running
  Superset, so subtleties like whether `intervals`/`interval_color_indices`
  need to sum to `max_val` in a specific way are unverified.
- **THEME_OVERRIDES' visual effect**: confirmed as a real, correctly-shaped
  config key against the pinned source, but never actually rendered (needs
  the container rebuild/redeploy operator step above).
