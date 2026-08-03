variable "name" {
  description = "PostgreSQL Flexible Server name."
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

variable "subnet_id_private_endpoints" {
  description = "Subnet ID the private endpoint is attached to."
  type        = string
}

variable "private_dns_zone_id_postgres" {
  description = "Private DNS zone ID for privatelink.postgres.database.azure.com."
  type        = string
}

variable "key_vault_id" {
  description = "Key Vault ID the generated administrator password is stored in."
  type        = string
}

variable "administrator_login" {
  description = "Administrator login name."
  type        = string
  default     = "supersetadmin"
}

variable "postgres_version" {
  description = "PostgreSQL major version."
  type        = string
  default     = "16"
}

variable "sku_name" {
  description = "Flexible server compute SKU. B_Standard_B1ms is the smallest burstable tier (dev default)."
  type        = string
  default     = "B_Standard_B1ms"
}

variable "storage_mb" {
  description = "Provisioned storage in MB."
  type        = number
  default     = 32768
}

variable "backup_retention_days" {
  description = "Backup retention in days."
  type        = number
  default     = 7
}

variable "geo_redundant_backup_enabled" {
  description = "Enable geo-redundant backups (raise for production)."
  type        = bool
  default     = false
}

variable "database_name" {
  description = "Application database name created on the server."
  type        = string
  default     = "superset"
}

variable "extra_databases" {
  description = "Additional databases to create (e.g. a CDC source DB like 'sis')."
  type        = list(string)
  default     = []
}

variable "enable_logical_replication" {
  description = "Set wal_level=logical + max_worker_processes=16 for CDC (Lakeflow Connect). Requires a server restart on apply."
  type        = bool
  default     = false
}

variable "azure_extensions" {
  description = <<-EOT
    Extension names to allow-list via the server-wide `azure.extensions`
    parameter (Azure Postgres Flexible Server requires this before `CREATE
    EXTENSION <name>` works inside any database on the server -- it does not
    ship every Postgres extension pre-enabled). e.g. ["VECTOR"] for Briefer's
    Prisma migration `20250105002014_add_embedding_to_datasource_schema_table`,
    which runs `CREATE EXTENSION IF NOT EXISTS vector;`. Additive/global to the
    whole server (harmless to other databases that don't use it); empty list
    (default) changes nothing for existing consumers.
  EOT
  type        = list(string)
  default     = []
}

variable "bootstrap_public_access" {
  description = "TEMPORARY: open the Postgres public endpoint (password + TLS, Azure-services firewall) so serverless Databricks (Lakeflow Connect gateway) can reach it. Default false = private-endpoint-only. Re-lock for prod (NCC)."
  type        = bool
  default     = false
}

variable "log_analytics_workspace_id" {
  description = "Log Analytics workspace ID for diagnostics. Set to null to skip diagnostics."
  type        = string
  default     = null
}

variable "enable_diagnostics" {
  description = "Create the diagnostic setting. Gated on this static bool (not on log_analytics_workspace_id being non-null) so count is known at plan time even when the workspace id is computed."
  type        = bool
  default     = false
}
