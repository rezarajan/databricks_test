{#
  Minimal WKT `POINT(lon lat)` parsing for the admissions domain (T&T school
  coordinates in `bronze_adm.lb_schools_history.coordinates`, home
  coordinates in `bronze_adm.lb_parent_portal_history.geodata_coordinates`).

  No adapter.dispatch needed here (contrast with macros/cross_db/*) --
  `regexp_extract(string, pattern, group)` has the IDENTICAL 3-argument
  signature and semantics on both engines this project targets:
    - Trino:                 https://trino.io/docs/current/functions/regexp.html#regexp_extract
    - Databricks/Spark SQL:  https://docs.databricks.com/en/sql/language-manual/functions/regexp_extract.html

  The pattern itself deliberately contains ZERO backslashes. Matching the
  literal "(" / ")" around the coordinate pair would need `\(` / `\)`, but
  the two engines' SQL string-literal escaping rules for an unrecognized
  `\<char>` sequence are NOT guaranteed identical (Spark's string-literal
  unescaping has historically stripped an unrecognized backslash rather than
  passing it through), which would corrupt the regex silently depending on
  target. Instead we match the "<number> <number>" pair anywhere in the
  string (`POINT` contains no digits, so this is unambiguous for the WKT
  point shape used here) -- `[-0-9.]+` needs no escaping because a literal
  `.` inside a character class is never a metacharacter, in either engine's
  regex flavour.
#}

{% macro wkt_point_longitude(column) -%}
    cast(regexp_extract({{ column }}, '([-0-9.]+) ([-0-9.]+)', 1) as double)
{%- endmacro %}

{% macro wkt_point_latitude(column) -%}
    cast(regexp_extract({{ column }}, '([-0-9.]+) ([-0-9.]+)', 2) as double)
{%- endmacro %}
