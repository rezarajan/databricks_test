variable "name" {
  description = "Key Vault name (<=24 chars, alnum + hyphen — use module.naming.names[\"key_vault\"])."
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

variable "tenant_id" {
  description = "Azure AD tenant ID."
  type        = string
}

variable "public_network_access_enabled" {
  description = "Enable the Key Vault public endpoint. Default false = private-endpoint-only. Set true (with network_acls_default_action) only for a from-outside-the-VNet bootstrap; re-lock to false afterwards."
  type        = bool
  default     = false
}

variable "network_acls_default_action" {
  description = "network_acls default action: \"Deny\" (private-only, or Selected-networks with ip_rules) or \"Allow\" (open public endpoint, still Entra-RBAC-gated) for bootstrap when the operator IP is dynamic."
  type        = string
  default     = "Deny"
}

variable "network_acls_ip_rules" {
  description = "Public IPs/CIDRs allowed through the Key Vault firewall (data plane), honored only when public access is enabled and default_action = Deny. Empty = none."
  type        = list(string)
  default     = []
}

variable "subnet_id_private_endpoints" {
  description = "Subnet ID the private endpoint is attached to."
  type        = string
}

variable "private_dns_zone_id_vaultcore" {
  description = "Private DNS zone ID for privatelink.vaultcore.azure.net."
  type        = string
}

variable "sku_name" {
  description = "Key Vault SKU."
  type        = string
  default     = "standard"

  validation {
    condition     = contains(["standard", "premium"], var.sku_name)
    error_message = "sku_name must be standard or premium."
  }
}

variable "soft_delete_retention_days" {
  description = "Soft-delete retention in days."
  type        = number
  default     = 7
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

variable "administrator_object_ids" {
  description = "Object IDs granted the built-in 'Key Vault Administrator' RBAC role at vault scope (break-glass/bootstrap access). Application access should use narrower roles (Secrets User, Secrets Officer) via the identity module."
  type        = list(string)
  default     = []
}
