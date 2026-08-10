# Contract: admissions landing zone (Lakebase PG schema `admissions`)

Agreed with the operational teams (2026-08): they dump **raw operational
exports** of the parent-portal system into the Lakebase Postgres landing
zone, and the landing tables carry **exactly the export schema** — no
renames, no type "fixes", no dropped columns. The lakehouse is responsible
for all cleaning from silver onward (bronze preserves fidelity, defects
surface via dbt tests — see ADR-0010, ADR-0011).

## Tables (database `databricks_postgres`, schema `admissions`)

| Table | Grain | Primary key | Source export |
|---|---|---|---|
| `schools` | one row per school/ECCE centre | `id` (UUID) | `schools_<YYYYMMDDHHMM>.csv` |
| `parent_portal` | one row per application (denormalized join of applications, children, users/guardians, geodata) | `applications_id` (UUID) | `parent_portal_<YYYYMMDDHHMM>.csv` |

## Schema derivation

DDL is **pandas-inferred from the export itself** by
`ingestion/admissions` (`just admissions-load`): int64→`bigint`,
float64→`double precision`, bool→`boolean`, fully-ISO-parsing text
columns→`timestamp`/`date`, everything else→`text`. Columns that are
entirely NULL in the export (the redacted direct-identifier PII block:
names, emails, passwords, contact/ID numbers, medical fields) land as
`text` so future dumps that carry real values still load.

Known fidelity notes (deliberately NOT fixed at landing):

* `children_date_of_birth` is `text` — the export contains 34 dirty
  values (31 calendar-invalid dates, 3 five-digit years). Silver casts
  with `try_cast` and surfaces the failures via tests.
* `applications_active` is `text` (`True`/`False`/NULL); cast in silver.
* `applications_rank` is `double precision` (integers with NULL gaps).

## CDF replication requirements

Loader responsibilities (already implemented — keep true for any new
table): every landing table has a primary key and
`REPLICA IDENTITY FULL`, lives in `databricks_postgres` (CDF only reads
the default database), and reloads use `TRUNCATE` + `COPY` (never
DROP/CREATE) so a live feed sees ordinary changes instead of needing a
re-snapshot. CDF lands the history in `lakehouse.bronze_adm.lb_<table>_history`
(separate schema from `bronze_lb` because CDF table names carry no
PG-schema prefix and both `sis` and `admissions` define `schools`).

## PII

The raw exports and the landing zone contain PII (DOB, home addresses,
precise home geolocation) and sensitive categories (ethnicity, religion,
income bracket). `priv/` is gitignored and must never be committed.
Bronze and silver retain PII under admins-only access; gold/pub must
never carry registry-listed PII columns — enforced at build time by the
dbt on-run-end PII guard (`transform/dbt/seeds/pii_registry.csv`).
