"""Notion-style REPORT: "Executive Summary" (page 1 of the Briefer workspace).

This is the data-prep half of a Briefer notebook laid out as a Notion-style
document: alternating Markdown blocks (prose) and Python blocks (data), with
native Briefer Visualization blocks attached to the dataframes each Python
block produces. Briefer has no export/import for this content (see
../CLICKPATH.md and the "content-as-code" note in ../README.md) -- this file
is the versioned source of truth for the Python block bodies; paste each
`# --- Block N` section into its own Python block, in order, per the click-path.

Uses only gold marts that exist today (mart_intervention_impact is Stream
B's -- see 03_intervention_impact_stub.py for that one, stubbed).
"""

# --- Block 1 (Markdown) ---------------------------------------------------
# # Education Data Platform — Executive Summary
#
# One page. Four numbers, one trend, one district comparison. Built on
# `lakehouse.gold.mart_metrics_overall` / `mart_metrics_attendance_district`
# / `agg_attendance_district_daily`, queried via `edu_lakehouse` (Briefer has
# no native Databricks connector -- see the platform README for why).

# --- Block 2 (Python) ------------------------------------------------------
from edu_lakehouse import gold

overall = gold("mart_metrics_overall")
latest = overall.sort_values("academic_year", ascending=False).iloc[0]

import math


def _pct_or_none(value):
    # avg_assessment_pct / assessment_participation_rate are both null for
    # academic years with no assessments recorded yet (verified live: 2026,
    # the current in-progress year).
    return None if math.isnan(value) else round(value * 100, 1)


attendance_rate_pct = round(latest["attendance_rate"] * 100, 1)
enrolled_students = int(latest["enrolled_count"])
assessment_avg = None if math.isnan(latest["avg_assessment_pct"]) else round(latest["avg_assessment_pct"], 1)
assessment_participation_pct = _pct_or_none(latest["assessment_participation_rate"])
latest_year = latest["academic_year"]

# --- Block 3 (Markdown) ----------------------------------------------------
# ## {{latest_year}} at a glance
#
# | Attendance rate | Enrolled students | Assessment avg | Assessment participation |
# |---|---|---|---|
# | {{attendance_rate_pct}}% | {{enrolled_students}} | {{assessment_avg}} | {{assessment_participation_pct}}% |
#
# UNVERIFIED: Briefer's docs confirm `{{ variable }}` interpolation inside
# SQL blocks but do not say whether Markdown/text blocks support the same
# syntax -- try it live first. If Markdown doesn't interpolate, the reliable
# fallback (click-path preferred either way -- more "Notion-like", updates
# live) is 4 separate "Big Number" Visualization blocks reading straight off
# the `overall` dataframe from Block 2; see CLICKPATH.md step 3.

# --- Block 4 (Python) ------------------------------------------------------
from edu_lakehouse import sql

national_trend = sql(
    """
    SELECT
      attendance_date,
      SUM(present_count) * 1.0 / NULLIF(SUM(recorded_count), 0) AS attendance_rate
    FROM lakehouse.gold.agg_attendance_district_daily
    GROUP BY attendance_date
    ORDER BY attendance_date
    """
)
# --> Visualization block: line chart, x=attendance_date, y=attendance_rate.

# --- Block 5 (Python) ------------------------------------------------------
district_comparison = sql(
    """
    SELECT d.district_name, m.attendance_rate, m.avg_assessment_pct
    FROM lakehouse.gold.mart_metrics_attendance_district m
    JOIN lakehouse.gold.dim_district d USING (district_id)
    WHERE m.academic_year = :year
    ORDER BY m.attendance_rate DESC
    """,
    year=latest_year,
)
# --> Visualization block: bar chart, x=district_name, y=attendance_rate.
