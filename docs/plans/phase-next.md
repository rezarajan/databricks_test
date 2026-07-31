# Phase-Next plan — serverless ingestion, believable data, four BI front-ends

Author: orchestrator (plans). Builders: Sonnet 5 subagents, one per stream, each
in its own git worktree on its own branch, pushed to **both** remotes
(`origin` + `devops`). Status of the CDC teardown that precedes all of this:
`edu-sis-cdc` continuous job **PAUSED** + in-flight run cancelled (commit
`41a0e4c`) — DBU burn stopped, code kept as a selectable fallback.

## Global rules for every stream

1. **Branch + worktree isolation.** Work only in your assigned worktree. Create
   your branch (name given per stream), commit there, push to `origin` AND
   `devops`. Never commit to `main`.
2. **No parallel `tofu apply`.** All five streams share one Azure subscription
   and one OpenTofu state. Author + `tofu fmt` + `tofu validate` your IaC, but do
   **NOT** run `tofu apply` / `tofu destroy` against the shared state — live
   deploy is orchestrated centrally, per branch, to avoid state-lock and
   resource-name collisions. Python: `uv` + `ruff` clean. dbt: `dbt parse`/
   `dbt build --target databricks` must succeed for models you touch.
3. **Distinct resource names.** Each new UI deploys as its own Azure Container
   App so branches can coexist if deployed: `ca-edu-dev-eus-01-lightdash`,
   `-briefer`, `-dashapp`. Reuse the naming module.
4. **Secrets.** No plaintext credentials anywhere. Reuse the KV-backed secret
   pattern (`SQLALCHEMY_CUSTOM_PASSWORD_STORE` / KV secret refs). Demo shortcut:
   a KV-stored Databricks PAT is acceptable; every stream must leave a
   `PRODUCTION` note pointing at OAuth M2M (runner SP appId
   `333ec9ea-6c95-49e0-ad0e-336ba0f89819`).
5. **Contracts are law.** `platform/contracts/` is authoritative. If you must
   change a contract (Stream B does), update it deliberately AND update every
   dependent, and note it in your PR body.
6. **Evidence.** Record proof of what works under `docs/validation/` on your
   branch (validate output, screenshots/log excerpts, chart-data 200s).
7. **Report back** with: branch name, what deploys, exact `tofu`/deploy commands
   the operator must run, and anything you could NOT verify (and why).

## Target warehouse / data (shared by all UI streams)

- Databricks workspace `adb-7405615494492878.18.azuredatabricks.net`, serverless
  SQL warehouse `e62e2fe023b9a49b`, http_path
  `/sql/1.0/warehouses/e62e2fe023b9a49b`.
- Unity Catalog `lakehouse`; schemas `gold` (marts) and `dq` (quality).
- Existing gold marts (build core dashboards on these NOW):
  `mart_metrics_overall`, `mart_metrics_attendance_district`,
  `mart_metrics_attendance_school`, `mart_student_participation`,
  `agg_attendance_{district,school,grade}_daily`, `agg_assessment_school`,
  `dim_{student,school,class,district,date}`,
  `fct_{attendance,enrollment,assessment_result}`.
- Existing dq: `dq.check_results`, `dq.dq_source_defect_summary`,
  `dq.asset_freshness` (+ run summary).

## SHARED INTERFACE — the intervention-impact showcase (freeze this now)

Stream B (datagen + dbt) **produces** and Streams C–F (the four UIs) **consume**
one new gold mart. All five agree on this signature so they build in parallel:

`gold.mart_intervention_impact` — one row per (school, metric_date):
| column                  | type      | meaning                                              |
|-------------------------|-----------|------------------------------------------------------|
| `school_id`             | string    | FK dim_school                                        |
| `school_name`           | string    |                                                      |
| `district_name`         | string    |                                                      |
| `school_profile`        | string    | archetype: `thriving`/`steady`/`struggling`/`turnaround` |
| `is_treated`            | boolean   | did this school receive an intervention              |
| `intervention_type`     | string    | null for control schools                             |
| `intervention_start`    | date      | null for control schools                             |
| `metric_date`           | date      | monthly grain (first of month)                       |
| `months_since_start`    | int       | signed; negative = pre-intervention; null if control |
| `period`                | string    | `pre`/`post`/`control`                               |
| `attendance_rate`       | double    | 0–1, KPI #1                                          |
| `assessment_avg`        | double    | 0–100, KPI #2                                         |
| `enrolled_students`     | int       | context                                              |

This lets a UI draw the classic pre/post uplift (line per school with a marker
at `intervention_start`, or a difference-in-differences bar treated-vs-control)
**before** the data physically lands. If the mart isn't built yet on a UI
branch, stub the chart against this schema and label it "pending Stream B".

---

## Stream A — Lakeflow Connect query-based ingestion (item 1)  ·  `feat/ingestion-lakeflow-query`  ·  iac-engineer

**Objective.** Replace the always-on self-hosted CDC with the **GA Lakeflow
Connect query-based Postgres connector**: serverless, UC-governed, cursor-column
incremental. Keep the paused `edu-sis-cdc` job as a documented fallback.

**Approach.**
- Author IaC (in `infra/azure/envs/dev/lakeflow_ingestion.tf` + a module if it
  keeps env clean) for: a UC **connection** to the private Postgres, the
  **ingestion pipeline** (query-based; serverless), landing the SIS tables into
  the `bronze` schema. Reference Databricks docs for the exact resource
  types/args (`databricks_connection`, the Lakeflow ingestion pipeline
  resource). Cursor column = a monotonic `updated_at` (coordinate with Stream B:
  confirm/require `updated_at` on every source table; if a table lacks one, note
  it as a hard dependency on Stream B).
- **Serverless→private-Postgres connectivity** is the crux the old CDC comment
  flagged. Query-based serverless must reach the private PG; document the network
  path (NPIP / serverless egress / private endpoint) required and wire it, or if
  it needs a portal/account action, hand the operator the exact steps.
- **Bronze semantics.** Query-based lands **current-row state** keyed by PK with
  a watermark — NOT the r/c/u/d event log the CDC envelope defines. Decide and
  document: either (a) land to a distinct bronze table shape and adapt dbt
  staging to read current-state (preserving injected-defect fidelity — never
  "fix" data in bronze), or (b) map into the existing envelope where possible.
  Whatever you choose, `dbt build --target databricks` must still pass and the
  injected DQ defects must still surface via tests. Call out that query-based
  cannot capture hard deletes / intermediate states (the documented trade-off
  the user accepted for cost).

**Acceptance.** `tofu fmt` + `tofu validate` pass; a written runbook in
`docs/` with the exact apply + backfill sequence; dbt still green on the new
bronze; explicit trade-off + fallback (unpause CDC) documented. Do NOT apply.

---

## Stream B — Believable datagen: school profiles + interventions (item 3)  ·  `feat/datagen-profiles-interventions`  ·  data-engineer

**Objective.** Make the data tell a credible story: schools have **profiles**
(some chronically delinquent), some receive an **intervention** on a date, and
from that date their KPIs (attendance, assessment) show a **steady, believable
improvement** — while comparable untreated schools do not (so the dashboards can
prove impact, diff-in-differences style).

**Approach.**
- Deterministic/seeded (keep `detrand`). Assign each school a `school_profile`
  archetype (`thriving`/`steady`/`struggling`/`turnaround`) that shapes its
  baseline attendance/assessment level and volatility.
- Add an **`interventions`** source table (school_id, intervention_type,
  start_date, description) — treat a subset of `struggling` schools as `turnaround`
  (treated); leave matched `struggling` schools untreated as controls.
- Generate attendance/assessment **time series with realistic structure**:
  seasonality + noise + a **gradual post-intervention lift** (ramp over months,
  not a step) for treated schools only. Avoid cartoonish jumps — a believable
  slope with variance.
- **Contract + downstream.** Update `platform/contracts/source-schema.sql` (+
  cdc-envelope if the new table streams). Add dbt staging
  `stg_sis__interventions` + build **`gold.mart_intervention_impact`** to the
  frozen signature above. Keep injecting DQ defects (bronze fidelity rule).
- **Cursor column.** Ensure every source table (incl. `interventions`) carries a
  monotonic `updated_at` so Stream A's query-based connector can use it. This is
  the coordination point with Stream A.

**Acceptance.** `ruff` clean; a seeded regeneration is deterministic (test);
`dbt parse` OK and the new mart matches the frozen signature; a short data-story
note in `docs/` showing the intended pre/post curves. Do NOT run against the live
Azure PG (needs the ingestion path) — document the regeneration command.

---

## Streams C–F — four BI front-ends (item 2), built in parallel, one branch each

Each: connect to the shared warehouse (gold + dq), deliver **4+ polished,
interactive dashboards** (Executive, Attendance Operations, Data Quality, and
the Intervention Impact showcase), author deploy IaC as its own Container App
(validate only), assets/config as code, docs, and a `docs/validation/` note.

### Stream C — Lightdash (dbt-native semantic layer)  ·  `feat/ui-lightdash`  ·  analytics-engineer
- Self-host Lightdash on `ca-edu-dev-eus-01-lightdash`, connected to Databricks
  + the dbt project. Define metrics/dimensions **in dbt** (Lightdash reads dbt
  `meta:`) — this is the "all logic in dbt" win; add Lightdash metadata to the
  marts' schema YAML. Content-as-code via Lightdash's `*.yml` + `lightdash
  deploy`. Show the self-serve exploration story.
- Note: Lightdash needs its own Postgres for app metadata — reuse/extend the
  existing flexible server or a new DB; document.

### Stream D — Briefer (Notion-like reports/notebooks)  ·  `feat/ui-briefer`  ·  general-purpose
- Self-host Briefer (multi-container: app + Jupyter + its Postgres) on Azure
  Container Apps. **No native Databricks connector** — connect via Python blocks
  using `databricks-sql-connector` against the serverless warehouse; encapsulate
  a small helper so report authors get one-liner query access. Build a Notion-
  style report + interactive dashboards + a data-app with input filters.
  Document the Databricks-via-Python compromise and the AGPLv3 implication.

### Stream E — Custom DaisyUI app (bespoke, gorgeous)  ·  `feat/ui-daisyui`  ·  general-purpose
- Next.js + Tailwind + **DaisyUI** frontend; **server-side** query layer hitting
  the Databricks **SQL Statement Execution API** (REST) so **no token ever
  reaches the browser**. 4+ dashboards with interactive filters (academic year,
  district, school), clean and fast. Deploy as `ca-edu-dev-eus-01-dashapp`.
  Security is the headline: token stays server-side (KV-backed), queries are
  parameterized allow-listed against gold/dq. No user self-serve (state that
  trade-off in the README).

### Stream F — Superset, polished + expanded  ·  `feat/ui-superset-polish`  ·  analytics-engineer
- Keep the deployed Superset; **add dashboards beyond the current 3** (target 4+,
  incl. Intervention Impact), a cleaner theme, and richer chart variety. Fix any
  remaining rough edges. Everything assets-as-code (extend `import_assets.py`).
  This is the low-risk baseline the others are measured against.

---

## Testing / bake-off

Once branches land, deploy is orchestrated centrally one at a time (distinct
Container Apps) so all four UIs can be compared live against the same warehouse,
and Stream A + B are validated end-to-end (regenerate believable data → Lakeflow
serverless ingest → dbt → the four dashboards show the intervention uplift).
