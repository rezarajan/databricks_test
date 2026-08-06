{#
  Great-circle distance in kilometres between two WGS84 lat/lon points
  (docs/analytics-catalog.md §9 "Geospatial analytics"). Pure ANSI-ish SQL
  (radians/sin/cos/asin/sqrt/power are all available, unqualified, on both
  Trino and Databricks SQL -- verified against both engines' function
  reference) so this macro needs NO adapter.dispatch, unlike
  macros/cross_db/*.sql's engine-specific helpers.

  Standard haversine formula, earth radius = 6371 km (mean radius; adequate
  at the ~sub-km precision this project's "3 km" policy threshold needs --
  town-level school/home coordinates are themselves only approximate, so a
  more exact ellipsoidal (Vincenty) formula would be false precision here).

  Args are raw SQL expressions (column refs or nested macro calls), not
  literal values -- callers pass e.g. `haversine_km('a.home_latitude',
  'a.home_longitude', 'b.latitude', 'b.longitude')`.
#}

{% macro haversine_km(lat1, lon1, lat2, lon2) -%}
(
    6371 * 2 * asin(
        sqrt(
            power(sin(radians({{ lat2 }} - {{ lat1 }}) / 2), 2)
            + cos(radians({{ lat1 }})) * cos(radians({{ lat2 }}))
              * power(sin(radians({{ lon2 }} - {{ lon1 }}) / 2), 2)
        )
    )
)
{%- endmacro %}
