{#
  Subtype dim of dim_admission_school (supertype/subtype pattern): one row
  per ECCE (Early Childhood Care & Education) centre only. Grain --
  school_id (conformed key; joins to fct_application.school_id exactly
  like the supertype).

  Why: removes the structurally-NULL columns the unified dim carries for
  this type (sea_code and denominational_board never occur on ECCE
  centres in this export -- 0/152) and scopes ecce_code to the only rows
  where it is meaningful. Real source defects surface as warns rather
  than being hidden by the supertype's mixed population: 2 centres lack
  an ecce_code and one code value is shared by two centres (149 distinct
  across 150 populated). Shared attributes (incl. geo enrichment +
  location_inferred provenance) are inherited from the supertype.
#}

select
    school_id,
    school_name,
    ecce_code,
    education_district,
    authority,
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
where school_type = 'ecce'
