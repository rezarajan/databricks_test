# Slice B — Seeded operational data generator: report

## Summary

Built `datagen/` as a uv project (`edu_datagen` package, `edu-datagen` console
script, Python >=3.12, `psycopg[binary]`). Implements `edu-datagen seed`,
`edu-datagen tick`, `edu-datagen summary` per the brief. Generation is pure
Python (no Faker; seeded `random.Random` sub-streams keyed by
`(seed, *context)` — see `detrand.py`), fully DB-free and unit-tested;
`db.py`/`tick.py`'s `run_tick` are the only DB-touching code. `uv run pytest`
(43 tests) and `uv run ruff check .` are clean. All three commands were
verified **end-to-end against a real throwaway Postgres 16** container
(`sis-datagen-test`, port 5544 as instructed, removed after verification) —
schema creation from `platform/contracts/source-schema.sql`, insert of the
full scale=1.0 dataset, `tick` advancing multiple days, and `summary`. Row
counts and every defect-type count were cross-checked with raw SQL against
the live DB and match the in-memory generation exactly.

## Contract note (no shared files touched)

`platform/contracts/source-schema.sql` was updated by another
agent/orchestrator process partway through this session to add
`sis.dq_injected_defects` (10 `CREATE TABLE` statements total now, not 9).
I did **not** edit that file — per my instructions I touched only `datagen/`
and this report. I adapted `datagen` to the table as committed:
`record_pk` is declared `TEXT NOT NULL` there (not `BIGINT`), so
`defects.py`'s `_log()` stores `str(record_pk)` and `db.ensure_schema()`
executes the contract file verbatim with no supplemental DDL of its own
(my first draft had created the table itself before noticing the contract
had been updated to include it; that fallback DDL was removed once
confirmed redundant).

**Bug found and fixed via the live-DB smoke test**: `source-schema.sql`'s
`students.student_code` column has a comment containing a literal semicolon
(`-- natural key; NULLABLE on purpose...`). My first DDL-statement splitter
naively split on every `;`, truncating the `CREATE TABLE sis.students`
statement mid-column-list and raising a Postgres syntax error. Fixed by
stripping `--` line comments before splitting
(`db._strip_line_comments`/`db._split_statements`), with a regression test
(`tests/test_db_ddl_split.py`) that parses the real contract file and checks
every statement ends in `)`.

## Deliverables

* `datagen/pyproject.toml` — `edu-datagen` script, deps `psycopg[binary]`;
  dev deps `pytest`, `ruff`; `uv.lock` present (pinned).
* `datagen/src/edu_datagen/`:
  * `namesdata.py` — fixed name/region/subject/grade-range lists (no Faker).
  * `detrand.py` — `rng_for(seed, *parts)`: every per-entity random draw is
    keyed, not sequentially consumed, so `tick` can recompute a student's
    attendance propensity/ability or corrupt *new* rows independently,
    without replaying history. This is what makes `tick` re-runnable and
    each day idempotent.
  * `idalloc.py` — deterministic surrogate-id allocator (identity columns
    are populated explicitly via `OVERRIDING SYSTEM VALUE`, then sequences
    are fast-forwarded — keeps generation 100% pure-Python/testable while
    still respecting real Postgres `GENERATED ALWAYS AS IDENTITY` columns).
  * `calendar_util.py` — `term_calendar(year)`: 3 terms x 50 weekdays = 150
    school days/year, pure date math.
  * `model.py` — pure generation: districts, schools (+ `school_type`/
    `_size_factor` school-size variation), `school_district_map`, students
    + two years of enrollments (grade advancement, graduation, withdrawal/
    transfer churn), classes, attendance (per-day deterministic propensity
    incl. ~8% chronic-absentee tail at 60-85%), assessments (6 = 3 subjects
    x 2 terms, academic_year=start_year only, per the brief's literal
    count), assessment_results (~85% sat, grade/ability-curved scores).
    **Design decision**: `start_year+1` ("in progress") is seeded through
    term 2 only (100/150 days) — a *fixed*, non-wall-clock cutoff, so `seed`
    stays deterministic regardless of what day it's actually run. Term 3 is
    left for `tick` to fill in, which is also the natural CDC-incremental
    story (there is real "new data arriving" to ingest).
  * `defects.py` — the 6 defect classes + `sis.dq_injected_defects` logging,
    `scaled_defect_counts(scale)` (pure, exact at scale=1.0).
  * `generate.py` — `generate_dataset()`: build + inject, single entry
    point for both the CLI and tests.
  * `db.py` — schema bootstrap (executes the contract DDL verbatim),
    bulk insert with identity-sequence fast-forward, and read helpers for
    `tick`/`summary`.
  * `tick.py` — pure decision functions (`days_to_add`,
    `build_new_attendance`, `maybe_inject_tick_defects`,
    `maybe_missing_identifier`, `maybe_duplicate_student`,
    `pick_student_updates`, all unit-tested without a DB) + `run_tick()`
    DB orchestrator. All "occasional" randomness is keyed off the state
    being advanced (the anchor day), never off wall-clock time or call
    count, so a tick against unchanged DB state + seed reproduces the same
    decisions.
  * `summary.py`, `cli.py` (argparse: `seed`/`tick`/`summary`, `--help`).
* `datagen/tests/` — 43 pytest cases: determinism (`test_determinism.py`),
  defect bookkeeping incl. record_pk resolvability
  (`test_defects.py`), calendar (`test_calendar.py`), id allocation
  (`test_idalloc.py`), tick pure logic (`test_tick.py`), CLI parsing
  (`test_cli.py`), DDL-split regression (`test_db_ddl_split.py`).

## Defect-injection counts (scale=1.0, seed=42) — verified against live Postgres

| defect_type | table(s) | count | ground truth check |
|---|---|---|---|
| `duplicate_record` | students (30) + attendance_events (50) | **80** | siblings share `student_code`; new attendance rows share original's natural key |
| `missing_identifier` | students | **25** | `student_code IS NULL` count in DB = 25 |
| `invalid_attendance_status` | attendance_events | **40** (+1 from a tick run) | live DB: `status` in `{'', 'X', 'UNKNOWN'}` = 12+14+15=41 after ticking |
| `orphaned_fk` | attendance_events (35) + assessment_results (10) | **45** | live DB: `attendance_events WHERE student_id >= 900000` = 35 |
| `late_arriving` | attendance_events | **5,290** (2% of 264,506 total attendance rows at scale=1.0, computed after duplicates/orphans are added) | recorded_at delayed 3-30 days past attendance_date |
| `district_mismatch` | schools | **2** | live DB: schools 4 and 8 have `schools.district_id` != `school_district_map.district_id` |

Total `sis.dq_injected_defects` rows at scale=1.0, seed=42: **5,482** (matches
in-memory generation exactly; confirmed via `SELECT defect_type, table_name,
count(*) ... GROUP BY 1,2` against the live container).

Full baseline row counts at scale=1.0: districts=3, schools=12,
school_district_map=12, students=1,230 (1,200 + 30 duplicates),
classes=272, enrollments=2,189, attendance_events=264,506, assessments=6,
assessment_results=7,210.

## Live verification (throwaway Postgres, port 5544, container `sis-datagen-test`)

```
$ docker run -d --name sis-datagen-test -e POSTGRES_USER=sis \
    -e POSTGRES_PASSWORD=sis_dev_password -e POSTGRES_DB=sis \
    -p 5544:5432 postgres:16

$ SIS_PG_HOST=localhost SIS_PG_PORT=5544 ... uv run edu-datagen seed --drop
Schema ensured (platform/contracts/source-schema.sql executed).
Inserted: districts 3, schools 12, ..., dq_injected_defects 5,482

$ SIS_PG_HOST=localhost SIS_PG_PORT=5544 ... uv run edu-datagen summary
Row counts: ... (matches insert output)
Injected defects: district_mismatch 2, duplicate_record 80,
invalid_attendance_status 40, late_arriving 5,290, missing_identifier 25,
orphaned_fk 45, TOTAL 5,482

$ SIS_PG_HOST=localhost SIS_PG_PORT=5544 ... uv run edu-datagen tick --days 1
Advanced academic_year=2026, days added ['2026-06-23'],
attendance rows added: 940, student updates: 3, new enrollments: 2,
withdrawals: 1

$ ... uv run edu-datagen tick --days 3
Advanced academic_year=2026, days added ['2026-06-24','2026-06-25','2026-06-26'],
attendance rows added: 2823, new defects logged: invalid_attendance_status 1

$ docker rm -f sis-datagen-test   # cleaned up
```

Also spot-checked realism directly against the live DB:
attendance present-rate ~93.6% (251,140/268,193, consistent with 92-99%
propensity for most students plus an 8% chronic-absentee tail at 60-85%);
assessment participation 6,096/7,200 = 84.7% (target ~85%); enrollment
status distribution 2025: active 989 / graduated 138 / transferred 32 /
withdrawn 41 = 1,200 (all seeded students accounted for); 2026 continuers
(989) + 4 new enrollments from the two tick runs = 993 (matches).

## Commands run (final)

```
$ uv run pytest -q
...........................................                              [100%]
43 passed in 78.94s

$ uv run ruff check .
All checks passed!

$ uv run edu-datagen --help / seed --help / tick --help / summary --help
(all exit 0, usage printed)
```

## UNTESTED / caveats

* Only `--scale 1.0` was exercised against a live database. `--scale 0.1` /
  `0.5` are covered by pure unit tests (`test_scale_affects_population_size`)
  but not inserted into Postgres — small-scale edge cases (e.g. a school
  count of 0, or a defect count requesting more duplicates than eligible
  students exist) are guarded in code (`min(n, len(eligible))` throughout)
  but not exercised end-to-end at extreme scales.
* `--start-year` other than 2025 was not run against a live DB (unit-tested
  via `build_dataset(start_year=2025)` only); the term-calendar math is
  year-agnostic and covered by `test_calendar.py` for 2025/2026.
* `tick`'s occasional new-enrollment student names reuse `LAST_NAMES` for
  both first and last name (a minor realism shortcut, documented in
  `tick.py`) rather than importing the gendered first-name lists, to avoid
  a circular/unused-import concern — cosmetic only, does not affect any
  tested behavior or defect bookkeeping.
* Multi-day `tick --days N` behavior (N>1) was verified once (`--days 3`)
  against the live DB; very large `--days` values that would run past the
  academic year's term-3 boundary are correctly capped by `days_to_add`
  (unit-tested) but not exercised live to exhaustion (i.e., ticking all the
  way to the end of the 150-day calendar).
* I did not verify how `ingestion/cdc` (slice D) or `transform/dbt` (slice E)
  consume `sis.dq_injected_defects` now that `record_pk` is `TEXT` — slice
  D's report (written before the contract was updated) assumed a 9-table,
  no-`dq_injected_defects` world. That reconciliation is outside this
  slice's scope but worth the orchestrator's attention during integration.
