with source as (

    select * from {{ source('bronze', 'school_district_map') }}

),

ranked as (

    -- Source PK is the composite (school_id, valid_from); no surrogate key.
    select
        *,
        {{ cdc_rank(['school_id', 'valid_from']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(school_id as bigint) as school_id,
    cast(district_id as bigint) as district_id,
    cast(valid_from as date) as valid_from,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
