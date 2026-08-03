"""SHOWCASE: "Intervention Impact" -- pre/post uplift, treated vs. control.

`gold.mart_intervention_impact` is Stream B's deliverable
(feat/datagen-profiles-interventions, docs/plans/phase-next.md "SHARED
INTERFACE"). It did not exist yet on this branch as of 2026-07-31 (checked
live: `SHOW TABLES IN lakehouse.gold` does not list it). This block is
written against the FROZEN signature the plan commits every UI stream to, so
it is a drop-in once Stream B lands -- no changes needed here, just re-run.

Frozen signature (one row per school, metric_date):
  school_id, school_name, district_name, school_profile (thriving/steady/
  struggling/turnaround), is_treated (bool), intervention_type,
  intervention_start (date), metric_date (monthly), months_since_start (int,
  signed), period (pre/post/control), attendance_rate, assessment_avg,
  enrolled_students.
"""

# --- Block 1 (Python) -- defensive: works whether or not the mart exists ---
from edu_lakehouse import sql

try:
    impact = sql("SELECT * FROM lakehouse.gold.mart_intervention_impact")
    impact_available = True
except Exception as exc:  # noqa: BLE001 -- table-not-found from Databricks
    # A missing-table error surfaces as a generic DatabaseError from
    # databricks-sql-connector, not a typed NotFound exception -- catching
    # broadly here is deliberate (any failure means "render the pending
    # placeholder", not "crash the report").
    impact_available = False
    impact_error = str(exc)
    import pandas as pd

    impact = pd.DataFrame(
        columns=[
            "school_id", "school_name", "district_name", "school_profile",
            "is_treated", "intervention_type", "intervention_start",
            "metric_date", "months_since_start", "period",
            "attendance_rate", "assessment_avg", "enrolled_students",
        ]
    )

# --- Block 2 (Markdown) -----------------------------------------------------
# ## Intervention Impact
#
# {{'⚠️ **Pending Stream B** — `gold.mart_intervention_impact` does not exist yet on this warehouse. The chart below will populate automatically once it lands; no edits needed here.' if not impact_available else '✅ Live data.'}}
#
# (Same UNVERIFIED caveat on Markdown `{{ }}` interpolation as the executive
# summary report -- if it doesn't render, just leave a manual placeholder
# text block instead; the point is the Python side degrades gracefully
# either way, which is the part that actually matters.)

# --- Block 3 (Python) -- diff-in-differences bar: treated vs. control ------
if impact_available:
    ddid = (
        impact[impact["period"].isin(["pre", "post", "control"])]
        .groupby(["school_profile", "period"], as_index=False)
        .agg(attendance_rate=("attendance_rate", "mean"), assessment_avg=("assessment_avg", "mean"))
    )
else:
    ddid = impact  # empty, correct columns -- Visualization block renders empty, not broken

# --> Visualization: bar chart, x=school_profile, y=attendance_rate, group/color by period.

# --- Block 4 (Python) -- pre/post line per treated school, marker at intervention_start ---
if impact_available:
    treated_trend = (
        impact[impact["is_treated"]]
        .sort_values(["school_name", "metric_date"])[
            ["school_name", "metric_date", "months_since_start", "attendance_rate", "intervention_start"]
        ]
    )
else:
    treated_trend = impact

# --> Visualization: line chart, x=metric_date, y=attendance_rate, group/color
#     by school_name. Briefer's native line chart has no built-in "vertical
#     marker line" primitive as far as this stream could verify from the
#     docs excerpts fetched -- the pragmatic substitute is coloring/faceting
#     by the `period` column (pre/post/control) so the inflection is visible
#     as a color change along each school's line, or filtering the
#     dashboard's `academic_year`-style input to "months_since_start >= 0"
#     to show only the post-intervention ramp.
