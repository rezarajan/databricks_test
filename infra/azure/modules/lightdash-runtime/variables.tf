variable "name_environment" {
  description = "Container Apps Environment name."
  type        = string
}

variable "name_app" {
  description = "Lightdash Container App name."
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

variable "container_app_environment_default_domain" {
  description = "default_domain of the shared Container App Environment, used to build SITE_URL."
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
  description = "Expose Lightdash on a public/external ingress endpoint. false keeps it reachable only from inside the VNet (e.g. behind a later App Gateway/Front Door)."
  type        = bool
  default     = false
}

variable "image" {
  description = "Fully qualified Lightdash container image reference, e.g. <acr_login_server>/lightdash:1.58.0. Pin an explicit tag -- never `latest`."
  type        = string
}

variable "acr_login_server" {
  description = "ACR login server the image is pulled from (registry entry on the container app)."
  type        = string
}

variable "user_assigned_identity_id" {
  description = "User-assigned managed identity resource ID used both for ACR pull and Key Vault secret references. Must already have AcrPull on the registry and Key Vault Secrets User on the vault (wired via the identity module)."
  type        = string
}

variable "key_vault_id" {
  description = "Key Vault ID this module stores its generated secret (LIGHTDASH_SECRET) into."
  type        = string
}

# --- Lightdash's own metadata Postgres ---------------------------------
# Lightdash needs its own Postgres database for app metadata (users, spaces,
# saved charts/dashboards, encrypted warehouse credentials -- encrypted at
# rest with LIGHTDASH_SECRET below). This module does NOT provision a
# Postgres server; the caller passes in connection details for either (a) a
# NEW `postgres-flexible` server, or (b) an EXTRA DATABASE on the EXISTING
# Superset flexible server (`extra_databases = ["sis", "lightdash"]`) --
# envs/dev/main.tf uses (b): reuse, see infra/azure/modules/lightdash-runtime/README.md.
variable "postgres_host" {
  description = "Lightdash metadata Postgres FQDN."
  type        = string
}

variable "postgres_port" {
  description = "Postgres port."
  type        = number
  default     = 5432
}

variable "postgres_db" {
  description = "Postgres database name Lightdash's own metadata lives in."
  type        = string
  default     = "lightdash"
}

variable "postgres_user" {
  description = "Postgres administrator/application login."
  type        = string
}

variable "postgres_password_secret_id" {
  description = "Key Vault secret ID holding the Postgres password."
  type        = string
}

variable "postgres_ssl_mode" {
  description = "PGSSLMODE for the Lightdash->Postgres connection (Azure Flexible Server requires TLS)."
  type        = string
  default     = "require"
}

variable "cpu" {
  description = "vCPU allocated to the Lightdash container (must be a valid Container Apps cpu/memory pairing). Lightdash bundles API + scheduler + a compile step in one process, so it runs heavier than Superset's web container at idle."
  type        = number
  default     = 1.0
}

variable "memory" {
  description = "Memory allocated to the Lightdash container."
  type        = string
  default     = "2Gi"
}

variable "min_replicas" {
  description = "Minimum Lightdash replicas. Lightdash keeps in-memory dbt-compile state per replica; keep at 1 unless sticky sessions/shared cache are addressed."
  type        = number
  default     = 1
}

variable "max_replicas" {
  description = "Maximum Lightdash replicas."
  type        = number
  default     = 1
}

variable "port" {
  description = "Port the Lightdash container listens on."
  type        = number
  default     = 8080
}

variable "secure_cookies" {
  description = "Set SECURE_COOKIES=true (requires HTTPS ingress, which Container Apps ingress always terminates)."
  type        = bool
  default     = true
}

variable "trust_proxy" {
  description = "Set TRUST_PROXY=true so Lightdash trusts the Container Apps ingress' X-Forwarded-* headers (required behind any reverse proxy/ingress, same rationale as SECURE_COOKIES)."
  type        = bool
  default     = true
}

# --- S3-compatible results storage (MANDATORY since Lightdash ~1.x) --------
# Lightdash hard-requires S3-compatible object storage for query results /
# file exports (parseConfig aborts at startup without S3_ENDPOINT/S3_BUCKET/
# S3_REGION; verified against the live 1.58.0 image + docs). Azure has no
# native S3 API, so this module runs a MinIO sidecar inside the same replica
# (localhost), plus an `mc` sidecar that (re)creates the bucket on every
# replica start. Storage is EPHEMERAL (container filesystem) -- acceptable
# for results-cache-style data with a 3-day default expiry; swap for a real
# object store before production.
variable "minio_image" {
  description = "Fully qualified MinIO server image reference (mirrored into ACR), e.g. <acr_login_server>/minio:RELEASE.2025-04-22T22-12-26Z. Pin an explicit tag."
  type        = string
}

variable "mc_image" {
  description = "Fully qualified MinIO client (mc) image reference (mirrored into ACR), used by the bucket-init sidecar. Pin an explicit tag."
  type        = string
}

variable "s3_bucket" {
  description = "Bucket name for Lightdash results storage on the MinIO sidecar."
  type        = string
  default     = "lightdash"
}

variable "extra_env" {
  description = "Optional extra plain (non-secret) env vars, e.g. SMTP config for scheduled-delivery emails. List of {name, value}. Kept generic/additive so this module doesn't need a new variable per Lightdash env var."
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}
