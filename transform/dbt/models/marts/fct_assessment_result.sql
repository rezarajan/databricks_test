{#
  Grain: one row per assessment result. assessment_code/subject/academic_year/
  max_score are denormalized from stg_sis__assessments (no separate
  dim_assessment is required by the mart list) so this fact is directly
  queryable by subject/year without an extra join. Orphaned student_id rows
  are kept and flagged, not dropped -- see is_orphan_student.
#}

with results as (

    select * from {{ ref('stg_sis__assessment_results') }}

),

assessments as (

    select
        assessment_id,
        assessment_code,
        subject,
        academic_year,
        term,
        max_score
    from {{ ref('stg_sis__assessments') }}

)

select
    r.result_id,
    r.assessment_id,
    a.assessment_code,
    a.subject,
    a.academic_year,
    a.term,
    r.student_id,
    r.school_id,
    r.score,
    a.max_score,
    {{ metric_assessment_pct('r.score', 'a.max_score') }} as score_pct,
    (r.score is not null) as did_sit,
    r.is_orphan_student,
    r.result_date
from results r
left join assessments a on r.assessment_id = a.assessment_id
