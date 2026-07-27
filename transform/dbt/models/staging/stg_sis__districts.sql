with source as (

    select * from {{ source('bronze', 'districts') }}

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
    cast(district_code as varchar) as district_code,
    cast(district_name as varchar) as district_name,
    cast(region as varchar) as region,
    cast(created_at as timestamp(6) with time zone) as created_at,
    cast(updated_at as timestamp(6) with time zone) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
