# Slice E — dbt project report

Scope executed per `docs/validation/agent-briefs/E-dbt.md`, `.claude/agents/analytics-engineer.md`,
`instructions.md`, and `platform/contracts/*`. All deliverables live under
`transform/dbt/`. Only `transform/` and this report were touched.

## Definition of done

```
cd transform/dbt && uv run dbt deps && uv run dbt parse
```

**PASSES.** Actual final output:

```
17:53:58  Running with dbt=1.9.10
17:53:59  Installing dbt-labs/dbt_utils
17:54:00  Installed from version 1.4.1
17:54:00  Up to date!
17:54:02  Running with dbt=1.9.10
17:54:02  Registered adapter: trino=1.9.3
17:54:02  Unable to do partial parsing because saved manifest not found. Starting full parse.
17:54:04  Performance info: /home/.../transform/dbt/target/perf_info.json
```

No errors, no warnings. `uv sync` also resolves cleanly (dbt-core 1.9.10 +
dbt-trino 1.9.3 on Python 3.12, auto-selected by `uv` per
`requires-python = ">=3.9,<3.13"`; no network download needed, 3.12 was
already uv-managed on this host).

I additionally ran `uv run dbt --no-populate-cache compile`, which renders
every model's Jinja fully (parse alone can skip statically-detected model
bodies). It got past manifest resolution (`Found 27 models, 199 data tests,
10 sources, 3 exposures, 11 metrics, 581 macros, 1 semantic model`) and
correctly proceeded to compile the first model (`dim_date`) before failing
with a **connection-refused** error against `localhost:8080` (expected, no
warehouse here) — this caught and let me fix one real bug (see below) that
`dbt parse` alone did not surface.

## `dbt build` — UNTESTED

`curl -m 5 localhost:8080/v1/info` → connection refused (http_code 000).
Trino (slice C) is not reachable in this environment/worktree, so bronze
tables cannot exist either. Per the brief, `dbt build` is **UNTESTED**. No
attempt was made to stand up the local k8s stack myself (out of scope for
this slice).

## Inventory (from `dbt list`, verified against the compiled manifest)

| Resource | Count |
|---|---|
| Models total | 27 (10 staging + 16 marts + 1 dq) |
| Sources (bronze tables) | 10 |
| Data tests | 199 |
| Exposures | 3 |
| Semantic models | 1 |
| Metrics | 11 (7 governed + 4 helper simple metrics required by MetricFlow ratio composition) |

Models breakdown:
- **staging** (schema `silver`): `stg_sis__districts`, `stg_sis__schools`,
  `stg_sis__school_district_map`, `stg_sis__students`, `stg_sis__classes`,
  `stg_sis__enrollments`, `stg_sis__attendance_events`, `stg_sis__assessments`,
  `stg_sis__assessment_results`, `stg_sis__dq_injected_defects`.
- **marts** (schema `gold`), all `contract: enforced`: dims
  `dim_district`, `dim_school`, `dim_student`, `dim_class`, `dim_date`; facts
  `fct_enrollment`, `fct_attendance`, `fct_assessment_result`; aggregates
  `agg_attendance_school_daily`, `agg_attendance_district_daily`,
  `agg_attendance_grade_daily`, `agg_assessment_school`,
  `mart_student_participation`; metric marts
  `mart_metrics_attendance_school`, `mart_metrics_attendance_district`,
  `mart_metrics_overall`.
- **dq** (schema `dq`): `dq_source_defect_summary`.

## Notable design decisions / deviations worth a second pair of eyes

1. **10 bronze sources, not 9.** The brief's headcount ("9 bronze tables
   incl. dq_injected_defects") undercounts: `source-schema.sql` alone
   defines 9 entity tables (districts, schools, school_district_map,
   students, classes, enrollments, attendance_events, assessments,
   assessment_results), and `dq_injected_defects` (documented in
   `B-datagen.md`, not in `source-schema.sql`) is a 10th. Brief section
   "DQ visibility models" also explicitly names `stg_sis__dq_injected_defects`,
   confirming it needs its own staging model. I built all 10, including
   `stg_sis__dq_injected_defects`, and treated it as an append-only ground
   truth log (no CDC latest-row resolution — every injected-defect row is
   kept, since it's a one-time write, not a mutable entity).

2. **Bronze source freshness split.** The brief says "warn_after 24h,
   error_after 72h — but set dq_injected_defects and static dims to no
   freshness" without listing which sources count as "static dims". I
   applied freshness monitoring to the three high-volume/transactional
   sources (`enrollments`, `attendance_events`, `assessment_results`) and
   left it off for reference/dimension-like sources (`districts`, `schools`,
   `school_district_map`, `students`, `classes`, `assessments`) plus
   `dq_injected_defects`. Documented per-source in `sources.yml`.

3. **`present_count` business definition.** `is_present` (silver flag) =
   `status_code IN ('P','L')` per the brief's explicit business rule (late
   arrivals still count as attended). I carried that same definition into
   every "present_count" downstream (macro `metric_present_count`, all
   agg/mart models, and the semantic-layer `present_count` metric) rather
   than a literal `status_code = 'P'` count, so present_count is always
   consistent with attendance_rate's numerator. `late_count` (status_code =
   'L' specifically) is tracked as a separate informational column in the
   daily aggregates.

4. **Business-invariant test grain.** "attendance_rate between 0 and 1" is
   applied everywhere a rate column exists (`dbt_utils.accepted_range`,
   error severity). "present + absent ≤ enrolled" is dimensionally only
   valid at a **daily** grain (an annual `mart_metrics_*` sum of
   present-day-events is expected to exceed a distinct-student
   `enrolled_count` many times over — that is not a defect). I implemented
   the literal invariant, strengthened to an equality, at the daily
   aggregates (`agg_attendance_school_daily` / `_district_daily` /
   `_grade_daily`): `present_count + absent_count + excused_count =
   recorded_count` (error severity, `dbt_utils.expression_is_true`). At the
   three annual `mart_metrics_*` models this is called out explicitly in
   the model description rather than asserting a false invariant.

5. **`mart_student_participation` grain and semantic-layer time dimension.**
   Built at student × academic_year (finest grain covering both attendance
   and assessment participation), with `district_id`/`school_id`
   denormalized onto it so the single semantic model
   (`sm_student_participation`) can aggregate by school and by district
   without a multi-hop entity join. dbt's semantic layer requires a genuine
   date/timestamp column as the aggregation time dimension — `academic_year`
   is a text label (`'2025'`), so I added `academic_year_start_date` (`cast(academic_year
   || '-01-01' as date)`) purely for that purpose; `academic_year` remains
   the display/filter dimension everywhere else. `dim_date` doubles as the
   required MetricFlow time-spine model (`time_spine.standard_granularity_column:
   date_day`, `granularity: day`) rather than adding a duplicate spine model.

6. **Metric marts reuse `macros/metrics.sql` exclusively** — every
   present/absent/attendance_rate/chronic_absentee_rate/
   assessment_participation_rate/avg_assessment_pct expression in
   `agg_attendance_*`, `agg_assessment_school`, `mart_student_participation`,
   and the 3 `mart_metrics_*` models calls the same macros, so the math
   cannot drift between grains. The dbt semantic-layer metrics
   (`models/semantics/_metrics.yml`) mirror the same formulas (ratio
   metrics of the same numerator/denominator measures) for definitional
   parity, per the brief ("Definitions only; MetricFlow queries not
   required on Trino").

7. **A real bug caught before hand-off:** `stg_sis__attendance_events.sql`
   originally referenced `var("attendance_late_arriving_days")` while
   `dbt_project.yml` defined `attendance_late_arrival_days` (singular vs.
   `-ing`). `dbt parse` alone did not catch this (its static analysis
   doesn't always fully render every model body), but `dbt compile`
   surfaced it once dim_date's node began compiling and I fixed the name
   mismatch. Worth remembering that `dbt parse` is a necessary but not
   fully sufficient check for Jinja correctness — `dbt compile`/`dbt build`
   against a live warehouse is still recommended before trusting a model.

8. **`generate_schema_name` overridden** (`macros/get_custom_schema.sql`) so
   every model's declared `schema` config (`silver`/`gold`/`dq`) is used
   verbatim, not prefixed with the connection's default schema — required
   because a single `local` target has one default schema but three logical
   layers must land in three different Trino/Iceberg schemas.

9. **Iceberg table_type**: not set per-model. The `lakehouse` Trino catalog
   is configured as an Iceberg connector (per `platform-contract.md`), so
   every table created in it defaults to Iceberg format already; no
   per-model `properties` config was needed to force this.

10. All aggregates and metric marts are materialized as **tables**, not
    views, deviating from the brief's optional allowance ("aggs may be
    views where cheap"). Chose reliability/consistency with `contract:
    enforced` (which the brief also requires on every gold model) over the
    optional view optimization; noted here for visibility.

## Files

- `transform/dbt/pyproject.toml`, `uv.lock` — uv project, dbt-core 1.9.10 + dbt-trino 1.9.3.
- `transform/dbt/packages.yml`, `package-lock.yml` — dbt-labs/dbt_utils 1.4.1.
- `transform/dbt/dbt_project.yml` — project config, shared business-rule `vars`.
- `transform/dbt/profiles.yml` — `local` (trino) target + commented `databricks` target shape.
- `transform/dbt/macros/{cdc.sql,get_custom_schema.sql,metrics.sql}`.
- `transform/dbt/models/staging/` — `sources.yml` + 10 `stg_sis__*` models + `_stg_sis__models.yml`.
- `transform/dbt/models/marts/` — 16 gold models + `_marts.yml` (all contract-enforced).
- `transform/dbt/models/dq/` — `dq_source_defect_summary` + `_dq.yml`.
- `transform/dbt/models/semantics/` — `_semantic_models.yml`, `_metrics.yml`.
- `transform/dbt/models/exposures.yml` — 3 Superset dashboard exposures.
- `transform/dbt/.gitignore` — scoped addition (`.user.yml`, `partial_parse.msgpack`); root `.gitignore` already covered `target/`/`dbt_packages/`/`logs/` and was not touched.
