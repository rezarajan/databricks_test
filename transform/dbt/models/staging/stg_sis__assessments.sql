with source as (

    select * from {{ source('bronze', 'assessments') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['assessment_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(assessment_id as bigint) as assessment_id,
    cast(assessment_code as varchar) as assessment_code,
    cast(assessment_name as varchar) as assessment_name,
    cast(subject as varchar) as subject,
    cast(academic_year as varchar) as academic_year,
    cast(term as integer) as term,
    cast(max_score as decimal(6,2)) as max_score,
    cast(created_at as timestamp(6) with time zone) as created_at,
    cast(updated_at as timestamp(6) with time zone) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
