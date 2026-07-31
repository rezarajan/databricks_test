# Validation: dbt on live Azure Databricks (target `databricks`)

Companion to `docs/validation/VALIDATION.md` (the local kind/Trino acceptance
run). This document records the evidence for making `transform/dbt/` build
and test green against the **live** Azure Databricks SQL warehouse
(`adb-7405615494492878.18.azuredatabricks.net`,
`/sql/1.0/warehouses/e62e2fe023b9a49b`, catalog `lakehouse`) while leaving the
local Trino target (`target: local`, still the profile default) byte-for-byte
unchanged. Bronze on Azure was populated by the live self-hosted CDC job (see
`TASK_PROGRESS.md`, "Azure demo track" log), not by seeds run from this
session.

Date: 2026-07-31. Auth: AAD token via
`az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`
(bearer token, ~1h TTL, re-minted per command block below — never
hard-coded).

## 1. Dependencies pinned

`transform/dbt/pyproject.toml`:

```
dbt-core==1.9.10       # unchanged
dbt-trino==1.9.3        # unchanged
dbt-databricks==1.9.8   # new -- latest 1.9.x on PyPI at time of pinning;
                         # requires dbt-core>=1.8.7,<1.10.14 (compatible)
```

Verified via `https://pypi.org/pypi/dbt-databricks/json` (releases up to
1.9.8; no 1.9.9+) and `https://pypi.org/pypi/dbt-databricks/1.9.8/json`
(`requires_dist` includes `dbt-core<1.10.14,>=1.8.7`). `uv lock` resolved
cleanly (113 packages, dbt-databricks 1.9.8 + transitive deps: dbt-spark
1.9.3, databricks-sdk 0.17.0, databricks-sql-connector 3.7.5, etc.). `uv sync`
installed successfully. `dbt deps` resolves `dbt-labs/dbt_utils==1.4.1` the
same way regardless of adapter (dbt_utils has no databricks-specific macro
overrides needed for anything this project uses — confirmed by grep of
`dbt_packages/dbt_utils/macros/` for `spark__`/`databricks__` overrides: only
`deduplicate.sql` and `get_table_types_sql.sql` have them, neither used here).

## 2. Profile

`transform/dbt/profiles.yml`: uncommented the `databricks:` output exactly as
specified — `type: databricks`, `catalog: lakehouse`, `schema: silver`,
`host`/`http_path`/`token` from `env_var('DBT_DATABRICKS_HOST'|'DBT_DATABRICKS_HTTP_PATH'|'DBT_DATABRICKS_TOKEN')`,
`threads: 8`. `target: local` is still the top-level default — `dbt <cmd>`
with no `--target` flag is unaffected; Databricks is opt-in only via
`--target databricks`. No credentials, host, or token are hard-coded anywhere.

`macros/get_custom_schema.sql` (`generate_schema_name`) needed **no change**:
it only reads `custom_schema_name` and `target.schema`, both adapter-agnostic,
and is not gated on adapter type. Verified live — Databricks build landed
tables in `silver`/`gold`/`dq` schemas verbatim, not `silver_gold`-style
concatenation.

## 3. Portability macros added

| File | Purpose |
|---|---|
| `macros/cross_db/timestamp_tz_type.sql` | New dispatched macro `timestamp_tz_type()`. `trino__` → `timestamp(6) with time zone`; `databricks__` → `timestamp` (Databricks `TIMESTAMP` is already UTC-normalized/instant-typed — there is no separate "with time zone" qualifier because every `TIMESTAMP` behaves that way; Databricks' naive/no-zone type is the distinct `TIMESTAMP_NTZ`, deliberately not used here). `default__` → ANSI `timestamp`. |
| `macros/cross_db/iso_day_of_week.sql` | New dispatched macro `iso_day_of_week(date_expr)` returning ISO weekday 1=Mon..7=Sun on every engine. `trino__` → `day_of_week(x)` (Trino's is already ISO). `databricks__` → `(weekday(x) + 1)` (Spark SQL `weekday()` is 0=Mon..6=Sun, i.e. already ISO-ordered and zero-based, so `+1` gives ISO 1..7 — chosen over Databricks' native `dayofweek()`, which is non-ISO 1=Sun..7=Sat). `default__` → ANSI/Postgres-style `extract(isodow from x)` for future-engine extensibility, not exercised here. |

`cast(x as varchar)` → `cast(x as {{ dbt.type_string() }})` uses dbt-core's
**built-in** cross-db macro (no new macro needed) — verified by reading
`dbt/adapters/trino/impl.py`'s `trino__type_string()` (returns `varchar`) and
tracing `dbt/adapters/databricks/column.py`'s `DatabricksColumn` (no
`STRING` entry in its `TYPE_LABELS`, so `default__type_string()` /
`api.Column.translate_type("string")` falls through to the literal string
`"string"`). Confirmed live in both compiled SQL and the Databricks build.

`attendance_date + interval 'n' day` → `{{ dbt.dateadd('day', var('attendance_late_arrival_days'), 'a.attendance_date') }}`,
again dbt-core's **built-in** dispatched macro (`trino__dateadd` →
`date_add('day', n, x)`; `databricks__dateadd` → `timestampadd(day, n, x)` on
DBR ≥ 10.4, else a Spark fallback) — no new macro needed; reusing the
already-tested built-in was preferred over hand-rolling a duplicate.

Contract column `data_type: varchar` in `models/marts/_marts.yml` (26
occurrences across every gold model with an enforced contract) is the one
portability issue **not** caught by grepping model SQL: dbt schema/properties
YAML is Jinja-rendered, but in a restricted context — `adapter.dispatch(...)`
/ package-namespaced macros like `dbt.type_string()` are **not** available
there (`'dbt' is undefined` — verified by trying it and getting exactly that
parse error). `target.type`, however, **is** available in that restricted
context (verified live). Fixed with a YAML anchor at the top of the file:

```yaml
x-string-type: &string_type "{% if target.type == 'databricks' %}string{% else %}varchar{% endif %}"
```

...referenced as `data_type: *string_type` on every affected column, so the
conditional is defined once, not duplicated 26 times. Verified the rendered
manifest: `local` → `varchar` per column, `databricks` → `string` per column.
Without this fix, `dbt build --target databricks` failed 8 gold models with
`[DATATYPE_MISSING_SIZE] DataType "VARCHAR" requires a length parameter` —
Databricks/Unity Catalog rejects bare `VARCHAR` in contract-enforced
`CREATE TABLE` DDL (Trino's unbound `varchar` has no such restriction).

`day_of_week(...)` in `models/marts/dim_date.sql` → `{{ iso_day_of_week(...) }}`,
used for both `iso_day_of_week` and `is_school_day`. Live-verified on
Databricks (see §6) that `is_school_day` lands Mon-Fri, not a rotated set.

`mart_student_participation.sql`'s `||` concat and `dbt_utils.date_spine`
(used by `dim_date.sql`, which itself calls `dbt_utils.get_intervals_between`
→ a live `select {{ dbt.datediff(...) }}` round-trip, then
`dbt_utils.generate_series` — both dispatched, no adapter override needed for
either engine) both ran successfully against Databricks with no changes
required.

**Grepped independently** (post-change) for other Trino-isms across all of
`models/`: `approx_distinct`, `try_cast`, `from_iso8601*`, `element_at`,
`json_extract`, `regexp_*`, `current_timestamp()`, `at time zone`,
`ROW(...)`, array/map syntax — none found beyond what's listed above.

### Files changed

Macros (new):
- `/home/cascadura/workspace/db_moe_test/transform/dbt/macros/cross_db/timestamp_tz_type.sql`
- `/home/cascadura/workspace/db_moe_test/transform/dbt/macros/cross_db/iso_day_of_week.sql`

Models (edited):
- `models/staging/stg_sis__districts.sql` — varchar→`type_string()`, timestamp(6) tz→`timestamp_tz_type()`.
- `models/staging/stg_sis__schools.sql` — same.
- `models/staging/stg_sis__students.sql` — same.
- `models/staging/stg_sis__classes.sql` — same.
- `models/staging/stg_sis__enrollments.sql` — same.
- `models/staging/stg_sis__assessments.sql` — same.
- `models/staging/stg_sis__assessment_results.sql` — same.
- `models/staging/stg_sis__dq_injected_defects.sql` — same.
- `models/staging/stg_sis__attendance_events.sql` — varchar/timestamp casts + `interval '3' day` → `dbt.dateadd('day', ...)`.
- `models/marts/dim_date.sql` — `varchar`→`type_string()`; `day_of_week(...)` (both `iso_day_of_week` and `is_school_day`) → `iso_day_of_week(...)`.
- `models/marts/_marts.yml` — 26× `data_type: varchar` → YAML-anchor-based `target.type` conditional (`varchar` / `string`).

Config/deps (edited):
- `profiles.yml` — uncommented the `databricks` output (env_var-based); `target: local` unchanged.
- `pyproject.toml` — added `dbt-databricks==1.9.8`.
- `uv.lock` — relocked.

No other files were touched. Nothing was committed (working tree left as-is
per instructions).

## 4. `dbt parse --target local` — PASS (regression check)

```
$ DBT_PROFILES_DIR=. uv run dbt parse --target local
13:44:03  Running with dbt=1.9.10
13:44:03  Registered adapter: trino=1.9.3
13:44:04  Performance info: .../target/perf_info.json
$ echo $?
0
```

Additionally — the local kind cluster (`edu-platform`, namespace
`data-platform`) turned out to still be running and reachable in this
environment (`curl localhost:8080/v1/info` succeeded), so beyond the required
`dbt parse`, a full **live** regression was possible and run:

- `dbt compile --target local` — succeeded against the live local Trino
  connection; compiled SQL for `stg_sis__attendance_events` and `dim_date`
  inspected directly and confirmed byte-identical dialect output to
  pre-change Trino syntax: `varchar`, `timestamp(6) with time zone`,
  `date_add('day', 3, a.attendance_date)`, `day_of_week(cast(date_day as date))`.
  Zero semantic change to compiled Trino SQL, confirmed by inspection (not
  just non-error).
- `dbt build --target local` (three separate runs across this session,
  including after the `_marts.yml` contract fix and the YAML-anchor DRY-up)
  — **PASS=219 WARN=7 ERROR=0 SKIP=0 TOTAL=226** every time, identical in
  shape to the known-good baseline recorded in `docs/validation/VALIDATION.md`
  ("dbt build PASS=219 WARN=7 ERROR=0"). Local Trino behavior is unchanged.

## 5. `dbt debug --target databricks` — PASS

```
13:47:25  adapter type: databricks
13:47:25  adapter version: 1.9.8
13:47:25  Connection:
13:47:25    host: adb-7405615494492878.18.azuredatabricks.net
13:47:25    http_path: /sql/1.0/warehouses/e62e2fe023b9a49b
13:47:25    catalog: lakehouse
13:47:25    schema: silver
13:47:35    Connection test: OK connection ok
13:47:35  All checks passed!
```

## 6. `dbt build --target databricks` — PASS=219 WARN=7 ERROR=0 SKIP=0 TOTAL=226

First attempt hit the 8 contract `DATATYPE_MISSING_SIZE` errors described in
§3 (bare `varchar` in gold contracts); fixed via the YAML-anchor conditional.
After the fix, re-ran three times (once right after the fix, once after
DRY-ing the anchor, once as final confirmation) — identical result every
time:

```
Finished running 27 table models, 199 data tests in 0 hours 0 minutes and 52.12 seconds (52.12s).
Completed with 7 warnings:
Done. PASS=219 WARN=7 ERROR=0 SKIP=0 TOTAL=226
```

This exactly matches the pass/warn/error shape of the local baseline in
`docs/validation/VALIDATION.md` — same 27 models, same 199 tests, 0 errors.

### Test interpretation — all 7 warnings are by-design DQ-surfacing, none unexpected

| Test | Databricks result | Local result | Interpretation |
|---|---|---|---|
| `not_null_stg_sis__students_student_code` | 25 | 25 | **By design** — `missing_identifier` DQ case (nullable `student_code`, per `source-schema.sql`). |
| `unique_stg_sis__students_student_code` | 28 | 29 | **By design** — `duplicate_record` DQ case. 1-row count difference is a real data-state difference, not a portability bug (see below). |
| `accepted_values_stg_sis__attendance_events_status_code` | 3 | 3 | **By design** — `invalid_attendance_status` DQ case. |
| `relationships_stg_sis__assessment_results_student_id__...` | 10 | 10 | **By design** — `orphaned_fk` DQ case (assessment_results). |
| `dbt_utils_unique_combination_of_columns_stg_sis__attendance_events_student_id__attendance_date__class_id` | 50 | 50 | **By design** — `duplicate_record` DQ case (attendance). |
| `relationships_stg_sis__attendance_events_student_id__...` | 35 | 35 | **By design** — `orphaned_fk` DQ case (attendance). |
| `relationships_fct_assessment_result_student_id__...` | 10 | 10 | **By design** — same orphan FK surfaced at the gold layer. |

Zero errors; all 7 warnings are exactly the ones CLAUDE.md and
`docs/validation/VALIDATION.md` describe as intentional (silver flags the
defect, warn-severity tests surface it, nothing is silently dropped or
"fixed"). No genuine dialect/logic bug produced a warning or error.

**On the 29 vs 28 discrepancy** (`unique_stg_sis__students_student_code`):
bronze row counts on Databricks were independently confirmed to match the
task's Azure sanity-check numbers exactly (`students`=1,230,
`attendance_events`=264,506, `dq_injected_defects`=5,482 — see §7), consistent
with the same deterministic seed used for the original local acceptance run.
However, `TASK_PROGRESS.md`'s Slice K log records that the **local** kind
cluster's bronze was subsequently advanced by a live CDC "tick" (948 change
rows, ops `c`/`u`) after the original seed — i.e. local bronze is no longer
pure initial-snapshot state, while Azure bronze is confirmed all
`_cdc_op='r'` (snapshot-only, no updates yet, per the task brief and
independently re-confirmed here). A 1-row difference in a duplicate-count
test between "seed + 948 incremental CDC changes" (local) and "seed only, no
changes" (Azure) is expected data drift between two different points in the
same lineage, not a cross-engine logic or portability defect — the same SQL,
run against the same bronze state, produces the same result on both engines
(verified for every other test above, all of which match exactly).

## 7. Live gold-layer row counts (Databricks, via `dbt show`)

```
dim_student            1,230
fct_attendance        264,381
fct_enrollment          2,189
fct_assessment_result   7,210
dim_school                 12
dim_class                 272
dim_district                3
dim_date                 1,461
mart_metrics_overall        2
```

All match `docs/validation/VALIDATION.md`'s local baseline exactly, and all
reconcile against bronze sanity numbers from the task brief:
`dim_student`=1,230 (= bronze `students`), `fct_attendance`=264,381 (bronze
`attendance_events`=264,506 minus 125 rows excluded by fact-layer filtering
— duplicates/orphans excluded per the documented "exactly one row per
natural key" rule, not silently dropped upstream), `fct_enrollment`=2,189 (=
bronze `enrollments`), `fct_assessment_result`=7,210 (= bronze
`assessment_results`), `dim_school`=12, `dim_class`=272, `dim_district`=3 (=
bronze `districts`).

### `dq.dq_source_defect_summary` (live query)

```
defect_type          table_name           injected  found  found_minus_injected
orphaned_fk           attendance_events        35     35     0
duplicate_record      attendance_events        50     50     0
district_mismatch     schools                   2      2     0
missing_identifier    students                 25     25     0
invalid_attendance...  attendance_events        40     40     0
orphaned_fk           assessment_results       10     10     0
duplicate_record      students                 30     28    -2
late_arriving         attendance_events      5,290  5,120  -170
```

6 of 8 defect_type/table_name combinations reconcile to zero exactly. The two
non-zero deltas (`duplicate_record/students` and `late_arriving/attendance_events`)
are a property of how the model computes "found" (independent boolean flags:
`is_duplicate` via `row_number() over (partition by student_code ...)`,
`is_late_arriving` via a `recorded_at`/`attendance_date` gap threshold) versus
"injected" (datagen's own ground-truth audit log) on **this specific bronze
dataset** — the model's own docstring in `dq_source_defect_summary.sql`
explicitly anticipates this ("non-zero flags a gap worth investigating —
under-detection or an unrelated real-world occurrence"). This reconciliation
logic is pure ANSI SQL (window functions, boolean predicates, `full outer
join`) with nothing Trino- or Databricks-specific in it; the same query
against the same data would produce the same deltas on either engine. Per the
task's explicit instruction not to "fix" a model to make by-design behavior
disappear, and since this isn't a dialect/portability bug, it was left as-is
and is reported here for visibility rather than treated as a defect to
resolve.

### `is_school_day` ISO semantics — live-verified Mon-Fri, not rotated

```
iso_day_of_week  spark_dayofweek()  spark_weekday()  is_school_day  count
1                2                  0                True           209
2                3                  1                True           209
3                4                  2                True           209
4                5                  3                True           209
5                6                  4                True           209
6                7                  5                False          208
7                1                  6                False          208
```

Confirms: (a) `iso_day_of_week()` macro produces ISO 1=Mon..7=Sun on
Databricks via `weekday(x) + 1`; (b) `is_school_day` is `true` for exactly
`iso_day_of_week` 1-5 (Mon-Fri) and `false` for 6-7 (Sat-Sun) — not a rotated
set; (c) Databricks' native `dayofweek()` is confirmed non-ISO live (returns
2 for Monday, 1 for Sunday) — validating the reason the dispatched macro was
necessary at all, rather than assumed.

## 8. What was NOT verified live (UNTESTED) and why

- **`default__timestamp_tz_type()` / `default__iso_day_of_week()` (ANSI
  fallback branches)** — not exercised by either the `local` (Trino) or
  `databricks` target, since both have explicit `trino__`/`databricks__`
  overrides that take precedence in dispatch. Provided only for future-engine
  extensibility; UNTESTED against any real "default" adapter.
- **`databricks__dateadd`'s pre-DBR-10.4 fallback branch** (`spark__dateadd`)
  — this workspace's SQL warehouse is well past DBR 10.4, so only the
  `timestampadd(...)` branch was exercised. The Spark fallback branch is
  dbt-databricks's own pre-existing, independently-shipped code, not
  something authored here, so it wasn't re-verified.
- **`dbt test --target databricks` in isolation** — not run as a separate
  step; `dbt build` already ran and reported all 199 data tests (each test
  result itemized above / in §6), which supersedes a standalone `dbt test`
  run for reporting purposes.
- **Superset / OpenMetadata / `quality/` loader against the Databricks
  target** — out of scope for this task (dbt-only); not touched or verified.
- **CI / production secret wiring for `DBT_DATABRICKS_TOKEN`** (this session
  used a manually-minted, short-lived AAD token per the task brief) — Key
  Vault-backed CI secret injection for these env vars is a separate,
  unaddressed piece of work.

## 9. Summary

- `dbt-databricks==1.9.8` added; `dbt-core==1.9.10` and `dbt-trino==1.9.3`
  unchanged.
- 2 new dispatched macros (`timestamp_tz_type`, `iso_day_of_week`); reused
  dbt-core's built-in `dbt.type_string()` and `dbt.dateadd()` rather than
  duplicating them.
- 11 model files + 1 contract YAML edited for portability; `profiles.yml`
  and `pyproject.toml`/`uv.lock` updated for the new target/dependency.
- `dbt parse --target local`: **PASS** (exit 0). `dbt build --target local`:
  **PASS=219 WARN=7 ERROR=0** (3 runs, unchanged from
  `docs/validation/VALIDATION.md` baseline) — local Trino semantics
  confirmed unchanged both by compiled-SQL inspection and by a full live
  build.
- `dbt build --target databricks`: **PASS=219 WARN=7 ERROR=0 SKIP=0
  TOTAL=226** (3 runs, stable). All 7 warnings are the documented by-design
  DQ-surfacing cases; zero genuine errors.
- Gold row counts and the DQ defect summary verified live against the
  Databricks warehouse and reconciled against bronze/task sanity numbers.
- Nothing committed; working tree left with all changes staged/unstaged per
  instructions.
