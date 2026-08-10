{#
  Subtype dim of dim_admission_school (supertype/subtype pattern): one row
  per PRIMARY school only. Grain -- school_id (conformed key; joins to
  fct_application.school_id exactly like the supertype).

  Why: the unified dim mixes ecce/primary, so type-specific attributes are
  structurally NULL for the other type (ecce_code is NULL for every
  primary school, sea_code for every ECCE centre). Subtyping removes those
  guaranteed-NULL columns entirely AND upgrades what the supertype could
  only warn about into enforceable tests: in this export every primary
  school has a unique sea_code (487/487), so here sea_code is
  not_null + unique. denominational_board only occurs on primary schools
  (the Government Assisted board schools), so it lives here and not on
  dim_ecce_centre. Shared attributes (incl. the geo enrichment +
  location_inferred provenance) are inherited from the supertype.
#}

select
    school_id,
    school_name,
    sea_code,
    education_district,
    authority,
    denominational_board,
    city,
    regional_corporation,
    constituency,
    location_inferred,
    max_intake_capacity,
    used_capacity,
    enrolled_capacity,
    school_longitude,
    school_latitude,
    created_at,
    updated_at
from {{ ref('dim_admission_school') }}
where school_type = 'primary'
