variable "name" {
  description = "Storage account name (must already be globally-unique, lowercase alnum, <=24 chars — use module.naming.names[\"storage_account\"])."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.name))
    error_message = "name must be 3-24 lowercase alphanumeric characters."
  }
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
  description = "Subnet ID the private endpoints are attached to."
  type        = string
}

variable "private_dns_zone_id_dfs" {
  description = "Private DNS zone ID for privatelink.dfs.core.windows.net."
  type        = string
}

variable "private_dns_zone_id_blob" {
  description = "Private DNS zone ID for privatelink.blob.core.windows.net."
  type        = string
}

variable "containers" {
  description = "ADLS Gen2 filesystem (container) names to create."
  type        = list(string)
  # "dq-quality" (not "dq"): Azure storage container names must be 3-63 chars.
  # The data-quality *schema* stays "dq" (UC/Iceberg allow 2-char names).
  default = ["bronze", "silver", "gold", "dq-quality", "uc-metastore"]
}

variable "account_tier" {
  description = "Storage account performance tier."
  type        = string
  default     = "Standard"
}

variable "account_replication_type" {
  description = "Replication SKU. LRS is the cost-sensitive dev default; use ZRS/GZRS for production."
  type        = string
  default     = "LRS"
}

variable "lifecycle_rules" {
  description = "Lifecycle-management rules. Each entry moves/deletes blobs under the given container prefixes after N days."
  type = list(object({
    name                       = string
    prefix_match               = list(string)
    tier_to_cool_after_days    = optional(number)
    tier_to_archive_after_days = optional(number)
    delete_after_days          = optional(number)
  }))
  default = [
    {
      name                       = "bronze-cool-after-30d"
      prefix_match               = ["bronze"]
      tier_to_cool_after_days    = 30
      tier_to_archive_after_days = 90
      delete_after_days          = null
    },
  ]
}

variable "log_analytics_workspace_id" {
  description = "Log Analytics workspace ID for diagnostics. Set to null to skip diagnostics."
  type        = string
  default     = null
}

variable "bootstrap_public_access" {
  description = "TEMPORARY: open the ADLS public endpoint (still Entra-RBAC-gated) so serverless Databricks compute can reach the lakehouse. Default false = private-endpoint-only. Re-lock for prod (use NCC private endpoints instead)."
  type        = bool
  default     = false
}

variable "enable_diagnostics" {
  description = "Create the diagnostic setting. Gated on this static bool (not on log_analytics_workspace_id being non-null) so count is known at plan time even when the workspace id is computed."
  type        = bool
  default     = false
}
