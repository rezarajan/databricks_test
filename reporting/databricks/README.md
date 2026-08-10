# Databricks AI/BI (Lakeview) dashboards

This is the platform's BI layer: 11 native Databricks AI/BI (Lakeview)
dashboards, provisioned entirely via `databricks_dashboard` resources
(`infra/azure/envs/dev/databricks_dashboards.tf`). There is no separate BI
runtime to deploy, no app metadata database, no login system to operate —
Lakeview dashboards run on the same Databricks SQL warehouse as everything
else and inherit Unity Catalog's access control directly (see "Access
model" below).

**Provenance (history, ADR-0011):** the first 10 of these were originally
authored as a hand-folded SQL port of a Lightdash dashboard suite, one of
several BI tools evaluated in an earlier bake-off (Lightdash, Superset,
Briefer, a bespoke Next.js app). That bake-off concluded 2026-08-06 in
Lakeview's favor; the other tools and their code were destroyed and removed
from the repo. The formula-fidelity notes below (SUM-based ratios vs. AVG
of a pre-computed rate, etc.) describe how each dataset's SQL derives from
the governed dbt metric definitions — that provenance no longer matters
operationally, but explains why the SQL is shaped the way it is.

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
    school-access-map.serialized.json
  README.md            <- this file
```

Each `<slug>.serialized.json` is a complete Lakeview `serialized_dashboard`
document: a `datasets` array (one dataset per tile, each a `displayName` +
plain-SQL `queryLines` against `lakehouse.gold.*` / `lakehouse.dq.*`) and a
single `pages[0].layout[]` array of widgets (`counter` / `table` / `bar` /
`line` / `scatter` / `symbol-map` / `filter-*` / `text`) that reference
those datasets.

## How dataset SQL encodes the governed metric definitions

Every dataset's SQL is written by hand directly against dbt model columns
and `meta.metrics` definitions (`transform/dbt/models/marts/_marts.yml`,
`models/dq/_dq.yml`, `models/rt/_rt.yml`) — Lakeview has no semantic layer,
so a dataset is just a named SQL query, and each query follows the exact
formula dbt's YAML documents for that metric:

* **`*_headline` metrics** (e.g. `attendance_rate_headline`) are MAX
  pass-through aliases at a grain that is already one row per group in dbt
  (`type: max` in `meta.metrics`) — written as a plain column reference or
  `MAX(col)` grouped the same way, never re-averaged.
* **SUM-based ratio metrics** (e.g. `attendance_rate_pct` on the `agg_*`
  aggregates, `chronic_absenteeism_rate_pct`, `national_capture_rate`) are
  written as `SUM(numerator) / NULLIF(SUM(denominator), 0)`, never an
  `AVG()` of a pre-computed rate column — the anti-pattern the dbt YAML in
  `transform/dbt/models/marts/_marts.yml` explicitly calls out and avoids.
* **`count_distinct` / `count`-with-filter metrics** (e.g.
  `enrolled_students`, `treated_school_count`, `student_count`,
  `high_risk_student_count`) are written as `COUNT(DISTINCT col)` /
  `COUNT(*) FILTER (WHERE ...)`.
* **`average`-type metrics on mart_intervention_impact /
  mart_student_watchlist / agg_assessment_school** (e.g. `avg_attendance_rate`,
  `avg_assessment_pct_unweighted`) are written as `AVG()` — correct at
  those marts' documented grain, with the same unweighted-average caveat the
  dbt YAML calls out.
* **Explicit dbt `meta.joins`** (e.g. a chart selecting
  `dim_district_district_name` or `dim_school_school_name`) are written as
  an explicit SQL `JOIN` to `dim_district` / `dim_school`. Conversely,
  datasets that use a mart's OWN denormalized name column (e.g.
  `mart_metrics_attendance_school_school_name` — no `dim_school` prefix)
  query the mart directly, no join — this matters for RLS: the mart
  carries its own Unity Catalog row filter, so querying it directly is
  what makes the row filter apply without an extra join to reason about.
* **Latest-academic-year filters**: every dataset that needs "current
  year" uses `WHERE academic_year = (SELECT MAX(academic_year) FROM <same
  table>)` — a dynamic subquery, not a hardcoded year, so dashboards stay
  correct as new academic years land.
* **`rpt_dq_*` pass-through views**: the Data Quality dashboard queries
  `lakehouse.dq.rpt_dq_check_results` / `rpt_dq_run_summary` /
  `rpt_dq_asset_freshness` directly — thin `SELECT *` dbt models that exist
  because dq's raw sources (`dq.check_results`, `dq.run_summary`,
  `dq.asset_freshness`) aren't dbt models themselves
  (`transform/dbt/models/dq/_dq_sources.yml`).
* **`rt_*` real-time views** (Live Operations dashboard): Lakebase-CDF-fed
  views (`transform/dbt/models/rt/*.sql`), only enabled on the
  `databricks` target and landing in `gold` per `dbt_project.yml`.
  `gold.rt_attendance_today` / `gold.rt_enrollment_changes_today` are live
  in every environment this dashboard suite is deployed to.

Every tile count below was verified by counting `pages[0].layout` entries
in each `.serialized.json` file.

| Dashboard | Lakeview file | Tiles |
|---|---|---|
| Executive | `executive.serialized.json` | 6 (1 text + 4 counters + 1 bar) |
| Attendance Operations | `attendance-operations.serialized.json` | 4 |
| Data Quality | `data-quality.serialized.json` | 4 |
| District Operations | `district-operations.serialized.json` | 5 (1 text + 4) |
| School Deep-Dive | `school-deep-dive.serialized.json` | 4 |
| Intervention Impact | `intervention-impact.serialized.json` | 5 (1 text + 4) |
| Gender Equity | `gender-equity.serialized.json` | 4 |
| School Performance League | `performance-league.serialized.json` | 3 |
| Student Watchlist | `student-watchlist.serialized.json` | 3 |
| Live Operations | `live-operations.serialized.json` | 4 (1 text + 3) |
| School Access Map | `school-access-map.serialized.json` | 9 (1 text + 2 filters + 3 counters + 1 symbol map + 1 bar + 1 table) |

## Widget-type reference

| Lakeview `spec.widgetType` | Used for |
|---|---|
| `counter` | Big-number KPI tiles |
| `table` | Tabular/leaderboard tiles |
| `line` | Trend charts |
| `bar` | Grouped/comparison bars (e.g. F/M or failed/warned, multi-series via an array of `encodings.y`) |
| `scatter` | Rank-vs-profile scatter (Performance League) |
| `symbol-map` | Geo layer (School Access Map only — schools, H3 density, proposed sites) |
| `filter-multi-select` / `filter-single-select` | Dashboard filters (School Access Map: district, academic year) |
| `text` (`widget.textbox_spec`, no `queries`/`spec`) | Markdown/context tiles |

The Performance League scatter (`league-scatter-rank-vs-profile`) is a
single-series scatter (`composite_score` x `national_rank`) — a
deliberate simplification, not a color-encoding gap; Lakeview supports a
`school_profile` color encoding cleanly if that's ever wanted.

## Access model — provable per-viewer scoping

Every `databricks_dashboard` resource sets `embed_credentials = false`
(`infra/azure/envs/dev/databricks_dashboards.tf`). That is the whole
enforcement mechanism: with viewer credentials, every dataset query in a
dashboard runs as the *viewing* user's own identity, so the same Unity
Catalog row filters that scope `edu-district-supervisors` / `edu-principals`
everywhere else (`macros/row_filters.sql`, keyed off the `gold.access_scope`
seed) apply automatically here too — no dashboard-level filter, no
per-persona dashboard variant. If `embed_credentials` were `true`, every
query would instead run as the dashboard's owner and every viewer would see
the SAME (unfiltered) rows, which would defeat the platform's provable
access-model story (`docs/validation/access-model.md`).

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

## How to add another dashboard

Drop `reporting/databricks/dashboards/<new-slug>.serialized.json` next to
the existing 11 (same `datasets` + `pages[0].layout[]` shape as any file
here) and run `tofu plan`/`apply` — the `fileset()` `for_each` in
`databricks_dashboards.tf` picks it up with zero Terraform changes.

## Validation performed

* `tofu fmt -check -recursive` from `infra/azure/` — clean.
* `tofu init -backend=false && tofu validate` from `infra/azure/envs/dev` —
  `Success! The configuration is valid.`
* Every `dashboards/*.serialized.json` file parses as valid JSON
  (`python3 -m json.load` per file).
* Every dataset SQL was hand-checked against the dbt column lists in
  `transform/dbt/models/marts/_marts.yml`, `models/dq/_dq.yml`, and
  `models/rt/_rt.yml` — no invented columns.
* `tofu plan`/`apply` were NOT run in this environment (no Azure/Databricks
  credentials available here, per repo convention — the orchestrator
  applies).
