{#
  Approximate-percentile dispatch (docs/analytics-catalog.md §9,
  gold.mart_school_coverage's median/p90 distance columns). The two engines
  name this function differently and Trino has no `percentile_approx` alias:

  - Trino: `approx_percentile(x, percentage)` --
    https://trino.io/docs/current/functions/aggregate.html#approx_percentile
  - Databricks/Spark SQL: `percentile_approx(col, percentage [, accuracy])` --
    same semantics (t-digest/quantile-sketch based approximate percentile).

  Mirrors macros/cross_db/iso_day_of_week.sql / timestamp_tz_type.sql's
  adapter.dispatch pattern -- one macro per model call site, no per-model
  target.type branching in the mart SQL itself.
#}

{% macro percentile_approx(column_expr, percentile) -%}
    {{ return(adapter.dispatch('percentile_approx', 'education')(column_expr, percentile)) }}
{%- endmacro %}

{% macro default__percentile_approx(column_expr, percentile) %}
    percentile_approx({{ column_expr }}, {{ percentile }})
{% endmacro %}

{% macro trino__percentile_approx(column_expr, percentile) %}
    approx_percentile({{ column_expr }}, {{ percentile }})
{% endmacro %}

{% macro databricks__percentile_approx(column_expr, percentile) %}
    percentile_approx({{ column_expr }}, {{ percentile }})
{% endmacro %}
