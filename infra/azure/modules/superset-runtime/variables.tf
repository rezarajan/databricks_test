variable "name_environment" {
  description = "Container Apps Environment name."
  type        = string
}

variable "name_app" {
  description = "Superset Container App name."
  type        = string
}

variable "name_init_job" {
  description = "Superset init Container App Job name (db upgrade / superset init / admin bootstrap)."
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

variable "subnet_id_apps" {
  description = "Delegated subnet ID for the Container Apps Environment (Microsoft.App/environments)."
  type        = string
}

variable "log_analytics_workspace_id" {
  description = "Log Analytics workspace resource ID the environment ships logs to."
  type        = string
}

variable "ingress_external" {
  description = "Expose Superset on a public/external ingress endpoint. false keeps it reachable only from inside the VNet (e.g. behind a later App Gateway/Front Door)."
  type        = bool
  default     = false
}

variable "image" {
  description = "Fully qualified Superset container image reference, e.g. <acr_login_server>/superset:4.1.1."
  type        = string
}

variable "acr_login_server" {
  description = "ACR login server the image is pulled from (registry entry on the container app / job)."
  type        = string
}

variable "user_assigned_identity_id" {
  description = "User-assigned managed identity resource ID used both for ACR pull and Key Vault secret references. Must already have AcrPull on the registry and Key Vault Secrets User on the vault (wired via the identity module)."
  type        = string
}

variable "key_vault_id" {
  description = "Key Vault ID this module stores its generated secrets (Flask SECRET_KEY, initial admin password) into."
  type        = string
}

variable "postgres_host" {
  description = "Superset metadata Postgres FQDN."
  type        = string
}

variable "postgres_port" {
  description = "Postgres port."
  type        = number
  default     = 5432
}

variable "postgres_db" {
  description = "Postgres database name."
  type        = string
  default     = "superset"
}

variable "postgres_user" {
  description = "Postgres administrator/application login."
  type        = string
}

variable "postgres_password_secret_id" {
  description = "Key Vault secret ID (from the postgres-flexible module) holding the Postgres password."
  type        = string
}

variable "redis_host" {
  description = "Redis hostname."
  type        = string
}

variable "redis_port" {
  description = "Redis SSL port."
  type        = number
  default     = 6380
}

variable "cpu" {
  description = "vCPU allocated to the Superset web container (must be a valid Container Apps cpu/memory pairing)."
  type        = number
  default     = 0.5
}

variable "memory" {
  description = "Memory allocated to the Superset web container."
  type        = string
  default     = "1Gi"
}

variable "min_replicas" {
  description = "Minimum Superset web replicas."
  type        = number
  default     = 1
}

variable "max_replicas" {
  description = "Maximum Superset web replicas."
  type        = number
  default     = 2
}

variable "init_command" {
  description = "Shell command run once by the init job (db migration + superset init + admin bootstrap)."
  type        = string
  default     = "superset db upgrade && (superset fab create-admin --username admin --firstname Superset --lastname Admin --email admin@example.com --password \"$ADMIN_PASSWORD\" || true) && superset init"
}
