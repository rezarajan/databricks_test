with source as (

    {{ bronze_source('schools', source_name='bronze_adm', pg_schema='admissions') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(id as {{ dbt.type_string() }}) as school_id,
    cast(sea_code as {{ dbt.type_string() }}) as sea_code,
    cast(ecce_code as {{ dbt.type_string() }}) as ecce_code,
    cast(name as {{ dbt.type_string() }}) as school_name,
    cast(education_district as {{ dbt.type_string() }}) as education_district,
    cast(type as {{ dbt.type_string() }}) as school_type,
    cast(authority as {{ dbt.type_string() }}) as authority,
    cast(denominational_board as {{ dbt.type_string() }}) as denominational_board,
    -- Institutional contact detail (organisational, not personal PII) --
    -- kept in silver for source fidelity; dim_admission_school deliberately
    -- omits all three (org contact stays in silver, per instructions).
    cast(telephone_number as {{ dbt.type_string() }}) as telephone_number,
    cast(email as {{ dbt.type_string() }}) as email,
    cast(address as {{ dbt.type_string() }}) as address,
    cast(building_number as {{ dbt.type_string() }}) as building_number,
    cast(street_name as {{ dbt.type_string() }}) as street_name,
    cast(city as {{ dbt.type_string() }}) as city,
    cast(postal_code as {{ dbt.type_string() }}) as postal_code,
    cast(regional_corporation as {{ dbt.type_string() }}) as regional_corporation,
    cast(constituency as {{ dbt.type_string() }}) as constituency,
    cast(max_intake_capacity as bigint) as max_intake_capacity,
    cast(used_capacity as bigint) as used_capacity,
    cast(enrolled_capacity as bigint) as enrolled_capacity,
    -- WKT `POINT(lon lat)` school location -- an institutional fact, NOT
    -- personal PII (contrast with the home coordinates in
    -- stg_adm__geodata). Named school_* (not bare latitude/longitude) so
    -- seeds/pii_registry.csv's bare-column-name guard never flags these.
    cast(coordinates as {{ dbt.type_string() }}) as coordinates_wkt,
    {{ wkt_point_longitude('coordinates') }} as school_longitude,
    {{ wkt_point_latitude('coordinates') }} as school_latitude,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    cast(deleted_at as {{ timestamp_tz_type() }}) as deleted_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
