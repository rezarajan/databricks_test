output "workspace_id" {
  description = "Databricks workspace resource ID (Azure ARM ID)."
  value       = azurerm_databricks_workspace.this.id
}

output "workspace_url" {
  description = "Workspace URL (host), e.g. adb-1234567890123456.7.azuredatabricks.net — use as the databricks provider's host."
  value       = azurerm_databricks_workspace.this.workspace_url
}

output "workspace_numeric_id" {
  description = "Numeric workspace ID used by the databricks provider / Unity Catalog metastore assignment."
  value       = azurerm_databricks_workspace.this.workspace_id
}

output "managed_resource_group_id" {
  description = "Resource ID of the Databricks-managed resource group."
  value       = azurerm_databricks_workspace.this.managed_resource_group_id
}
