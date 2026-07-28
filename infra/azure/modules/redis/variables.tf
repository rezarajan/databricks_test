variable "name" {
  description = "Redis cache name."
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

variable "private_dns_zone_id_redis" {
  description = "Private DNS zone ID for privatelink.redis.cache.windows.net."
  type        = string
}

variable "sku_name" {
  description = "Basic, Standard, or Premium. Basic has no SLA and no private-endpoint... Basic/Standard both support private endpoints on the current API; Premium adds VNet-native deployment, clustering, persistence."
  type        = string
  default     = "Basic"

  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.sku_name)
    error_message = "sku_name must be Basic, Standard, or Premium."
  }
}

variable "family" {
  description = "Redis SKU family: C for Basic/Standard, P for Premium."
  type        = string
  default     = "C"
}

variable "capacity" {
  description = "Redis capacity (0-6 for C family, 1-5 for P family). 0 is the smallest Basic/Standard size."
  type        = number
  default     = 0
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
