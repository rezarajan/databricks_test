{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: intervention_id. One row per NAMED intervention programme
  (docs/analytics-catalog.md §5) -- the directory that pairs
  mart_intervention_impact's DiD curves with the human-readable
  name/description dashboards show in tooltips/tables (dashboard 7
  "Intervention Impact"). months_active mirrors mart_intervention_impact's
  months_since_start cross-engine convention (year()/month() scalar
  functions rather than extract(), both Trino and Databricks/Spark SQL
  support them directly), measured against today.
#}

with interventions as (

    select * from {{ ref('stg_sis__interventions') }}

),

schools as (

    select
        s.school_id,
        s.school_name,
        d.district_name
    from {{ ref('dim_school') }} s
    left join {{ ref('dim_district') }} d on s.district_id = d.district_id

),

today as (

    select cast({{ dbt.current_timestamp() }} as date) as today_date

)

select
    i.intervention_id,
    i.school_id,
    s.school_name,
    s.district_name,
    i.intervention_name,
    i.intervention_type,
    i.description,
    i.start_date,
    cast(
        (year(t.today_date) - year(i.start_date)) * 12
            + (month(t.today_date) - month(i.start_date))
    as integer) as months_active
from interventions i
cross join today t
left join schools s on i.school_id = s.school_id
