{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: school_id x academic_year (docs/analytics-catalog.md §9). Rolls
  gold.mart_student_school_distance's own-school distances up to the school
  level: roster coverage within the 3 km policy threshold + distance
  percentiles. Portable on both engines via macros/cross_db/percentile_approx.sql
  (approx_percentile on Trino, percentile_approx on Databricks) -- no
  databricks-only guard needed here, unlike the H3-cell/proposed-site marts.

  enrolled_count / students_within_3km / percentiles all read
  distance_to_own_school_km (NOT distance_to_nearest_school_km) -- this mart
  answers "is MY school within reach", the school-ops complement to
  mart_student_school_distance's own outside_3km_own flag; the "outside 3km
  of ANY school" executive question is answered at student/H3-cell grain
  elsewhere (this mart is not where that KPI is computed).
#}

with distances as (

    select *
    from {{ ref('mart_student_school_distance') }}
    where school_id is not null

),

agg as (

    select
        school_id,
        school_name,
        district_name,
        academic_year,
        count(*) as enrolled_count,
        sum(case when outside_3km_own = false then 1 else 0 end) as students_within_3km,
        {{ percentile_approx('distance_to_own_school_km', 0.5) }} as median_distance_km,
        {{ percentile_approx('distance_to_own_school_km', 0.9) }} as p90_distance_km
    from distances
    group by school_id, school_name, district_name, academic_year

)

select
    school_id,
    school_name,
    district_name,
    academic_year,
    enrolled_count,
    students_within_3km,
    case when enrolled_count > 0
         then cast(students_within_3km as double) / enrolled_count
         else null end as pct_within_3km,
    cast(median_distance_km as double) as median_distance_km,
    cast(p90_distance_km as double) as p90_distance_km
from agg
