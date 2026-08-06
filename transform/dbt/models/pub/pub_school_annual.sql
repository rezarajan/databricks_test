{#
  Public/parent aggregate: published SCHOOL-level annual rates. SMALL-CELL
  SUPPRESSION: only rows with enrolled_count >= 10 are published (a school
  with fewer than 10 enrolled students in a year would make individual
  students' attendance/scores back-calculable from the aggregate, so those
  rows are withheld from the public view entirely -- not nulled out, not
  flagged, simply absent). Thin re-exposal of mart_metrics_attendance_school.
  See pub_national_annual.sql's header for the "no row filter, grants are
  the boundary" note.
#}

select
    school_name,
    district_name,
    academic_year,
    enrolled_count,
    attendance_rate,
    assessment_participation_rate,
    avg_assessment_pct
from {{ ref('mart_metrics_attendance_school') }}
where enrolled_count >= 10
