-- Grain: school x assessment (assessment_id already encodes subject/academic_year/term).

with results as (

    select * from {{ ref('fct_assessment_result') }}
    where not is_orphan_student

)

select
    school_id,
    assessment_id,
    assessment_code,
    subject,
    academic_year,
    term,
    count(*) as registered_count,
    sum(case when did_sit then 1 else 0 end) as participated_count,
    {{ metric_assessment_participation_rate(
        'sum(case when did_sit then 1 else 0 end)',
        'count(*)'
    ) }} as assessment_participation_rate,
    avg(score_pct) as avg_assessment_pct
from results
group by school_id, assessment_id, assessment_code, subject, academic_year, term
