{#
  Approximate-percentile helper (docs/analytics-catalog.md §9,
  gold.mart_school_coverage's median/p90 distance columns).
  Databricks/Spark SQL: `percentile_approx(col, percentage [, accuracy])` --
  t-digest/quantile-sketch based approximate percentile.

  Databricks-only project as of the local-kind-stack retirement (this macro
  used to `adapter.dispatch` between Trino's `approx_percentile` and
  Databricks' `percentile_approx` -- see git history if a non-Databricks
  target is ever reintroduced). Kept as a named macro (not a bare function
  call) purely so every call site stays unchanged if this ever needs to
  change again.
#}

{% macro percentile_approx(column_expr, percentile) -%}
    percentile_approx({{ column_expr }}, {{ percentile }})
{%- endmacro %}
