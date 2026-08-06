# Databricks AI/BI (Lakeview) dashboards

Fully-IaC mirror of the 10 Lightdash dashboards
(`reporting/lightdash/lightdash/dashboards/*.yml`) as native Databricks AI/BI
(Lakeview) dashboards, provisioned via `databricks_dashboard` resources
(`infra/azure/envs/dev/databricks_dashboards.tf`). This is a bake-off
sibling of Lightdash/Superset/Briefer, not a replacement — see
`docs/analytics-catalog.md` for how the four viz layers relate.

## Layout

```
reporting/databricks/
  dashboards/
    executive.serialized.json
    attendance-operations.serialized.json
    data-quality.serialized.json
    district-operations.serialized.json
    school-deep-dive.serialized.json
    intervention-impact.serialized.json
    gender-equity.serialized.json
    performance-league.serialized.json
    student-watchlist.serialized.json
    live-operations.serialized.json
  README.md            <- this file
```

Each `<slug>.serialized.json` is a complete Lakeview `serialized_dashboard`
document: a `datasets` array (one dataset per tile, each a `displayName` +
plain-SQL `queryLines` against `lakehouse.gold.*` / `lakehouse.dq.*`) and a
single `pages[0].layout[]` array of widgets (`counter` / `table` / `bar` /
`line` / `scatter` / `text`) that reference those datasets.

## How the mirroring works

Lightdash builds its charts by pointing `meta.dimension` / `meta.metrics` /
`meta.joins` YAML at dbt model columns (`transform/dbt/models/marts/_marts.yml`,
`models/dq/_dq.yml`, `models/rt/_rt.yml`) and letting its query engine
generate SQL from a `metricQuery` (dimensions + metrics + filters + sorts +
limit). Lakeview dashboards have no such semantic layer — a dataset is just a
named SQL query — so each Lightdash chart's `metricQuery` was folded by hand
into one explicit `SELECT` against the same governed gold/dq tables, using
the SAME formulas the dbt YAML documents:

* **`*_headline` metrics** (e.g. `attendance_rate_headline`) are MAX
  pass-through aliases at a grain that is already one row per group in dbt
  (`type: max` in `meta.metrics`) — mirrored as a plain column reference or
  `MAX(col)` grouped the same way, never re-averaged.
* **SUM-based ratio metrics** (e.g. `attendance_rate_pct` on the `agg_*`
  aggregates, `chronic_absenteeism_rate_pct`, `national_capture_rate`) are
  mirrored as `SUM(numerator) / NULLIF(SUM(denominator), 0)`, never an
  `AVG()` of a pre-computed rate column — the exact anti-pattern documented
  (and avoided) throughout `reporting/superset/README.md` and
  `transform/dbt/models/marts/_marts.yml`.
* **`count_distinct` / `count`-with-filter metrics** (e.g.
  `enrolled_students`, `treated_school_count`, `student_count`,
  `high_risk_student_count`) are mirrored as `COUNT(DISTINCT col)` /
  `COUNT(*) FILTER (WHERE ...)`.
* **`average`-type metrics on mart_intervention_impact /
  mart_student_watchlist / agg_assessment_school** (e.g. `avg_attendance_rate`,
  `avg_assessment_pct_unweighted`) are mirrored as `AVG()` — correct at
  those marts' documented grain, with the same unweighted-average caveat the
  dbt YAML calls out.
* **Explicit dbt `meta.joins`** used by a Lightdash chart (e.g.
  `exec-bar-district-comparison` selecting `dim_district_district_name`,
  `ops-table-school-comparison` selecting `dim_school_school_name`) are
  mirrored as an explicit SQL `JOIN` to `dim_district` / `dim_school`.
  Conversely, charts that used a mart's OWN denormalized name column (e.g.
  `district-ops-table-school-leaderboard`'s
  `mart_metrics_attendance_school_school_name` — no `dim_school` prefix) are
  mirrored WITHOUT a join, straight off the mart — this matters for RLS:
  the mart carries its own Unity Catalog row filter, and querying it
  directly (not through a join) is what the Lightdash chart's own
  description documents as "no extra join needed."
* **Latest-academic-year filters**: every Lightdash chart that hardcoded
  `academic_year = '2026'` is mirrored with
  `WHERE academic_year = (SELECT MAX(academic_year) FROM <same table>)` —
  a dynamic subquery, not a hardcoded year, so the dashboards stay correct
  as new academic years land.
* **`rpt_dq_*` pass-through views**: Lightdash needed thin `SELECT *` dbt
  models over `dq.check_results` / `dq.run_summary` / `dq.asset_freshness`
  because it only builds explores from dbt MODELS, not raw sources
  (see `transform/dbt/models/dq/_dq_sources.yml`). Lakeview datasets are
  free-form SQL, so the Data Quality dashboard here queries those same
  `rpt_dq_*` views directly (`lakehouse.dq.rpt_dq_check_results` etc.) —
  same governed columns, no extra indirection needed on this side.
* **`rt_*` real-time views** (Live Operations dashboard): these are
  Databricks-only Lakebase CDF views (`transform/dbt/models/rt/*.sql`,
  `config(enabled=target.type == 'databricks')`, landing in `gold` per
  `dbt_project.yml`). Lightdash's README notes they render empty on its
  local/Trino connection "by design" — that caveat does not apply here:
  Lakeview dashboards only ever run on Databricks SQL warehouses, so
  `gold.rt_attendance_today` / `gold.rt_enrollment_changes_today` are live
  in every environment this dashboard suite is deployed to.

One deliberate content update: the Lightdash `intervention-impact` dashboard
carries a "STUB DATA (0 rows), pending Stream B" markdown tile because it was
authored before `gold.mart_intervention_impact` had real join logic. That
mart has been live with real data since the 2026-08-06 demo-readiness pass
(`transform/dbt/models/marts/mart_intervention_impact.sql` has no `where 1=0`
stub clause), so this dashboard's text tile was rewritten to describe the
live diff-in-differences view instead of copying the now-stale "pending"
copy verbatim.

Every tile count matches its Lightdash counterpart exactly (verified by
counting `pages[0].layout` entries against each dashboard's tile list) — see
the mapping table below.

| Dashboard | Lightdash slug | Lakeview file | Tiles |
|---|---|---|---|
| Executive | `executive` | `executive.serialized.json` | 6 (1 text + 4 counters + 1 bar) |
| Attendance Operations | `attendance-operations` | `attendance-operations.serialized.json` | 4 |
| Data Quality | `data-quality` | `data-quality.serialized.json` | 4 |
| District Operations | `district-operations` | `district-operations.serialized.json` | 5 (1 text + 4) |
| School Deep-Dive | `school-deep-dive` | `school-deep-dive.serialized.json` | 4 |
| Intervention Impact | `intervention-impact` | `intervention-impact.serialized.json` | 5 (1 text + 4) |
| Gender Equity | `gender-equity` | `gender-equity.serialized.json` | 4 |
| School Performance League | `performance-league` | `performance-league.serialized.json` | 3 |
| Student Watchlist | `student-watchlist` | `student-watchlist.serialized.json` | 3 |
| Live Operations | `live-operations` | `live-operations.serialized.json` | 4 (1 text + 3) |

## Chart-type mapping

| Lightdash `chartConfig.type` | Lakeview `spec.widgetType` |
|---|---|
| `big_number` | `counter` |
| `table` | `table` |
| `cartesian` (line series) | `line` |
| `cartesian` (bar series, incl. grouped 2-series bars like F/M or failed/warned) | `bar` (multi-series via an array of `encodings.y`) |
| `cartesian` (scatter series) | `scatter` |
| `markdown` tile | `text` (`widget.textbox_spec`, no `queries`/`spec`) |

One intentional simplification carried over from Lightdash: the Performance
League scatter (`league-scatter-rank-vs-profile`) ships as a single-series
scatter (`composite_score` x `national_rank`), matching the Lightdash
chart's own documented simplification rather than adding a `school_profile`
color encoding — Lakeview supports that cleanly, but parity with the
Lightdash source of truth was kept instead of quietly diverging from it.

## Access model — provable per-viewer scoping

Every `databricks_dashboard` resource sets `embed_credentials = false`
(`infra/azure/envs/dev/databricks_dashboards.tf`). That is the whole
enforcement mechanism: with viewer credentials, every dataset query in a
dashboard runs as the *viewing* user's own identity, so the SAME Unity
Catalog row filters that scope `edu-district-supervisors` /
`edu-principals` on Lightdash and Superset (`macros/row_filters.sql`, keyed
off the `gold.access_scope` seed) apply automatically here too — no
dashboard-level filter, no per-persona dashboard variant. If
`embed_credentials` were `true`, every query would instead run as the
dashboard's owner and every viewer would see the SAME (unfiltered) rows,
which would defeat the platform's provable access-model story
(`docs/validation/access-model.md`).

`databricks_permissions.dashboard_readers` grants `CAN_READ` on every
dashboard to `edu-admins`, `edu-district-supervisors`, and `edu-principals`
(the same three persona groups `access_model.tf` grants `gold`/`dq` `SELECT`
to) — deliberately NOT `edu-public`, which only has `pub`-schema access and
has no business opening a dashboard built directly on `gold`/`dq` marts.

## Terraform wiring

`infra/azure/envs/dev/databricks_dashboards.tf`:

* `local.databricks_dashboards` = `for_each` over
  `fileset("${path.module}/../../../../reporting/databricks/dashboards", "*.serialized.json")`,
  keyed by the file's slug (filename minus `.serialized.json`).
* `databricks_directory.edu_dashboards` — creates `/Shared/edu-dashboards`,
  the `parent_path` every dashboard is filed under.
* `databricks_dashboard.this` (`for_each`) — `display_name` is
  `title(replace(slug, "-", " "))` (e.g. `district-operations` ->
  `District Operations`); `warehouse_id = module.databricks_sql.id`;
  `serialized_dashboard = file(...)` reads the JSON verbatim;
  `dataset_catalog = module.unity_catalog.catalog_name` (`"lakehouse"`,
  matching every SQL query's fully-qualified `lakehouse.gold.*` /
  `lakehouse.dq.*` references — the same catalog name the dbt profiles
  target).
* `databricks_permissions.dashboard_readers` (`for_each`) — one
  `CAN_READ` grant per persona group per dashboard, keyed off
  `local.persona_groups` from `access_model.tf` (same file/module scope,
  no cross-module wiring needed).

## How to add an 11th dashboard

Drop `reporting/databricks/dashboards/<new-slug>.serialized.json` next to
the existing 10 (same `datasets` + `pages[0].layout[]` shape as any file
here) and run `tofu plan`/`apply` — the `fileset()` `for_each` in
`databricks_dashboards.tf` picks it up with zero Terraform changes. This is
exactly how the planned geo/map dashboard (a separate workstream) is
expected to land.

## Validation performed

* `tofu fmt -check -recursive` from `infra/azure/` — clean.
* `tofu init -backend=false && tofu validate` from `infra/azure/envs/dev` —
  `Success! The configuration is valid.`
* Every `dashboards/*.serialized.json` file parses as valid JSON
  (`python3 -m json.load` per file).
* Every dataset SQL was hand-checked against the dbt column lists in
  `transform/dbt/models/marts/_marts.yml`, `models/dq/_dq.yml`, and
  `models/rt/_rt.yml` — no invented columns, joins mirrored (or
  deliberately omitted) per the Lightdash chart's own `metricQuery`.
* `tofu plan`/`apply` were NOT run (no Azure/Databricks credentials in this
  environment, per repo convention — the orchestrator applies).
