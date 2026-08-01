with source as (

    {{ bronze_source('students', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['student_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

),

flagged as (

    select
        *,
        -- missing_identifier DQ case: student_code is nullable at source.
        (student_code is not null) as has_student_code,
        -- duplicate_record DQ case: distinct surrogate rows sharing the same
        -- non-null natural key. Never dropped -- flagged for every row in the
        -- group after the first (by student_id) so exactly one row per
        -- natural key is considered "canonical".
        case
            when student_code is not null
                and row_number() over (
                    partition by student_code
                    order by student_id
                ) > 1
            then true
            else false
        end as is_duplicate
    from current_rows

)

select
    cast(student_id as bigint) as student_id,
    cast(student_code as {{ dbt.type_string() }}) as student_code,
    cast(first_name as {{ dbt.type_string() }}) as first_name,
    cast(last_name as {{ dbt.type_string() }}) as last_name,
    cast(date_of_birth as date) as date_of_birth,
    cast(gender as {{ dbt.type_string() }}) as gender,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    has_student_code,
    is_duplicate,
    _cdc_extracted_at as _cdc_loaded_at
from flagged
