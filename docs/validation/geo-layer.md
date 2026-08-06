# Geospatial layer — validation checklist (skeleton, NOT run)

Covers `docs/analytics-catalog.md` §9 ("School access & planning") and the
5 new gold marts authored in `transform/dbt/models/marts/`:
`dim_school` (+lat/lon), `mart_student_school_distance`,
`mart_school_coverage`, `mart_geo_coverage_cells` (Databricks-only),
`mart_proposed_school_sites` (Databricks-only). Written by the
analytics-engineer slice that authored the marts; every query below is a
**proof skeleton only** — run these against the live SQL warehouse (same
pattern as `docs/validation/access-model.md`) after `dbt build --target
databricks` and record actual results (row counts, PASS/FAIL) inline,
replacing the `<TODO: fill in after build>` placeholders. Do not mark any
row below `done` without pasted query output.

## 1. Coordinates never leave silver at student grain (direct PII leak check)

Structural check across every `gold`/`pub` table's column names — should
return **zero rows**. `information_schema.columns` is available on both
Trino (`lakehouse.information_schema.columns`) and Databricks/Unity Catalog
(`system.information_schema.columns`, or `lakehouse.information_schema.columns`
scoped to the catalog); use whichever the live target exposes.

```sql
-- Expect: 0 rows. A hit here means a home coordinate leaked into gold/pub.
SELECT table_schema, table_name, column_name
FROM lakehouse.information_schema.columns
WHERE table_schema IN ('gold', 'pub')
  AND (
    lower(column_name) LIKE '%home_latitude%'
    OR lower(column_name) LIKE '%home_longitude%'
  );
```

Result: `<TODO: fill in after build>`

Secondary, narrower check — confirm `mart_student_school_distance` (the
student-grain geo mart) carries ONLY the columns the mart's SQL/contract
declares (no accidental `select *` regression pulling home coords through):

```sql
SELECT column_name
FROM lakehouse.information_schema.columns
WHERE table_schema = 'gold' AND table_name = 'mart_student_school_distance'
ORDER BY ordinal_position;
-- Expect exactly: student_id, student_code, gender, school_id, school_name,
-- district_name, academic_year, distance_to_own_school_km,
-- distance_to_nearest_school_km, nearest_school_name, outside_3km_own,
-- outside_3km_any -- NO home_latitude / home_longitude.
```

Result: `<TODO: fill in after build>`

## 2. k-suppression floor (`mart_geo_coverage_cells`, Databricks-only)

```sql
-- Expect: min_student_count >= 5 (the HAVING clause in the model SQL should
-- make this structurally impossible to violate; this is the empirical proof).
SELECT MIN(student_count) AS min_student_count, COUNT(*) AS cell_count
FROM lakehouse.gold.mart_geo_coverage_cells;
```

Result: `<TODO: fill in after build>`

Cross-check: every cell's raw (pre-suppression) student count, if computed
independently from `mart_student_school_distance` joined back to
`stg_sis__students` coordinates via the same H3 bucketing, should agree with
`student_count` exactly (i.e. no double-counting/undercounting introduced by
the k-suppression HAVING filter itself):

```sql
-- Admin-only ad hoc query (reads silver home coordinates) -- run as edu-admins.
WITH recomputed AS (
    SELECT
        h3_h3tostring(h3_longlatash3(s.home_longitude, s.home_latitude, 8)) AS h3_cell,
        d.academic_year
    FROM lakehouse.gold.mart_student_school_distance d
    JOIN lakehouse.silver.stg_sis__students s ON d.student_id = s.student_id
)
SELECT h3_cell, academic_year, COUNT(*) AS raw_count
FROM recomputed
GROUP BY h3_cell, academic_year
HAVING COUNT(*) >= 5
ORDER BY h3_cell, academic_year;
-- Compare row-for-row against `SELECT h3_cell, academic_year, student_count
-- FROM lakehouse.gold.mart_geo_coverage_cells` -- expect identical sets.
```

Result: `<TODO: fill in after build>`

## 3. Persona scoping spot checks (RLS, same pattern as access-model.md §"Row-level enforcement")

Run as each of the 4 demo identities used in `docs/validation/access-model.md`:

```sql
-- Distance mart (school_row_filter, ON district_name/school_name):
SELECT COUNT(DISTINCT district_name) AS n_districts, COUNT(DISTINCT school_name) AS n_schools
FROM lakehouse.gold.mart_student_school_distance;
```

| Identity | expected n_districts | expected n_schools | actual (fill in) |
|---|---|---|---|
| operator (edu-admins) | 8 | ~75 | `<TODO>` |
| demo-supervisor-victoria SP | 1 (Victoria) | Victoria's schools only | `<TODO>` |
| demo-principal-qrc SP | 1 (Port of Spain & Environs) | 1 (Queen's Royal College) | `<TODO>` |
| demo-public-parent SP | INSUFFICIENT_PERMISSIONS (no `gold` grant) | — | `<TODO>` |

```sql
-- School coverage mart (school_row_filter):
SELECT COUNT(DISTINCT district_name) AS n_districts FROM lakehouse.gold.mart_school_coverage;
```

Result: `<TODO: fill in after build>`

```sql
-- H3 coverage cells (district_row_filter, ON district_name) -- Databricks only:
SELECT COUNT(DISTINCT district_name) AS n_districts FROM lakehouse.gold.mart_geo_coverage_cells;
```

Result: `<TODO: fill in after build>`

```sql
-- Proposed sites (district_row_filter, ON district_name) -- Databricks only:
SELECT COUNT(DISTINCT district_name) AS n_districts FROM lakehouse.gold.mart_proposed_school_sites;
```

Result: `<TODO: fill in after build>`

## 4. Proposed sites are >= 3 km from every existing school AND from each other

Structural (should hold by construction of the model's `far_from_schools`
CTE — this proves the WHERE filter actually did its job on real data):

```sql
-- Expect: 0 rows (every proposed site's OWN nearest_existing_school_km >= 3).
SELECT * FROM lakehouse.gold.mart_proposed_school_sites
WHERE nearest_existing_school_km < 3;
```

Result: `<TODO: fill in after build>`

Independent recomputation (don't trust the mart's own column — recompute
distance from proposed site to every real school and take the min):

```sql
WITH pairs AS (
    SELECT
        p.academic_year, p.proposed_site_rank,
        MIN(
            6371 * 2 * asin(sqrt(
                power(sin(radians(s.latitude - p.latitude) / 2), 2)
                + cos(radians(p.latitude)) * cos(radians(s.latitude))
                  * power(sin(radians(s.longitude - p.longitude) / 2), 2)
            ))
        ) AS recomputed_nearest_school_km
    FROM lakehouse.gold.mart_proposed_school_sites p
    CROSS JOIN lakehouse.gold.dim_school s
    GROUP BY p.academic_year, p.proposed_site_rank
)
SELECT * FROM pairs WHERE recomputed_nearest_school_km < 3;
-- Expect: 0 rows.
```

Result: `<TODO: fill in after build>`

Pairwise distance between every pair of proposed sites in the same
academic_year (the greedy anti-join's other constraint):

```sql
WITH sites AS (
    SELECT * FROM lakehouse.gold.mart_proposed_school_sites
)
SELECT a.academic_year, a.proposed_site_rank AS rank_a, b.proposed_site_rank AS rank_b,
       6371 * 2 * asin(sqrt(
           power(sin(radians(b.latitude - a.latitude) / 2), 2)
           + cos(radians(a.latitude)) * cos(radians(b.latitude))
             * power(sin(radians(b.longitude - a.longitude) / 2), 2)
       )) AS distance_km
FROM sites a
JOIN sites b ON a.academic_year = b.academic_year AND a.proposed_site_rank < b.proposed_site_rank
ORDER BY distance_km ASC
LIMIT 10;
-- Expect: every distance_km >= 3 (documented single-pass-greedy approximation
-- in the model SQL header means this is worth eyeballing, not just trusting --
-- see mart_proposed_school_sites.sql's header for why a rare violation in a
-- dense cluster would be a known, documented trade-off rather than a bug).
```

Result: `<TODO: fill in after build>`

## 5. Sanity / reconciliation checks

```sql
-- outside_3km_any is always >= outside_3km_own per student (nearest <= own-school distance):
SELECT COUNT(*) FROM lakehouse.gold.mart_student_school_distance
WHERE distance_to_nearest_school_km > distance_to_own_school_km;
-- Expect: 0 rows.
```

Result: `<TODO: fill in after build>`

```sql
-- mart_school_coverage.pct_within_3km in [0,1] and consistent with the
-- underlying distance mart (independent recompute):
SELECT sc.school_id, sc.academic_year, sc.pct_within_3km, recomputed.pct
FROM lakehouse.gold.mart_school_coverage sc
JOIN (
    SELECT school_id, academic_year,
           CAST(SUM(CASE WHEN NOT outside_3km_own THEN 1 ELSE 0 END) AS DOUBLE) / COUNT(*) AS pct
    FROM lakehouse.gold.mart_student_school_distance
    WHERE school_id IS NOT NULL
    GROUP BY school_id, academic_year
) recomputed ON sc.school_id = recomputed.school_id AND sc.academic_year = recomputed.academic_year
WHERE ABS(sc.pct_within_3km - recomputed.pct) > 0.0001;
-- Expect: 0 rows (exact match).
```

Result: `<TODO: fill in after build>`

```sql
-- dim_school.latitude/longitude populated for all ~75 schools (not_null contract already covers this,
-- but confirm the values are plausible T&T coordinates, not e.g. (0,0) defaults):
SELECT COUNT(*) AS n, MIN(latitude) AS min_lat, MAX(latitude) AS max_lat,
       MIN(longitude) AS min_lon, MAX(longitude) AS max_lon
FROM lakehouse.gold.dim_school;
-- Expect: n ~= 75; lat roughly 10.0-11.4, lon roughly -62.0 to -60.5 (T&T bounding box).
```

Result: `<TODO: fill in after build>`

## 6. dbt test suite (structural, run via `dbt build`)

Record actual PASS/WARN/ERROR counts for the 4 new/changed models here
(subset of the full `dbt build` run):

| Model | contract enforced | data_tests | actual result |
|---|---|---|---|
| `dim_school` (+lat/lon) | yes | not_null on latitude/longitude | `<TODO>` |
| `mart_student_school_distance` | yes | unique_combination(student_id, academic_year), accepted_range on both distance columns, relationships to dim_student/dim_school | `<TODO>` |
| `mart_school_coverage` | yes | unique_combination(school_id, academic_year), accepted_range on pct_within_3km | `<TODO>` |
| `mart_geo_coverage_cells` (Databricks-only) | yes | unique_combination(h3_cell, academic_year), accepted_range min_value=5 on student_count | `<TODO>` |
| `mart_proposed_school_sites` (Databricks-only) | yes | unique_combination(academic_year, proposed_site_rank), accepted_range on proposed_site_rank [1,5] and nearest_existing_school_km >= 3 | `<TODO>` |

## 7. `dbt parse` results (already run by the authoring slice, restated here for the record)

* `dbt parse --target local` — **PASS** (exit 0, 2026-08-06, this repo state).
* `dbt parse --target databricks` (dummy `DBT_DATABRICKS_HOST`/`_HTTP_PATH`/`_TOKEN`) — **PASS** (exit 0, 2026-08-06).
* `dbt compile --target local --select mart_student_school_distance mart_school_coverage dim_school` — **PASS**, `mart_geo_coverage_cells`/`mart_proposed_school_sites` correctly excluded ("does not match any enabled nodes" — expected, Databricks-only guard working on `--target local`).
* `dbt compile --target databricks` — **UNTESTED** (no live/reachable Databricks host in this sandbox; the compile attempt was killed after it hung trying to open a real network connection to the dummy host rather than erroring immediately). `dbt build --target databricks` in slice K/Azure-track fashion is the real proof and is deferred to the orchestrator's live run, same as every other Databricks-only model in this project (`models/rt/*.sql`).
* `dbt build` (either target) — **UNTESTED** by this slice; orchestrator runs it and should fill in §6 above.


## Results (live run, 2026-08-06, post dbt build PASS=420 ERROR=0)

| Check | Result |
|---|---|
| Home-coordinate columns in gold/pub (information_schema) | **0** — direct PII boundary holds |
| k-suppression floor on mart_geo_coverage_cells | min(student_count) = **5** |
| Students outside 3 km of ANY school (latest AY) | **4,097** (25.9%; 74.1% within 3 km) |
| Coverage cells (suppressed) | 1,849 total; 838 latest-AY on the map |
| Proposed sites | 5/AY; **0** violations of the >=3 km-from-existing-school rule (min 3.67 km) |
| Persona scoping (demo-supervisor-victoria) | distance mart: 1 district / 5,017 rows; coverage cells: 1 district |
| School Access Map datasets | 8/8 SUCCEEDED with rows (75 schools, 838 cells, 5 sites) |
| Feed-forwarding after destination renames | tick (15,240 rows) visible in rt view on first poll |

## Land-constraint revision (2026-08-06, second pass)

User report: heatmap cells rendered in the ocean. Two-part fix, re-proven:
1. datagen: coastline polygons + rejection sampling — 0 off-land homes of
   3,004 (local verify), 97/97 tests; Lakebase reseeded, CDF recovered via
   the runbook procedure, rebuild PASS=420 ERROR=0.
2. mart_geo_coverage_cells: cell coords = MEAN of member homes (k>=5
   aggregate) instead of geometric H3 center (coastal centers can sit
   offshore even when every home is on land); proposed sites inherit.

Final proof against the datagen land polygons (every point from the LIVE
marts): coverage cells **1,917/1,917 on land**, proposed sites **10/10**,
schools **75/75** — 0 off-land. (One 60 m polygon-precision sliver at San
Fernando's waterfront was corrected in the polygon itself — the real
coastline reaches ~-61.478.) Re-verified: k-floor 5, sites >=3 km from
existing schools, 0 PII columns in gold/pub, School Access Map 8/8
datasets return rows. Outside-3km-any (latest AY) is now 3,842 students —
slightly lower than the pre-constraint 4,097 because far tails that
previously landed in the sea now resolve to real coastal land nearer to
schools.

## Real-coastline revision (2026-08-06, third pass — authoritative polygon)

The dashboard still showed offshore points where the hand-drawn outlines
diverged from the real coast (they even blessed a test point that is
actually in Rockly Bay). Land enforcement now uses the AUTHORITATIVE
national boundary — geoBoundaries gbOpen TTO ADM0 (OSM-derived, 12,337
vertices, CC-BY), shipped in the datagen package — via shapely: strict
containment for verification, and a ~220 m negative-buffer mask for home
SAMPLING so home-derived aggregates stay comfortably ashore. St. James
Secondary's coordinate (on the Mucurapo foreshore per the real coast) was
corrected to the actual campus.

After reseed + CDF recovery + rebuild (PASS=420 ERROR=0), the strict proof
against the REAL polygon over every rendered point from the live marts:
**872/872 coverage cells, 75/75 schools, 5/5 proposed sites — 0 offshore.**
Visual confirmation: docs/validation/assets/land-proof-map.png (also
published as a Claude artifact). Re-verified: k-floor 5, sites >=3 km from
existing schools, 0 PII columns in gold/pub, School Access Map 8/8
datasets. Outside-3km-any is now 3,792 students (25.5%).
