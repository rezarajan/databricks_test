{#
  Lightdash-only pass-through view. `dq.check_results` is written directly by
  the `quality/` loader (see _dq_sources.yml) -- dbt does not build it. This
  view is a pure select-star alias (no business math, no filtering) so
  Lightdash -- which only turns dbt MODELS into explores, not raw sources --
  has a dbt-owned model to attach `meta:` (dimensions/metrics) to. Mirrors
  reporting/superset's rpt_district_attendance / rpt_school_attendance
  "virtual dataset for readable labels only" convention.
#}

{{ config(materialized='view') }}

select * from {{ source('quality', 'check_results') }}
