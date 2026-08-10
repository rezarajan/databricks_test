# Lakebase (Databricks-managed Postgres, Autoscaling flavor) -- the SIS
# system-of-record, replacing the Azure Postgres Flexible Server `sis`
# database + the Lakeflow query-based connector (lakeflow_ingestion.tf,
# retired) as the source + ingestion mechanism.
#
# Why: Lakebase Autoscaling projects ship a native Change Data Feed --
# every insert/update/delete on a Postgres table is captured from the WAL
# (wal2delta extension) and lands as an append-only `lb_<table>_history`
# Delta table in Unity Catalog, flushed ~15s. That gives us CDC into bronze
# "out of the box": no wal2json service, no query-based cursor connector,
# and near-real-time freshness for the live-operations analytics
# (docs/analytics-catalog.md §7).
#
# Topology (provider >= 1.122 "Postgres" resources, Public Beta):
#   project edu-sis-dev
#     └─ branch main (implicit root branch, managed via replace_existing)
#          └─ endpoint primary (implicit read-write endpoint, managed)
#          └─ database databricks_postgres  <- CDF's REQUIRED database
#               └─ schema sis  (created by datagen seed)
#                    └─ CDF -> lakehouse.bronze_lb.lb_<table>_history
#
# Notes / constraints (verified against live docs 2026-08-06):
# * CDF is Public Preview; a workspace admin must enable "Lakebase Change
#   Data Feed" on the workspace Previews page before the cdf_config applies.
# * CDF only reads the default `databricks_postgres` database (known
#   limitation), so datagen seeds schema `sis` THERE (contract unchanged
#   otherwise -- Lakebase is wire-compatible Postgres 17).
# * Tables need REPLICA IDENTITY FULL -- datagen sets this on every table it
#   creates (see datagen DDL step).
# * The destination catalog's managed storage must be publicly reachable
#   (no private-endpoint-only) -- true in dev while adls_bootstrap_open=true.
# * Empty tables are skipped by the feed until they hold >= 1 row, and the
#   cdf_config is immutable (catalog/schema changes -> replace).
# * var.lakebase_enable_cdf gates the cdf_config so the project can be
#   created and seeded FIRST (the feed is schema-scoped; starting it before
#   the sis schema exists has nothing to bind to).

variable "lakebase_project_id" {
  description = "Lakebase Autoscaling project id for the SIS source database."
  type        = string
  default     = "edu-sis-dev"
}

variable "lakebase_enable_cdf" {
  description = "Create the Lakebase CDF config (start the change feed). Enable AFTER the first datagen seed has created schema `sis` in databricks_postgres, and after the workspace's 'Lakebase Change Data Feed' preview toggle is on."
  type        = bool
  default     = false
}

variable "lakebase_enable_admissions_cdf" {
  description = "Create the CDF config for the admissions landing zone (PG schema `admissions`, loaded by `just admissions-load`). Enable AFTER the first load — CDF skips empty/absent tables, and the config is schema-scoped."
  type        = bool
  default     = false
}

resource "databricks_postgres_project" "sis" {
  provider   = databricks.workspace
  project_id = var.lakebase_project_id
  spec = {
    pg_version   = 17 # CDF requires PG 17
    display_name = "Education SIS (dev)"
    default_endpoint_settings = {
      autoscaling_limit_min_cu = 0.5
      autoscaling_limit_max_cu = 2.0
      # Keep dev cost down but wake quickly for demo ticks. The CDF capture
      # runs inside the Lakebase compute, so a suspended endpoint pauses the
      # feed until the next write wakes it -- fine for a demo.
      suspend_timeout_duration = "1800s"
    }
  }
  # Dev posture: a destroyed project should actually go away, not linger in
  # the soft-deleted state blocking re-creation of the same project_id.
  purge_on_delete = true
}

# The root branch is created implicitly with the project; replace_existing
# lets tofu adopt + manage it (protection, no-expiry) instead of creating a
# second branch.
resource "databricks_postgres_branch" "main" {
  provider  = databricks.workspace
  branch_id = "main"
  parent    = databricks_postgres_project.sis.name
  spec = {
    no_expiry    = true
    is_protected = true
  }
  replace_existing = true
}

# Change Data Feed: replicate Postgres schema `sis` (inside the mandatory
# `databricks_postgres` database) into lakehouse.bronze_lb as
# lb_<table>_history Delta tables.
resource "databricks_postgres_cdf_config" "sis" {
  count    = var.lakebase_enable_cdf ? 1 : 0
  provider = databricks.workspace

  # NB: the RESOURCE id of the default database is `databricks-postgres`
  # (hyphens); its `postgres_database` (the actual PG dbname) is
  # `databricks_postgres` (underscores). The parent path takes the id.
  parent          = "${databricks_postgres_branch.main.name}/databases/databricks-postgres"
  postgres_schema = "sis"
  catalog         = module.unity_catalog.catalog_name
  schema          = "bronze_lb"
  cdf_config_id   = "sis"

  # `parent` is immutable (any change is a replace by definition) and the
  # provider does not read it back on import -- without this, an imported
  # config plans a pointless replace, and replacing a LIVE feed re-snapshots
  # every source table (duplicate history rows in bronze_lb). Recycling the
  # feed on purpose (e.g. after a --drop reseed) is done by taint/-replace.
  lifecycle {
    ignore_changes = [parent]
  }

  depends_on = [module.unity_catalog]
}

# Change Data Feed for the admissions landing zone: PG schema `admissions`
# (real parent-portal/schools exports, loaded via `just admissions-load`)
# -> lakehouse.bronze_adm. A SEPARATE destination schema is mandatory:
# CDF names destination tables `lb_<table>_history` with no PG-schema
# prefix, and both `sis` and `admissions` contain a `schools` table.
resource "databricks_postgres_cdf_config" "admissions" {
  count    = var.lakebase_enable_admissions_cdf ? 1 : 0
  provider = databricks.workspace

  parent          = "${databricks_postgres_branch.main.name}/databases/databricks-postgres"
  postgres_schema = "admissions"
  catalog         = module.unity_catalog.catalog_name
  schema          = "bronze_adm"
  cdf_config_id   = "admissions"

  # Same rationale as the sis config: `parent` is immutable and not read
  # back on import; without this an imported config plans a pointless
  # replace (a replace on a live feed re-snapshots every table).
  lifecycle {
    ignore_changes = [parent]
  }

  depends_on = [module.unity_catalog]
}

output "lakebase_project" {
  description = "Lakebase project resource name (projects/<id>)."
  value       = databricks_postgres_project.sis.name
}

output "lakebase_status" {
  description = "Lakebase project status (endpoint hosts live under branch/endpoint status; use `databricks postgres` CLI or the workspace Lakebase app for the connection string)."
  value       = databricks_postgres_project.sis.status
}
