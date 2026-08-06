{{ config(post_hook="{{ apply_district_row_filter() }}") }}

{#
  Grain: academic_year x district_name x gender. District-grain rollup of
  mart_attendance_gender, built independently from the same
  mart_student_participation base (matching the established convention --
  mart_metrics_attendance_district is likewise built independently of
  mart_metrics_attendance_school rather than re-aggregating its output) so
  avg_assessment_pct stays a true average over student-grain rows, not a
  double-average over an already-averaged school-grain column.
#}

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where district_id is not null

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
group by academic_year, district_id, district_name, gender
