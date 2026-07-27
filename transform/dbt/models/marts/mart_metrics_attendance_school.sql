-- Grain: school x academic_year. Governed metric mart for Superset -- all
-- rate math is done via macros/metrics.sql, identical to
-- mart_metrics_attendance_district / mart_metrics_overall and to the
-- semantic-layer metric definitions in models/semantics/metrics.yml.

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where school_id is not null

)

select
    school_id,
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
group by school_id, academic_year
