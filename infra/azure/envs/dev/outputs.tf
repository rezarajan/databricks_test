output "resource_group_name" {
  description = "Resource group name."
  value       = local.resource_group_name
}

output "storage_account_name" {
  description = "ADLS Gen2 storage account name."
  value       = module.storage.name
}

output "storage_dfs_endpoint" {
  description = "ADLS Gen2 (dfs) endpoint."
  value       = module.storage.primary_dfs_endpoint
}

output "storage_containers" {
  description = "Created ADLS containers."
  value       = module.storage.container_names
}

output "key_vault_uri" {
  description = "Key Vault URI."
  value       = module.key_vault.uri
}

output "databricks_workspace_url" {
  description = "Databricks workspace URL."
  value       = module.databricks_workspace.workspace_url
}

output "databricks_sql_jdbc_url" {
  description = "Databricks SQL warehouse JDBC URL."
  value       = module.databricks_sql.jdbc_url
}

output "unity_catalog_name" {
  description = "Unity Catalog catalog name."
  value       = module.unity_catalog.catalog_name
}

