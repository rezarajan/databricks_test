variable "name_app" {
  description = "Container App name, e.g. ca-edu-dev-eus-01-dashapp."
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
  description = "Existing Container Apps Environment resource ID to deploy into (e.g. module.superset.environment_id). The dashapp is intentionally its own Container App on the shared Consumption environment rather than standing up a second environment — cheaper, and each UI still gets a distinct app/name/revision/scale policy. Pass a different environment ID if isolation from Superset's environment is ever required."
  type        = string
}

variable "image" {
  description = "Fully qualified dashapp container image reference, e.g. <acr_login_server>/dashapp:0.1.0."
  type        = string
}

variable "acr_login_server" {
  description = "ACR login server the image is pulled from."
  type        = string
}

variable "user_assigned_identity_id" {
  description = "User-assigned managed identity resource ID used both for ACR pull and Key Vault secret references. Must already have AcrPull on the registry and Key Vault Secrets User on the vault."
  type        = string
}

variable "key_vault_id" {
  description = "Key Vault ID (currently unused by this module directly — the Databricks token secret is referenced by ID from the caller — kept for parity/future secrets this module might generate itself)."
  type        = string
  default     = null
}

# --- Databricks SQL Statement Execution API connection -----------------
# This app talks to Databricks over the REST Statement Execution API, not
# JDBC/ODBC, so it needs only host + warehouse_id (no http_path). The token
# is always a Key Vault secret reference -- never a plaintext value in the
# Container App spec or state, mirroring the superset-runtime pattern.
variable "databricks_host" {
  description = "Databricks workspace hostname (e.g. adb-1234567890123456.7.azuredatabricks.net), no scheme."
  type        = string
}

variable "databricks_warehouse_id" {
  description = "Serverless SQL warehouse ID the app queries (gold + dq schemas only)."
  type        = string
}

variable "databricks_catalog" {
  description = "Unity Catalog catalog the allow-listed queries target."
  type        = string
  default     = "lakehouse"
}

variable "databricks_gold_schema" {
  description = "Gold (marts) schema name."
  type        = string
  default     = "gold"
}

variable "databricks_dq_schema" {
  description = "Data-quality schema name."
  type        = string
  default     = "dq"
}

variable "databricks_token_secret_id" {
  description = "Key Vault secret ID holding the Databricks token used server-side by lib/databricks.ts. DEMO SHORTCUT: a personal access token. PRODUCTION: replace with OAuth M2M (client_credentials) against the runner service principal (appId 333ec9ea-6c95-49e0-ad0e-336ba0f89819) -- see the module README."
  type        = string
}

variable "cpu" {
  description = "vCPU allocated to the dashapp container (must be a valid Container Apps cpu/memory pairing)."
  type        = number
  default     = 0.5
}

variable "memory" {
  description = "Memory allocated to the dashapp container."
  type        = string
  default     = "1Gi"
}

variable "min_replicas" {
  description = "Minimum replicas. 0 allows scale-to-zero for a demo/dev app; set >=1 for always-warm."
  type        = number
  default     = 0
}

variable "max_replicas" {
  description = "Maximum replicas."
  type        = number
  default     = 2
}

variable "ingress_external" {
  description = "Expose the dashapp on a public/external ingress endpoint. false keeps it reachable only from inside the VNet."
  type        = bool
  default     = false
}
