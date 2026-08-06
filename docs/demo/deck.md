---
marp: true
theme: default
paginate: true
size: 16:9
style: |
  section { font-size: 26px; }
  h1 { color: #1a3a5c; }
  h2 { color: #1a3a5c; }
  table { font-size: 21px; }
  section.lead h1 { font-size: 56px; }
  .small { font-size: 18px; color: #555; }
---

<!-- _class: lead -->

# A Modern Education Data Platform
## From classroom register to national insight — in minutes, not months

Ministry of Education, Trinidad & Tobago — technology demo

---

## Why we built this

- **One source of truth** for attendance, enrollment, and performance across all 8 education districts
- **Self-serve analytics** — supervisors and principals answer their own questions without writing SQL or filing report requests
- **Near-real-time** — the morning's attendance is on a dashboard the same morning
- **Provable governance** — each role sees exactly the data it should, enforced in the platform, not the dashboard
- **Data quality as a feature** — defects are surfaced and measured, never silently "fixed"

---

## The platform at a glance

```
SIS (Lakebase Postgres)  →  Change Data Feed  →  Lakehouse (bronze→silver→gold)
        ↑ schools                 ~15 s                dbt + Unity Catalog
                                                            ↓
                       Lightdash (self-serve BI)  +  Databricks AI/BI (incl. maps)
```

- **Source**: managed Postgres (Lakebase) — the SIS system of record
- **Ingestion**: built-in Change Data Feed — zero CDC infrastructure
- **Modelling**: dbt — every metric defined once, tested, versioned
- **Governance**: Unity Catalog — groups, grants, row filters
- **BI**: Lightdash (production candidate) + native Databricks AI/BI mirrors (with maps), both 100% as-code

---

## Real data shapes, real school names

- All **8 education districts** — Port of Spain & Environs → Tobago
- **75 real schools** — from Queen's Royal College to Roxborough Anglican Primary
- **20,030 students · 4.36M attendance records · 223k assessment results** over two academic years
- **Student-level records**: enrollment, gender, daily attendance, termly assessments
- Realistic outcomes: the traditional top schools **rank top**; struggling schools carry **named interventions**:
  - *Literacy Boost T&T* · *Attendance Matters* · *School Feeding Plus* · *STEM Uplift* · *Guidance Plus*
- Deliberately injected data defects (duplicates, orphans, late arrivals) — because real systems have them

<span class="small">All data is synthetic and deterministic (seeded generator); real names, simulated people and outcomes.</span>

---

## Demo walk 1 — the executive story

**Executive Overview** (Lightdash)

- National attendance rate, average assessment score, participation, enrollment — headline KPIs with year-over-year deltas
- District comparison — which districts lead, which lag
- Gender-equity headline: girls vs boys, attendance and scores

**School Performance League**

- Secondary top-8 (live): St. Joseph's Convent S'Fdo, St. Mary's, Naparima, Bishop Anstey, Trinity Moka… — the prestige schools you'd expect
- Two **turnaround** primaries crack the national top ranks — the intervention uplift, visible in a leaderboard
- Bottom tier carries intervention badges: the story isn't "failure", it's **action**

---

## Demo walk 2 — operations & equity

**District Operations** — a supervisor's home page: their district's KPIs, school leaderboard, chronic-absentee list

**School Deep-Dive** — one school vs its district: grade breakdown, gender split, trend

**Student Watchlist** — down to the student: days absent, latest scores, chronic-absenteeism risk flag

**Gender Equity** — M/F side-by-side on every metric, by district and school

---

## Demo walk 3 — interventions that show up in the data

**Intervention Impact** (diff-in-differences)

- Treated schools vs matched controls, pre/post intervention
- Attendance and score uplift **ramps** month by month after start — visible in the curves
- Each programme named and described right on the dashboard

---

## Demo walk 4 — governance you can prove

Same query, three identities:

| Who | Query `gold.mart_metrics_attendance_school` | Result |
|---|---|---|
| Platform admin | `SELECT count(DISTINCT district)` | **8 districts** |
| District Supervisor (Victoria) | same query | **1 district — Victoria only** |
| School Principal (QRC) | same query | **1 school — QRC only** |
| Parent / public | same query | **PERMISSION_DENIED** → uses `pub.*` aggregates |

Enforced by Unity Catalog **row filters + grants** — not by dashboard filters.
The public schema suppresses small cells (<10 students) by design.

---

## Demo walk 5 — real-time

1. A school "marks attendance" (demo tick against the SIS)
2. Lakebase Change Data Feed lands the rows in the lakehouse **within ~15 s** (proven: 15,240 rows, tick → dashboard in under a minute)
3. **Live Operations** dashboard: today's attendance-capture % by school updates on refresh

No pipeline run. No overnight batch. The change feed *is* the pipeline.

---

## Data quality is visible, not hidden

- The generator injects known defects — duplicates, missing codes, orphaned records, late arrivals, district mismatches
- dbt's test suite (~230 checks) catches them; results land in `dq.*`
- **Data Quality dashboard** (admin-only): pass/warn/fail by layer, injected-vs-found recall, source freshness
- Bronze never "fixes" data — full source fidelity, corrections happen transparently in silver

---

## The bake-off verdict

| | Verdict |
|---|---|
| **Lightdash** | ★ **Promote to production.** dbt-native: our governed metrics ARE the BI semantic layer. Dashboards-as-code, self-serve "explore from here". |
| Briefer | **Retired.** Content has no IaC surface (no export/import API) — fails the everything-as-code bar. |
| Superset | **Retired.** Bake-off settled — no need to run three BI stacks. |
| Bespoke app (dashapp) | **Retired.** Off-the-shelf tools deliver more, with none of the build/security burden of hand-rolling. |

---

## What made this cheap to run and easy to operate

- **Serverless everywhere**: Lakebase scales to zero; SQL warehouse serverless; Container Apps consumption plan
- **Zero CDC infrastructure**: Change Data Feed replaced a Debezium-class stack + connector pipelines
- **Everything as code**: infra (OpenTofu), transformations (dbt), dashboards (YAML), data (seeded generator)
- **One governance plane**: Unity Catalog groups/grants/filters serve every tool identically

---

## Demo walk 6 — the map: where should the next school go?

**School Access Map** (Databricks AI/BI)

- All **75 schools** plotted; underserved density as ~0.7 km cells (never individual homes — cells under 5 students are suppressed)
- **4,097 students (26%) live beyond 3 km of any school** — rural coasts and dense underserved pockets
- **5 proposed school sites**, each ≥3 km from every existing school, ranked by students served
- Student home locations are PII: raw coordinates never leave the admin-only layer; the map is built from k-anonymous aggregates, and district supervisors see only their district

---

<!-- _class: lead -->

# Questions?

**Docs**: `docs/system-overview.md` · `docs/analytics-catalog.md` · `docs/validation/`
