# Lakebase runbook — how to view and work with the source database

Lakebase is the canonical database source for **both** domains this
platform runs (ADR-0011): the synthetic SIS domain (schema `sis`, fed by
`datagen/`) and the real admissions/parent-portal domain (schema
`admissions`, fed by `ingestion/admissions`). It is a **Lakebase
Autoscaling** project inside the Databricks workspace — managed, serverless
Postgres 17. This is how to look at it, query it, and operate it.

| What | Value |
|---|---|
| Workspace | https://adb-7405615494492878.18.azuredatabricks.net |
| Project | `edu-sis-dev` (display: "Education SIS (dev)") |
| Branch | `main` |
| Compute endpoint | `primary` — host `ep-muddy-cherry-e961a9h0.database.eastus.azuredatabricks.net`, port 5432 (0.5–2 CU autoscale, suspends after 30 min idle, wakes on connect) |
| Database | `databricks_postgres` (CDF only reads the default database — known Lakebase limitation) |
| Schemas | `sis` (11 tables, `datagen/`) and `admissions` (2 tables — `schools`, `parent_portal` — `ingestion/admissions`) |
| CDF destinations | `sis` → `lakehouse.bronze_lb.lb_<table>_history`; `admissions` → `lakehouse.bronze_adm.lb_<table>_history` (separate schema — both PG schemas define `schools`, and CDF destination names carry no PG-schema prefix) |
| IaC | `infra/azure/envs/dev/lakebase.tf` |

## 1. View it in the workspace UI (easiest)

1. Open the workspace and click the **app switcher** (grid icon, top-right)
   → **Lakebase Postgres**.
2. Select project **edu-sis-dev** → branch **main**.
3. From here:
   * **SQL Editor** — run ad-hoc SQL directly against Postgres (e.g.
     `select count(*) from sis.attendance_events;`).
   * **Tables editor** — browse/edit `sis.*` tables visually.
   * **Branch overview** (click the branch name in the breadcrumb) →
     **Lakebase CDF** tab — the change feed's per-table status
     (`Streaming` / `Snapshotting`), committed LSN, and last update; the
     **Schemas** sub-tab shows both feed mappings: `sis → lakehouse.bronze_lb`
     and `admissions → lakehouse.bronze_adm` (the latter only listed once
     `lakebase_enable_admissions_cdf` has been applied — bootstrap sequence
     in `docs/runbook.md`).
   * **Connect** button — generates a one-hour OAuth token and shows the
     exact psql/JDBC connection strings.

## 2. Query the replicated data in the lakehouse (no Postgres login at all)

The CDF lands every change in `lakehouse.bronze_lb.lb_<table>_history` (sis
domain) or `lakehouse.bronze_adm.lb_<table>_history` (admissions domain) —
open **Catalog** in the workspace sidebar → `lakehouse` → `bronze_lb` /
`bronze_adm`, or from any SQL warehouse:

```sql
-- current row count per the feed (latest state per PK, deletes removed)
select count(*) from (
  select *, row_number() over (partition by attendance_id order by _sort_by desc) rn
  from lakehouse.bronze_lb.lb_attendance_events_history
  where _pg_change_type != 'update_preimage'
) where rn = 1 and _pg_change_type != 'delete';

-- same pattern against the admissions domain
select count(*) from (
  select *, row_number() over (partition by applications_id order by _sort_by desc) rn
  from lakehouse.bronze_adm.lb_parent_portal_history
  where _pg_change_type != 'update_preimage'
) where rn = 1 and _pg_change_type != 'delete';
```

This is usually what you want for analytics — the curated answer is in
`lakehouse.gold.*` anyway (bronze_adm/silver may carry PII and are
admins-only; see `platform/contracts/admissions-landing.md`).

## 3. Connect a Postgres client (psql / DBeaver / psycopg)

Lakebase speaks the ordinary Postgres wire protocol; the only special part
is the password — a **one-hour OAuth database credential**:

```bash
# Mint the credential (operator az login):
TOKEN=$(az account get-access-token \
  --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d --query accessToken -o tsv)
PGPASSWORD=$(curl -s -X POST -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"endpoint":"projects/edu-sis-dev/branches/main/endpoints/primary"}' \
  https://adb-7405615494492878.18.azuredatabricks.net/api/2.0/postgres/credentials \
  | python3 -c 'import json,sys;print(json.load(sys.stdin)["token"])')

# Connect (username = your Databricks identity, lowercase; SSL required):
PGPASSWORD="$PGPASSWORD" psql \
  "host=ep-muddy-cherry-e961a9h0.database.eastus.azuredatabricks.net \
   port=5432 dbname=databricks_postgres user=reza.rajan@moe.gov.tt sslmode=require"
```

Equivalent one-liners are wrapped for you:

```bash
just lakebase-seed --seed 42 --drop   # (re)seed the sis schema
just lakebase-tick --seed 42          # advance one school day (real-time demo)
just admissions-load                  # replicate priv/ CSV exports into the admissions schema
```

(`scripts/lakebase-datagen.sh` mints the credential and exports the
`SIS_PG_*` env vars datagen reads; `scripts/lakebase-admissions-load.sh`
does the equivalent for `ingestion/admissions`, which uses pandas-inferred
DDL and `TRUNCATE`+`COPY` reloads — see
`platform/contracts/admissions-landing.md`. Databricks CLI alternative for
minting a credential directly:
`databricks postgres generate-database-credential projects/edu-sis-dev/branches/main/endpoints/primary`.)

Notes:
* Tokens expire after 1 h — expiry is enforced at login only; open
  connections survive. Long-running apps should re-mint per connection.
* Other users need a Postgres role first (`databricks_auth` extension —
  see "Manage Postgres roles" in the Lakebase docs); the project creator's
  role exists automatically. Service principals mint the same credential
  via OAuth M2M.
* The endpoint suspends after 30 min idle; the first connection after that
  takes a few extra seconds while compute wakes.

## 4. Check the change feed from SQL

Inside Lakebase (SQL Editor or psql):

```sql
select w.status, c.relname, w.committed_lsn, w.last_write_time
from wal2delta.tables w join pg_class c on c.oid = w.table_oid
order by 1, 2;
-- expect STREAMING for all 11 sis.* tables, plus (once the admissions CDF
-- config is applied and just admissions-load has run at least once)
-- STREAMING for the 2 admissions.* tables (schools, parent_portal)
```

## 5. Operational gotchas

* **`--drop` reseeds wedge the feed — full recovery procedure** (proven
  2026-08-06; simple config recycling is NOT enough because the extension
  keeps per-OID state and a `--drop` reuses primary keys, leaving ghost
  rows):
  1. Delete the cdf-config (`DELETE .../cdf-configs/sis`).
  2. Truncate the 11 `lakehouse.bronze_lb.lb_*_history` tables.
  3. Recreate the cdf-config. The feed re-registers the NEW table OIDs but
     the old destination names still exist, so the re-snapshot lands in
     collision-suffixed `lb_*_history_1` tables.
  4. Once `_1` counts match the source: `DROP` each (empty) original and
     `ALTER TABLE ... RENAME` the `_1` table into the canonical name —
     destination renames are explicitly feed-safe per the Lakebase docs.
  5. Re-import the config into tofu state
     (`tofu state rm ... && tofu import ...`) so the plan converges.
* The database RESOURCE id is `databricks-postgres` (hyphens) even though
  the PG dbname is `databricks_postgres` — API/tofu paths use the id.
* New tables need `REPLICA IDENTITY FULL` (datagen sets it on create) and
  at least one row before the feed picks them up. `ingestion/admissions`
  sets `REPLICA IDENTITY FULL` on every landing table it creates, same as
  datagen does for `sis`.
* **The `admissions` schema is a second, independent CDF config**
  (`databricks_postgres_cdf_config.admissions`, gated by
  `lakebase_enable_admissions_cdf`), not an extra schema on the `sis`
  config — `sis` and `admissions` both define a table named `schools`, and
  CDF destination table names carry no PG-schema prefix, so they must land
  in separate UC schemas (`bronze_lb` vs `bronze_adm`). Applying it before
  `just admissions-load` has ever populated the schema is harmless (CDF
  skips empty/absent tables) but the feed will show nothing until the
  first load. See `docs/runbook.md` for the exact apply order.
