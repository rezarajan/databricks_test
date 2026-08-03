# Lakeflow Connect QUERY-BASED ingestion: the GA, serverless, UC-governed
# replacement for the always-on self-hosted edu-cdc job (paused in
# edu_cdc_job.tf, kept as a documented fallback -- see the header comment
# there and docs/lakeflow-query-ingestion-runbook.md for the full rationale,
# the apply/backfill sequence, and the fallback procedure).
#
# WHY QUERY-BASED, NOT CDC: Lakeflow Connect ships TWO different Postgres
# connectors and they have different maturity/status as of 2026-07:
#   - The CDC (gateway + replication-slot) connector is still Public Preview
#     ("reach out to your Databricks account team to enroll") -- this is what
#     the retired lakeflow_ingestion.tf attempt hit, and why edu_cdc_job.tf
#     exists at all.
#   - The QUERY-BASED connector (this file) queries the source directly on a
#     schedule using a monotonically increasing cursor column -- no
#     replication slot, no gateway, no staging volume required -- and is
#     confirmed GA for PostgreSQL (no preview banner, no enrollment gate) per
#     https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/query-based-overview
#     and https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/query-based-pipeline
#     (both verified live, 2026-07-31).
#
# NETWORK PATH (the crux the retired file flagged: "serverless can't reach
# private PG"): query-based ingestion pipelines run on SERVERLESS compute by
# default (Databricks recommends serverless; classic is Beta-only). Serverless
# compute does NOT run inside our VNet, so it cannot use the Postgres private
# endpoint the way the classic edu-cdc cluster does. Azure Databricks'
# documented serverless network path for reaching a restricted external
# database is either (a) an inbound allowlist on the source using a stable
# egress identity, or (b) Private Link -- and Private Link from the serverless
# plane is currently only GA for the SQL Server connector, NOT Postgres
# (https://learn.microsoft.com/en-us/azure/databricks/query-federation/networking,
# verified 2026-07-31). So for Postgres today, the supported path is (a): open
# the Postgres public endpoint (TLS + password auth) with a firewall rule that
# allows Azure-internal traffic. This repo ALREADY implements exactly that --
# module.postgres's `bootstrap_public_access` (wired from
# `var.postgres_bootstrap_open`, already `true` in dev.tfvars) sets
# `public_network_access_enabled = true` plus the `allow-azure-services`
# firewall rule (0.0.0.0-0.0.0.0, Azure's "allow public access from Azure
# services" sentinel). It was originally added for the retired CDC-gateway
# attempt and never re-locked, so no new network change is required here --
# only reusing it. See docs/lakeflow-query-ingestion-runbook.md for the
# re-lock-for-production trade-off (this is a TEMPORARY bootstrap posture,
# same as ACR/KV/ADLS elsewhere in this env).
#
# BRONZE SEMANTICS (the other crux): query-based ingestion lands CURRENT-ROW
# STATE keyed by primary key with a watermark (SCD_TYPE_1 upsert) -- NOT the
# r/c/u/d append-only event log platform/contracts/cdc-envelope.md defines.
# Landing it into the SAME `bronze.<table>` physical tables the paused CDC
# job owns would conflict with the fallback path and violate the envelope
# contract silently. Instead:
#   - This pipeline lands into a NEW Unity Catalog schema, `bronze_current`
#     (added to `uc_schemas` in variables.tf), with tables named identically
#     to `bronze.<table>` but holding only the raw source columns -- no
#     `_cdc_*` envelope, one row per primary key.
#   - transform/dbt/macros/bronze_source.sql normalizes both shapes back to
#     the ONE shape every stg_sis__*.sql model already expects, gated by the
#     `lakeflow_ingestion_mode` dbt var (default `cdc`, set to
#     `lakeflow_query` to read from `bronze_current` instead). This keeps the
#     ingestion-tool substitution boundary platform/contracts/platform-contract.md
#     requires: no staging model SQL changes across the swap, no "fixing" of
#     injected DQ defects in bronze either way.
#   - ACCEPTED TRADE-OFF (per the plan): query-based ingestion cannot capture
#     hard deletes (Beta-only, API-configurable `hard_deletion_sync_min_interval_in_seconds`,
#     not enabled here) or intermediate row states between scheduled runs --
#     only the latest state as of each run survives. Full detail in the
#     runbook.
#
# CURSOR COLUMN: platform/contracts/source-schema.sql gives every sis.* table
# a monotonic `updated_at` EXCEPT:
#   - `school_district_map` -- no timestamp column at all (not even
#     created_at). HARD DEPENDENCY on Stream B (feat/datagen-profiles-interventions):
#     add `updated_at` to sis.school_district_map so it can be ingested
#     incrementally. Until then it is configured with NO cursor column below,
#     which makes the connector fall back to a full table load every run --
#     acceptable because it is tiny (one row per school/effective-date).
#   - `dq_injected_defects` -- an append-only ground-truth log with
#     `injected_at` (not `updated_at`) as its natural monotonic column; used
#     as the cursor instead.

# PG admin password, read from Key Vault (bootstrap-open, RBAC-gated) the same
# way the retired CDC-gateway attempt and edu_cdc_job.tf's secret scope do --
# UC connections require the literal credential value, not a secret-scope
# reference, so it transits tofu state exactly like every other
# provider-read secret in this env.
# UNMANAGED (state-recovery, 2026-08-03): the databricks/databricks ~1.55
# provider has an import bug for POSTGRESQL connections ("provider returned a
# resource missing an identifier" -- the API never returns the password on
# read), so this already-existing, working connection cannot be imported back
# into the rebuilt state. Rather than have `tofu apply` try to CREATE a
# same-named connection and fail "already exists", the connection is left
# UNMANAGED (it stays live in the workspace) and the pipeline below references
# it by literal name. Re-add this resource + import it once the provider is
# upgraded past the bug. The data source is only used here, so it's parked too.
/*
data "azurerm_key_vault_secret" "pg_admin_for_lakeflow_query" {
  name         = module.postgres.admin_password_secret_name
  key_vault_id = module.key_vault.id
}

resource "databricks_connection" "sis_postgres_query" {
  provider        = databricks.workspace
  name            = "edu-sis-postgres-query"
  connection_type = "POSTGRESQL"
  comment         = "Query-based Lakeflow Connect source: the education SIS Postgres, reached over its bootstrap-open public endpoint (TLS + password; see this file's header for the serverless network-path rationale)."

  options = {
    host                   = module.postgres.server_fqdn
    port                   = "5432"
    user                   = module.postgres.administrator_login
    password               = data.azurerm_key_vault_secret.pg_admin_for_lakeflow_query.value
    trustServerCertificate = "true"
  }
}
*/

locals {
  # Destination schema for query-based ingestion's current-state landing
  # tables -- deliberately NOT `bronze` (owned by the paused CDC fallback's
  # r/c/u/d envelope tables). Added to `uc_schemas` in variables.tf.
  lakeflow_bronze_current_schema = "bronze_current"

  # One entry per sis.* source table (the same 10-table allowlist edu-cdc
  # uses). `cursor_column = null` means "no monotonic column available yet" --
  # the connector full-refreshes that table every run instead of incrementally
  # tracking it.
  lakeflow_query_tables = {
    districts           = { cursor_column = "updated_at" }
    schools             = { cursor_column = "updated_at" }
    interventions       = { cursor_column = "updated_at" } # 11th table, added by Stream B (feat/datagen-profiles-interventions)
    school_district_map = { cursor_column = null }         # Stream B added updated_at nowhere on this table; full-refresh, see header comment
    students            = { cursor_column = "updated_at" }
    classes             = { cursor_column = "updated_at" }
    enrollments         = { cursor_column = "updated_at" }
    attendance_events   = { cursor_column = "updated_at" }
    assessments         = { cursor_column = "updated_at" }
    assessment_results  = { cursor_column = "updated_at" }
    dq_injected_defects = { cursor_column = "injected_at" }
  }
}

resource "databricks_pipeline" "sis_query_ingestion" {
  provider = databricks.workspace
  name     = "edu-sis-query-ingestion"

  catalog    = "lakehouse"
  schema     = local.lakeflow_bronze_current_schema
  serverless = true

  ingestion_definition {
    connection_name = "edu-sis-postgres-query" # literal: connection is UNMANAGED, see header above (provider ~1.55 import bug)
    source_type     = "POSTGRESQL"

    dynamic "objects" {
      for_each = local.lakeflow_query_tables
      content {
        table {
          source_catalog      = var.uc_sis_source_database
          source_schema       = "sis"
          source_table        = objects.key
          destination_catalog = "lakehouse"
          destination_schema  = local.lakeflow_bronze_current_schema
          destination_table   = objects.key

          # SCD_TYPE_1 (the table_configuration default) is intentional: we
          # only ever want the current row per primary key here; full history
          # is a non-goal (see the bronze-semantics trade-off above).
          dynamic "table_configuration" {
            for_each = objects.value.cursor_column != null ? [objects.value.cursor_column] : []
            content {
              query_based_connector_config {
                cursor_columns = [table_configuration.value]
              }
            }
          }
        }
      }
    }
  }
}

# Query-based pipelines run on a SCHEDULE, not continuously (unlike the CDC
# gateway) -- a job drives the pipeline refresh. A quartz-cron schedule is used
# rather than a periodic{} trigger because the databricks_job periodic trigger
# only supports HOURS/DAYS/WEEKS units, and the intended cadence is sub-hourly
# (every 15 min by default); cron expresses that cleanly.
resource "databricks_job" "sis_query_ingestion_schedule" {
  provider = databricks.workspace
  name     = "edu-sis-query-ingestion-schedule"

  max_concurrent_runs = 1

  schedule {
    quartz_cron_expression = var.lakeflow_query_ingestion_cron
    timezone_id            = "UTC"
    pause_status           = "UNPAUSED"
  }

  task {
    task_key = "refresh"

    pipeline_task {
      pipeline_id = databricks_pipeline.sis_query_ingestion.id
    }
  }
}
