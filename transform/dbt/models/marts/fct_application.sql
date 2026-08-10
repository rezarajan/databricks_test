{#
  Grain: application (one row per application_id). No RLS post_hook
  (admissions marts sit outside the sis.* row-level-security model).
#}

select
    application_id,
    child_id,
    guardian_id,
    school_id,
    application_year,
    status,
    is_active,
    choice_rank,
    repeated_count,
    school_level,
    created_at,
    updated_at,
    (deleted_at is not null) as is_deleted
from {{ ref('stg_adm__applications') }}
