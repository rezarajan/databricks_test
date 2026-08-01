# Runbook: Lakeflow Connect query-based ingestion (Stream A)

Branch: `feat/ingestion-lakeflow-query`. Supersedes the always-on self-hosted
`edu-sis-cdc` job (`infra/azure/envs/dev/edu_cdc_job.tf`) as the primary
ingestion path into `lakehouse` on Azure. The CDC job stays intact and
**PAUSED** as a documented fallback (see §6).

## 1. What this replaces, and why

`edu_cdc_job.tf` (a continuous Databricks job running `ingestion/cdc`'s
wal2json-based CDC engine on a classic VNet cluster) was built because the
managed **Lakeflow Connect Postgres CDC (gateway + replication-slot)
connector is Public Preview**, gated behind Databricks account-team
enrollment — not self-serve, not API/Terraform-enableable. That is still true
as of 2026-07-31
([source](https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/postgresql-pipeline)
— page still carries the Public Preview banner).

Lakeflow Connect, however, ships a **second, distinct** Postgres connector:
the **query-based connector**. It queries the source directly on a schedule
using a monotonically increasing cursor column, instead of reading the
replication log — no gateway, no replication slot, no staging volume. It is
confirmed **GA** for PostgreSQL (no preview banner, no enrollment gate) per
[query-based-overview](https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/query-based-overview)
and
[query-based-pipeline](https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/query-based-pipeline)
(both verified live, 2026-07-31). This is what `infra/azure/envs/dev/lakeflow_ingestion.tf`
implements.

## 2. What deploys

| Resource | Purpose |
|---|---|
| `databricks_connection.sis_postgres_query` | UC `POSTGRESQL` connection to the Azure `sis` Postgres, credentials from Key Vault. |
| `databricks_pipeline.sis_query_ingestion` | Serverless query-based ingestion pipeline. One `objects { table { ... } }` per SIS source table, landing into `lakehouse.bronze_current.<table>`. |
| `databricks_job.sis_query_ingestion_schedule` | Periodic trigger (`var.lakeflow_query_ingestion_interval_minutes`, default 15 min) that runs the pipeline on a schedule — query-based pipelines are scheduled, not continuous. |
| `uc_schemas` (variables.tf) | Gained `bronze_current` alongside `bronze`/`silver`/`gold`/`dq`. |

Nothing in `edu_cdc_job.tf`, `secret_scope.tf`, or `seed_job.tf` changes.
`edu_cdc_job.tf`'s header comment was updated to point at this runbook and
clarify it is now the fallback, not the primary path.

## 3. Network path: how serverless reaches the private Postgres

This is the exact problem the retired CDC-gateway attempt hit ("serverless
can't reach private PG"). Query-based pipelines run on **serverless compute
by default** (Databricks recommends it; classic compute for this connector
type is Beta-only). Serverless compute does not run inside our VNet, so it
cannot use the Postgres private endpoint the classic edu-cdc cluster uses.

Databricks' documented serverless network options for reaching a
network-restricted external database
([networking recommendations](https://learn.microsoft.com/en-us/azure/databricks/query-federation/networking),
verified 2026-07-31) are:

1. **Public endpoint + firewall allowlist** (source reachable from the
   internet, serverless plane allowlisted) — works today for any connector.
2. **Serverless Private Link** — from the serverless compute plane, Azure
   Private Link is currently documented as GA **only for the SQL Server
   connector**, not Postgres.

Since (2) isn't available for Postgres yet, we use (1) — and this repo
**already implements it**, because the retired CDC-gateway attempt needed the
same thing and it was never re-locked:

* `module.postgres` (`postgres-flexible`) has `bootstrap_public_access`, wired
  from `var.postgres_bootstrap_open` — already `true` in `dev.tfvars`. It sets
  `public_network_access_enabled = true` on the Flexible Server and adds the
  `allow-azure-services` firewall rule (`0.0.0.0`–`0.0.0.0`, Azure's
  "allow public access from Azure services" sentinel — permits traffic
  originating from any Azure-hosted compute, which covers the Databricks
  serverless plane).
* TLS is enforced by Azure Postgres Flexible Server regardless; the
  connection also carries `trustServerCertificate = "true"`.
* The private endpoint (`azurerm_private_endpoint` in the same module) is
  **not removed** — it stays for the classic-cluster CDC fallback path.

**No new network change was required for this stream.** The trade-off (a
public endpoint, even though password+TLS+RBAC-gated) is the same TEMPORARY
bootstrap posture already accepted for ACR/KV/ADLS in this env — re-lock all
of them together for production (see `postgres_bootstrap_open`'s variable
description). If/when Databricks adds serverless Private Link support for the
Postgres connector, prefer that instead.

## 4. Bronze semantics: current-state vs. the CDC envelope

Query-based ingestion lands **current-row state keyed by primary key with a
watermark** (SCD_TYPE_1 upsert, one row per PK) — **not** the `r/c/u/d`
append-only event log `platform/contracts/cdc-envelope.md` defines. Landing
it into the same physical `bronze.<table>` tables the paused CDC job owns
would silently break the fallback and violate the envelope contract, so:

* This pipeline lands into a **new** schema, `lakehouse.bronze_current`,
  disjoint from `lakehouse.bronze`. Tables share the same names but hold only
  the raw source columns — no `_cdc_*` envelope (the concept doesn't apply:
  query-based ingestion never observes discrete insert/update/delete events,
  only "the latest state as of this run").
* `transform/dbt/macros/bronze_source.sql` is the **single** place that
  reconciles the two shapes back to the one every `stg_sis__*.sql` model
  already expects, gated by the dbt var `lakeflow_ingestion_mode`:
  * `cdc` (default) — passthrough to `source('bronze', table)`, byte-identical
    to every staging model's SQL before this stream.
  * `lakeflow_query` — reads `source('bronze_current', table)` and
    synthesizes the 4 envelope columns (`_cdc_op = 'r'`, `_cdc_lsn = 0`,
    `_cdc_extracted_at` = the table's own cursor column cast to a timestamp
    [or `current_timestamp()` where no cursor column exists], `_cdc_source_table
    = 'sis.<table>'`). Because `bronze_current` is already deduplicated per PK,
    `cdc_rank()`/`cdc_is_current()` (`macros/cdc.sql`) are a no-op under this
    mode — they stay in every model only so the two paths are
    byte-for-byte interchangeable, preserving the
    `platform/contracts/platform-contract.md` ingestion substitution
    boundary ("swapping the ingestion tool must not change any dbt model").
  * No staging model references `source('bronze_current', ...)` directly;
    only `bronze_source()` does. Switch modes with
    `dbt build --target databricks --vars '{lakeflow_ingestion_mode: lakeflow_query}'`.
* **Injected DQ defects still surface, unfixed.** Duplicate-record defects
  (distinct surrogate-PK rows sharing a natural key), NULL `student_code`,
  invalid attendance status codes, orphaned FKs, and late-arriving records are
  all copied verbatim into `bronze_current` — the connector merges by the
  real **surrogate** primary key (e.g. `attendance_id`), not the natural key
  the duplicate-record defect duplicates, so duplicates are never collapsed.
  Nothing in bronze is "fixed"; the existing dbt tests that surface these
  defects in silver/dq are unaffected by which mode is active.
* **Accepted trade-off** (per the plan, not a bug): query-based ingestion
  cannot capture **hard deletes** (the API-only, Beta
  `hard_deletion_sync_min_interval_in_seconds` knob is not enabled here) or
  **intermediate row states** between scheduled runs — only the latest state
  as of each run survives. If a row is updated twice between two 15-minute
  runs, only the second update is ever seen. This is the accepted cost
  trade-off for dropping the always-on classic cluster.

## 5. Hard dependency on Stream B

`sis.school_district_map` (`platform/contracts/source-schema.sql`) has **no
timestamp column at all** — not even `created_at`. It is the one SIS table
that cannot carry the required monotonic cursor column today.

`infra/azure/envs/dev/lakeflow_ingestion.tf`'s `local.lakeflow_query_tables`
configures it with `cursor_column = null`, which the connector interprets as
"full table load every run" (acceptable — it's a tiny reference/mapping
table). **Stream B (`feat/datagen-profiles-interventions`) should add an
`updated_at` column to `sis.school_district_map`** (contract change +
datagen + CDC-envelope table list) so it can be tracked incrementally like
every other table. Until then this is a known, documented gap, not a defect.

`sis.dq_injected_defects` has no `updated_at` either, but it does have a
usable monotonic `injected_at` column (append-only ground-truth log), which
is used as its cursor instead — no dependency there.

## 6. Apply sequence (operator — NOT run by this agent; shared state)

Run from `infra/azure/envs/dev/` with `dev.tfvars` populated (see that
directory's `README.md` for prerequisites: `az login`, `databricks_workspace_url`
set from a completed Phase 1/2 apply).

```sh
export PATH="$HOME/.local/bin:$PATH"
tofu init -backend-config=backend.hcl   # or plain `tofu init` for local state
tofu plan -var-file=dev.tfvars -target=module.postgres -target=databricks_connection.sis_postgres_query \
  -target=databricks_pipeline.sis_query_ingestion -target=databricks_job.sis_query_ingestion_schedule
tofu apply -var-file=dev.tfvars
```

(A full untargeted `plan`/`apply` is fine too — `-target` above is only to
scope the first review to what this stream added, since other streams may
have concurrent unapplied changes; coordinate before applying against the
shared state per `docs/plans/phase-next.md`'s Global Rule 2.)

After apply:

1. **First pipeline run / backfill.** The schedule job
   (`edu-sis-query-ingestion-schedule`) starts on its own per the periodic
   trigger, but for an immediate backfill instead of waiting up to 15
   minutes:
   ```sh
   databricks jobs run-now --job-id <edu-sis-query-ingestion-schedule job id>
   ```
   or trigger `edu-sis-query-ingestion` directly from **Data Ingestion →
   Pipelines** in the workspace UI ("Start"). The first run always does a
   full initial load per table (nothing to compare the cursor against yet).
2. **Verify landing.** Confirm row counts in `lakehouse.bronze_current.*`
   roughly match `lakehouse.bronze.*` (the CDC snapshot's `_cdc_op='r'` rows)
   for every table except `school_district_map` (full-refresh, same either
   way) — e.g.
   ```sql
   SELECT 'districts', COUNT(*) FROM lakehouse.bronze_current.districts
   UNION ALL SELECT 'attendance_events', COUNT(*) FROM lakehouse.bronze_current.attendance_events;
   ```
3. **Point dbt at the new path.**
   ```sh
   cd transform/dbt
   uv run dbt build --target databricks --vars '{lakeflow_ingestion_mode: lakeflow_query}'
   ```
   Expect the same PASS/WARN counts as the existing `cdc`-mode baseline
   (`docs/validation/VALIDATION-databricks.md`: PASS=219 WARN=7 ERROR=0) —
   the 7 WARNs are the by-design DQ-surfacing tests and should still fire
   identically, since defects are preserved verbatim in `bronze_current`.
4. **Cut over the default.** Once verified, flip `dbt_project.yml`'s
   `lakeflow_ingestion_mode` var default from `cdc` to `lakeflow_query` (or
   set it via CI/job `--vars`) so `dbt build --target databricks` reads the
   new path without an explicit flag.

## 7. Fallback: reverting to the self-hosted CDC job

If the query-based pipeline breaks, or true CDC fidelity (full change
history, hard-delete capture) is needed again:

1. In `infra/azure/envs/dev/edu_cdc_job.tf`, flip `continuous.pause_status`
   from `"PAUSED"` to `"UNPAUSED"` and `tofu apply`. The classic VNet cluster
   spins up and resumes streaming into `lakehouse.bronze.*` (the private
   endpoint path — no network changes needed there).
2. Leave `dbt_project.yml`'s `lakeflow_ingestion_mode` var at (or revert it
   to) `cdc` — `bronze_source()` reads `bronze.*` unchanged in that mode.
3. Optionally pause `edu-sis-query-ingestion-schedule`
   (`databricks jobs update --job-id <id> ...` or the UI) to stop the
   redundant serverless runs while the CDC fallback is active; the pipeline
   and connection resources can stay defined either way (no resource
   conflict — different schema).

## 8. What was verified vs. not

**Verified in this sandbox** (no Azure/Databricks credentials available —
same constraint noted throughout `TASK_PROGRESS.md`):

* `tofu fmt -check -recursive` clean across `infra/azure/`.
* `tofu init -backend=false && tofu validate` PASS for `envs/dev` (includes
  this file) — confirmed against the **actual installed provider schema**
  (`tofu providers schema -json`, `databricks/databricks` v1.122.0) for
  `databricks_pipeline.ingestion_definition.objects.table.table_configuration.query_based_connector_config.cursor_columns`,
  `scd_type`, `primary_keys`, and `databricks_job.trigger.periodic`, rather
  than guessed from docs alone.
* `dbt parse --target local` and `dbt compile --target local` (all 27
  models, both `lakeflow_ingestion_mode` values) — clean, no Jinja/YAML
  errors; compiled SQL for `lakeflow_query` mode inspected by hand (correct
  `bronze_current` references, correct envelope synthesis, correct
  `current_timestamp()` fallback for `school_district_map`).
* `dbt parse --target databricks` — clean (dummy host/token; parse does not
  connect).

**NOT verified** (requires live Azure/Databricks credentials this
environment does not have):

* `tofu plan`/`tofu apply` against the real subscription.
* Whether the Postgres connection actually authenticates and the pipeline
  actually reaches the source over the public endpoint + firewall path
  described in §3 — the network reasoning is grounded in Databricks' current
  documentation, not an observed live connection.
* Whether `primary_keys` needs to be set explicitly in `table_configuration`
  for **foreign connection** ingestion (as opposed to foreign catalog
  ingestion, where the reference docs say it's required). Foreign-connection
  ingestion queries the real Postgres directly and should be able to
  introspect each table's actual `PRIMARY KEY` constraint (every `sis.*`
  table has one, including the composite key on `school_district_map`), so it
  was left unset; if a live `tofu apply`/pipeline run shows `SCD_TYPE_1`
  merges failing to identify a key, add `primary_keys` explicitly per table
  in `lakeflow_ingestion.tf`.
* `dbt build --target databricks` end-to-end (requires the live warehouse);
  only `parse`/`compile` were run.
* Exact behavior/cost of the Azure `allow-azure-services` firewall sentinel
  against the specific IP ranges Databricks serverless egresses from in
  `eastus` — Azure's own documentation for this rule is generic ("Azure
  services"); it is not connector-specific and has not been observed to
  succeed for THIS pipeline.
