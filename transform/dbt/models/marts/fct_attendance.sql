{#
  Grain: student x attendance_date x class. Only valid-status, non-orphan,
  non-duplicate rows are included -- excluded rows are NOT hidden from the
  platform: they are counted (by defect_type) in dq.dq_source_defect_summary,
  which reads the same is_valid_status / is_orphan_student / is_duplicate
  flags from stg_sis__attendance_events before this filter is applied.
#}

select
    attendance_id,
    student_id,
    school_id,
    class_id,
    attendance_date,
    status_code,
    is_present,
    is_late_arriving
from {{ ref('stg_sis__attendance_events') }}
where is_valid_status
  and not is_orphan_student
  and not is_duplicate
