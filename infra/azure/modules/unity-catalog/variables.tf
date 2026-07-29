variable "access_connector_name" {
  description = "Name for the azurerm_databricks_access_connector (the managed identity Unity Catalog uses to reach ADLS)."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group for the access connector."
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

variable "create_metastore" {
  description = "Create a new Unity Catalog metastore. Set to false to attach to an existing metastore (one metastore per Azure region already exists in many orgs) via metastore_id."
  type        = bool
  default     = true
}

variable "metastore_name" {
  description = "Metastore name (used when create_metastore = true)."
  type        = string
  default     = ""
}

variable "metastore_storage_root" {
  description = "Root ADLS location for the metastore, e.g. abfss://uc-metastore@<account>.dfs.core.windows.net/ (used when create_metastore = true)."
  type        = string
  default     = ""
}

variable "metastore_region" {
  description = "Azure region for the metastore (used when create_metastore = true)."
  type        = string
  default     = ""
}

variable "metastore_id" {
  description = "Existing metastore ID to reuse (required when create_metastore = false)."
  type        = string
  default     = null
}

variable "workspace_id" {
  description = "Numeric Databricks workspace ID to assign to the metastore (databricks-workspace module's workspace_numeric_id output)."
  type        = string
}

variable "external_locations" {
  description = "Map of external-location key (typically container name) -> abfss URL to register against the storage credential."
  type        = map(string)
  default     = {}
}

variable "skip_external_location_validation" {
  description = "Skip the create-time access validation for external locations. Needed when the ADLS is private-endpoint-only and the Databricks control plane can't reach it to validate (access is real from VNet compute via the connector's RBAC)."
  type        = bool
  default     = false
}

variable "catalog_storage_root" {
  description = "Managed storage location (abfss URL, within an owned external location) for the catalog. Required when the metastore has no storage root (Default Storage); leave \"\" to inherit the metastore root."
  type        = string
  default     = ""
}

variable "set_default_catalog" {
  description = "Set this workspace's default catalog to the created catalog via databricks_default_namespace_setting (the non-deprecated replacement for metastore_assignment.default_catalog_name)."
  type        = bool
  default     = true
}

variable "catalog_name" {
  description = "Unity Catalog catalog name."
  type        = string
  default     = "lakehouse"
}

variable "schemas" {
  description = "Schemas to create in the catalog."
  type        = list(string)
  default     = ["bronze", "silver", "gold", "dq"]
}

variable "catalog_grants" {
  description = "Variable-driven principal -> privileges grants at the catalog level."
  type = list(object({
    principal  = string
    privileges = list(string)
  }))
  default = []
}

variable "schema_grants" {
  description = "Variable-driven principal -> privileges grants per schema, keyed by schema name (must be a subset of var.schemas)."
  type = map(list(object({
    principal  = string
    privileges = list(string)
  })))
  default = {}
}
