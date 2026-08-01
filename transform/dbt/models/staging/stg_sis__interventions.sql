with source as (

    {{ bronze_source('interventions', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['intervention_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(intervention_id as bigint) as intervention_id,
    cast(school_id as bigint) as school_id,
    cast(intervention_type as {{ dbt.type_string() }}) as intervention_type,
    cast(start_date as date) as start_date,
    cast(description as {{ dbt.type_string() }}) as description,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
