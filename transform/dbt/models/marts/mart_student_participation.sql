{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: student x academic_year. The finest-grain cross-domain participation
  mart: attendance rate and assessment participation rate side by side per
  student per year. Feeds mart_metrics_attendance_school/district/overall,
  which roll this same grain up using the SAME metrics.sql macros so the
  math never drifts between grains. post_hook wired via SQL-file config()
  (macros/row_filters.sql) -- see agg_attendance_school_daily.sql's header
  comment for why not a .yml properties-file config.
#}

with enrollment_year as (

    select
        student_id,
        academic_year,
        -- Representative school for the year; a transferred student may have
        -- more than one enrollment in a year, so pick the most recent.
        max_by(school_id, enrolled_on) as school_id
    from {{ ref('fct_enrollment') }}
    group by student_id, academic_year

),

attendance_year as (

    select
        a.student_id,
        c.academic_year,
        {{ metric_present_count('a.is_present') }} as present_count,
        {{ metric_absent_count('a.status_code') }} as absent_count,
        count(*) as recorded_count
    from {{ ref('fct_attendance') }} a
    inner join {{ ref('dim_class') }} c on a.class_id = c.class_id
    group by a.student_id, c.academic_year

),

assessment_year as (

    select
        student_id,
        academic_year,
        count(*) as assessment_registered_count,
        sum(case when did_sit then 1 else 0 end) as assessment_participated_count,
        avg(score_pct) as avg_assessment_pct
    from {{ ref('fct_assessment_result') }}
    where not is_orphan_student
    group by student_id, academic_year

),

joined as (

    select
        ey.student_id,
        ey.academic_year,
        ey.school_id,
        coalesce(ay.present_count, 0) as present_count,
        coalesce(ay.absent_count, 0) as absent_count,
        coalesce(ay.recorded_count, 0) as recorded_count,
        coalesce(asy.assessment_registered_count, 0) as assessment_registered_count,
        coalesce(asy.assessment_participated_count, 0) as assessment_participated_count,
        asy.avg_assessment_pct
    from enrollment_year ey
    left join attendance_year ay
        on ey.student_id = ay.student_id and ey.academic_year = ay.academic_year
    left join assessment_year asy
        on ey.student_id = asy.student_id and ey.academic_year = asy.academic_year

)

select
    j.student_id,
    j.academic_year,
    -- Real date-typed representation of academic_year, needed only so the
    -- dbt Semantic Layer has a genuine time dimension to aggregate metrics
    -- by (MetricFlow requires a date/timestamp column, not a text label);
    -- academic_year remains the human-readable label used everywhere else.
    cast(j.academic_year || '-01-01' as date) as academic_year_start_date,
    j.school_id,
    -- school_name/district_name denormalized on so this mart carries its own
    -- Unity Catalog row filter (macros/row_filters.sql's school_row_filter,
    -- ON (district_name, school_name)) at its natural student grain.
    s.school_name,
    s.district_id,
    dist.district_name,
    j.present_count,
    j.absent_count,
    j.recorded_count,
    {{ metric_attendance_rate('j.present_count', 'j.recorded_count') }} as attendance_rate,
    {{ metric_is_chronic_absentee(metric_attendance_rate('j.present_count', 'j.recorded_count')) }} as is_chronic_absentee,
    j.assessment_registered_count,
    j.assessment_participated_count,
    {{ metric_assessment_participation_rate('j.assessment_participated_count', 'j.assessment_registered_count') }} as assessment_participation_rate,
    j.avg_assessment_pct
from joined j
left join {{ ref('dim_school') }} s on j.school_id = s.school_id
left join {{ ref('dim_district') }} dist on s.district_id = dist.district_id
