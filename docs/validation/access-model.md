# Access model — live proof (persona scoping)

Personas per `docs/analytics-catalog.md` §1. Identities + grants applied via
`infra/azure/envs/dev/access_model.tf` (+ `uc_catalog_grants` in dev.tfvars);
row filters via dbt (gold.access_scope seed + district/school filter UDFs).

All checks below were run LIVE against SQL warehouse `e62e2fe023b9a49b`
(statement execution API), authenticating as each principal.

## Schema-level enforcement (proven 2026-08-06)

| Principal | Query | Result |
|---|---|---|
| `demo-principal-qrc` SP (edu-principals) | `select current_user(), count(*) from lakehouse.gold.dim_school` | SUCCEEDED — current_user = the SP's application id; gold readable |
| `demo-public-parent` SP (edu-public) | `select 1` (session) | SUCCEEDED — USE CATALOG works |
| `demo-public-parent` SP | `select count(*) from lakehouse.gold.dim_school` | **FAILED — INSUFFICIENT_PERMISSIONS: no USE SCHEMA on lakehouse.gold** |
| `demo-public-parent` SP | `select count(*) from lakehouse.dq.dq_source_defect_summary` | **FAILED — INSUFFICIENT_PERMISSIONS: no USE SCHEMA on lakehouse.dq** |

Also proven negatively first: with the legacy Phase-2 `account users`
catalog-wide grant in place, the public SP could read gold AND dq — that
grant was removed (dev.tfvars `uc_catalog_grants`) and the denials above
re-verified. This is why the model is *provable* now: nothing in the
catalog silently over-grants.

## Row-level enforcement (district/school scoping)

Applied by dbt post-hooks (`school_row_filter` / `district_row_filter` UDFs
bound to `gold.access_scope`). Proof queries — run after each `dbt build`:

```sql
-- as edu-admins member:            expect all 8 districts
-- as demo-supervisor-victoria SP:  expect exactly 'Victoria'
-- as demo-principal-qrc SP:        expect exactly 'Queen''s Royal College'
select count(distinct district_name) from lakehouse.gold.mart_metrics_attendance_school;
```

**PROVEN LIVE (2026-08-06, post `dbt build` PASS=377):** the same query on
`gold.mart_metrics_attendance_school` as four identities:

| Identity | distinct districts | rows | sample rows returned |
|---|---|---|---|
| operator (edu-admins) | **8** | 150 | all districts, all schools |
| demo-supervisor-victoria SP | **1 (Victoria)** | 22 | only Victoria schools (ASJA colleges, Naparima, Barrackpore East, …) |
| demo-principal-qrc SP | **1 (Port of Spain & Environs)** | 2 (two academic years) | **only Queen's Royal College** |
| demo-public-parent SP | **INSUFFICIENT_PERMISSIONS** on gold | — | `pub.pub_district_annual` returns the suppressed district aggregates instead |

Implementation notes discovered live:
* `post_hook=apply_school_row_filter()` (bare macro call in config) renders
  `{{ this }}` at parse time with the DEFAULT schema — hooks must be the
  string form `post_hook="{{ apply_school_row_filter() }}"`.
* The UDFs reference `gold.access_scope`, and Databricks validates UDF
  bodies at CREATE FUNCTION — on-run-start now pre-creates an empty shell
  before `dbt seed` runs (`ensure_access_scope_table()`).
* `pub.*` must be TABLES, not views: row filters on underlying gold marts
  evaluate against the QUERYING user through a view, so a view-based pub
  layer returned 0 rows to the public persona. Snapshot tables fix it
  (verified: public SP reads real district aggregates).

## Real-time note

The same filters bind to `rt_*` views' underlying marts where applicable;
`pub.*` views suppress cells with < 10 students at build time.
