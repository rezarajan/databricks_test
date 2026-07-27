# Slice H — Superset assets-as-code report

Scope executed per `docs/validation/agent-briefs/H-superset-assets.md`,
`.claude/agents/analytics-engineer.md`, `platform/contracts/platform-contract.md`,
and slice E's real dbt project (`transform/dbt/models/marts/_marts.yml`,
`models/dq/_dq.yml` + `dq_source_defect_summary.sql`). Only `reporting/` and
this report were touched.

## Counts

| Asset | Count |
|---|---|
| Databases | 1 (`Lakehouse`, Trino) |
| Datasets | 16 (14 physical gold/dq tables + 2 virtual join datasets) |
| Charts | 16 |
| Dashboards | 3 (Executive Overview, Attendance Operations, Data Quality) |
| YAML files (incl. metadata.yaml) | 37 |

## Definition of done

- **YAML validates**: `python yaml.safe_load` over all 37 files under
  `reporting/superset/assets/` — all parse cleanly (0 errors).
- **Columns cross-checked against slice E's real models**: wrote a
  throwaway validation script (not committed) that (a) diffed every chart's
  referenced columns/metrics against its `dataset_uuid`'s declared
  `columns`/`metrics` — 0 mismatches across 16 charts; (b) diffed every
  physical dataset's declared column set 1:1 against the ground-truth
  column lists transcribed from `transform/dbt/models/marts/_marts.yml` and
  `models/dq/_dq.yml` — 0 mismatches across all 14 physical datasets (exact
  set equality, not just subset).
- **Live import**: `curl -m5 localhost:8088/health` → connection refused
  (exit 7). Superset (slice C) is not up in this environment. **Live import
  is UNTESTED** — `import_assets.py` was instead exercised end-to-end short
  of the network call: `uv run python import_assets.py --verify-only`
  correctly detects the unreachable host, prints a clear message, and exits
  1 (not a crash); `build_zip()` was unit-checked directly (37 zip entries
  under an `assets/` root, `zipfile.testzip()` clean, `assets/metadata.yaml`
  present).
- `reporting/superset/pyproject.toml` + `uv.lock` added so the justfile's
  exact invocation, `cd reporting/superset && uv run python import_assets.py`
  (no `--with requests`), actually resolves `requests` — verified this was
  necessary: `uv run python import_assets.py` **fails** with
  `ModuleNotFoundError: No module named 'requests'` when only the script's
  inline PEP 723 metadata is present, because `uv run python <script>.py`
  treats `python` as the command (not the script) and does not parse inline
  metadata in that invocation form — only a project's `pyproject.toml`
  (auto-synced by `uv run` when it finds one in the cwd) fixes it. The
  inline PEP 723 header on `import_assets.py` is kept for the alternate
  `uv run import_assets.py` invocation form documented in the brief.

## Column-mismatch resolutions

1. **`dq_source_defect_summary` is NOT in the `gold` schema.** The brief's
   deliverables list says "gold dq_source_defect_summary", but
   `transform/dbt/dbt_project.yml` maps `models/dq/` to `+schema: dq`
   (verbatim, per `macros/get_custom_schema.sql` — no schema-name
   concatenation). The model physically lands in
   `lakehouse.dq.dq_source_defect_summary`. Resolved by pointing the
   dataset at the real location (`schema: dq`) and reading the brief's
   "gold" as "governed/gold-layer-conceptually," not a literal Trino
   schema; documented in `reporting/superset/README.md`.
2. **`dq.check_results` / `dq.run_summary` / `dq.asset_freshness` did not
   exist yet when this build started** (`quality/` was an empty directory;
   G's own report file did not exist yet either). Datasets were first built
   from the exact column names in `docs/validation/agent-briefs/G-quality-loader.md`,
   with best-guess types. **Slice G landed while this slice was in
   progress** (its commit and `quality/src/edu_quality/trino_loader.py`
   became available mid-build) — re-read the real `CREATE TABLE` DDL there
   and found 4 column-*type* mismatches against my initial guesses (column
   *names* all matched exactly, no changes needed there):
   - `check_results.run_started_at`: real type `varchar` (I had guessed
     `TIMESTAMP`) — it's `str(manifest["metadata"]["generated_at"])`, an
     ISO-8601 string, not a native Trino timestamp.
   - `run_summary.run_started_at`: same fix (`varchar`, not `TIMESTAMP`).
   - `asset_freshness.checked_at` and `asset_freshness.max_loaded_at`: same
     fix (`varchar`, not `TIMESTAMP`).
   - `asset_freshness.age_seconds`: real type `double` (I had guessed
     `BIGINT`) — `float(result.get("max_loaded_at_time_ago_in_s"))` in
     `artifacts.py`.

   Fixed all 4 in the dataset YAMLs: `type: VARCHAR`, kept `is_dttm: true`
   (they are semantically timestamps) and added
   `python_date_format: "%Y-%m-%dT%H:%M:%S.%fZ"` so Superset still parses
   them as temporal for x-axis/time-grain use in the "Source Freshness" and
   "Run Summary Trend" charts; `age_seconds` changed to `DOUBLE`. Re-ran the
   full YAML-validity + column-cross-check scripts afterward — still 0
   errors across all 37 files.

   Also caught, from the same real-code read of `artifacts.py`'s
   `PASSED_STATUSES = {"success", "pass", "partial success"}`,
   `WARNED_STATUSES = {"warn"}`, `FAILED_STATUSES = {"fail", "error", "runtime error"}`:
   `dq_check_results`'s `failed_checks`/`passed_checks` dataset metrics
   originally used literal `status = 'fail'` / `status = 'pass'` equality,
   which would have silently under-counted every model/source-freshness
   result (their `status` values are `'error'`/`'success'`/`'runtime error'`,
   not `'fail'`/`'pass'` — those two literal strings only ever appear on
   *test* rows). Fixed to `status IN ('fail', 'error', 'runtime error')` and
   `status IN ('success', 'pass', 'partial success')` respectively, matching
   the loader's own status-vocabulary sets exactly. `warned_checks` needed
   no change (`WARNED_STATUSES` is the single value `'warn'`).
3. **No row-count-anomaly model exists.** The brief's Dashboard 3 spec says
   "row-count anomalies if slice E built such a model" — it did not
   (`models/dq/` contains only `dq_source_defect_summary.sql`). Omitted
   that panel; noted in the dashboard's `description` field and the
   README.
4. **`AVG(attendance_rate)`-style aggregation, avoided.** The brief
   explicitly forbids "AVG over attendance_rate" as a dataset metric
   pattern ("use the mart's grain correctly"). For marts where the grain
   already matches the display need 1:1 (e.g. `mart_metrics_overall` = 1
   row/academic_year), dataset metrics use `MAX(col)` as a pure alias
   (grain-unique, so `MAX`/`AVG`/`MIN` are numerically identical — `MAX`
   was picked simply so no metric literally reproduces the brief's named
   anti-pattern string). For coarser roll-ups (national daily trend from
   `agg_attendance_district_daily`, attendance-by-grade from
   `agg_attendance_grade_daily`, etc.), metrics instead sum the mart's own
   granular counts and divide, e.g.
   `SUM(present_count) * 1.0 / NULLIF(SUM(recorded_count), 0)` — a
   grain-correct weighted rollup of dbt-computed counts, not a recomputed
   business rule (the rate's *definition* stays in
   `transform/dbt/macros/metrics.sql`). One documented exception:
   `agg_assessment_school.avg_assessment_pct` has no raw-score-sum column
   at gold grain to weight correctly across schools/assessments, so its
   rollup metric is an unweighted `AVG(avg_assessment_pct)` — correct at
   the mart's natural (unique) grain, an approximation if grouped coarser;
   called out in both the dataset YAML's metric description and the
   README.
5. **Two virtual (SQL) datasets added** (`rpt_district_attendance`,
   `rpt_school_attendance`) — plain joins of
   `mart_metrics_attendance_district`/`_school` to `dim_district`/`dim_school`
   purely so dashboard tables/bars show `district_name`/`school_name`
   instead of raw IDs. No aggregation or business math added (a straight
   `SELECT` + `JOIN`, explicit column list, all gold-layer sources only) —
   consistent with "business math stays in dbt" and "gold marts... ONLY."

## UNTESTED / best-effort areas (see `reporting/superset/README.md` for detail)

- **Native filter configuration** (`metadata.native_filter_configuration` in
  Executive Overview's "Academic Year" filter and Attendance Operations'
  "School" filter): hand-authored from memory of Superset's native-filters
  export schema, not validated against a live export/import round-trip.
  Flagged as the single riskiest block in the bundle; fallback documented
  (drop the key to an empty list — dashboards/charts still work standalone).
- **Dashboard `position` grid JSON** (ROOT_ID/GRID_ID/ROW/CHART tree):
  hand-authored from memory of the Superset dashboard-import schema.
  Chart-to-tile linkage uses each tile's `meta.uuid`; `meta.chartId` is a
  placeholder sequential integer (schema requires the field but I believe —
  unverified live — that import resolves the real FK via `uuid`, not this
  integer).
- **Zip layout for `/api/v1/assets/import/`**: files archived under a
  top-level `assets/` directory. If the API rejects this, the README
  documents the fallback (no wrapping folder, four dirs + metadata.yaml at
  zip root).
- **The entire live import path**: Superset unreachable in this
  environment, so `import_assets.py`'s POST to
  `/api/v1/assets/import/` and the post-import dashboard-existence
  verification (`GET /api/v1/dashboard/<slug>` for `executive-overview`,
  `attendance-operations`, `data-quality`) have never actually run against
  a server. Re-run `just superset-init` (or
  `cd reporting/superset && uv run python import_assets.py`) once slice C's
  stack is up; the script is idempotent (`overwrite=true`, stable UUIDs) so
  it's safe to re-run.

## Files

- `reporting/superset/assets/metadata.yaml`
- `reporting/superset/assets/databases/lakehouse.yaml`
- `reporting/superset/assets/datasets/*.yaml` (16 files)
- `reporting/superset/assets/charts/*.yaml` (16 files)
- `reporting/superset/assets/dashboards/*.yaml` (3 files)
- `reporting/superset/import_assets.py` — Superset REST API import + verify script
- `reporting/superset/pyproject.toml`, `uv.lock` — uv project (`requests` only dep)
- `reporting/superset/README.md` — authoring/UUID/re-export conventions + full
  UNTESTED-area writeup
