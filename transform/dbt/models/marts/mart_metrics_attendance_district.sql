{{ config(post_hook="{{ apply_district_row_filter() }}") }}

-- Grain: district x academic_year. Same macro-driven math as
-- mart_metrics_attendance_school, rolled up one level via district_id
-- (already denormalized onto mart_student_participation from dim_school).
-- Also carries gender-gap KPIs -- see mart_metrics_overall.sql's header
-- comment for the design decision (physical F/M + gap columns on the
-- national + district marts; school-grain gap is the mart_attendance_gender
-- M/F rows viewed side by side, no separate gap column needed there).

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where district_id is not null

),

-- district_name denormalized on for this mart's Unity Catalog row filter
-- (macros/row_filters.sql's district_row_filter, ON (district_name)).
districts as (

    select district_id, district_name from {{ ref('dim_district') }}

),

aggregated as (

    select
        p.district_id,
        dist.district_name,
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
        avg(p.avg_assessment_pct) as avg_assessment_pct,
        {{ metric_attendance_rate(
            "sum(case when g.gender = 'F' then p.present_count else 0 end)",
            "sum(case when g.gender = 'F' then p.recorded_count else 0 end)"
        ) }} as attendance_rate_f,
        {{ metric_attendance_rate(
            "sum(case when g.gender = 'M' then p.present_count else 0 end)",
            "sum(case when g.gender = 'M' then p.recorded_count else 0 end)"
        ) }} as attendance_rate_m,
        avg(case when g.gender = 'F' then p.avg_assessment_pct end) as avg_assessment_pct_f,
        avg(case when g.gender = 'M' then p.avg_assessment_pct end) as avg_assessment_pct_m
    from participation p
    inner join districts dist on p.district_id = dist.district_id
    left join {{ ref('dim_student') }} g on p.student_id = g.student_id
    group by p.district_id, dist.district_name, p.academic_year

)

select
    district_id,
    district_name,
    academic_year,
    enrolled_count,
    present_count,
    absent_count,
    attendance_rate,
    chronic_absentee_rate,
    assessment_participation_rate,
    avg_assessment_pct,
    attendance_rate_f,
    attendance_rate_m,
    (attendance_rate_f - attendance_rate_m) as attendance_rate_gap_f_m,
    avg_assessment_pct_f,
    avg_assessment_pct_m,
    (avg_assessment_pct_f - avg_assessment_pct_m) as avg_assessment_pct_gap_f_m
from aggregated
