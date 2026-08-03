variable "name_environment" {
  description = "Container Apps Environment name."
  type        = string
}

variable "name_app" {
  description = "Briefer app-tier Container App name (nginx + web + api + ai sidecars)."
  type        = string
}

variable "name_jupyter_app" {
  description = "Briefer Jupyter/Python execution runtime Container App name (where python blocks -- and Databricks SQL queries via edu_lakehouse -- actually run)."
  type        = string
}

variable "name_migrate_job" {
  description = "Briefer Prisma migration Container App Job name (one-shot, `npx prisma migrate deploy`)."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to deploy into."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "tags" {
  description = "Tags to apply."
  type        = map(string)
  default     = {}
}

variable "container_app_environment_id" {
  description = "ID of an existing (shared) Container App Environment to run in. This module no longer creates its own env (one env per subnet)."
  type        = string
}

# Unused since the env became shared (kept optional so existing callers that
# still pass them don't break).
variable "subnet_id_apps" {
  description = "DEPRECATED/unused — env is now shared. Delegated subnet ID (Microsoft.App/environments)."
  type        = string
  default     = null
}

variable "log_analytics_workspace_id" {
  description = "DEPRECATED/unused — env is now shared. Log Analytics workspace resource ID."
  type        = string
  default     = null
}

variable "ingress_external" {
  description = "Expose the Briefer app tier on a public/external ingress endpoint. false keeps it reachable only from inside the VNet."
  type        = bool
  default     = false
}

variable "acr_login_server" {
  description = "ACR login server the first-party Briefer images (web/api/ai/jupyter) are pulled from (registry entry on the container apps)."
  type        = string
}

variable "image_web" {
  description = "Fully qualified briefer-web image reference, e.g. <acr_login_server>/briefer-web:v0.0.111."
  type        = string
}

variable "image_api" {
  description = "Fully qualified briefer-api image reference (also used, with a different command, for the migrate job)."
  type        = string
}

variable "image_ai" {
  description = "Fully qualified briefer-ai image reference. The AI copilot is wired but left non-functional in this deployment (see openai_api_key below) -- included for topology fidelity with upstream's docker-compose, since briefer-api's own startup healthcheck chain expects it to be healthy."
  type        = string
}

variable "image_jupyter" {
  description = <<-EOT
    Fully qualified briefer-jupyter image reference. PRODUCTION/this repo's
    convention: build reporting/briefer/jupyter-image/Dockerfile (FROM
    briefercloud/briefer-jupyter:<pinned>, adds databricks-sql-connector +
    bakes in reporting/briefer/edu_lakehouse.py) and push that derived image
    here instead of the upstream image verbatim, so report authors get
    `from edu_lakehouse import gold, dq, sql` for free in every notebook.
  EOT
  type        = string
}

variable "image_nginx" {
  description = "Public nginx image (pinned tag) used as the reverse-proxy sidecar. Pulled directly from Docker Hub, not mirrored to ACR (no registry auth needed for this one -- it is a stock, un-modified base image; its actual routing config is supplied at container start via `command`/`args`, not baked into a custom image)."
  type        = string
  default     = "nginx:1.27.5-alpine"
}

variable "user_assigned_identity_id" {
  description = "User-assigned managed identity resource ID for ACR pull (first-party images) and Key Vault secret references. Needs AcrPull on the registry and Key Vault Secrets User on the vault."
  type        = string
}

variable "key_vault_id" {
  description = "Key Vault ID this module stores its generated secrets into (JWT secrets, encryption keys, Jupyter token, AI basic-auth credentials)."
  type        = string
}

# --- Briefer's own Postgres metadata DB ---
# Reuses the shared postgres-flexible server as an additional database (see
# envs/dev/main.tf `module.postgres.extra_databases += ["briefer"]`) rather
# than standing up a second Flexible Server, mirroring the option the plan
# explicitly offers Stream C (Lightdash): "reuse/extend the existing flexible
# server or a new DB; document." Trade-off: cheaper (one B1ms burstable
# server instead of two) and consistent with how "sis" is already an extra
# database on this same server; the cost is a shared blast radius (a
# maintenance window/restart on the server affects Superset, Briefer, and the
# CDC source together). Fine for a dev/demo environment; split it out for
# production multi-tenancy isolation.
variable "postgres_host" {
  description = "Shared PostgreSQL Flexible Server FQDN."
  type        = string
}

variable "postgres_port" {
  description = "Postgres port."
  type        = number
  default     = 5432
}

variable "postgres_db" {
  description = "Briefer's own database name on the shared server. Must match upstream's hardcoded `postgresql://.../briefer` -- Briefer's Prisma schema does not take the database name as a separate env var it can rename."
  type        = string
  default     = "briefer"
}

variable "postgres_user" {
  description = "Postgres administrator/application login (shared with Superset/other apps on the same server)."
  type        = string
}

variable "postgres_password_secret_id" {
  description = "Key Vault secret ID holding the Postgres password (from the postgres-flexible module)."
  type        = string
}

# --- Databricks SQL warehouse connection (jupyter runtime only) ---
# Python blocks execute inside the jupyter container, not the api container,
# so this is wired onto the jupyter Container App, not the app tier -- unlike
# superset-runtime, where Superset's own SQLAlchemy engine lives in the main
# app container.
variable "databricks_token_secret_id" {
  description = "Key Vault secret ID holding the Databricks personal access token, read by edu_lakehouse.py via DATABRICKS_TOKEN. Null skips wiring the Databricks connection env/secret entirely."
  type        = string
  default     = null
}

variable "databricks_host" {
  description = "Databricks workspace hostname (e.g. adb-7405615494492878.18.azuredatabricks.net), no scheme."
  type        = string
  default     = null
}

variable "databricks_http_path" {
  description = "SQL warehouse HTTP path (e.g. /sql/1.0/warehouses/<id>)."
  type        = string
  default     = null
}

variable "databricks_catalog" {
  description = "Default Unity Catalog catalog for edu_lakehouse.py."
  type        = string
  default     = "lakehouse"
}

# --- Sizing ---
# Container Apps sizes cpu/memory per CONTAINER, not per app, and a
# Consumption-plan revision's summed cpu/memory across all its containers
# must land on one of Azure's fixed valid combinations (cpu:memory ratio
# 1:2Gi, e.g. 0.25/0.5Gi, 0.5/1Gi, 1.0/2Gi, ...). app_cpu/app_memory below
# are applied UNIFORMLY to all four app-tier sidecars (nginx/web/api/ai) so
# the total stays a simple multiple of one valid pairing -- default
# 0.25 vCPU / 0.5Gi each = 1.0 vCPU / 2Gi total for the revision.
variable "app_cpu" {
  description = "vCPU allocated to EACH app-tier sidecar container (nginx, web, api, ai)."
  type        = number
  default     = 0.25
}

variable "app_memory" {
  description = "Memory allocated to EACH app-tier sidecar container (nginx, web, api, ai)."
  type        = string
  default     = "0.5Gi"
}

variable "jupyter_cpu" {
  description = "vCPU allocated to the Jupyter execution runtime. Higher default than the app tier -- this is where pandas/Databricks query results actually get materialized."
  type        = number
  default     = 1.0
}

variable "jupyter_memory" {
  description = "Memory allocated to the Jupyter execution runtime."
  type        = string
  default     = "2Gi"
}

variable "app_min_replicas" {
  description = "Minimum app-tier replicas."
  type        = number
  default     = 1
}

variable "app_max_replicas" {
  description = "Maximum app-tier replicas."
  type        = number
  default     = 2
}

variable "jupyter_min_replicas" {
  description = "Minimum Jupyter runtime replicas. Kept at a fixed 1:1 (min=max=1) by default -- Jupyter kernel state/running notebooks are not safely shardable across replicas without sticky sessions, which Briefer's JUPYTER_HOST single-hostname wiring does not attempt."
  type        = number
  default     = 1
}

variable "jupyter_max_replicas" {
  description = "Maximum Jupyter runtime replicas."
  type        = number
  default     = 1
}
