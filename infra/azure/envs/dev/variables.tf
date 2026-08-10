# ---------------------------------------------------------------------------
# Naming / identity
# ---------------------------------------------------------------------------

variable "project" {
  description = "Short project slug."
  type        = string
  default     = "edu"
}

variable "environment" {
  description = "Environment slug."
  type        = string
  default     = "dev"
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus2"
}

variable "instance" {
  description = "Instance ordinal, for parallel deployments in the same env+location."
  type        = string
  default     = "01"
}

variable "create_resource_group" {
  description = "Create the resource group. Set false to deploy into a pre-existing RG (e.g. when the operator has Contributor scoped to that RG only and cannot create RGs)."
  type        = bool
  default     = true
}

variable "existing_resource_group_name" {
  description = "Name of the pre-existing resource group to deploy into when create_resource_group = false."
  type        = string
  default     = ""
}

variable "cost_center" {
  description = "Optional CostCenter tag value."
  type        = string
  default     = ""
}

variable "owner" {
  description = "Owner tag value."
  type        = string
  default     = "data-platform"
}

# ---------------------------------------------------------------------------
# Provider auth (left blank by default; offline validate never needs these)
# ---------------------------------------------------------------------------

variable "azure_subscription_id" {
  description = "Azure subscription ID. Leave blank to use the az-cli-selected subscription (ARM_SUBSCRIPTION_ID env var also works)."
  type        = string
  default     = ""
}

variable "databricks_account_id" {
  description = "Databricks account console UUID, required only for the unity-catalog module's metastore + metastore_assignment resources."
  type        = string
  default     = ""
}

variable "git_repo_url" {
  description = "Public Git repo URL the Databricks Git folder tracks (demo uses the public GitHub mirror — no credential needed). Production reverts to a private Azure DevOps repo + Entra-federated SP access."
  type        = string
  default     = "https://github.com/rezarajan/databricks_test.git"
}

variable "databricks_workspace_url" {
  description = "Workspace URL for the databricks.workspace provider. Leave \"\" during Phase 1 (substrate + workspace); set it to the created workspace's URL (tofu output databricks_workspace_url) before Phase 2 (Unity Catalog + SQL). Driving this from a variable rather than the workspace module output keeps the provider config known at plan/import time."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

variable "vnet_address_space" {
  description = "VNet address space."
  type        = list(string)
  default     = ["10.20.0.0/16"]
}

# ---------------------------------------------------------------------------
# Observability
# ---------------------------------------------------------------------------

variable "log_retention_days" {
  description = "Log Analytics retention in days."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------
# Storage / lakehouse
# ---------------------------------------------------------------------------

variable "storage_containers" {
  description = "ADLS Gen2 containers to create (mirrors platform/contracts/platform-contract.md layers plus uc-metastore). The data-quality layer's container is 'dq-quality' because Azure container names need >=3 chars; its UC schema is still 'dq'."
  type        = list(string)
  default     = ["bronze", "silver", "gold", "dq-quality", "uc-metastore"]
}

variable "storage_replication_type" {
  description = "Storage replication SKU. LRS is the cost-sensitive dev default; use ZRS/GZRS in production."
  type        = string
  default     = "LRS"
}

# ---------------------------------------------------------------------------
# Key Vault
# ---------------------------------------------------------------------------

variable "key_vault_administrator_object_ids" {
  description = "Azure AD object IDs granted Key Vault Administrator (break-glass access). Empty by default — add the deploying operator's object ID before apply."
  type        = list(string)
  default     = []
}

variable "key_vault_bootstrap_open" {
  description = "TEMPORARY bootstrap escape hatch: open the Key Vault public endpoint (still Entra-RBAC-gated) so an operator outside the VNet can write the generated secrets during apply. Reliable when the operator IP is dynamic. Set back to false to re-lock to private-endpoint-only once the platform is up / a VNet-internal runner exists."
  type        = bool
  default     = false
}

variable "key_vault_bootstrap_ip_rules" {
  description = "Optional: restrict the bootstrap public endpoint to specific IPs/CIDRs (used only when key_vault_bootstrap_open = true; leave empty to allow any Entra-authenticated caller)."
  type        = list(string)
  default     = []
}

variable "adls_bootstrap_open" {
  description = "TEMPORARY: open the ADLS public endpoint (Entra-RBAC-gated) so serverless Databricks compute can reach the lakehouse. Re-lock for prod (NCC)."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------------------
# Unity Catalog
# ---------------------------------------------------------------------------

variable "uc_create_metastore" {
  description = "Create a new Unity Catalog metastore for this region. Set false and provide uc_existing_metastore_id when a metastore already exists for the region (most orgs have one metastore per region)."
  type        = bool
  default     = true
}

variable "uc_metastore_name" {
  description = "Metastore name. Defaults to \"<project>-<env>-<instance>-metastore\" when left blank."
  type        = string
  default     = ""
}

variable "uc_existing_metastore_id" {
  description = "Existing metastore ID to attach to, required when uc_create_metastore = false."
  type        = string
  default     = null
}

variable "uc_schemas" {
  description = "Schemas to create in the lakehouse catalog. `bronze_lb` receives Lakebase CDF `lb_<table>_history` tables for the synthetic SIS domain; `bronze_adm` receives the admissions-domain CDF feed (separate schema because both PG schemas have a `schools` table and CDF destination names carry no PG-schema prefix). `pub` holds the public/parent aggregate views (docs/analytics-catalog.md §1)."
  type        = list(string)
  default     = ["bronze_lb", "bronze_adm", "silver", "gold", "dq", "pub"]
}

variable "uc_catalog_grants" {
  description = "Variable-driven principal -> privileges grants at the catalog level."
  type = list(object({
    principal  = string
    privileges = list(string)
  }))
  default = [
    {
      principal  = "data-platform"
      privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE"]
    },
  ]
}

# ---------------------------------------------------------------------------
# Databricks SQL
# ---------------------------------------------------------------------------

variable "databricks_sql_cluster_size" {
  description = "SQL warehouse t-shirt size."
  type        = string
  default     = "2X-Small"
}

variable "databricks_sql_serverless" {
  description = "Use serverless SQL warehouses."
  type        = bool
  default     = true
}

variable "databricks_sql_auto_stop_mins" {
  description = "Warehouse auto-stop idle minutes."
  type        = number
  default     = 10
}

# Postgres (Superset metadata store), Redis, Superset, Lightdash (Stream C),
# Briefer (Stream D), and Dashapp (Stream E) variable blocks all REMOVED —
# every one of those runtimes/services is retired (Postgres Flexible Server
# + Lightdash in the Lakebase migration sweep; Redis/Superset/Briefer/Dashapp
# earlier — see main.tf's retirement notes for each). No variable below this
# point is consumed by anything in the live composition.
