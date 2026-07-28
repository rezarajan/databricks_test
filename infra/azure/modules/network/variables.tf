variable "names" {
  description = "Full naming map from module.naming.names. This module reads the vnet/nsg/subnet keys it needs."
  type        = map(string)
}

variable "tags" {
  description = "Tags to apply to all resources."
  type        = map(string)
  default     = {}
}

variable "resource_group_name" {
  description = "Resource group to deploy into."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "address_space" {
  description = "VNet address space."
  type        = list(string)
  default     = ["10.20.0.0/16"]
}

variable "subnet_databricks_host_address_prefix" {
  description = "Address prefix for the Databricks host (public) subnet. Recommended minimum /26."
  type        = string
  default     = "10.20.0.0/24"
}

variable "subnet_databricks_container_address_prefix" {
  description = "Address prefix for the Databricks container (private) subnet. Recommended minimum /26."
  type        = string
  default     = "10.20.1.0/24"
}

variable "subnet_private_endpoints_address_prefix" {
  description = "Address prefix for the shared private-endpoints subnet."
  type        = string
  default     = "10.20.2.0/26"
}

variable "subnet_apps_address_prefix" {
  description = "Address prefix for the Container Apps (delegated) subnet. Minimum /27 for workload-profile environments."
  type        = string
  default     = "10.20.3.0/27"
}

variable "log_analytics_workspace_id" {
  description = "Log Analytics workspace ID for VNet/NSG diagnostics. Set to null to skip diagnostics."
  type        = string
  default     = null
}

variable "enable_diagnostics" {
  description = "Create the diagnostic setting. Gated on this static bool (not on log_analytics_workspace_id being non-null) so count is known at plan time even when the workspace id is computed."
  type        = bool
  default     = false
}
