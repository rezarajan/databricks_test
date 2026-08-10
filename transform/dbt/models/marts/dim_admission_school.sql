{#
  Grain: school (one row per school_id). No RLS post_hook -- admissions
  marts are not part of the sis.* row-level-security model (per mission
  instructions, do NOT add district_row_filter/school_row_filter here).

  Deliberately excludes telephone_number/email/address (org contact stays
  in silver -- stg_adm__schools) even though those columns are not personal
  PII; this mart's column set is intentionally narrow for the admissions
  reporting surface.
#}

select
    school_id,
    school_name,
    sea_code,
    ecce_code,
    school_type,
    education_district,
    authority,
    denominational_board,
    city,
    regional_corporation,
    constituency,
    max_intake_capacity,
    used_capacity,
    enrolled_capacity,
    school_longitude,
    school_latitude,
    created_at,
    updated_at
from {{ ref('stg_adm__schools') }}
