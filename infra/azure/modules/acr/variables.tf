variable "name" {
  description = "ACR name (globally unique, alnum only, 5-50 chars — use module.naming.names[\"acr\"])."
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

variable "sku" {
  description = "ACR SKU. Premium is required for private endpoints; kept as the default despite the platform's cost-sensitive defaults elsewhere because private connectivity is a hard requirement here. Set enable_private_endpoint = false and sku = \"Basic\" for a cheaper, public-endpoint dev registry."
  type        = string
  default     = "Premium"

  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.sku)
    error_message = "sku must be Basic, Standard, or Premium."
  }
}

variable "bootstrap_public_access" {
  description = "TEMPORARY bootstrap escape hatch: open the ACR public endpoint (keeping the private endpoint) so an operator outside the VNet can push the initial image. Still Entra-RBAC-gated. Set back to false to re-lock to private-endpoint-only."
  type        = bool
  default     = false
}

variable "enable_private_endpoint" {
  description = "Create a private endpoint for the registry (requires sku = Premium)."
  type        = bool
  default     = true

  validation {
    condition     = !var.enable_private_endpoint || var.sku == "Premium"
    error_message = "enable_private_endpoint requires sku = Premium."
  }
}

variable "subnet_id_private_endpoints" {
  description = "Subnet ID the private endpoint is attached to (required when enable_private_endpoint = true)."
  type        = string
  default     = null
}

variable "private_dns_zone_id_acr" {
  description = "Private DNS zone ID for privatelink.azurecr.io (required when enable_private_endpoint = true)."
  type        = string
  default     = null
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
