{#
  Grain: application (one row per applications_id). The bronze source
  (bronze_adm.lb_parent_portal_history) is application-grain already --
  every children_*/users_*/geodata_* column on a given row is just that
  application's denormalized child/guardian/geodata, so this model selects
  ONLY the applications_* columns (stripping the prefix) and leaves the
  entity extraction to stg_adm__children / stg_adm__guardians /
  stg_adm__geodata. CDC resolution happens once here, on applications_id --
  the entity-grain models re-resolve on applications_id too (each is an
  independent read of the same bronze source) before deduping down to their
  own entity key, per the "CDF dedupe subtlety" note in the mission brief.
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

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

)

select
    cast(applications_id as {{ dbt.type_string() }}) as application_id,
    cast(applications_child_id as {{ dbt.type_string() }}) as child_id,
    cast(applications_school_id as {{ dbt.type_string() }}) as school_id,
    cast(applications_guardian_id as {{ dbt.type_string() }}) as guardian_id,
    cast(applications_year as bigint) as application_year,
    cast(applications_status as {{ dbt.type_string() }}) as status,
    cast(applications_school_level as {{ dbt.type_string() }}) as school_level,
    -- rank is nullable (not every application carries a ranked choice);
    -- cast to bigint tolerates either an integral or floating-point source
    -- representation (e.g. 3 or 3.0) without a string-parse failure.
    cast(applications_rank as bigint) as choice_rank,
    cast(applications_repeated as bigint) as repeated_count,
    -- Source `active` is a boolean-ish text column ('True'/'False'/NULL,
    -- observed case-insensitively) rather than a native boolean at bronze
    -- landing; a plain `cast(... as boolean)` is not guaranteed to accept
    -- that text representation identically on every engine, so parse it
    -- explicitly instead of relying on an implicit string->boolean cast.
    case
        when applications_active is null then null
        when lower(cast(applications_active as {{ dbt.type_string() }})) in ('true', 't', '1') then true
        when lower(cast(applications_active as {{ dbt.type_string() }})) in ('false', 'f', '0') then false
        else null
    end as is_active,
    cast(applications_siblings as {{ dbt.type_string() }}) as siblings,
    cast(applications_snapshot as {{ dbt.type_string() }}) as snapshot,
    cast(applications_phase as {{ dbt.type_string() }}) as phase,
    cast(applications_transfer_from_id as {{ dbt.type_string() }}) as transfer_from_id,
    cast(applications_denial_reason as {{ dbt.type_string() }}) as denial_reason,
    cast(applications_denial_comment as {{ dbt.type_string() }}) as denial_comment,
    cast(applications_application_note as {{ dbt.type_string() }}) as application_note,
    cast(applications_special_interests as {{ dbt.type_string() }}) as special_interests,
    cast(applications_has_volunteer_experience as {{ dbt.type_string() }}) as has_volunteer_experience,
    cast(applications_volunteer_days as {{ dbt.type_string() }}) as volunteer_days,
    cast(applications_apply_reason as {{ dbt.type_string() }}) as apply_reason,
    cast(applications_ecce_beliefs as {{ dbt.type_string() }}) as ecce_beliefs,
    cast(applications_parental_involvement as {{ dbt.type_string() }}) as parental_involvement,
    cast(applications_operations_consent as {{ dbt.type_string() }}) as operations_consent,
    cast(applications_created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(applications_updated_at as {{ timestamp_tz_type() }}) as updated_at,
    cast(applications_deleted_at as {{ timestamp_tz_type() }}) as deleted_at,
    _cdc_extracted_at as _cdc_loaded_at
from current_rows
