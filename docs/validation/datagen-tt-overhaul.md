# datagen T&T overhaul — validation evidence

Live-verified against a throwaway Postgres 16 container (`docker run
postgres:16`, port 15433, dropped after this run — not the shared kind
cluster's `postgres-source`). Command: `edu-datagen seed --seed 42 --drop`
followed by `edu-datagen tick --seed 42 --days 3`. All numbers below are
copy-pasted from the live run, not estimated.

## Seed run

```
$ SIS_PG_HOST=localhost SIS_PG_PORT=15433 SIS_PG_USER=sis \
  SIS_PG_PASSWORD=sis_dev_password SIS_PG_DATABASE=sis \
  uv run edu-datagen seed --seed 42 --drop
...
uv run edu-datagen seed --seed 42 --drop  123.28s user 13.30s system 95% cpu 2:23.09 total
```

Total wall time **2:23** (well under the "<~10 min seed" target).

## (e) Row counts per table

| table | rows |
|---|---:|
| districts | 8 |
| schools | 75 |
| school_district_map | 75 |
| interventions | 16 |
| students | 20,030 |
| classes | 1,572 |
| enrollments | 35,846 |
| attendance_events | 4,357,472 |
| assessments | 12 |
| assessment_results | 223,394 |
| dq_injected_defects | 87,341 |

Students (20,030) and schools (75, 49 secondary + 26 primary — matches
`tt_schools.SCHOOLS` exactly) land in/near the brief's 15k-25k / ~55-65
target band; see "Contract deviations" below for why school count is 75, not
~60. 2 academic years (2025 full, 2026 in-progress terms 1-2), 4 subjects
(mathematics/english/science/social_studies).

## (a) School count by district & profile

```
        district_name        | school_profile | n
-------------------------------+----------------+---
 Caroni                       | steady         | 5
 Caroni                       | struggling     | 2
 Caroni                       | thriving       | 2
 Caroni                       | turnaround     | 1
 North Eastern                | steady         | 2
 North Eastern                | struggling     | 3
 North Eastern                | turnaround     | 1
 Port of Spain & Environs     | steady         | 7
 Port of Spain & Environs     | thriving       | 7
 Port of Spain & Environs     | turnaround     | 3
 South Eastern                | steady         | 1
 South Eastern                | struggling     | 1
 South Eastern                | turnaround     | 3
 St. George East              | steady         | 6
 St. George East              | struggling     | 2
 St. George East              | thriving       | 3
 St. George East              | turnaround     | 1
 St. Patrick                  | steady         | 2
 St. Patrick                  | struggling     | 3
 St. Patrick                  | thriving       | 1
 St. Patrick                  | turnaround     | 1
 Tobago                       | steady         | 4
 Tobago                       | thriving       | 1
 Tobago                       | turnaround     | 2
 Victoria                     | steady         | 2
 Victoria                     | struggling     | 2
 Victoria                     | thriving       | 6
 Victoria                     | turnaround     | 1
```

All 8 real MoE districts present; every district has a believable mix of
profiles.

## (b) Top-15 schools by average assessment score

```
             school_name              | school_profile | avg_score | n_results
--------------------------------------+----------------+-----------+-----------
 Trinity College Moka                 | thriving       |      78.1 |      1640
 St. Augustine Girls' High School     | thriving       |      77.3 |      1510
 Bishop's High School                 | thriving       |      77.0 |      3032
 Naparima College                     | thriving       |      76.3 |      4292
 St. Joseph's Convent San Fernando    | thriving       |      76.2 |      2753
 Bishop Anstey High School            | thriving       |      76.2 |      2837
 Shiva Boys' Hindu College            | thriving       |      76.0 |      1602
 Lakshmi Girls' Hindu College         | thriving       |      75.9 |      2958
 Vishnu Boys' Hindu College           | thriving       |      75.6 |      1370
 St. Joseph's Convent (Port of Spain) | thriving       |      75.4 |      1578
 Holy Name Convent                    | thriving       |      75.2 |      1317
 ASJA Girls' College San Fernando     | thriving       |      75.2 |      2791
 Naparima Girls' High School          | thriving       |      74.9 |      1345
 St. Mary's College                   | thriving       |      73.9 |      4336
 Queen's Royal College                | thriving       |      73.8 |      1551
```

**15/15 (top-10 required, 10/10 met) are real "prestige" schools, all
`thriving`.** No non-prestige school appears above them.

## (c) Gender attendance gap direction

```
 gender | pct_present
--------+-------------
 F      |       94.49
 M      |       93.99
 X      |       92.22
```

Girls (F) attend at a higher rate than boys (M), the documented direction
(+0.5pp net at population level here; the per-student bump is +1.5pp before
other propensity/profile noise dominates — direction, not exact magnitude,
is the contract).

## (d) Interventions: named + described, turnaround-only

16 rows total, all with a real programme name + matching category +
catalog description; a `turnaround` school gets 1-2 rows (e.g. "Morvant
Laventille Secondary" got both Attendance Matters + STEM Uplift; "Newtown
Boys' RC" and "Rio Claro Hindu Primary" each got 2 as well).

```
 non_turnaround_with_intervention
-----------------------------------
                                 0
```

Zero interventions attached to a non-`turnaround` school — confirmed
turnaround-only.

Programme distribution this run: Attendance Matters=5, Guidance Plus=5,
School Feeding Plus=3, STEM Uplift=3 (STEM Uplift only ever on secondary
schools, confirmed by query). Literacy Boost T&T (primary-only) happened not
to be drawn this particular seed/run — a random outcome, not a bug: unit
tests (`test_select_interventions_literacy_boost_only_for_primary_schools`)
exercise it directly with a synthetic primary-only population.

## Single-sex enrollment correctness (spot check)

```
             school_name              | gender | count
--------------------------------------+--------+-------
 Naparima Girls' High School          | F      |   253
 Queen's Royal College                | M      |   290
 St. Joseph's Convent (Port of Spain) | F      |   305
```

Zero cross-gender enrollments at these three real single-sex schools (full
sweep across every sampled school is `tests/test_tt_schools.py::
test_single_sex_schools_enroll_only_the_correct_gender`, live-passing).

## (f) `tick` adds rows

```
$ uv run edu-datagen tick --seed 42 --days 3
Advanced academic_year=2026
  days added:            ['2026-06-23', '2026-06-24', '2026-06-25']
  attendance rows added: 45721
  student updates:       3
  new enrollments:       2
  withdrawals:           1
  new defects logged:
    missing_identifier              1
    orphaned_fk                     1
```

Post-tick counts: `attendance_events` 4,357,472 -> 4,403,193 (+45,721),
`students` 20,030 -> 20,032 (+2), `enrollments` 35,846 -> 35,848 (+2),
`dq_injected_defects` 87,341 -> 87,343 (+2). The 2 new students both
enrolled at Queen's Royal College (boys-only) and both landed gender `M`
with T&T names ("Arjun Cummings", "Shaquille Gomez") — the single-sex
constraint and T&T naming hold in the `tick` path too.

## `REPLICA IDENTITY FULL` (Lakebase/CDF addendum)

```
       relname       | relreplident
---------------------+--------------
 assessment_results  | f
 assessments         | f
 attendance_events   | f
 classes             | f
 districts           | f
 dq_injected_defects | f
 enrollments         | f
 interventions       | f
 school_district_map | f
 schools             | f
 students            | f
```

`f` = FULL on every `sis.*` table (set unconditionally in `db.ensure_schema`
after DDL execution). `SIS_PG_DATABASE` remains a plain env var
(`config.load_pg_config`, default `sis`) — pointing it at a Lakebase-managed
Postgres instance (e.g. `databricks_postgres`) needs no code change.

## Defect ground truth still fires (unchanged base counts, real population)

```
        defect_type        | count
---------------------------+-------
 district_mismatch         |     2
 duplicate_record          |    80
 invalid_attendance_status |    40
 late_arriving             | 87149
 missing_identifier        |    25
 orphaned_fk               |    45
```

Matches `DEFECT_BASE_COUNTS` exactly at scale=1.0 (30 duplicate students +
50 duplicate attendance = 80; 35 orphaned attendance + 10 orphaned results =
45; late_arriving = 2% of 4,357,472 attendance rows = 87,149). All 6 defect
classes fire against the real ~20k-student/75-school population, unchanged
from before the overhaul.

## Test suites

* `datagen`: `uv run pytest -q` — **79 passed** in 343.98s (0:05:43). Slowest
  tests are the two required full-scale (`scale=1.0`, ~20k students / 4.36M
  attendance rows) builds (~100s each); every other test uses a small
  `--scale` since determinism holds at any population size (see
  `tests/test_determinism.py` module docstring).
* `ingestion/cdc`: `uv run pytest -q` — **88 passed** in 0.20s, unaffected
  (the CDC service introspects source columns dynamically via
  `information_schema`, never hardcodes a column list — see "Downstream
  sync" below).
* `transform/dbt`: `DBT_PROFILES_DIR=. uv run dbt parse --target local` —
  clean exit 0 (27 models, updated `stg_sis__schools`/`stg_sis__interventions`
  parse against the new `denomination`/`intervention_name` columns).
* `ruff check` / `ruff format` on every file touched — clean.

## Contract deviations

1. **75 schools, not ~60.** The brief's numeric target ("~60 real schools")
   and its own authoritative list disagree (the list has 75 real, named T&T
   schools across the 8 districts). Per the brief's own instruction ("use
   THIS authoritative list ... never invent fake ones"), every real school
   in the list was kept rather than dropping real schools to hit the
   approximate headcount. Documented in `datagen/src/edu_datagen/
   tt_schools.py`'s module docstring.
2. **`sis.assessments.subject` gains `'social_studies'`** (comment-only
   change in `platform/contracts/source-schema.sql`; the column is
   unconstrained `TEXT`, so this is additive, not breaking). Requirement 4
   explicitly allowed this ("add 'social_studies' if cheap"); it was cheap
   (one list entry). `_stg_sis__models.yml`'s warn-severity
   `accepted_values` test on `stg_sis__assessments.subject` was updated to
   include it.
3. **`sis.districts.region` comment updated** from the stale
   `'North'|'South'|'East'|'West'` placeholder to `'Trinidad'|'Tobago'`
   (matches what datagen now actually writes; `region` was always
   unconstrained `TEXT`, so no schema change). `sources.yml`/
   `_stg_sis__models.yml` region descriptions updated to match; note
   `transform/dbt/models/marts/_marts.yml`'s `dim_district.region`
   description still says "One of North/South/East/West" — that file is
   outside this brief's scope (marts owned by another agent) and should be
   refreshed by whoever picks it up next.
4. **`ALTER TABLE ... REPLICA IDENTITY FULL`** added to
   `db.ensure_schema` for every `sis.*` table (mid-task addendum, Lakebase/
   CDF prep) — a Postgres-native no-op on the local kind stack (plain
   Postgres 16, no CDF), additive/non-breaking.

## Downstream: what dbt marts must pick up next

* `transform/dbt/models/marts/dim_school.sql` does **not yet select
  `denomination`** from `stg_sis__schools` even though staging now carries
  it — the analytics catalog's "School" dimension (§2) explicitly wants
  denomination/board on `gold.dim_school`. Out of scope here (marts are
  frozen to another agent per this brief), flagging for that agent.
* `gold.mart_intervention_impact` (`transform/dbt/models/marts/
  mart_intervention_impact.sql`) already defensively de-dupes
  `stg_sis__interventions` to "earliest `start_date` wins" per school before
  joining — this was written assuming at most one row per school, but
  turns out to already handle 2 rows correctly with no change needed (the
  post-intervention ramp math in `profiles.school_time_effect` also uses
  the earliest intervention per school, so the two stay consistent).
  `intervention_name` is not yet surfaced in the mart's column set — dashboards
  wanting the named programme (not just `intervention_type`) will need it
  added there.
* `docs/data-story-intervention-impact.md` and `catalog/bootstrap.py` still
  reference the OLD intervention taxonomy (`attendance_task_force` /
  `tutoring_program` / `leadership_change` / `extended_learning_time`) —
  both outside this brief's ownership (`docs/`, `catalog/`) but now stale
  and should be refreshed to the 5 named programmes.
* `reporting/briefer/content/03_intervention_impact_stub.py` also references
  the old `intervention_type` categories — outside this brief's ownership
  (`reporting/` frozen to another agent), flagging for them.
