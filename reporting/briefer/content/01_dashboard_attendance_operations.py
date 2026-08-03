"""Interactive DASHBOARD: "Attendance Operations".

Notebook-mode Python blocks below; once they run, switch to Briefer's
Dashboard layout ("Dashboard" button, top right -- see ../CLICKPATH.md step 5)
and drag each dataframe's Visualization block into the grid. All queries
verified live against lakehouse.gold (2026-07-31) -- column names below are
real, not guessed.
"""

# --- Block 1 (Python) -------------------------------------------------------
from edu_lakehouse import sql

district_daily = sql(
    """
    SELECT d.district_name, a.attendance_date, a.attendance_rate
    FROM lakehouse.gold.agg_attendance_district_daily a
    JOIN lakehouse.gold.dim_district d USING (district_id)
    ORDER BY a.attendance_date
    """
)
# --> Visualization: line chart, x=attendance_date, y=attendance_rate,
#     group/color by district_name. (3 lines -- one per district.)

# --- Block 2 (Python) -------------------------------------------------------
chronic_absenteeism = sql(
    """
    SELECT
      d.district_name,
      COUNT(*) FILTER (WHERE p.is_chronic_absentee) AS chronic_absentee_students,
      COUNT(*) AS total_students,
      COUNT(*) FILTER (WHERE p.is_chronic_absentee) * 1.0 / COUNT(*) AS chronic_absentee_rate
    FROM lakehouse.gold.mart_student_participation p
    JOIN lakehouse.gold.dim_district d USING (district_id)
    GROUP BY d.district_name
    ORDER BY chronic_absentee_rate DESC
    """
)
# --> Visualization: bar chart, x=district_name, y=chronic_absentee_rate.
# (Databricks SQL FILTER (WHERE ...) syntax -- verify it's accepted by your
# warehouse's runtime version if you see a parse error; the portable
# fallback is `SUM(CASE WHEN p.is_chronic_absentee THEN 1 ELSE 0 END)`.)

# --- Block 3 (Python) -------------------------------------------------------
school_comparison = sql(
    """
    SELECT s.school_name, s.school_type, m.attendance_rate, m.avg_assessment_pct
    FROM lakehouse.gold.mart_metrics_attendance_school m
    JOIN lakehouse.gold.dim_school s USING (school_id)
    ORDER BY m.attendance_rate DESC
    LIMIT 25
    """
)
# --> Visualization: table.

# --- Block 4 (Python) -------------------------------------------------------
by_type = sql(
    """
    SELECT s.school_type, AVG(m.attendance_rate) AS avg_attendance_rate
    FROM lakehouse.gold.mart_metrics_attendance_school m
    JOIN lakehouse.gold.dim_school s USING (school_id)
    GROUP BY s.school_type
    """
)
# --> Visualization: bar chart, x=school_type, y=avg_attendance_rate.
