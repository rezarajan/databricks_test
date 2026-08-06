{#
  Row-level security (docs/analytics-catalog.md §1 "Enforcement", provable
  at the warehouse layer -- Databricks/Unity Catalog ONLY). Two SQL row-
  filter UDFs are created once per `dbt build`/`dbt run` invocation
  (on-run-start, dbt_project.yml) in `{{ target.catalog }}.gold`, then
  individual scoped gold marts attach them via a per-model `post-hook`
  config (see `apply_district_row_filter()` / `apply_school_row_filter()`
  below, wired in `models/marts/_marts.yml`'s `config:` blocks).

  Every macro here is guarded on `target.type == 'databricks'` and renders a
  harmless `select 1` on every other target, so the exact same
  dbt_project.yml / _marts.yml configs work unchanged on `--target local`
  (Trino) -- local dev never runs UC row filters (Trino/Iceberg has no
  equivalent primitive) and must stay fully functional without them.

  Scope model: `{{ target.catalog }}.gold.access_scope` (seeds/access_scope.csv)
  maps `principal` (Databricks current_user()) -> `scope_type`
  (district|school) -> `scope_value` (a district_name or school_name literal).
  `edu-admins` group membership always wins (platform administrators see
  everything, per docs/analytics-catalog.md persona table); everyone else
  must have a matching row.
#}

{#
  on-run-start #1: make sure gold.access_scope EXISTS before the UDFs below
  are created -- Databricks validates a SQL UDF's body at CREATE FUNCTION
  time, and on a fresh warehouse on-run-start fires before `dbt seed` has
  materialized seeds/access_scope.csv. Harmless when the seed already exists
  (IF NOT EXISTS); the seed load then supplies/refreshes the actual rows.
#}
{% macro ensure_access_scope_table() %}
{%- if target.type == 'databricks' -%}
create table if not exists {{ target.catalog }}.gold.access_scope (
    principal   string,
    scope_type  string,
    scope_value string
)
{%- else -%}
select 1
{%- endif -%}
{% endmacro %}

{% macro create_district_row_filter_udf() %}
{%- if target.type == 'databricks' -%}
create or replace function {{ target.catalog }}.gold.district_row_filter(district_name string)
return
    is_account_group_member('edu-admins')
    or exists (
        select 1
        from {{ target.catalog }}.gold.access_scope s
        where s.principal = current_user()
          and s.scope_type = 'district'
          and s.scope_value = district_name
    )
{%- else -%}
select 1
{%- endif -%}
{% endmacro %}

{#
  Admin OR the caller's district scope matches OR the caller's school scope
  matches this row's school (a district supervisor's `district` scope also
  satisfies the school-grain check via the first exists(); a principal only
  has a `school` scope row, satisfied by the second).
#}
{% macro create_school_row_filter_udf() %}
{%- if target.type == 'databricks' -%}
create or replace function {{ target.catalog }}.gold.school_row_filter(district_name string, school_name string)
return
    is_account_group_member('edu-admins')
    or exists (
        select 1
        from {{ target.catalog }}.gold.access_scope s
        where s.principal = current_user()
          and s.scope_type = 'district'
          and s.scope_value = district_name
    )
    or exists (
        select 1
        from {{ target.catalog }}.gold.access_scope s
        where s.principal = current_user()
          and s.scope_type = 'school'
          and s.scope_value = school_name
    )
{%- else -%}
select 1
{%- endif -%}
{% endmacro %}

{# Post-hook for district-grain scoped marts (agg_attendance_district_daily,
   mart_metrics_attendance_district, mart_attendance_gender_district). #}
{% macro apply_district_row_filter() %}
{%- if target.type == 'databricks' -%}
alter table {{ this }} set row filter {{ target.catalog }}.gold.district_row_filter on (district_name)
{%- else -%}
select 1
{%- endif -%}
{% endmacro %}

{# Post-hook for school/student-grain scoped marts. #}
{% macro apply_school_row_filter() %}
{%- if target.type == 'databricks' -%}
alter table {{ this }} set row filter {{ target.catalog }}.gold.school_row_filter on (district_name, school_name)
{%- else -%}
select 1
{%- endif -%}
{% endmacro %}
