{#
  Grain: geodata record (one row per geodata_id). Present on only ~55% of
  parent_portal rows (geocoding is optional/best-effort) -- filtered to
  `geodata_id is not null` before deduping. Same CDF dedupe subtlety as
  stg_adm__children/stg_adm__guardians: resolve applications_id ->
  is_current first, then row_number() over geodata_id.

  *** HIGH-SENSITIVITY PII WARNING ***: geodata_coordinates is the guardian's
  PRECISE HOME location (~14 decimal places WGS84), not the town-level
  approximation used for school coordinates. Admin-only (silver schema
  grant). This model's output (home_longitude/home_latitude/
  formatted_address) must NEVER be joined into any gold/pub model at
  user/child grain -- there is no gold model in this project that reads
  stg_adm__geodata at all; if one is ever added, it must aggregate with a
  k-anonymity floor (mirroring the sis domain's mart_geo_coverage_cells
  pattern) before it can be exposed. macros/pii_guard.sql's on-run-end check
  will fail the build if home_longitude/home_latitude/formatted_address ever
  land in gold/pub regardless.
#}

with source as (

    {{ bronze_source('parent_portal', source_name='bronze_adm', pg_schema='admissions') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['applications_id']) }} as _cdc_rn
    from source

),

current_apps as (

    select * from ranked
    where {{ cdc_is_current() }}
      and geodata_id is not null

),

deduped as (

    select
        *,
        row_number() over (
            partition by geodata_id
            order by geodata_updated_at desc
        ) as _geodata_rn
    from current_apps

)

select
    cast(geodata_id as {{ dbt.type_string() }}) as geodata_id,
    cast(geodata_user_id as {{ dbt.type_string() }}) as guardian_id,
    cast(geodata_coordinates as {{ dbt.type_string() }}) as coordinates_wkt,
    {{ wkt_point_longitude('geodata_coordinates') }} as home_longitude,
    {{ wkt_point_latitude('geodata_coordinates') }} as home_latitude,
    cast(geodata_formatted_address as {{ dbt.type_string() }}) as formatted_address,
    cast(geodata_created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(geodata_updated_at as {{ timestamp_tz_type() }}) as updated_at,
    _cdc_extracted_at as _cdc_loaded_at
from deduped
where _geodata_rn = 1
