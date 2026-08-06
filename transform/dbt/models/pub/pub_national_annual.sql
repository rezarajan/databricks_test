{#
  Public/parent aggregate (docs/analytics-catalog.md §1/§C): national
  attendance + participation by academic_year. No small-cell suppression
  needed at national grain (always many thousands of students). Thin
  re-exposal of the already-governed mart_metrics_overall -- no metric math
  here, per the "no metric math in dashboards/public views" rule. No row
  filter: `pub` is the ONE schema granted wholesale to edu-public, so grants
  (not row filters) are the access boundary for this schema.
#}

select
    academic_year,
    enrolled_count,
    attendance_rate,
    assessment_participation_rate,
    avg_assessment_pct
from {{ ref('mart_metrics_overall') }}
