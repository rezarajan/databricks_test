with source as (

    {{ bronze_source('districts', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['district_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(district_id as bigint) as district_id,
    cast(district_code as {{ dbt.type_string() }}) as district_code,
    cast(district_name as {{ dbt.type_string() }}) as district_name,
    cast(region as {{ dbt.type_string() }}) as region,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
