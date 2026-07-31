{#
  STUB -- pending Stream B (feat/datagen-profiles-interventions).

  Frozen signature: docs/plans/phase-next.md, "SHARED INTERFACE -- the
  intervention-impact showcase" section. Streams C-F (the four BI UIs) build
  their Intervention Impact dashboard against this exact column list/types
  BEFORE Stream B's datagen/dbt work physically lands the real join logic
  (school_profile archetypes, an `interventions` source table, monthly
  attendance/assessment rollups with a pre/post/control split). This model
  returns zero rows with the frozen shape so:
    - `dbt parse`/`dbt build` succeed today with no dependency on
      not-yet-built sources (stg_sis__interventions does not exist on this
      branch).
    - Lightdash dbt meta (dimensions/metrics/joins) and the Intervention
      Impact dashboard-as-code can be authored now against real column names,
      and keep working unchanged once Stream B swaps this SELECT for the real
      one -- as long as the column list/types/grain here stay frozen.

  Replace ONLY the body below when Stream B lands; keep the column list,
  types, and the schema entry in _marts.yml (tests, Lightdash meta) stable.

  NOTE for Stream B: the frozen table in phase-next.md lists `school_id` as
  `string`, but `dim_school.school_id` (this project's existing surrogate PK)
  is `bigint`. Implemented exactly as frozen (string) below -- reconcile via
  an explicit cast in the real model rather than silently changing the
  contract; flag it if the frozen type was a documentation slip.
#}

{{ config(materialized='view') }}

select
    cast(null as {{ dbt.type_string() }}) as school_id,
    cast(null as {{ dbt.type_string() }}) as school_name,
    cast(null as {{ dbt.type_string() }}) as district_name,
    cast(null as {{ dbt.type_string() }}) as school_profile,
    cast(null as boolean) as is_treated,
    cast(null as {{ dbt.type_string() }}) as intervention_type,
    cast(null as date) as intervention_start,
    cast(null as date) as metric_date,
    cast(null as integer) as months_since_start,
    cast(null as {{ dbt.type_string() }}) as period,
    cast(null as double) as attendance_rate,
    cast(null as double) as assessment_avg,
    cast(null as integer) as enrolled_students
where 1 = 0
