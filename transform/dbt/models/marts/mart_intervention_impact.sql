{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  gold.mart_intervention_impact -- the SHARED INTERFACE frozen in
  docs/plans/phase-next.md ("SHARED INTERFACE -- the intervention-impact
  showcase"). Grain: school_id x metric_date (first-of-month). Streams C-F
  (the four BI front-ends) build dashboards against this EXACT column set --
  do not rename/reorder/drop a column without updating every consuming
  stream and this contract entry in _marts.yml.

  Row driver = months with recorded attendance for the school (dense --
  every calendar month across the observed window, since attendance is
  captured most school days). assessment_avg is therefore NULL in months
  with no assessment sitting: assessments happen ~2-3x/year per
  gen_assessments (real termly-exam sparsity, not a defect) -- downstream
  dashboards should treat it as a markered/step series, not interpolate.

  enrolled_students = distinct students with an attendance record at the
  school that month (i.e. active that month), not a point-in-time roster
  headcount -- a simple, always-available "context" figure at this grain.
#}

with attendance_monthly as (

    select
        school_id,
        cast({{ dbt.date_trunc('month', 'attendance_date') }} as date) as metric_date,
        {{ metric_present_count('is_present') }} as present_count,
        count(*) as recorded_count,
        cast(count(distinct student_id) as integer) as enrolled_students
    from {{ ref('fct_attendance') }}
    group by school_id, cast({{ dbt.date_trunc('month', 'attendance_date') }} as date)

),

assessment_monthly as (

    select
        school_id,
        cast({{ dbt.date_trunc('month', 'result_date') }} as date) as metric_date,
        avg(score_pct) * 100 as assessment_avg
    from {{ ref('fct_assessment_result') }}
    where not is_orphan_student
      and score_pct is not null
    group by school_id, cast({{ dbt.date_trunc('month', 'result_date') }} as date)

),

interventions_ranked as (

    -- Defensive de-dup: this generator never gives a school more than one
    -- intervention row, but the mart grain requires at most one per school
    -- regardless (earliest start_date wins).
    select
        school_id,
        intervention_type,
        start_date,
        row_number() over (partition by school_id order by start_date asc) as _rn
    from {{ ref('stg_sis__interventions') }}

),

interventions as (

    select school_id, intervention_type, start_date as intervention_start
    from interventions_ranked
    where _rn = 1

),

schools as (

    select
        d.school_id,
        d.school_name,
        d.school_profile,
        dist.district_name
    from {{ ref('dim_school') }} d
    left join {{ ref('dim_district') }} dist on d.district_id = dist.district_id

)

select
    s.school_id,
    s.school_name,
    s.district_name,
    s.school_profile,
    (i.school_id is not null) as is_treated,
    i.intervention_type,
    i.intervention_start,
    a.metric_date,
    -- year()/month() scalar functions (not extract()) to match the
    -- established cross-engine pattern in dim_date.sql -- both Trino and
    -- Databricks/Spark SQL support them directly, no dispatch macro needed.
    cast(
        case
            when i.school_id is null then null
            else (year(a.metric_date) - year(i.intervention_start)) * 12
                + (month(a.metric_date) - month(i.intervention_start))
        end
    as integer) as months_since_start,
    case
        when i.school_id is null then 'control'
        when a.metric_date >= cast({{ dbt.date_trunc('month', 'i.intervention_start') }} as date)
            then 'post'
        else 'pre'
    end as period,
    {{ metric_attendance_rate('a.present_count', 'a.recorded_count') }} as attendance_rate,
    m.assessment_avg,
    a.enrolled_students
from attendance_monthly a
inner join schools s on a.school_id = s.school_id
left join interventions i on a.school_id = i.school_id
left join assessment_monthly m
    on a.school_id = m.school_id and a.metric_date = m.metric_date
