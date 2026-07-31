{#
  ISO-8601 day of week (1 = Monday .. 7 = Sunday) for a date/timestamp
  expression. dim_date.is_school_day depends on this being ISO on every
  engine (weekday 1..5 = Mon-Fri) -- the two engines disagree on their
  built-in day-of-week functions, so this must NOT be a bare function call:

  - Trino: `day_of_week(x)` (and `dow(x)`) is ALREADY ISO (1=Mon..7=Sun) --
    https://trino.io/docs/current/functions/datetime.html.
  - Databricks/Spark SQL: `dayofweek(x)` is 1=Sun..7=Sat (non-ISO). Spark SQL
    also ships `weekday(x)`, which returns 0=Mon..6=Sun -- i.e. already
    ISO-ordered, just zero-based -- so ISO day-of-week = `weekday(x) + 1`.
    Verified live against the Databricks SQL warehouse during the Azure
    build that this lands Mon-Fri on is_school_day, not a rotated set (see
    docs/validation/VALIDATION-databricks.md).
  - default: ANSI/PostgreSQL-style `extract(isodow from x)`, provided for
    extensibility to a future engine target; not exercised by this project.
#}

{% macro iso_day_of_week(date_expr) -%}
    {{ return(adapter.dispatch('iso_day_of_week', 'education')(date_expr)) }}
{%- endmacro %}

{% macro default__iso_day_of_week(date_expr) %}
    extract(isodow from {{ date_expr }})
{% endmacro %}

{% macro trino__iso_day_of_week(date_expr) %}
    day_of_week({{ date_expr }})
{% endmacro %}

{% macro databricks__iso_day_of_week(date_expr) %}
    (weekday({{ date_expr }}) + 1)
{% endmacro %}
