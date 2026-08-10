# Analytics catalog — metrics, queries, dashboards, personas, access model

The single source of truth for **what the education data platform answers,
for whom, and where**. Every metric, dashboard, and access rule below must
be represented in the warehouse (dbt models on `lakehouse.gold`/`dq`/`pub`)
and surfaced in the BI layer: 11 native Databricks AI/BI (Lakeview)
dashboards (`reporting/databricks/`, see its README for the dashboard-to-
dbt-model mapping). Downstream owners: `datagen/` (SIS domain) and
`ingestion/admissions` (admissions domain) generate/land data rich enough
to make every row of this catalog demonstrable; `transform/dbt` implements
the models + metrics; Unity Catalog enforces the access model. (An earlier
bake-off also evaluated Lightdash/Superset/Briefer/a bespoke app —
retired 2026-08-06/2026-08-10, ADR-0011.)

Geography: **Trinidad & Tobago**. Schools are real T&T schools; districts
are the MoE's actual education districts. Performance archetypes mirror
reality (traditional "prestige" schools rank top; a tail of struggling
schools carries named, described interventions). A second, real-data
domain (admissions/parent-portal applications) is covered in §10.

---

## 1. Personas & access model (provable)

| Persona | UC group | Scope | Surfaces |
|---|---|---|---|
| **Platform Administrator** (Ministry HQ) | `edu-admins` | Everything: all districts, student-level detail, `dq.*` data quality, pipeline health | All 11 Lakeview dashboards, incl. Data Quality |
| **District Supervisor** | `edu-district-supervisors` (+ per-user `district_scope` attribute) | Only rows for schools **in their district**, down to student level within it | District Operations, School Deep-Dive, Student Watchlist, Gender Equity (scoped) |
| **School Principal** | `edu-principals` (+ `school_scope`) | Only their school, student-level within it | School Deep-Dive, Student Watchlist (scoped) |
| **Public / Parent** | `edu-public` | **Aggregates only** — national + district + published-school-level rates; **no student rows, no gender-by-school small cells, no DQ** | Public Snapshot dashboard |

**Enforcement (defense in depth, provable at each layer):**

1. **Unity Catalog row filters** on district/school-grained gold marts:
   filter UDF joins the querying principal against a
   `gold.access_scope` mapping table (`principal`, `scope_type`
   [all|district|school], `scope_value`). Admins map to `all`.
   Student-grained marts carry the same filter; `dq` schema is granted to
   `edu-admins` only; the `pub` schema (aggregate views, suppressed small
   cells) is the ONLY schema granted to `edu-public`.
2. **Dashboard-level grants**: `databricks_permissions.dashboard_readers`
   grants `CAN_READ` per persona group per Lakeview dashboard
   (`reporting/databricks/README.md`), and every dashboard runs with
   viewer credentials so its queries execute as the viewing user — this is
   UX partitioning on top of, not instead of, the UC row filters, which
   remain the actual *security* boundary.
3. **Provability**: `docs/validation/access-model.md` records, for each
   persona, the same query run as that principal showing: admin sees N
   districts; supervisor sees exactly 1; principal sees exactly 1 school;
   public principal gets `PERMISSION_DENIED` on `gold.*`/`dq.*` and rows
   only from `pub.*`. (Dev note: demo principals are Databricks service
   principals / test users placed in these groups.)

## 2. Dimensions

| Dimension | Source | Notes |
|---|---|---|
| Education district | `sis.districts` | The 8 real MoE districts: Port of Spain & Environs, St. George East, North Eastern, Caroni, Victoria, St. Patrick, South Eastern, Tobago |
| School | `sis.schools` | Real T&T schools (~60+): name, district, type (primary/secondary), denomination/board, profile archetype (thriving/steady/struggling/turnaround) |
| Student | `sis.students` | Student-level grain: gender (M/F), grade/form level, enrollment status |
| Gender | `sis.students.gender` | M/F breakdown required on attendance, assessment, and participation metrics |
| Grade / form | enrollments/classes | Infants–Std 5 (primary), Forms 1–6 (secondary) |
| Academic year & term | attendance/assessments | 3 terms per academic year (Sep–Dec, Jan–Apr, Apr–Jul) |
| Intervention | `sis.interventions` | Named + described programmes (see §5) |
| Date | attendance/assessment dates | School days Mon–Fri; term calendars |

## 3. Metric inventory

Governed definitions live once, in dbt (`macros/metrics.sql` + model meta).
"Grains" = the mart grains each metric is served at.

### Attendance
| Metric | Definition | Grains |
|---|---|---|
| Attendance rate | present / (present + absent) attendance events | national, district, school, grade, gender, student, daily→annual |
| Chronic absenteeism rate | share of enrolled students absent ≥10% of school days in period | national, district, school, gender |
| Chronic absentee count | numerator above | district, school |
| Days absent (student) | count per student per term/year | student |
| Attendance capture rate (**real-time**) | share of enrolled students with any attendance event recorded *today* | school, district, intraday |

### Enrollment & participation
| Metric | Definition | Grains |
|---|---|---|
| Enrolled students | distinct actively-enrolled students | national, district, school, grade, gender |
| Assessment participation rate | participated / registered | national, district, school, gender |
| Enrollment churn (**real-time**) | new/withdrawn enrollments per day (from CDF) | district, daily |

### Assessment / performance
| Metric | Definition | Grains |
|---|---|---|
| Average assessment score | mean score_pct over sat assessments | national, district, school, grade, gender, student |
| Pass rate | share of sat assessments ≥ 50% | school, district, gender |
| School performance rank / percentile | rank by composite (avg score 60% + attendance 40%) within type + nationally | school |
| Gender gap (score) | avg score F − avg score M | national, district, school |
| Gender gap (attendance) | attendance rate F − attendance rate M | national, district, school |

### Intervention
| Metric | Definition | Grains |
|---|---|---|
| Treated schools | schools with an active intervention | national, district, intervention type |
| Pre/post attendance uplift | post-period rate − pre-period rate, treated vs. matched control (diff-in-differences) | school, intervention type |
| Pre/post score uplift | same, on assessment average | school, intervention type |
| Months since intervention start | ramp axis for uplift curves | school × month |

### Data quality (admin-only)
| Metric | Definition | Grains |
|---|---|---|
| dbt check pass/warn/fail counts | from `dq.check_results` | run, layer, model |
| Injected vs. found defects | seeded-defect recall | defect type |
| Source freshness lag | hours since latest source row | source table |
| Pipeline run history | run summary trend | run |

## 4. Query archetypes each platform must demonstrate

1. **Headline KPI** (big number + period-over-period delta) — Lakeview counter tiles.
2. **Trend** (daily/monthly line, national + drill by district/school).
3. **Ranking / leaderboard** (top-/bottom-N schools; prestige schools visibly top).
4. **Cohort comparison** (M vs F side-by-side on any metric).
5. **Distribution** (score bands, attendance histograms).
6. **Pre/post + control** (intervention DiD curves, `months_since_start` axis).
7. **Drill to student** (school → grade → student watchlist; admin/scoped only).
8. **Ad-hoc exploration** (Databricks SQL editor/notebooks against the same governed gold marts, for anyone with warehouse + UC access).
9. **Native warehouse dashboards** (Databricks AI/BI, incl. symbol maps, viewer-credentialed — the only BI layer; not a mirror of anything else).
10. **Real-time feed** (CDF-fed: today's attendance capture by school, live enrollment changes; freshness measured in minutes, not daily batch).
11. **Access-scoped query** (same dashboard, different persona → different rows; the RLS proof).

## 5. Named interventions (datagen + marts must carry these)

| Programme | Type | Description (shown in tooltips/dashboards) |
|---|---|---|
| **Literacy Boost T&T** | literacy | Reading-specialist coaching + levelled readers for Std 1–3; targets schools with SEA English scores in the bottom quartile. |
| **Attendance Matters** | attendance | SMS nudges to parents + attendance officers assigned; targets schools with chronic absenteeism > 20%. |
| **School Feeding Plus** | nutrition | Expanded School Nutrition Programme breakfast coverage; targets schools in low-income catchments. |
| **STEM Uplift** | curriculum | CSEC Math/Science lab refits + teacher PD; targets secondary schools with Math pass rates < 40%. |
| **Guidance Plus** | social-emotional | Additional guidance officers + peer-mentoring; targets schools with high suspension/dropout indicators. |

Struggling schools get 1–2 of these (typed, dated); `turnaround` schools show
a believable ramp (`1−exp(−t/4.5)`) toward `steady` levels post-start.

## 6. Dashboard suite (the demo walk)

| # | Dashboard | Persona(s) | Tiles (metric × archetype) |
|---|---|---|---|
| 1 | **Executive Overview** | Admin | 4 KPI headlines (attendance, avg score, participation, enrolled) + district bar + YoY trend + gender-gap KPI |
| 2 | **District Operations** | District Supervisor (scoped) | district KPI row, school leaderboard within district, daily trend, chronic-absentee table |
| 3 | **School Deep-Dive** | Supervisor/Principal | school KPIs, grade breakdown, gender split, trend vs district average |
| 4 | **Student Watchlist** | Admin/Supervisor/Principal | student-grain table: days absent, attendance %, latest scores, risk flag (chronic-absentee) |
| 5 | **Gender Equity** | Admin/Supervisor | gender-gap KPIs, M/F attendance + score by district (grouped bars), gap trend |
| 6 | **School Performance League** | Admin (+published subset public) | national top-20 / bottom-10 leaderboards by composite, rank vs profile scatter |
| 7 | **Intervention Impact** | Admin | treated-school count, DiD uplift curves per programme, programme table w/ descriptions, months-since-start ramp |
| 8 | **Data Quality** | Admin only | check results, injected-vs-found, freshness, run trend |
| 9 | **Public Snapshot** | Public/Parent | national + district attendance & participation aggregates, published school-level annual rates (suppressed cells < 10 students) |
| 10 | **Live Operations** (real-time) | Admin/Supervisor | today's attendance-capture % by school, events landed last hour, enrollment changes today |
| 11 | **School Access Map** (geo, §9) | Admin/Supervisor (scoped) | symbol map of schools, H3-cell underserved density, proposed-site markers, out-of-3km KPIs by district |

All 11 are native Databricks AI/BI (Lakeview) dashboards, provisioned
100% via `databricks_dashboard` tofu resources — see
`reporting/databricks/README.md` for the exact dashboard-to-dbt-model
mapping and tile-level detail.

## 7. Real-time (CDF) use-cases

The source of record is **Lakebase** (managed Postgres on Databricks) with
Change Data Feed on the synced Delta tables (`docs/lakebase-runbook.md`):

* **Live attendance capture** — as schools mark attendance during the
  morning, `bronze` receives changes continuously; a streaming/frequent
  materialization keeps `gold.rt_attendance_today` minutes-fresh (dashboard #10).
* **Enrollment change feed** — CDF inserts/updates on `enrollments` power
  same-day churn (transfers in/out) per district.
* **Intervention monitoring** — attendance uplift for treated schools
  recomputed on every pipeline tick rather than nightly, so a demo tick
  visibly moves dashboard #7.
* Freshness SLO surfaced in DQ: bronze lag vs Lakebase commit time.

## 8. Traceability

Every metric above maps: **dbt model (+ meta.metrics key) → Lakeview
dataset SQL → dashboard tile → persona group grant**, recorded as dbt
`exposures` and cross-checked by hand against
`reporting/databricks/README.md`'s per-dashboard dataset/tile mapping
(every dataset's SQL is checked against the dbt column lists it queries).
The demo deck (docs/demo/) walks dashboards 1→10 in order, then proves the
access model (§1.3), then shows the real-time tick (§7); the geo dashboard
(#11) is a separate workstream (§9).

---

## 9. Geospatial analytics (school access & planning)

**Executive questions:** Which students live outside a 3 km radius of ANY
school? Where should new schools be placed?

### Data

| Data | Source | Sensitivity |
|---|---|---|
| School coordinates | `sis.schools.latitude/longitude` (approximate, town-level WGS84) | Institutional fact — staff-visible, publishable |
| Student home coordinates | `sis.students.home_latitude/home_longitude` | **PII** — see controls below |

### Marts

| Mart | Grain | Content |
|---|---|---|
| `dim_school` (+lat/lon) | school | map layer 1: school locations |
| `gold.mart_student_school_distance` | student × year | haversine distance to own school + nearest school, `outside_3km_any` flag — **derived values only, NO coordinates** |
| `gold.mart_geo_coverage_cells` | H3 cell (res 8, ~0.7 km) | students, out-of-3km students per cell + cell centroid; **k-suppressed: cells with < 5 students are dropped** |
| `gold.mart_school_coverage` | school × year | % of roster within 3 km, distance percentiles |
| `gold.mart_proposed_school_sites` | proposed site | prediction: highest-underserved-density cell clusters ≥3 km apart → proposed site centroid, est. students served, district, rank |

### PII protection (direct AND indirect)

1. **Raw home coordinates never leave silver.** Bronze/silver keep source
   fidelity but those schemas are granted to `edu-admins` only — the
   already-proven schema-grant boundary. Gold's student-grain mart carries
   distances and flags, not positions.
2. **Aggregation with k-suppression** (indirect-leakage control): the map
   layer is H3 cells (~0.7 km) showing counts, and any cell with fewer than
   5 students is suppressed — no dot-on-a-house inference, no
   single-student cells, and centroids are cell centers, not homes.
3. **Row-level scoping still applies**: the student-grain distance mart and
   coverage cells carry district/school columns and the same UC row
   filters as every scoped mart — a District Supervisor maps only their
   district; principals only their school's roster.
4. **Public/parents** get no student-derived geo data at all (school
   locations only, if ever published via `pub`).
5. Proposed-site outputs are aggregates over suppressed cells — safe by
   construction.

### Surfaces

Databricks AI/BI dashboard #11, "School Access Map": symbol map of
schools, H3-cell underserved density, proposed-site markers, out-of-3km
KPIs by district — see `reporting/databricks/README.md`.

---

## 10. Admissions domain (real parent-portal data)

A second, independently-landed domain (ADR-0011): real parent-portal
exports (`priv/`, gitignored PII) loaded via `just admissions-load` into
Lakebase schema `admissions`, replicated by its own CDF into
`lakehouse.bronze_adm`. Landing contract: `platform/contracts/admissions-landing.md`.

### Marts (`transform/dbt/models/marts/`)

| Model | Grain | Content |
|---|---|---|
| `dim_child` | child | birth-year/age-band only (no DOB, no name) |
| `dim_guardian` | guardian | non-PII guardian attributes only |
| `dim_admission_school` | school (admissions domain) | supertype: all school/ECCE-centre attributes (type-specific columns NULL for the other type) |
| `dim_primary_school` | primary school | subtype of `dim_admission_school`: no `ecce_code`; `sea_code` enforced not-null + unique; `denominational_board` lives here |
| `dim_ecce_centre` | ECCE centre | subtype of `dim_admission_school`: no `sea_code`/`denominational_board`; `ecce_code` scoped to where it is meaningful |
| `fct_application` | application | one row per parent-portal application, PII-free |
| `agg_admissions_school_year` | school × year | application counts/rates by school and year |

### PII posture

The raw exports and the `admissions` Lakebase schema/bronze/silver layers
contain real PII (DOB, home address, precise home geolocation) and
sensitive categories (ethnicity, religion, income bracket) — admins-only,
never in `gold`/`pub`. This is enforced at build time, not just by
convention: `transform/dbt/seeds/pii_registry.csv` names every known
PII/sensitive column, and an `on-run-end` hook
(`assert_no_pii_leaks()`) fails the dbt build if any registry-named column
lands in `gold`/`pub`. `just pii-leak-demo` is a standing regression test
for the guard itself — it deliberately builds a gold model that selects a
PII column and asserts the build fails.
