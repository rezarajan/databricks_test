{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: academic_year x district_name x school_id x school_name x gender.
  Attendance + assessment metrics broken out by gender at school grain
  (docs/analytics-catalog.md §6 dashboard 5 "Gender Equity" +
  dashboard 3 "School Deep-Dive"'s gender split tile). Built directly off
  mart_student_participation (student x academic_year) joined to
  dim_student for gender, so the SUM-based ratios are grain-correct rollups
  of the SAME governed macros/metrics.sql formulas every other
  mart_metrics_* mart uses -- never an AVG() of a precomputed rate.

  See mart_attendance_gender_district.sql for the district-grain rollup
  (SUMs of this mart's present/absent/recorded_count columns roll up
  cleanly one level further; a student's school assignment for the year is
  exclusive, so no double counting).
#}

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where school_id is not null

),

gendered as (

    select
        p.*,
        s.gender
    from participation p
    left join {{ ref('dim_student') }} s on p.student_id = s.student_id

)

select
    academic_year,
    district_id,
    district_name,
    school_id,
    school_name,
    gender,
    count(distinct student_id) as enrolled_count,
    sum(present_count) as present_count,
    sum(absent_count) as absent_count,
    sum(recorded_count) as recorded_count,
    {{ metric_attendance_rate('sum(present_count)', 'sum(recorded_count)') }} as attendance_rate,
    {{ metric_chronic_absentee_rate(
        'sum(case when is_chronic_absentee then 1 else 0 end)',
        'count(distinct student_id)'
    ) }} as chronic_absentee_rate,
    avg(avg_assessment_pct) as avg_assessment_pct
from gendered
group by academic_year, district_id, district_name, school_id, school_name, gender
