# Slice E — dbt project (transformation, contracts, tests, metrics)

Persona: `.claude/agents/analytics-engineer.md` (read it and follow its
standards). Also read: `instructions.md` (Data architecture, Metrics, Data
quality), all of `platform/contracts/`.

## Deliverables (under `transform/dbt/`)

uv project pinning `dbt-core` 1.9.x + `dbt-trino` 1.9.x (+ `dbt-utils` package
pinned in packages.yml). dbt project `education`; `profiles.yml` IN the project
dir (profiles_dir=`.`), target `local`: trino, host `localhost`, port 8080,
user `dbt`, catalog `lakehouse`, schema `silver`, threads 4. A commented
`databricks` target documents the Azure profile shape.

Bronze table shapes = source-schema.sql columns + 4 envelope columns
(cdc-envelope.md). Iceberg via Trino: use `table_type='iceberg'` defaults; all
models `materialized: table` (aggs may be views where cheap).

### Sources (`models/staging/sources.yml`)
All 9 bronze tables incl. `dq_injected_defects`; loader `edu-cdc`; freshness on
`_cdc_extracted_at` (warn_after 24h, error_after 72h — but set
`dq_injected_defects` and static dims to no freshness); descriptions; meta.owner
`data-platform`.

### Silver (`models/staging/`, schema `silver`)
`stg_sis__<table>` for districts, schools, school_district_map, students,
classes, enrollments, attendance_events, assessments, assessment_results:
- CDC resolution: latest row per source PK by (`_cdc_lsn`,`_cdc_extracted_at`);
  drop rows whose latest op is `d`.
- Typed, renamed to clear names (e.g. attendance `status`→`status_code`).
- Validity flags, never dropping data: attendance `is_valid_status`
  (P/A/L/E), `is_present` (status_code='P' or 'L' — document the business rule),
  `is_late_arriving` (recorded_at > attendance_date + 3 days), students
  `has_student_code`, `is_duplicate` (row_number over natural key > 1),
  RI flags (`is_orphan_student` via left join) in the models that need them.
- Tests: warn-severity accepted_values/not_null/relationships that SURFACE the
  injected defects (they must fail-warn on seeded data — that is the point);
  error-severity only for things that must never happen (PK null/dupe after
  dedupe).

### Gold (`models/marts/`, schema `gold`)
Dimensions: `dim_district`, `dim_school` (+ `district_mismatch_flag` comparing
schools.district_id vs school_district_map), `dim_student` (dedup natural key,
keep flags), `dim_class`, `dim_date` (2024-01-01..2027-12-31, school-day flag).
Facts: `fct_enrollment` (grain: enrollment), `fct_attendance` (grain: student×
date×class; only valid+non-orphan rows, exclusions COUNTED not hidden),
`fct_assessment_result`.
Aggregates: `agg_attendance_school_daily`, `agg_attendance_district_daily`,
`agg_attendance_grade_daily`, `agg_assessment_school`,
`mart_student_participation` (attendance rate × assessment participation per
student×year).
Metric marts (schema `gold`): `mart_metrics_attendance_school`,
`mart_metrics_attendance_district`, `mart_metrics_overall` — columns:
enrolled_count, present_count, absent_count, attendance_rate,
chronic_absentee_rate (share of enrolled students with YTD attendance < 90%),
assessment_participation_rate, avg_assessment_pct. All metric SQL lives in
`macros/metrics.sql` macros reused across marts (single definition point).
Gold models: `contract: enforced`, full column specs, descriptions, meta.owner
`education-analytics`, tests (unique PK, not_null, relationships to dims,
business invariants: attendance_rate between 0 and 1, present+absent ≤ enrolled).

### Semantic layer (`models/semantics/`)
dbt semantic_models + metrics YAML for: attendance_rate, present_count,
absent_count, enrolled_student_count, chronic_absenteeism_rate,
assessment_participation_rate, average_assessment_result (school+district
aggregable via dimensions). (Definitions only; MetricFlow queries not required
on Trino.)

### Exposures (`models/exposures.yml`)
`executive_overview`, `attendance_operations`, `data_quality` dashboards
(Superset URLs per platform contract), depends_on the marts + dq sources,
owner education-analytics.

### DQ visibility models (`models/dq/`, schema `dq`)
`dq_source_defect_summary` — counts by defect_type from silver flags vs
`stg_sis__dq_injected_defects` ground truth (found vs injected).

## Definition of done
`uv run dbt deps && uv run dbt parse` passes (no warehouse needed). If Trino
from slice C is reachable (`curl localhost:8080/v1/info`) AND bronze tables
exist, also run `dbt build` and report; else mark build UNTESTED. Report to
`docs/validation/agent-reports/E-dbt.md`. Do NOT edit TASK_PROGRESS.md.
