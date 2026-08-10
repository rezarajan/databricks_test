{#
  Build-time PII guard (docs/analytics-catalog.md-style "PII protection",
  extended to the admissions domain). Runs `on-run-end` of every
  `dbt build`/`dbt run`/`dbt seed`/`dbt test` invocation (dbt_project.yml).

  Unconditional (Databricks is the project's only target as of the
  local-kind-stack retirement -- this macro used to guard on
  `target.type == 'databricks'` and no-op on Trino; see git history if a
  non-Databricks target is ever reintroduced).

  Query: every column, across every TABLE OR VIEW, in `gold`/`pub` of the
  CURRENT catalog (`target.catalog` -- information_schema.columns is always
  scoped to the catalog the connection is attached to, so this reads Unity
  Catalog's system view for `lakehouse`, not a hard-coded name), whose bare
  name (case-insensitively) matches a `seeds/pii_registry.csv` entry. Views
  are covered by construction (information_schema.columns lists both base
  tables and views), so a leak surfaced only through a `pub.*` view (never a
  table) is still caught.

  GRANDFATHERED ALLOWLIST (see seeds/_seeds.yml's pii_registry description
  for the full rationale): the pre-existing, synthetic sis.* domain already
  ships `first_name`/`last_name` on `gold.dim_student` and
  `gold.mart_student_watchlist`, and `date_of_birth` on `gold.dim_student` --
  all three names are also registered in seeds/pii_registry.csv because the
  admissions domain's redacted-identifier catalogue needs them (and
  gold.mart_pii_leak_demo's whole purpose is proving `date_of_birth` gets
  caught). Without this hard-coded, narrowly-scoped (exact table AND column)
  exception, adding those column names to the registry would immediately
  fail every `dbt build` on the UNCHANGED pre-existing sis domain -- a
  regression this project's own instructions explicitly forbid ("the
  existing synthetic SIS domain ... must keep working unchanged"). Every
  OTHER table -- including any accidental FUTURE reuse of these names on an
  admissions gold model, and gold.mart_pii_leak_demo itself -- is still
  flagged. If the sis domain is ever revisited to strip student names/DOB
  from gold for real, delete this allowlist along with those columns.

  Defensive per the mission brief: Jinja/dbt has no generic try/except, so
  "if the registry relation ... fails, log a warning and return" is
  implemented as an explicit existence check -- `adapter.get_relation(...)`
  returns `none` (rather than raising) when `gold.pii_registry` doesn't
  exist yet (e.g. a brand-new warehouse where `dbt run`/`dbt build --select
  <models only>` ran without `dbt seed` first) -- in which case this macro
  logs a warning and returns instead of hard-failing an otherwise-unrelated
  invocation.
#}

{% macro assert_no_pii_leaks() %}
    {%- if execute -%}
        {%- set registry_relation = adapter.get_relation(
                database=target.catalog, schema='gold', identifier='pii_registry'
            ) -%}
        {%- if registry_relation is none -%}
            {%- do exceptions.warn(
                "PII guard skipped: " ~ target.catalog ~ ".gold.pii_registry does not exist yet "
                ~ "(run `dbt seed` first). No PII check performed this invocation."
            ) -%}
            {{ return('') }}
        {%- endif -%}
    {%- endif -%}

    {%- set query -%}
        select
            c.table_schema,
            c.table_name,
            c.column_name,
            t.table_type
        from {{ target.catalog }}.information_schema.columns c
        join {{ target.catalog }}.information_schema.tables t
          on t.table_schema = c.table_schema and t.table_name = c.table_name
        where lower(c.table_schema) in ('gold', 'pub')
          and lower(c.table_name) != 'pii_registry'
          and lower(c.column_name) in (
              select lower(column_name) from {{ ref('pii_registry') }}
          )
          -- Grandfathered allowlist -- see this macro's header comment.
          and not (
              lower(c.table_name) = 'dim_student'
              and lower(c.column_name) in ('first_name', 'last_name', 'date_of_birth')
          )
          and not (
              lower(c.table_name) = 'mart_student_watchlist'
              and lower(c.column_name) in ('first_name', 'last_name')
          )
        order by 1, 2, 3
    {%- endset -%}

    {%- set offenders = [] -%}
    {%- set leak_relations = {} -%}
    {%- if execute -%}
        {%- set results = run_query(query) -%}
        {%- if results is not none -%}
            {%- for row in results.rows -%}
                {%- do offenders.append(row[0] ~ '.' ~ row[1] ~ '.' ~ row[2]) -%}
                {%- do leak_relations.update({row[0] ~ '.' ~ row[1]: row[3]}) -%}
            {%- endfor -%}
        {%- endif -%}
    {%- endif -%}

    {%- if offenders | length > 0 -%}
        {#- QUARANTINE: drop the offending relations before failing the build.
            A leaked PII column must not stay queryable in gold/pub (those
            schemas carry persona SELECT grants) just because the build that
            created it went red -- the guard removes the leak, then reports.
            Type-aware: information_schema.tables.table_type distinguishes
            views from (managed/external) tables. -#}
        {%- set dropped = [] -%}
        {%- for relation, table_type in leak_relations.items() -%}
            {%- set drop_kind = 'view' if table_type == 'VIEW' else 'table' -%}
            {%- do run_query('drop ' ~ drop_kind ~ ' if exists ' ~ target.catalog ~ '.' ~ relation) -%}
            {%- do dropped.append(relation ~ ' (' ~ drop_kind ~ ', dropped)') -%}
        {%- endfor -%}
        {%- set message -%}
PII GUARD FAILED: {{ offenders | length }} column(s) in gold/pub match seeds/pii_registry.csv by name.
These columns must be removed, renamed, or aggregated away before they reach gold/pub:
{% for offender in offenders %}
  - {{ offender }}
{% endfor %}
The offending relation(s) were QUARANTINED (dropped) so the leak is not left queryable:
{% for relation in dropped %}
  - {{ relation }}
{% endfor %}
See seeds/pii_registry.csv for the category/rationale of each matched name and macros/pii_guard.sql for the (narrow, hard-coded) grandfathered exceptions.
        {%- endset -%}
        {{ exceptions.raise_compiler_error(message) }}
    {%- endif -%}
{% endmacro %}
