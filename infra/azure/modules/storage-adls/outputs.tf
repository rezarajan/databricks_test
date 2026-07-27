output "id" {
  description = "Storage account resource ID."
  value       = azurerm_storage_account.this.id
}

output "name" {
  description = "Storage account name."
  value       = azurerm_storage_account.this.name
}

output "primary_dfs_endpoint" {
  description = "Primary Data Lake Storage (dfs) endpoint, e.g. abfss://<container>@<account>.dfs.core.windows.net/"
  value       = azurerm_storage_account.this.primary_dfs_endpoint
}

output "primary_blob_endpoint" {
  description = "Primary blob endpoint."
  value       = azurerm_storage_account.this.primary_blob_endpoint
}

output "container_ids" {
  description = "Map of container name -> resource ID."
  value       = { for k, c in azurerm_storage_container.this : k => c.id }
}

output "container_names" {
  description = "List of created container names."
  value       = [for c in azurerm_storage_container.this : c.name]
}

output "private_endpoint_ids" {
  description = "Map of private endpoint IDs keyed by dfs/blob."
  value = {
    dfs  = azurerm_private_endpoint.dfs.id
    blob = azurerm_private_endpoint.blob.id
  }
}
