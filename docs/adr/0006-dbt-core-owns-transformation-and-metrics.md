# ADR-0006: dbt Core owns transformations, contracts, tests, docs, and governed metric definitions

Status: Accepted (2026-07-27)

## Context

`instructions.md` requires: "dbt Core owns transformation logic, model
dependencies, contracts, tests, documentation, and governed metric
definitions" and "do not make Superset the authoritative location for
metric definitions." It also requires a governed metrics layer ("attendance
rate, present count, absent count, ... school and district aggregates")
that is "reusable across reports," not computed ad hoc per dashboard.
Superset does support calculated columns and "Metrics" defined per-dataset
in its own UI/metadata — using that facility would be the path of least
resistance for a dashboard author, but it would fragment metric logic
across every dashboard/dataset that needs `attendance_rate`, make the
definition invisible to version control and code review, and (on Azure)
give Databricks/Unity Catalog's lineage nothing to point at as the metric's
origin.

## Decision

* All transformation logic, from bronze onward, lives in the dbt project
  (`transform/dbt/`), executed by `dbt-trino` locally and `dbt-databricks`
  on Azure against the same models.
* Metric *definitions* are dbt semantic layer artifacts
  (`models/semantics/`: `semantic_models` + `metrics` YAML) — version
  controlled, code-reviewed, one definition point per metric
  (`macros/metrics.sql` for the SQL expressions reused across marts).
* Metric *values* are additionally materialized into governed gold metric
  marts (`gold.mart_metrics_attendance_school`,
  `mart_metrics_attendance_district`, `mart_metrics_overall`) so Superset
  (and Trino/Databricks SQL generally, which do not run the dbt Semantic
  Layer's MetricFlow query engine) can query pre-computed, tested metric
  columns directly — the mart's SQL is generated from the same macros as
  the semantic layer definitions, so there is exactly one place the
  business logic for e.g. `attendance_rate` is written.
* Superset datasets point at gold marts and metric marts only; Superset
  holds zero calculated metrics of its own. Dashboard authors choose
  dimensions/filters/visualizations, not formulas.
* Model contracts (`contract: enforced` on gold models), tests, and
  descriptions are dbt YAML, not external documentation that can drift
  from the models.

Rejected alternatives:

* **Metrics defined in Superset** (calculated columns / Superset
  "Metrics") — rejected outright per `instructions.md`; would fragment
  definitions per dataset, be invisible to dbt's lineage graph, and be
  reviewable only by inspecting Superset's internal metadata DB rather
  than a diffable YAML file.
* **dbt Semantic Layer / MetricFlow as the only metric materialization**
  (no gold metric marts) — architecturally cleaner (single definition,
  queried live), but MetricFlow's query generation is validated primarily
  against Databricks SQL/Snowflake/BigQuery-class warehouses; running it
  against Trino locally is not a well-supported path, and Superset's
  native SQL-dataset model does not speak the Semantic Layer's query
  protocol without an additional proxy. Materialized metric marts avoid a
  second, less-proven integration surface while keeping the semantic layer
  YAML as the authoritative, documented definition of each metric.
* **Ad hoc SQL per dashboard** — the default absent any policy; explicitly
  the thing `instructions.md` prohibits ("do not make Superset the
  authoritative location for metric definitions").

## Consequences

* Every metric has exactly one SQL definition (a macro in
  `macros/metrics.sql`), reused by both the semantic layer YAML (for
  documentation/future MetricFlow use) and the materialized gold metric
  mart (for today's Superset queries) — changing a metric's definition
  means changing one macro, not hunting through dashboards.
* Superset dashboards are simple SQL-dataset consumers; they cannot drift
  from governed logic because they have no facility to define their own.
* The gold metric marts carry `contract: enforced` and dbt tests (business
  invariants: `attendance_rate` between 0 and 1, `present + absent ≤
  enrolled`), so a broken metric definition fails the dbt build rather than
  silently shipping to a dashboard.
* Cost: two artifacts describe each metric (semantic layer YAML + mart
  macro) rather than one; kept in sync by the shared macro, but this is a
  small amount of duplication accepted to bridge MetricFlow's current
  Trino-support gap.
