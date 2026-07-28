variable "name" {
  description = "Databricks workspace name."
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

variable "managed_resource_group_name" {
  description = "Name for the Databricks-managed resource group (Databricks creates and owns this RG's contents)."
  type        = string
}

variable "sku" {
  description = "Workspace pricing tier. Premium is required for VNet injection, secure cluster connectivity, and Unity Catalog."
  type        = string
  default     = "premium"

  validation {
    condition     = var.sku == "premium"
    error_message = "sku must be premium: VNet injection, secure cluster connectivity, and Unity Catalog all require the premium tier."
  }
}

variable "vnet_id" {
  description = "Virtual network ID to inject the workspace into."
  type        = string
}

variable "public_subnet_name" {
  description = "Name of the Databricks host (public) subnet."
  type        = string
}

variable "private_subnet_name" {
  description = "Name of the Databricks container (private) subnet."
  type        = string
}

variable "public_subnet_nsg_association_id" {
  description = "NSG association resource ID for the host subnet (forces correct apply ordering)."
  type        = string
}

variable "private_subnet_nsg_association_id" {
  description = "NSG association resource ID for the container subnet (forces correct apply ordering)."
  type        = string
}

variable "no_public_ip" {
  description = "Enable secure cluster connectivity (no public IPs on cluster nodes)."
  type        = bool
  default     = true
}

variable "log_analytics_workspace_id" {
  description = "Log Analytics workspace ID for diagnostics (incl. unityCatalog audit logs). Set to null to skip diagnostics."
  type        = string
  default     = null
}

variable "enable_diagnostics" {
  description = "Create the diagnostic setting. Gated on this static bool (not on log_analytics_workspace_id being non-null) so count is known at plan time even when the workspace id is computed."
  type        = bool
  default     = false
}
