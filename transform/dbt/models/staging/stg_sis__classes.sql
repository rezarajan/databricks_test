with source as (

    {{ bronze_source('classes', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['class_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(class_id as bigint) as class_id,
    cast(school_id as bigint) as school_id,
    cast(academic_year as {{ dbt.type_string() }}) as academic_year,
    cast(grade_level as integer) as grade_level,
    cast(class_name as {{ dbt.type_string() }}) as class_name,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
