# Validation: Briefer's Databricks work-around (Stream D)

Companion to `reporting/briefer/README.md` and
`infra/azure/modules/briefer-runtime/README.md`. Records what was actually
exercised live for the Briefer stream (`feat/ui-briefer`) vs. what is
authored-but-unverified. No Briefer instance was deployed in this
environment (no `tofu apply`, shared state, per the global rule) -- what
*was* verified is the piece that carries the real risk in this stream's
design: whether `edu_lakehouse.py`'s Python-block work-around actually
queries the live serverless warehouse correctly.

Date: 2026-07-31. Auth: AAD token via
`az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`
(bearer token, re-minted per session -- never hard-coded; PRODUCTION/real
deployment uses a Key Vault-backed Databricks PAT instead, see the two
READMEs above). Target: `adb-7405615494492878.18.azuredatabricks.net`,
warehouse `/sql/1.0/warehouses/e62e2fe023b9a49b`, catalog `lakehouse`.

## 1. `databricks-sql-connector` accepts an AAD access token as `access_token`

Not just PATs -- confirmed live: `databricks.sql.connect(server_hostname=...,
http_path=..., access_token=<AAD bearer token>)` authenticates successfully
against the Azure Databricks SQL warehouse. This is what let this stream do
read-only verification without a real Databricks PAT ever existing outside
Key Vault (the connector's own PAT auth path is what production uses; the
AAD path is what this stream's own testing used).

## 2. `edu_lakehouse.py` end-to-end, exactly as committed

```
$ cd reporting/briefer && uv sync && uv run python validate_connectivity.py
Connecting to adb-7405615494492878.18.azuredatabricks.net/sql/1.0/warehouses/e62e2fe023b9a49b ...
  current_catalog='lakehouse' today=2026-07-31
  OK  gold.mart_metrics_overall: 2 row(s) sampled, 8 column(s)
  OK  gold.mart_metrics_attendance_district: 3 row(s) sampled, 9 column(s)
  OK  gold.dim_district: 3 row(s) sampled, 4 column(s)
  OK  dq.check_results: 3 row(s) sampled, 13 column(s)
  OK  dq.dq_source_defect_summary: 3 row(s) sampled, 5 column(s)
  OK  dq.asset_freshness: 3 row(s) sampled, 7 column(s)
  OK  gold.mart_intervention_impact: absent as expected (pending Stream B)

All connectivity checks passed.
```

`ruff check .` (reporting/briefer/, incl. `content/*.py`): all checks passed.

## 3. `fetchall_arrow()` doesn't work out of the box -- root-caused, worked around

`databricks-sql-connector` 4.4.0 does not install `pyarrow` by default
(confirmed: `cursor.fetchall_arrow().to_pandas()` raises `AttributeError:
'ColumnTable' object has no attribute 'to_pandas'` -- the connector silently
falls back to a plain `ColumnTable` shim without pyarrow present, rather than
erroring at connect time). `edu_lakehouse.sql()` deliberately uses
`cursor.fetchall()` + `cursor.description` to build the pandas DataFrame
instead, avoiding the pyarrow dependency entirely (documented in the
function's docstring so a future contributor doesn't "fix" it back to
`fetchall_arrow()` without knowing why it was avoided).

## 4. Named-parameter binding (`:name`) confirmed live

`cursor.execute("SELECT :x AS x", {"x": 42})` returns `[Row(x=42)]` --
`edu_lakehouse.sql(query, **params)`'s parameter binding is real, not
theoretical. Exercised for real in `content/02_dataapp_filters.py`'s
district/school/year filters (see below) and
`content/00_report_executive_summary.py`'s `academic_year` filter.

## 5. Every query in `content/*.py` was actually run against the live warehouse

Not just written against the schema from memory -- each block's SQL was
executed via `edu_lakehouse.sql()`/`gold()`/`dq()` against the real warehouse
while authoring the content files, including:

- `00_report_executive_summary.py`: KPI aggregation (with the NaN-guard for
  `avg_assessment_pct`/`assessment_participation_rate` on the still-in-
  progress `2026` academic year -- both genuinely null in the live data, not
  a bug), national trend (250 rows), district comparison (3 rows).
- `01_dashboard_attendance_operations.py`: district daily trend (750 rows),
  chronic absenteeism by district (`FILTER (WHERE ...)` syntax confirmed
  accepted by the warehouse), school comparison (24 rows), school-type
  breakdown.
- `02_dataapp_filters.py`: the full chained-filter path -- districts (3),
  schools-in-district scoped by a bound `:district_name` parameter (4
  schools for East District), attendance trend scoped by bound
  `:school_name`/`:academic_year` (150 rows for East Primary School 4,
  2025).
- `03_intervention_impact_stub.py`: confirmed the **absence** of
  `gold.mart_intervention_impact` produces the expected
  `[TABLE_OR_VIEW_NOT_FOUND]` error from Databricks (not some other failure
  mode), and that the file's `try/except` correctly degrades to a 0-row,
  correctly-13-columned DataFrame rather than crashing -- verified by
  running the exact block logic and inspecting `impact_available` (`False`),
  `impact.shape` (`(0, 13)`), and `impact.columns` (all 13 frozen-signature
  columns, exact names).

## 6. Live gold/dq schema (as introspected, used to keep `content/*.py` accurate)

`DESCRIBE lakehouse.<table>` run against every table referenced in
`content/*.py`; column names/types there are real, not guessed. Full gold
table list as of 2026-07-31 (`SHOW TABLES IN lakehouse.gold`):
`agg_assessment_school`, `agg_attendance_district_daily`,
`agg_attendance_grade_daily`, `agg_attendance_school_daily`, `dim_class`,
`dim_date`, `dim_district`, `dim_school`, `dim_student`,
`fct_assessment_result`, `fct_attendance`, `fct_enrollment`,
`mart_metrics_attendance_district`, `mart_metrics_attendance_school`,
`mart_metrics_overall`, `mart_student_participation` -- **no
`mart_intervention_impact`** (confirms the stub is correctly labeled
"pending Stream B", not stale).

## What was NOT verified (Briefer-side)

Everything on the Briefer application side itself: the actual UI click-path
in `CLICKPATH.md`, whether Markdown blocks support `{{ }}` interpolation,
Input-block dropdown population mechanics, Dashboard drag-and-drop, the
custom jupyter image actually building/running (`jupyter-image/Dockerfile`
authored, not built -- no Azure creds / no guaranteed local Docker daemon in
this environment), and the `api` <-> `jupyter` cross-Container-App
JUPYTER_PROTOCOL=https wiring in `infra/azure/modules/briefer-runtime/`.
All flagged inline in the relevant READMEs; none of them affect the piece
this document verifies (the Databricks connectivity work-around itself,
which is the part with no upstream Briefer precedent to lean on).
