{#
  ISO-8601 day of week (1 = Monday .. 7 = Sunday) for a date/timestamp
  expression. dim_date.is_school_day depends on this being ISO (weekday
  1..5 = Mon-Fri).

  Databricks/Spark SQL's built-in `dayofweek(x)` is 1=Sun..7=Sat (non-ISO).
  Spark SQL also ships `weekday(x)`, which returns 0=Mon..6=Sun -- i.e.
  already ISO-ordered, just zero-based -- so ISO day-of-week =
  `weekday(x) + 1`. Verified live against the Databricks SQL warehouse
  during the Azure build that this lands Mon-Fri on is_school_day, not a
  rotated set (see docs/validation/VALIDATION-databricks.md).

  Databricks-only project as of the local-kind-stack retirement (this macro
  used to `adapter.dispatch` between this Databricks expression and Trino's
  already-ISO `day_of_week(x)` -- see git history if a non-Databricks target
  is ever reintroduced). Kept as a named macro (not inlined) purely so every
  call site stays unchanged if this ever needs to change again.
#}

{% macro iso_day_of_week(date_expr) -%}
    (weekday({{ date_expr }}) + 1)
{%- endmacro %}
