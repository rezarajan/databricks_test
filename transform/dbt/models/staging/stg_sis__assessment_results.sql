with source as (

    select * from {{ source('bronze', 'assessment_results') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['result_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

),

students as (

    select student_id from {{ ref('stg_sis__students') }}

)

select
    cast(r.result_id as bigint) as result_id,
    cast(r.assessment_id as bigint) as assessment_id,
    cast(r.student_id as bigint) as student_id,
    cast(r.school_id as bigint) as school_id,
    -- NULL = registered but did not sit (assessment participation metric).
    cast(r.score as decimal(6,2)) as score,
    cast(r.result_date as date) as result_date,
    cast(r.created_at as timestamp(6) with time zone) as created_at,
    cast(r.updated_at as timestamp(6) with time zone) as updated_at,
    -- RI flag: student_id with no matching student record (orphaned_fk).
    (s.student_id is null) as is_orphan_student,
    r._cdc_extracted_at as _cdc_loaded_at
from current_rows r
left join students s on r.student_id = s.student_id
