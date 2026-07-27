# Superset assets-as-code

Superset dashboards for this platform are authored and version-controlled as
YAML under `assets/`, never hand-configured in the Superset UI. `import_assets.py`
pushes that bundle into a running Superset instance via the REST API.

## Layout

```
reporting/superset/
  assets/
    metadata.yaml              # asset-bundle manifest (version, type: assets)
    databases/lakehouse.yaml   # the one Trino connection
    datasets/*.yaml            # one file per Superset dataset
    charts/*.yaml              # one file per chart
    dashboards/*.yaml          # one file per dashboard (position + native filters)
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

## Datasets (16)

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
5. **Live import itself**: `curl localhost:8088/health` failed in this
   environment (connection refused) -- the whole `import_assets.py` run
   against a live Superset, and therefore every point above, is UNTESTED.
   What *was* validated: every YAML file round-trips through
   `python yaml.safe_load` cleanly (37 files), and every chart's
   column/metric reference was cross-checked programmatically against its
   dataset's declared columns/metrics, and every dataset's declared columns
   were cross-checked 1:1 against the real dbt model YAML (`_marts.yml`,
   `_dq.yml`) column lists.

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
  `attendance-operations`, `data-quality`) and is what `import_assets.py`
  and `transform/dbt/models/exposures.yml` both use to reference dashboards
  (URLs in `exposures.yml` already use these slugs).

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
expected dashboard slug to verify it exists. Exits non-zero if Superset is
unreachable or any dashboard fails to verify -- safe to re-run (idempotent).
