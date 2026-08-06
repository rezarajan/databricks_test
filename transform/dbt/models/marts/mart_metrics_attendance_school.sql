{{ config(post_hook="{{ apply_school_row_filter() }}") }}

-- Grain: school x academic_year. Governed metric mart for Superset -- all
-- rate math is done via macros/metrics.sql, identical to
-- mart_metrics_attendance_district / mart_metrics_overall and to the
-- semantic-layer metric definitions in models/semantics/metrics.yml.

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where school_id is not null

),

-- district_name/school_name denormalized on so this mart can carry its own
-- Unity Catalog row filter (macros/row_filters.sql's school_row_filter,
-- ON (district_name, school_name)) without every consumer re-joining
-- dim_school/dim_district. Cheap: a school belongs to exactly one district.
schools as (

    select
        s.school_id,
        s.school_name,
        s.district_id,
        d.district_name
    from {{ ref('dim_school') }} s
    left join {{ ref('dim_district') }} d on s.district_id = d.district_id

)

select
    p.school_id,
    sch.school_name,
    sch.district_id,
    sch.district_name,
    p.academic_year,
    count(distinct p.student_id) as enrolled_count,
    sum(p.present_count) as present_count,
    sum(p.absent_count) as absent_count,
    {{ metric_attendance_rate('sum(p.present_count)', 'sum(p.recorded_count)') }} as attendance_rate,
    {{ metric_chronic_absentee_rate(
        'sum(case when p.is_chronic_absentee then 1 else 0 end)',
        'count(distinct p.student_id)'
    ) }} as chronic_absentee_rate,
    {{ metric_assessment_participation_rate(
        'sum(p.assessment_participated_count)',
        'sum(p.assessment_registered_count)'
    ) }} as assessment_participation_rate,
    avg(p.avg_assessment_pct) as avg_assessment_pct
from participation p
inner join schools sch on p.school_id = sch.school_id
group by p.school_id, sch.school_name, sch.district_id, sch.district_name, p.academic_year
