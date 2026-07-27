{#
  Keyed by the surrogate student_id (the CDC/natural-key dedup already
  happened upstream in stg_sis__students); duplicate/missing-identifier flags
  are carried through rather than collapsed, so fact tables that join on
  student_id never orphan a row.
#}

select
    student_id,
    student_code,
    first_name,
    last_name,
    date_of_birth,
    gender,
    has_student_code,
    is_duplicate
from {{ ref('stg_sis__students') }}
