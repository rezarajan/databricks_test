"""DATA APP: academic year / district / school filters.

Briefer doesn't have a separate "data app" block type distinct from a
Dashboard (verified: docs.briefer.cloud/product/interface-overview.md
describes only Notebook and Dashboard layout modes) -- what the product page
markets as "build data apps using inputs, dropdowns, and date pickers" is a
Dashboard whose Visualization blocks are fed by dataframes filtered through
Input blocks. That's what this file builds: 3 chained dropdown Input blocks
(district depends on nothing; school depends on the selected district; year
is independent) + one filtered query + one chart, re-run automatically each
time a dropdown changes.

Click-path (see ../CLICKPATH.md step 6 for the exact UI steps):
  1. Run Block 1 below (produces the `districts`/`years` lookup dataframes).
  2. Add an Input block, type Dropdown, name it `district_name`. In its
     settings, set "populate from dataframe" -> `districts` -> column
     `district_name`.
  3. Add a second Dropdown Input, name it `academic_year`, populate from
     `years` -> column `academic_year`.
  4. Add Block 2 below as a Python block AFTER both input blocks (Briefer
     runs blocks top-to-bottom; the input variables must exist before this
     block references them) -- it re-queries `dim_school` scoped to whatever
     `district_name` currently resolves to.
  5. Add a third Dropdown Input, name it `school_name`, populate from the
     Block-2 dataframe (`schools_in_district`) -> column `school_name`. This
     is what makes it a *chained*/dependent filter -- its options update
     automatically whenever `district_name` changes and Block 2 re-runs.
  6. Add Block 3 below as the final filtered query + Visualization block.
  7. Switch to Dashboard layout and arrange: 3 inputs across the top, the
     Block-3 chart below.
"""

# --- Block 1 (Python) -------------------------------------------------------
from edu_lakehouse import gold, sql

districts = gold("dim_district")
years = sql("SELECT DISTINCT academic_year FROM lakehouse.gold.mart_metrics_attendance_school ORDER BY academic_year")

# --- [Input block: district_name, dropdown, populated from districts.district_name] ---
# --- [Input block: academic_year, dropdown, populated from years.academic_year] ---

# --- Block 2 (Python) -- depends on the `district_name` input --------------
# `district_name` is a plain Python variable in scope here once the Input
# block above exists and has a selection (Briefer convention -- see
# docs.briefer.cloud/product/inputs.md: "reference the variable name directly
# in subsequent Python blocks").
schools_in_district = sql(
    "SELECT school_id, school_name FROM lakehouse.gold.dim_school s "
    "JOIN lakehouse.gold.dim_district d USING (district_id) "
    "WHERE d.district_name = :district_name "
    "ORDER BY school_name",
    district_name=district_name,  # noqa: F821 -- bound by the Input block, not defined in this file
)

# --- [Input block: school_name, dropdown, populated from schools_in_district.school_name] ---

# --- Block 3 (Python) -- depends on district_name, academic_year, school_name ---
filtered = sql(
    """
    SELECT a.attendance_date, a.attendance_rate, a.present_count, a.absent_count
    FROM lakehouse.gold.agg_attendance_school_daily a
    JOIN lakehouse.gold.dim_school s USING (school_id)
    JOIN lakehouse.gold.dim_date dd ON dd.date_day = a.attendance_date
    WHERE s.school_name = :school_name
      AND dd.academic_year = :academic_year
    ORDER BY a.attendance_date
    """,
    school_name=school_name,  # noqa: F821
    academic_year=academic_year,  # noqa: F821
)
# --> Visualization: line chart, x=attendance_date, y=attendance_rate.
# Empty result is expected/valid if the selected school+year combination has
# no attendance rows yet (e.g. a future academic_year) -- Briefer will just
# render an empty chart, not an error, since the query itself is well-formed.
