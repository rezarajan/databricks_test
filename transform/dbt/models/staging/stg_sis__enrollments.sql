with source as (

    {{ bronze_source('enrollments', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['enrollment_id']) }} as _cdc_rn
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
    cast(e.enrollment_id as bigint) as enrollment_id,
    cast(e.student_id as bigint) as student_id,
    cast(e.school_id as bigint) as school_id,
    cast(e.class_id as bigint) as class_id,
    cast(e.academic_year as {{ dbt.type_string() }}) as academic_year,
    cast(e.enrolled_on as date) as enrolled_on,
    cast(e.withdrawn_on as date) as withdrawn_on,
    cast(e.status as {{ dbt.type_string() }}) as status,
    cast(e.created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(e.updated_at as {{ timestamp_tz_type() }}) as updated_at,
    -- RI flag: student_id with no matching student record (orphaned_fk).
    (s.student_id is null) as is_orphan_student,
    e._cdc_extracted_at as _cdc_loaded_at
from current_rows e
left join students s on e.student_id = s.student_id
