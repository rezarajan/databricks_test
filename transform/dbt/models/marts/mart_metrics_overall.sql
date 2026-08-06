-- Grain: academic_year (national). Same macro-driven math as
-- mart_metrics_attendance_school / mart_metrics_attendance_district.
--
-- Gender-gap KPIs (docs/analytics-catalog.md §3 "Gender gap (score)" /
-- "Gender gap (attendance)", national grain): DESIGN DECISION -- rather than
-- a separate mart, F/M rates + F-M gap are added as physical columns
-- directly here and on mart_metrics_attendance_district (both already
-- 1-row-per-grain, so a wide gap column is a natural fit and needs no extra
-- join downstream). School-grain gender comparison lives on the new
-- mart_attendance_gender mart instead -- it is naturally LONG (one row per
-- school x gender), so "F vs M side by side" is a query-time pivot/grouped-
-- bar (catalog §4's "Cohort comparison" archetype) rather than a
-- precomputed gap column; adding a gap column there would require the same
-- wide-pivot most consumers do anyway, at the cost of the mart's clean
-- gender-as-a-dimension grain.

with participation as (

    select * from {{ ref('mart_student_participation') }}

),

aggregated as (

    select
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
    left join {{ ref('dim_student') }} g on p.student_id = g.student_id
    group by p.academic_year

)

select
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
