{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: student_id x academic_year. The "drill to student" mart
  (docs/analytics-catalog.md §4.7, dashboard 4 "Student Watchlist") --
  admin/scoped-persona only (see macros/row_filters.sql's school_row_filter
  applied to this mart). Attendance figures reuse mart_student_participation
  (already governed there); grade/class is the student's representative
  enrollment for the year (most recent by enrolled_on, mirroring
  mart_student_participation's own "representative school" pick);
  latest_assessment_avg averages results sat on the student's most recent
  assessment result_date within the year (a single sitting can span several
  subjects dated the same day).

  risk_band (documented judgment call -- no single governed definition
  exists for this upstream, so it is defined once, here):
    high   = chronic absentee (attendance_rate < chronic_absenteeism_threshold,
             already flagged as is_chronic_absentee) OR latest score < 40%
    medium = attendance within a {{ var('chronic_absenteeism_threshold') }} +
             0.02 "near-chronic" watch band, OR latest score 40-50%
    low    = everything else
  NULL latest_assessment_avg (no sitting yet this year) is treated as
  non-disqualifying for risk (attendance alone can still drive high/medium).
#}

with participation as (

    select * from {{ ref('mart_student_participation') }}
    where school_id is not null

),

enrollment_class as (

    select
        student_id,
        academic_year,
        max_by(class_id, enrolled_on) as class_id
    from {{ ref('fct_enrollment') }}
    group by student_id, academic_year

),

assessment_dated as (

    select
        student_id,
        academic_year,
        score_pct,
        result_date,
        max(result_date) over (partition by student_id, academic_year) as _max_result_date
    from {{ ref('fct_assessment_result') }}
    where not is_orphan_student
      and score_pct is not null

),

latest_assessment as (

    select
        student_id,
        academic_year,
        avg(score_pct) as latest_assessment_avg
    from assessment_dated
    where result_date = _max_result_date
    group by student_id, academic_year

)

select
    p.student_id,
    st.student_code,
    st.first_name,
    st.last_name,
    st.gender,
    p.school_id,
    p.school_name,
    p.district_name,
    cl.grade_level,
    cl.class_name,
    p.academic_year,
    p.present_count as days_present,
    p.absent_count as days_absent,
    p.attendance_rate,
    la.latest_assessment_avg,
    p.is_chronic_absentee as chronic_absentee_flag,
    case
        when p.is_chronic_absentee
            or (la.latest_assessment_avg is not null and la.latest_assessment_avg < 0.4)
        then 'high'
        when p.attendance_rate < {{ var('chronic_absenteeism_threshold') + 0.02 }}
            or (la.latest_assessment_avg is not null and la.latest_assessment_avg < 0.5)
        then 'medium'
        else 'low'
    end as risk_band
from participation p
left join {{ ref('dim_student') }} st on p.student_id = st.student_id
left join enrollment_class ec
    on p.student_id = ec.student_id and p.academic_year = ec.academic_year
left join {{ ref('dim_class') }} cl on ec.class_id = cl.class_id
left join latest_assessment la
    on p.student_id = la.student_id and p.academic_year = la.academic_year
