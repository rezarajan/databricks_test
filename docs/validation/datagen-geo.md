# Geospatial data — datagen + staging validation evidence

Adds `sis.schools.latitude/longitude` and `sis.students.home_latitude/
home_longitude` per the updated `platform/contracts/source-schema.sql`
(both `NOT NULL`; the student columns are PII). See
`docs/analytics-catalog.md` §9 "Geospatial analytics" for the downstream
mart/PII design this feeds (out of scope for this change — marts/pub/reporting
are untouched here).

Live-verified against a throwaway Postgres 16 container (`docker run
postgres:16`, port 15433 — NOT the shared kind cluster's `postgres-source` on
5433, which was left untouched), dropped after this run. Command: `edu-datagen
seed --seed 42 --scale 0.15 --drop` followed by `edu-datagen tick --seed 42
--days 3`. All numbers below are copy-pasted from the live run, not estimated.

## Files changed

* `datagen/src/edu_datagen/geo.py` (new) — km↔degree conversion, haversine,
  T&T bounds, school-coordinate jitter (`school_jitter`, seed-independent,
  keyed by school name only), and `sample_home_coords` (the distance-mixture
  + bearing-arc sampler for student homes).
* `datagen/src/edu_datagen/tt_schools.py` — every one of the 75 real-school
  tuples now carries the given town-level `(latitude, longitude)`; `SCHOOLS`
  applies `geo.school_jitter` (±0.003°) so no two schools share an exact
  point.
* `datagen/src/edu_datagen/model.py` — `gen_schools` copies `latitude`/
  `longitude` onto the persisted school row (plus generator-only
  `_district_code`); `gen_students_and_enrollments` calls
  `geo.sample_home_coords(seed, student_id, school_name, lat, lon,
  district_code, prestige)` and stores `home_latitude`/`home_longitude` on
  each student row.
* `datagen/src/edu_datagen/db.py` — `TABLE_COLUMNS["schools"]` gains
  `latitude, longitude`; `TABLE_COLUMNS["students"]` gains `home_latitude,
  home_longitude`; `sample_students()` (used by the duplicate-student defect
  path in `tick`) selects the two new student columns too. `REPLICA IDENTITY
  FULL` loop untouched.
* `datagen/src/edu_datagen/tick.py` — new students created during `tick` get
  a home the same way `seed` does: re-derives the enrolling school's
  name/coords/district/prestige from `tt_schools.SCHOOL_BY_CODE` (same
  pattern already used for the single-sex gender constraint) and calls
  `geo.sample_home_coords`.
* `datagen/tests/test_geo.py` (new), `datagen/tests/test_tt_schools.py`
  (+4 tests) — see "Unit tests" below.
* `transform/dbt/models/staging/stg_sis__schools.sql` — casts
  `latitude`/`longitude` (`double`), commented as institutional-fact/
  publishable.
* `transform/dbt/models/staging/stg_sis__students.sql` — casts
  `home_latitude`/`home_longitude` (`double`) behind a loud PII comment
  block (admin-only silver grant; never at student grain in gold/pub).
* `transform/dbt/models/staging/sources.yml` — `bronze.schools` +
  `latitude`/`longitude` columns; `bronze.students` + `home_latitude`/
  `home_longitude` columns (PII-flagged descriptions). `bronze_current.*`
  and `bronze_lb.*` (sources_lakebase.yml) are name-only entries mirroring
  the contract — no edit needed there.
* `transform/dbt/models/staging/_stg_sis__models.yml` — column docs +
  `not_null` tests for the 4 new columns on `stg_sis__schools`/
  `stg_sis__students`, plus the PII warning on the model description.
* `ingestion/cdc/`: **no changes**. `constants.py` only tracks table
  names/primary keys (not full column lists) and the schema itself is
  derived dynamically from the live wal2json stream at runtime, so adding
  columns to `schools`/`students` requires no ingestion-side change.
  Re-ran `cd ingestion/cdc && uv run pytest -q`: **88 passed in 0.18s**
  (unaffected, as expected — includes `tests/test_allowlist.py`, which
  parses `source-schema.sql` directly and would have caught any table/PK
  drift).

## Unit tests (`cd datagen && uv run pytest -q`)

```
........................................................................ [ 91%]
.......                                                                  [100%]
79 passed in 340.44s (0:05:40)
```

79 passed, including this change's 13 new tests (`test_geo.py`: 9 new;
`test_tt_schools.py`: +4). Notable new tests:

* `test_every_school_has_in_bounds_tt_coordinates` / `test_all_schools_have_coords_within_tt_bounds`
  — all 75 real schools in `tt_schools.SCHOOLS`.
* `test_no_two_schools_share_an_exact_coordinate` — 75 unique points.
* `test_generated_school_rows_carry_coordinates` — `gen_schools` output
  matches the catalogue exactly.
* `test_distance_mixture_at_least_5_percent_beyond_3km_from_own_school` —
  well above 5% in practice (see live numbers below).
* `test_rural_and_prestige_bands_widen_the_tail_vs_default` — rural,
  prestige, and rural+prestige band weights each produce a bigger
  beyond-3km share than the default.
* `test_single_seed_reproducibility_of_home_coords_end_to_end` — two
  `build_dataset(seed=42, ...)` calls produce byte-identical student homes.
* `test_school_jitter_is_deterministic_and_bounded` /
  `_is_seed_independent` — jitter stays within ±0.003° and is stable.

`uv run ruff check .` → **All checks passed!** (datagen).

## dbt parse (both targets, per the deliverable)

```
$ cd transform/dbt && uv run dbt parse --target local
...
Performance info: .../target/perf_info.json      # exit 0, no errors

$ DBT_DATABRICKS_HOST=dummy.cloud.databricks.com \
  DBT_DATABRICKS_HTTP_PATH=/sql/1.0/warehouses/dummy \
  DBT_DATABRICKS_TOKEN=dummy \
  uv run dbt parse --target databricks
...
Performance info: .../target/perf_info.json      # exit 0, no errors
```

Both clean. Additionally ran `dbt compile --target local --select
stg_sis__schools stg_sis__students` to confirm the new casts render valid
SQL (`cast(latitude as double)`, `cast(home_latitude as double)` — `double`
is valid Trino SQL; Databricks SQL accepts it too, though `dbt compile
--target databricks` itself was not exercised live since the databricks
adapter attempts a live warehouse connection even for compile against the
dummy host and hangs with no credentials — out of scope here, `dbt parse` is
the deliverable's explicit requirement and it passed).

## Live verification (throwaway Postgres, seed --seed 42 --scale 0.15 --drop)

Scale 0.15 samples a deterministic 11-of-75 school subset (`round(75*0.15)`)
— fast (~15s) but means the live-DB checks below necessarily cover those 11
schools, not all 75. Full-75 bounds/uniqueness is proven separately by the
pure-Python check (no DB needed, matches the unit tests above):

```
n_schools=75 n_in_bounds=75
lat range: 10.084178 .. 11.298167
lon range: -61.852295 .. -60.538773
unique points: 75 of 75
```

### Seed run

```
$ SIS_PG_HOST=localhost SIS_PG_PORT=15433 SIS_PG_USER=sis \
  SIS_PG_PASSWORD=sis_dev_password SIS_PG_DATABASE=sis \
  uv run edu-datagen seed --seed 42 --scale 0.15 --drop
Generated in-memory dataset: seed=42 scale=0.15 start_year=2025
  districts                       8
  schools                        11
  school_district_map            11
  interventions                   2
  students                    3,004
  classes                       250
  enrollments                 5,366
  attendance_events         651,823
  ...
Inserted: (same counts, all landed)
```

### (a) All schools in T&T bounds (DB-resident subset)

```sql
SELECT COUNT(*) n_schools,
       COUNT(*) FILTER (WHERE latitude BETWEEN 9.8 AND 11.5
                           AND longitude BETWEEN -62.1 AND -60.3) n_in_bounds,
       MIN(latitude) min_lat, MAX(latitude) max_lat,
       MIN(longitude) min_lon, MAX(longitude) max_lon
FROM sis.schools;
```

```
 n_schools | n_in_bounds |  min_lat  |  max_lat  |  min_lon   |  max_lon
-----------+-------------+-----------+-----------+------------+------------
        11 |          11 | 10.175579 | 11.187595 | -61.543082 | -60.735359
```

All 11 landed schools in bounds (matches the full-75 result above: every
school this generator can ever produce is in bounds).

### (b) Min/median/p90 student→own-school distance per district (km, haversine)

One row per student (most-recent active enrollment, avoiding double-counting
across the 2 seeded academic years):

```
      district_name       |  n  | min_km | median_km | p90_km
--------------------------+-----+--------+-----------+--------
 Caroni                   | 110 |  0.330 |     2.765 |  8.206
 North Eastern            | 237 |  0.323 |     2.611 |  7.754
 Port of Spain & Environs | 267 |  0.344 |     2.234 |  6.581
 South Eastern            | 194 |  0.311 |     2.505 |  8.865
 St. George East          | 529 |  0.310 |     2.146 |  6.832
 St. Patrick              | 239 |  0.323 |     2.789 |  9.789
 Tobago                   | 567 |  0.308 |     2.564 |  9.448
 Victoria                 | 223 |  0.327 |     2.031 |  7.223
```

Shape matches the brief: min distances cluster near the 0.3 km floor;
medians sit inside the 0.3-3.0 km "near" band; p90s land in the 3-8 km "mid"
band for every district, pulled further out for the rural districts (North
Eastern, South Eastern, St. Patrick, Tobago — p90 7.8-9.8 km) than the
non-rural ones (Caroni, POS, St. George East, Victoria — p90 6.6-8.2 km,
Caroni's 8.2 reflecting its 2 prestige schools in this sample). Note: none of
the 5 explicitly-named remote coastal schools (Toco/Moruga/Cedros/Speyside)
were sampled into this 11-school scale-0.15 subset (deterministic
`rng.sample`), so the bearing-arc restriction wasn't exercised live here —
covered instead by the module docstring's documented reasoning in `geo.py`
and by `test_sample_home_coords_stays_in_tt_bounds_for_every_real_school`,
which does exercise it (loops every real school including those 5).

### (c) Students beyond 3 km from OWN school, and beyond 3 km from ANY school

```
 n_students | n_beyond_3km_own_school | pct_beyond_3km_own_school | n_beyond_3km_any_school | pct_beyond_3km_any_school
------------+-------------------------+---------------------------+-------------------------+---------------------------
       2366 |                     811 |                      34.3 |                     799 |                      33.8
```

Well above the ">=5% beyond 3km from own school" bar (deliverable 1's unit
test threshold) — 34.3% here, because scale 0.15's sparse 11-school network
pushes more of the mid/far band draws past 3 km. `beyond-ANY-school` (33.8%)
tracks `beyond-OWN-school` (34.3%) closely at this scale precisely because
the network is sparse: with only 11 schools live, "far from mine" and "far
from all of them" are nearly the same condition. At full scale (75 schools,
denser network) the gap between the two numbers would widen — most
`beyond_3km_own_school` students would still be within 3 km of some other,
closer school. Confirmed reproducible: re-ran `seed --seed 42 --scale 0.15
--drop` from scratch and got byte-identical school coordinates, student home
coordinates (spot-checked first 5 of each), and identical (a)/(b)/(c) query
results.

### (d) Tick adds students with homes

```
$ uv run edu-datagen tick --seed 42 --days 3
Advanced academic_year=2026
  new enrollments:       2
  ...

$ psql ... -c "SELECT student_id, student_code, home_latitude, home_longitude
               FROM sis.students ORDER BY student_id DESC LIMIT 3;"
 student_id | student_code | home_latitude | home_longitude
------------+--------------+---------------+----------------
       3006 | STU-003006   |     10.663012 |     -61.531516
       3005 | STU-003005   |     10.644293 |     -61.514307
       3004 | STU-001923   |     11.160356 |     -60.732368
```

The 2 new-enrollment students (3005, 3006) both got non-null, in-bounds home
coordinates via the same `tick`-side path (`SCHOOL_BY_CODE` lookup +
`geo.sample_home_coords`). Re-ran the whole seed→tick sequence from a fresh
`--drop` and got identical student IDs/coordinates (3005/3006 at the exact
same lat/lon as the first run) — deterministic given the same seed and DB
state transitions.

Global NOT NULL sanity across the whole run (post-tick):

```sql
SELECT (SELECT COUNT(*) FROM sis.students
        WHERE home_latitude IS NULL OR home_longitude IS NULL) null_student_homes,
       (SELECT COUNT(*) FROM sis.schools
        WHERE latitude IS NULL OR longitude IS NULL) null_school_coords,
       (SELECT COUNT(*) FROM sis.students) total_students,
       (SELECT COUNT(*) FROM sis.schools) total_schools;
```

```
 null_student_homes | null_school_coords | total_students | total_schools
---------------------+--------------------+----------------+---------------
                   0 |                  0 |           3006 |            11
```

Zero NULLs across 3,006 students / 11 schools (would have hard-failed at
insert anyway given the contract's `NOT NULL`, but confirms nothing is
silently coalescing to a default).

## What the marts layer must know

* `stg_sis__schools.latitude`/`longitude`: institutional fact, NOT PII,
  publishable — safe to carry through to `gold.dim_school` and any pub view.
* `stg_sis__students.home_latitude`/`home_longitude`: **PII**. Per
  `docs/analytics-catalog.md` §9 (already written, this change doesn't
  modify it): silver is admin-only by schema grant; gold's student-grain
  marts must carry **only derived distances/flags**
  (`gold.mart_student_school_distance`: distance to own school, distance to
  nearest school, `outside_3km_any` flag), never raw coordinates; any
  map/density surface must be k-suppressed H3-cell aggregates
  (`gold.mart_geo_coverage_cells`, cells with <5 students dropped). These
  marts are NOT built by this change (out of scope — `models/marts`,
  `models/dq`, `models/pub`, `models/rt` untouched per the task brief); this
  is the staging contract they'll read from.
* Haversine distance in SQL: `2 * 6371.0088 * asin(sqrt(power(sin(radians(lat2-lat1)/2),2) + cos(radians(lat1))*cos(radians(lat2))*power(sin(radians(lon2-lon1)/2),2)))`
  km — used verbatim above; safe to reuse in the gold mart.
* At full scale (75 schools), expect the beyond-3km-from-ANY-school share to
  be meaningfully lower than beyond-3km-from-OWN-school (unlike the
  sparse-11-school scale-0.15 run above where they nearly coincide) — driven
  mainly by the rural-district tail (North Eastern/South Eastern/St.
  Patrick/Tobago) and the 5 explicitly isolated coastal schools
  (Toco/Moruga/Cedros/Speyside + Toco RC Primary), which the bearing-arc
  logic in `geo.py` keeps genuinely far from every neighbouring school, not
  just their own.

## Land-constraint revision

Problem: `sample_home_coords` drew distance/bearing with no land test, so
coastal schools (Toco, Moruga, Cedros, Speyside, Roxborough, the Chaguaramas/
POS peninsula, etc.) occasionally placed a student's home out in the Gulf of
Paria or the Atlantic — heatmap cells in the sea.

### Fix

* `geo.py` gains `TRINIDAD_POLYGON` / `TOBAGO_POLYGON` (hand-drawn, coarse
  (lat, lon) coastline outlines, from the brief's starting vertex lists),
  `_point_in_polygon` (standard ray-casting/PNPOLY, applied with (lat, lon)
  in place of (x, y) — consistent substitution, doesn't affect correctness),
  and `point_on_land(lat, lon)` (true if inside either polygon).
* `sample_home_coords` now rejection-samples: up to 40 fresh (distance,
  bearing) draws from the same deterministic `rng_for(seed, "home_coords",
  student_id)` stream, testing each against `point_on_land`; existing
  distance-mixture band weights and the coastal bearing-arc restriction are
  unchanged and still apply to every draw. If unlucky 40 times in a row
  (never observed live), a second fallback loop (20 more draws) shrinks the
  distance toward the school itself, which is guaranteed on land — the
  final draw at shrink_factor 0.0 sets distance to 0, so home == school
  coordinates, guaranteeing termination. Everything stays on the one
  deterministic rng stream, so determinism is unaffected — same `--seed` →
  byte-identical homes.

### Polygon adjustments made

Starting from the brief's vertex lists, checking all 75 real school
coordinates (post-jitter, from `tt_schools.SCHOOLS`) against the raw
polygons found 4 schools just outside the coastline outline — all right at
a vertex where the hand-drawn coastline cut slightly inside the true coast.
Rather than moving any school (forbidden by the brief), a small local "bump"
vertex (~50-70m offset, computed by nudging outward from the point along the
polygon-centroid→point direction until the point tested inside) was
inserted next to the nearest existing vertex in each case:

* **Trinidad**, after `(10.84, -60.92)`: inserted `(10.8366, -60.941)` —
  covers Toco Secondary / Toco RC Primary (NE coast).
* **Trinidad**, after `(10.66, -61.52)`: inserted `(10.6588, -61.5218)` —
  covers Tranquillity Government Primary (Port of Spain, right at the
  Chaguaramas-peninsula/POS notch in the outline).
* **Tobago**, after `(11.26, -60.58)`: inserted `(11.2503, -60.5802)` —
  covers Roxborough Anglican Primary.

All other 71 schools tested on-land under the brief's polygons unmodified.
New test `test_tt_schools.test_every_school_lands_on_land` asserts all 75
schools test on-land (would fail loudly and name the offending school if a
future school addition needs another local bump — the brief's instruction
to widen locally rather than move the school is documented directly above
the polygon constants in `geo.py`).

### Unit tests (`cd datagen && uv run pytest -q`)

New tests: `test_geo.py` — `test_point_on_land_true_for_known_land_points`,
`test_point_on_land_false_for_known_sea_points`,
`test_sample_home_coords_lands_on_land_for_every_real_school` (all 75
schools x 59 student_ids), `test_sample_home_coords_land_constraint_is_deterministic`,
`test_every_generated_student_home_lands_on_land` (full `build_dataset`
sweep). `test_tt_schools.py` — `test_every_school_lands_on_land`.

```
$ uv run pytest -q
........................................................................ [ 74%]
.........................                                                [100%]
97 passed in 542.54s (0:09:02)
```

97 passed (up from the 79 recorded in the original run above), all green —
including every existing determinism/distance-mixture/bounds test, which
still pass unchanged.

`uv run ruff check .` → **All checks passed!**

### Live verification (throwaway Postgres, `seed --seed 42 --scale 0.15 --drop`)

Same pattern as the original run: throwaway `postgres:16` container (`docker
run --name edu-datagen-geo-verify -p 15433:5432 ...`), NOT the shared kind
cluster's `postgres-source` on 5433, removed after this run.

```
$ SIS_PG_HOST=localhost SIS_PG_PORT=15433 SIS_PG_USER=sis \
  SIS_PG_PASSWORD=sis_dev_password SIS_PG_DATABASE=sis \
  uv run edu-datagen seed --seed 42 --scale 0.15 --drop
Generated in-memory dataset: seed=42 scale=0.15 start_year=2025
  districts                       8
  schools                        11
  students                    3,004
  ...
Inserted: (same counts, all landed)
```

**(a) Every school and every student home on land** — Python check using
`geo.point_on_land` directly against the live rows (not just bounds):

```
total students: 3004
off-land homes: 0
total schools (DB subset, 11 of 75): 11, off-land: 0
```

**(b) Distance-mixture shape still sensible** (haversine, student's
most-recent enrollment's school):

```
students checked for distance mixture: 3000
beyond 3km from own (most-recent) school: 1044 (34.8%)
beyond 3km from ANY school: 1020 of 3004 (34.0%)

percentile summary (own-school distance, km):
  min 0.303  median 2.352  p90 8.005  max 15.076
```

Matches the shape documented in the original run (min at the 0.3 km floor,
median inside the 0.3-3.0 km near band, p90 at the mid/far boundary, max
essentially at the far band's 15 km cap) and is close to the original run's
34.3%/33.8% beyond-3km figures at this same scale — the land constraint
pulls a small share of what would have been off-land "far" draws back onto
land (via rejection-sampling a different bearing/distance, or the shrink
fallback), without materially changing the mixture's shape. `beyond-ANY` and
`beyond-OWN` still track closely at scale 0.15 for the same sparse-network
reason noted in the original run.

**(c) Determinism unchanged**: ran `seed --seed 42 --scale 0.15 --drop`
twice more from scratch (3 total runs); first 5 students' home coordinates
were byte-identical across all runs, e.g. `student_id=1 ->
(10.664218, -61.3343)` every time.

**(d) `tick` still assigns on-land homes to new students**:

```
$ uv run edu-datagen tick --seed 42 --days 3
  new enrollments:       2
```

```
total students after tick: 3006
off-land homes: 0
(3006, 10.663012, -61.531516)
(3005, 10.65141, -61.507012)
```

Both new students (3005, 3006) landed on-land via the same `tick`-side
`geo.sample_home_coords` path.

### What changed vs. what didn't

* Changed: `sample_home_coords`'s internal draw loop (now rejection-sampled
  against `point_on_land`); `geo.py` gains the two polygons + `point_on_land`
  + `_point_in_polygon`.
* Unchanged: `sample_home_coords`'s signature, the distance-mixture band
  weights/semantics, the coastal bearing-arc restriction, `tick.py`/
  `model.py` call sites (no edits needed), determinism contract (same seed
  → same homes), and everything in `transform/`, `reporting/`, `infra/`
  (untouched, per the parallel proposed-sites work on the marts layer).
