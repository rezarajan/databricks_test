# Click-path: reproducing the Briefer content

Briefer (as of this stream's research, 2026-07-31) has **no export/import or
GitOps mechanism** for notebook/report/dashboard content -- the feature is an
open upstream request
([briefercloud/briefer#55](https://github.com/briefercloud/briefer/issues/55),
unresolved), and the project's own Prisma/CRDT (Yjs) storage model keeps
document content in its Postgres metadata DB, not as portable files. So
unlike `reporting/superset/` (whose dashboards ARE code, imported via REST),
the Briefer content here is versioned as the *source* for each block
(`content/*.py`) plus this exact numbered UI sequence to paste it back in.
Everything in `content/*.py` is live-verified against the real warehouse
(see the file headers / `docs/validation/briefer-databricks-connectivity.md`)
-- only the Briefer-side click sequence below is unverified (no live Briefer
instance in this environment; see `infra/azure/modules/briefer-runtime/README.md`
"Untested / known gaps").

## Prerequisites

1. Briefer deployed and reachable (`terraform output -raw app_fqdn` from
   `infra/azure/envs/dev` after an operator apply) and logged in.
2. The jupyter runtime built from `jupyter-image/Dockerfile` (so
   `from edu_lakehouse import gold, dq, sql` works in every Python block
   without per-notebook setup) -- see `infra/azure/modules/briefer-runtime/README.md`
   "Images". If you're testing against a stock (non-derived) jupyter image
   instead, paste the contents of `edu_lakehouse.py` into the first cell of
   every notebook before anything that imports it.

## 1. Create the workspace / pages

1. Log in, create (or open) a workspace.
2. Create three pages (Briefer calls these "Notebooks" in the sidebar, each
   independently switchable to Dashboard layout): `Executive Summary`,
   `Attendance Operations`, `Intervention Impact`. Create a fourth,
   `Filters (Data App)`, for the filtered data-app page.

## 2. Executive Summary report (`content/00_report_executive_summary.py`)

1. Open the `Executive Summary` page (starts in Notebook layout).
2. Add a Markdown block, paste **Block 1**'s comment content (the title).
3. Add a Python block, paste **Block 2**'s code, run it.
4. Add a Markdown block, paste **Block 3**'s comment content (try the
   `{{ }}` variables first; if they don't render, use 4 "Big Number"
   Visualization blocks against the `overall`/`latest` dataframe instead --
   see the UNVERIFIED note in the file).
5. Add a Python block, paste **Block 4**, run it. Add a Visualization block
   immediately after it: chart type Line, x=`attendance_date`,
   y=`attendance_rate`.
6. Add a Python block, paste **Block 5**, run it. Add a Visualization block:
   chart type Bar, x=`district_name`, y=`attendance_rate`.

## 3. Attendance Operations dashboard (`content/01_dashboard_attendance_operations.py`)

1. Open the `Attendance Operations` page.
2. Paste Blocks 1-4 as Python blocks, in order, running each. Add the
   Visualization block described in that block's trailing comment
   immediately after it (Line/Bar/Table/Bar as noted).
3. Click **Dashboard** (top right) to switch layout modes. Drag each
   Visualization tile into the grid: trend line full-width top, the two bar
   charts side by side, the table below.

## 4. Filters / Data App (`content/02_dataapp_filters.py`)

Chained dropdowns -- order matters, each Input block must be added AFTER the
Python block whose dataframe it reads from, and BEFORE the Python block that
reads ITS variable:

1. Python block: **Block 1** (produces `districts`, `years`).
2. Input block, type **Dropdown**, name `district_name`. Settings: populate
   from dataframe `districts`, column `district_name`.
3. Input block, type **Dropdown**, name `academic_year`. Settings: populate
   from dataframe `years`, column `academic_year`.
4. Python block: **Block 2** (reads `district_name` from step 2; produces
   `schools_in_district`).
5. Input block, type **Dropdown**, name `school_name`. Settings: populate
   from dataframe `schools_in_district`, column `school_name`. Changing
   `district_name` (step 2) re-runs Block 2, which repopulates this
   dropdown's options -- that's the "chained filter" behavior.
6. Python block: **Block 3** (reads all three input variables; produces
   `filtered`). Add a Visualization block: Line, x=`attendance_date`,
   y=`attendance_rate`.
7. Switch to Dashboard layout, arrange the 3 inputs across the top and the
   chart below -- this the "data-app with input filters" deliverable.

## 5. Intervention Impact showcase (`content/03_intervention_impact_stub.py`)

1. Open the `Intervention Impact` page.
2. Paste Block 1 (Python), run it. As of this branch it will resolve
   `impact_available = False` -- that's correct, not a bug (Stream B hasn't
   landed `gold.mart_intervention_impact` yet).
3. Paste Block 2 (Markdown) -- or, since the `{{ }}`-in-Markdown mechanism is
   unverified, just add a plain text block reading "Pending Stream B" for
   now and delete it once real data lands.
4. Paste Blocks 3 and 4 (Python), run them -- both degrade to empty-but-
   correctly-shaped dataframes today. Add the two Visualization blocks
   described in their trailing comments (Bar grouped by period; Line grouped
   by school_name) now, against the empty dataframes -- once Stream B's mart
   lands and you re-run Blocks 1/3/4, the same charts populate with no
   further edits.

## 6. Sharing

Publish/share each page per `docs.briefer.cloud/product/sharing.md`
(unverified in this environment -- consult that page live) so viewers reach
the Container App's public/VNet-internal FQDN
(`terraform output -raw app_fqdn`) without needing an editor seat.
