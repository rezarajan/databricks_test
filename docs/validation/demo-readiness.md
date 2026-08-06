# Demo readiness — live deployment evidence (2026-08-06)

End-to-end proof that the T&T education data platform is demo-ready on the
new architecture: **Lakebase (source) → Lakebase CDF (ingestion) → dbt on
Databricks SQL (transform + RLS) → Lightdash (BI, production candidate) +
Briefer (notebooks)**. All numbers below are from live runs.

## 1. Source of record — Lakebase

* Project `edu-sis-dev` (Postgres 17.10, autoscaling 0.5–2 CU, branch
  `main`, endpoint `primary`) — provisioned via tofu
  (`infra/azure/envs/dev/lakebase.tf`).
* Seeded via `just lakebase-seed` (`scripts/lakebase-datagen.sh`, OAuth DB
  credential from `/api/2.0/postgres/credentials`):
  **8 districts, 75 real T&T schools, 20,030 students, 35,846 enrollments,
  4,357,472 attendance events, 223,394 assessment results, 16 named
  interventions**, all 6 DQ defect classes injected. `REPLICA IDENTITY
  FULL` on all 11 tables.

## 2. Ingestion — Lakebase Change Data Feed

* CDF config `sis → lakehouse.bronze_lb` (tofu
  `databricks_postgres_cdf_config`; database RESOURCE id is
  `databricks-postgres` with hyphens).
* All 11 `lb_<table>_history` Delta tables landed; spot counts match the
  source exactly (4,357,472 attendance change rows, 20,030 students, 75
  schools, 16 interventions).
* Operational note: the feed scans tables at start — a `--drop` reseed
  while the feed runs leaves tables `SKIPPED`; recreate the cdf-config
  after (re)seeding (delete+create, it is immutable anyway).

## 3. Transform — dbt on Databricks (mode `lakebase_cdf`)

* `dbt build --target databricks --vars '{lakeflow_ingestion_mode:
  lakebase_cdf}'`: **PASS=377 WARN=7 ERROR=0 SKIP=0** (the 7 warns are the
  by-design DQ-surfacing tests: 30 dup student_codes, 50 dup attendance
  combos, 3 invalid statuses, orphan FKs, …).
* Suite includes: staging (latest-state reconstruction from the change
  feed incl. hard deletes), gold dims/facts/aggs, gender marts, school
  rankings, student watchlist, intervention directory + impact, `dq.*`,
  suppressed `pub.*` snapshots, `rt_*` live views, `access_scope` seed +
  row-filter UDFs + 11 filtered marts.

## 4. Governance — proven (see access-model.md)

Same query, four identities: admin 8 districts / supervisor exactly
Victoria / principal exactly QRC / public denied on gold+dq but reads
`pub.*` aggregates.

## 5. Real-time — proven

* `just lakebase-tick` added school day 2026-06-23: 15,240 attendance
  rows, 2 enrollments, 1 withdrawal, 3 student updates.
* `gold.rt_attendance_today` (a plain VIEW over the change feed — no
  pipeline run): `last_event_time` moved 04:41 → **05:19:09** and captured
  15,240 students for the new day **within ~1 minute** of the tick
  (CDF flush ~15 s + warehouse query).
* Design note: "today" = latest school day in the feed (not wall-clock
  `current_date()`), so the Live Operations wall is never empty on
  non-school days; a tick still lands in seconds.

## 6. BI — Lightdash (production candidate)

* Semantic layer redeployed (project `Education`,
  981ae021-44c6-44dc-a754-c37bba118fbc); content-as-code upload:
  **10 dashboards / 76 charts** (21 created + 55 updated this pass).
* Live `runQuery` checks: `mart_metrics_overall` (attendance 94.9% AY2026),
  `mart_school_rankings` sorted by national rank returns data; secondary
  rank-within-type top-8 = **8/8 prestige** (SJC S'Fdo, St. Mary's,
  Naparima, Bishop Anstey, Trinity Moka, …). Two `turnaround` primaries
  crack the national composite top ranks — the intervention-uplift story
  visible in the League dashboard.
* Gender: F 96.28% vs M 95.88% attendance (AY2026) — the seeded gap
  surfaces correctly.

## 7. Briefer

* Native `databrickssql` datasource "Lakehouse (Databricks SQL)" created
  via API, **ping → online**. Notebook/report content remains the
  documented manual click-path (`reporting/briefer/CLICKPATH.md`) —
  Briefer has no content import API (upstream issue #55).

## Known gaps / notes

* Local Trino (kind) OOMs on the 4.36M-row dedup at scale 1.0 — local
  verification ran at scale 0.15 (all green). Sizing note only; Azure path
  is the demo.
* Superset retained as reference; its existing dashboards read the same
  gold marts (not re-verified this pass).
* Lightdash `scatter` chart + `lessThanOrEqual` filter are best-effort
  (no round-trip against 1.58 exports).

## Databricks dashboard interactivity revision (2026-08-06)

User-reported: blank widgets on 6 mirrors + no cross-chart filtering. Root
cause (diagnosed against a genuine product-exported .lvdash.json): chart
widgets must use disaggregated:false with AGGREGATE field expressions;
table columns need the full display config (booleanValues as an array —
ours was null); markdown/text tiles use a different spec shape. All 11
dashboards rewritten to the exact product format, plus:
* District multi-select (field-based, bound to EVERY dataset per page via
  associativity queries) + Academic Year single-select (dataset parameter
  :academic_year, default 2026) — one click filters every chart; native
  click-to-cross-filter now works on the aggregated v3 charts.
* Per-widget descriptions (showDescription) with metric definitions.
* Polish: consistent filter/KPI/chart/table layout, color encodings
  (gender, period, risk band, school profile), value-sorted bars, legends.
Verified: 110/110 widget queries executed live with rows (0 failures,
0 zero-row, 0 all-null); JSON round-trips; applied via tofu (11 changed)
and published revisions confirmed to carry filters + aggregated queries +
descriptions (spot-checked Student Watchlist, District Operations, School
Access Map — 3 maps intact).

## dbt as a Databricks job (2026-08-06)

User ask: "how are the dbt tasks run? I don't see them in Databricks."
dbt had only ever run from the operator's shell. Now: Lakeflow job
`edu-dbt-build` (id 351833126605169, tofu: envs/dev/dbt_job.tf) — native
dbt task, serverless CLI compute (dbt-databricks==1.9.8 env), SQL on the
shared warehouse, project from the public Git mirror (integrate/viz-layer,
transform/dbt), daily 03:15 America/Port_of_Spain + on-demand, queued.
First-run findings fixed: (1) the task generates its own profiles.yml with
single target `databricks_cluster` — do NOT pass --target; (2) a committed
scripts/.venv (1,187 files) spammed copy errors into every run sandbox —
purged + gitignored. Second run: TERMINATED SUCCESS, PASS=420 WARN=7
ERROR=0 (dbt 1.10 adds NO-OP=11 for target-disabled models).

## Cross-filtering restructure (2026-08-06, final)

Product semantics (docs-confirmed): clicks cross-filter ONLY widgets on the
SAME dataset (bar/heatmap/pie/scatter emit). All 11 dashboards consolidated
onto shared row-level datasets with widget-level aggregation (executive: 1
dataset for all 10 widgets; watchlist: 1 dataset — click a risk band and
the student table follows; access map: unioned 3-layer geo dataset so the
district bar filters the combined map + counters). 12 emitters, each
sharing its dataset with >=2 widgets (statically asserted); 86/86 widget
queries executed live; published 16:39. Grain-mismatched charts (daily
trends, grade bar, directory/freshness tables) are filter-widget-bound and
say so in their descriptions. Bonus fix: intervention table now surfaces
assessment-bearing months first (assessments are termly — 21% of
school-months — a naive date sort led with an all-null run).
