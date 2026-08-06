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

variable "uc_sis_source_database" {
  description = "Postgres database name of the SIS CDC source (Lakeflow Connect source_catalog)."
  type        = string
  default     = "sis"
}

variable "lakeflow_query_ingestion_cron" {
  description = "Quartz cron schedule for the Lakeflow Connect query-based ingestion pipeline's schedule job (edu-sis-query-ingestion-schedule). Query-based ingestion is scheduled, not continuous; the default runs every 15 minutes, balancing near-real-time demo freshness against serverless run cost. A quartz cron is used rather than a periodic trigger because databricks_job periodic triggers only accept HOURS/DAYS/WEEKS units (not MINUTES)."
  type        = string
  default     = "0 0/15 * * * ?"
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

# ---------------------------------------------------------------------------
# ACR
# ---------------------------------------------------------------------------

variable "acr_sku" {
  description = "ACR SKU. Premium is required for the private endpoint below."
  type        = string
  default     = "Premium"
}

variable "acr_enable_private_endpoint" {
  description = "Create a private endpoint for ACR."
  type        = bool
  default     = true
}

variable "acr_bootstrap_open" {
  description = "TEMPORARY: open the ACR public endpoint (keeping the private endpoint) so the initial Superset image can be pushed from outside the VNet. Still Entra-RBAC-gated. Re-lock to false once the image is pushed / a VNet-internal runner exists."
  type        = bool
  default     = false
}

variable "adls_bootstrap_open" {
  description = "TEMPORARY: open the ADLS public endpoint (Entra-RBAC-gated) so serverless Databricks compute can reach the lakehouse. Re-lock for prod (NCC)."
  type        = bool
  default     = false
}

variable "postgres_bootstrap_open" {
  description = "TEMPORARY: open the Postgres public endpoint (password+TLS, Azure-services firewall) so serverless Databricks (Lakeflow Connect gateway) can reach the CDC source. Re-lock for prod (NCC)."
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
  description = "Schemas to create in the lakehouse catalog. `bronze_current` holds the Lakeflow Connect query-based connector's current-row-state landing tables (see lakeflow_ingestion.tf) -- distinct from `bronze`, which the paused edu-cdc fallback job owns (r/c/u/d envelope tables)."
  type        = list(string)
  default     = ["bronze", "bronze_current", "silver", "gold", "dq"]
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

# ---------------------------------------------------------------------------
# Postgres (Superset metadata store)
# ---------------------------------------------------------------------------

variable "postgres_sku_name" {
  description = "Postgres Flexible Server SKU."
  type        = string
  default     = "B_Standard_B1ms"
}

# ---------------------------------------------------------------------------
# Redis
# ---------------------------------------------------------------------------

variable "redis_sku_name" {
  description = "Redis SKU."
  type        = string
  default     = "Basic"
}

variable "redis_capacity" {
  description = "Redis capacity within its family."
  type        = number
  default     = 0
}

# ---------------------------------------------------------------------------
# Superset
# ---------------------------------------------------------------------------

variable "superset_image_repository" {
  description = "ACR repository (without registry host) Superset images are pushed to."
  type        = string
  default     = "superset"
}

variable "superset_image_tag" {
  description = "Superset image tag. Matches the base Superset version in infra/local/k8s/base/superset/image/Dockerfile so local and Azure run the same build."
  type        = string
  default     = "4.1.2"
}

variable "superset_ingress_external" {
  description = "Expose Superset externally. false keeps ingress internal to the VNet."
  type        = bool
  default     = false
}

variable "superset_min_replicas" {
  description = "Minimum Superset web replicas."
  type        = number
  default     = 1
}

variable "superset_max_replicas" {
  description = "Maximum Superset web replicas."
  type        = number
  default     = 2
}

# ---------------------------------------------------------------------------
# Lightdash (Stream C -- dbt-native semantic-layer BI)
# ---------------------------------------------------------------------------

variable "lightdash_image_repository" {
  description = "ACR repository (without registry host) the Lightdash image is mirrored to."
  type        = string
  default     = "lightdash"
}

variable "lightdash_image_tag" {
  description = "Lightdash image tag, mirrored from docker.io/lightdash/lightdash. Pinned to an explicit release -- never `latest` -- per docs/plans/phase-next.md's global rules."
  type        = string
  default     = "1.58.0"
}

# MinIO sidecar images for Lightdash's mandatory S3 results storage (Azure
# has no native S3 API; see modules/lightdash-runtime/variables.tf). Same
# pinned releases the local kind stack runs (infra/local/k8s/base/minio/).
variable "lightdash_minio_image_repository" {
  description = "ACR repository (without registry host) the MinIO server image is mirrored to (from docker.io/minio/minio)."
  type        = string
  default     = "minio"
}

variable "lightdash_minio_image_tag" {
  description = "MinIO server image tag."
  type        = string
  default     = "RELEASE.2025-04-22T22-12-26Z"
}

variable "lightdash_mc_image_repository" {
  description = "ACR repository (without registry host) the MinIO client (mc) image is mirrored to (from docker.io/minio/mc)."
  type        = string
  default     = "mc"
}

variable "lightdash_mc_image_tag" {
  description = "MinIO client (mc) image tag."
  type        = string
  default     = "RELEASE.2025-04-16T18-13-26Z"
}

variable "lightdash_ingress_external" {
  description = "Expose Lightdash externally. false keeps ingress internal to the VNet."
  type        = bool
  default     = false
}

variable "lightdash_min_replicas" {
  description = "Minimum Lightdash replicas. Kept at 1 by default (see lightdash-runtime/README.md's untested/known-gaps note on multi-replica state)."
  type        = number
  default     = 1
}

variable "lightdash_max_replicas" {
  description = "Maximum Lightdash replicas."
  type        = number
  default     = 1
}

# ---------------------------------------------------------------------------
# Briefer (Stream D, docs/plans/phase-next.md)
# ---------------------------------------------------------------------------

variable "briefer_image_repository_prefix" {
  description = "ACR repository prefix (without registry host) Briefer's first-party images are pushed to -- combined with -web/-api/-ai/-jupyter, e.g. \"briefer-web\"."
  type        = string
  default     = "briefer"
}

variable "briefer_image_tag" {
  description = "Image tag for briefer-web/briefer-api/briefer-ai. Pinned to the newest tag published by briefercloud on Docker Hub as of 2026-07-31 -- see infra/azure/modules/briefer-runtime/README.md \"Images\" for the maintenance-risk note (no pushes since March 2025)."
  type        = string
  default     = "v0.0.111"
}

variable "briefer_jupyter_image_tag" {
  description = "Image tag for the DERIVED jupyter image (reporting/briefer/jupyter-image/Dockerfile bakes edu_lakehouse.py + databricks-sql-connector onto briefercloud/briefer-jupyter:v0.0.111) -- not the upstream tag verbatim."
  type        = string
  default     = "v0.0.111-edu"
}

variable "briefer_ingress_external" {
  description = "Expose Briefer externally. false keeps ingress internal to the VNet."
  type        = bool
  default     = false
}

variable "briefer_min_replicas" {
  description = "Minimum Briefer app-tier replicas."
  type        = number
  default     = 1
}

variable "briefer_max_replicas" {
  description = "Maximum Briefer app-tier replicas."
  type        = number
  default     = 2
}

variable "briefer_jupyter_replicas" {
  description = "Briefer Jupyter runtime replica count (min=max -- kernel state isn't safely shardable, see briefer-runtime/variables.tf)."
  type        = number
  default     = 1
}

# ---------------------------------------------------------------------------
# Dashapp (Stream E — bespoke Next.js/Tailwind/DaisyUI dashboard)
# ---------------------------------------------------------------------------

variable "dashapp_image_repository" {
  description = "ACR repository (without registry host) the dashapp image is pushed to."
  type        = string
  default     = "dashapp"
}

variable "dashapp_image_tag" {
  description = "Dashapp image tag. Matches reporting/dashapp/package.json's version until a CI pipeline mints immutable tags."
  type        = string
  default     = "0.1.0"
}

variable "dashapp_ingress_external" {
  description = "Expose the dashapp externally. false keeps ingress internal to the VNet."
  type        = bool
  default     = false
}

variable "dashapp_min_replicas" {
  description = "Minimum dashapp replicas. 0 allows scale-to-zero for a demo/dev app."
  type        = number
  default     = 0
}

variable "dashapp_max_replicas" {
  description = "Maximum dashapp replicas."
  type        = number
  default     = 2
}
