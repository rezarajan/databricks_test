{#
  Grain: guardian (one row per users_id). Same dedupe pattern as
  stg_adm__children.sql: resolve applications_id -> is_current first, then
  row_number() over users_id ordered by users_updated_at desc, since a
  guardian with multiple children/applications appears on multiple
  application-grain rows with an identical users_* payload each time.

  *** PII WARNING ***: this model carries physical_street_address/
  physical_city VERBATIM (silver preserves fidelity). The `silver` schema is
  granted to `edu-admins` ONLY. No gold/pub model may EVER select these two
  columns -- dim_guardian is PII-free by construction (no address/city/login
  timestamps). See macros/pii_guard.sql, which fails the build if a gold/pub
  column name ever matches seeds/pii_registry.csv.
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

),

deduped as (

    select
        *,
        row_number() over (
            partition by users_id
            order by users_updated_at desc
        ) as _guardian_rn
    from current_apps

)

select
    cast(users_id as {{ dbt.type_string() }}) as guardian_id,
    cast(users_sex as {{ dbt.type_string() }}) as sex,
    cast(users_residency as {{ dbt.type_string() }}) as residency,
    cast(users_nationality as {{ dbt.type_string() }}) as nationality,
    cast(users_education as {{ dbt.type_string() }}) as education,
    cast(users_personal_identification_number_type as {{ dbt.type_string() }}) as personal_identification_number_type,
    -- Boolean-ish text, same handling as stg_adm__applications.is_active.
    case
        when users_profile_completed is null then null
        when lower(cast(users_profile_completed as {{ dbt.type_string() }})) in ('true', 't', '1') then true
        when lower(cast(users_profile_completed as {{ dbt.type_string() }})) in ('false', 'f', '0') then false
        else null
    end as profile_completed,
    cast(users_email_verified_at as {{ timestamp_tz_type() }}) as email_verified_at,
    cast(users_last_login_at as {{ timestamp_tz_type() }}) as last_login_at,
    cast(users_created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(users_updated_at as {{ timestamp_tz_type() }}) as updated_at,
    cast(users_deleted_at as {{ timestamp_tz_type() }}) as deleted_at,
    -- *** PII -- physical_street_address/physical_city ***. Admin-only
    -- (silver schema grant). NEVER surface in gold/pub -- dim_guardian is
    -- PII-free by construction.
    cast(users_physical_street_address as {{ dbt.type_string() }}) as physical_street_address,
    cast(users_physical_city as {{ dbt.type_string() }}) as physical_city,
    -- Redacted-at-export TEXT columns (all NULL) -- kept verbatim for
    -- schema parity with the operational dump. Direct identifiers /
    -- contact / national-ID / employment fields:
    cast(users_first_name as {{ dbt.type_string() }}) as first_name,
    cast(users_last_name as {{ dbt.type_string() }}) as last_name,
    cast(users_email as {{ dbt.type_string() }}) as email,
    cast(users_password as {{ dbt.type_string() }}) as password,
    cast(users_remember_token as {{ dbt.type_string() }}) as remember_token,
    cast(users_last_login_ip as {{ dbt.type_string() }}) as last_login_ip,
    cast(users_postal_code as {{ dbt.type_string() }}) as postal_code,
    cast(users_postal_street_address as {{ dbt.type_string() }}) as postal_street_address,
    cast(users_postal_city as {{ dbt.type_string() }}) as postal_city,
    cast(users_same_postal as {{ dbt.type_string() }}) as same_postal,
    cast(users_address_attachment as {{ dbt.type_string() }}) as address_attachment,
    cast(users_authorization_attachment as {{ dbt.type_string() }}) as authorization_attachment,
    cast(users_authorization_attachment_required as {{ dbt.type_string() }}) as authorization_attachment_required,
    cast(users_contact_number as {{ dbt.type_string() }}) as contact_number,
    cast(users_personal_identification_number as {{ dbt.type_string() }}) as personal_identification_number,
    cast(users_personal_identification_number_attachment as {{ dbt.type_string() }}) as personal_identification_number_attachment,
    cast(users_ministers_permit as {{ dbt.type_string() }}) as ministers_permit,
    cast(users_bypass as {{ dbt.type_string() }}) as bypass,
    cast(users_amendments as {{ dbt.type_string() }}) as amendments,
    cast(users_optional_attachment_required as {{ dbt.type_string() }}) as optional_attachment_required,
    cast(users_optional_attachment as {{ dbt.type_string() }}) as optional_attachment,
    cast(users_mobile_contact_number as {{ dbt.type_string() }}) as mobile_contact_number,
    cast(users_other_contact_number as {{ dbt.type_string() }}) as other_contact_number,
    cast(users_occupation as {{ dbt.type_string() }}) as occupation,
    cast(users_employer as {{ dbt.type_string() }}) as employer,
    cast(users_hours_of_employment as {{ dbt.type_string() }}) as hours_of_employment,
    _cdc_extracted_at as _cdc_loaded_at
from deduped
where _guardian_rn = 1
