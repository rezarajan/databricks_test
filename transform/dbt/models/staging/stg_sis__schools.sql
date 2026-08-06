with source as (

    {{ bronze_source('schools', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['school_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(school_id as bigint) as school_id,
    cast(school_code as {{ dbt.type_string() }}) as school_code,
    cast(school_name as {{ dbt.type_string() }}) as school_name,
    -- School's own claimed district; deliberately NOT reconciled here.
    -- district_mismatch_flag (vs school_district_map) is computed in
    -- gold.dim_school, never silently resolved in silver.
    cast(district_id as bigint) as district_id,
    cast(school_type as {{ dbt.type_string() }}) as school_type,
    -- Narrative archetype (thriving/steady/struggling/turnaround); see
    -- gold.mart_intervention_impact and platform/contracts/source-schema.sql.
    cast(school_profile as {{ dbt.type_string() }}) as school_profile,
    -- School board/denomination (T&T reality: Government + denominational
    -- boards); see platform/contracts/source-schema.sql.
    cast(denomination as {{ dbt.type_string() }}) as denomination,
    -- Approximate, town-level WGS84 campus coordinates. Institutional fact,
    -- NOT PII -- staff-visible and publishable (contrast with
    -- stg_sis__students.home_latitude/home_longitude below). See
    -- docs/analytics-catalog.md §9 "Geospatial analytics".
    cast(latitude as double) as latitude,
    cast(longitude as double) as longitude,
    cast(opened_on as date) as opened_on,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
