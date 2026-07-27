-- Grain: district x academic_year. Same macro-driven math as
-- mart_metrics_attendance_school, rolled up one level via district_id
-- (already denormalized onto mart_student_participation from dim_school).

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where district_id is not null

)

select
    district_id,
    academic_year,
    count(distinct student_id) as enrolled_count,
    sum(present_count) as present_count,
    sum(absent_count) as absent_count,
    {{ metric_attendance_rate('sum(present_count)', 'sum(recorded_count)') }} as attendance_rate,
    {{ metric_chronic_absentee_rate(
        'sum(case when is_chronic_absentee then 1 else 0 end)',
        'count(distinct student_id)'
    ) }} as chronic_absentee_rate,
    {{ metric_assessment_participation_rate(
        'sum(assessment_participated_count)',
        'sum(assessment_registered_count)'
    ) }} as assessment_participation_rate,
    avg(avg_assessment_pct) as avg_assessment_pct
from participation
group by district_id, academic_year
