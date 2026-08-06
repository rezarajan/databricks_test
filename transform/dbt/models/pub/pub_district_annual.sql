{#
  Public/parent aggregate: district attendance + participation by
  academic_year. No small-cell suppression needed at district grain (every
  district has well over 10 enrolled students). Thin re-exposal of
  mart_metrics_attendance_district. See pub_national_annual.sql's header for
  the "no row filter, grants are the boundary" note.
#}

select
    district_name,
    academic_year,
    enrolled_count,
    attendance_rate,
    assessment_participation_rate,
    avg_assessment_pct
from {{ ref('mart_metrics_attendance_district') }}
