output "access_connector_id" {
  description = "Access connector resource ID (used as the storage credential's azure_managed_identity.access_connector_id)."
  value       = azurerm_databricks_access_connector.this.id
}

output "access_connector_principal_id" {
  description = "System-assigned managed identity principal (object) ID of the access connector — grant this Storage Blob Data Contributor on the ADLS containers via the identity module."
  value       = azurerm_databricks_access_connector.this.identity[0].principal_id
}

output "metastore_id" {
  description = "Unity Catalog metastore ID in use (newly created or reused)."
  value       = local.metastore_id
}

output "storage_credential_name" {
  description = "Storage credential name."
  value       = databricks_storage_credential.this.name
}

output "external_location_ids" {
  description = "Map of external-location key -> external location ID."
  value       = { for k, v in databricks_external_location.this : k => v.id }
}

output "catalog_name" {
  description = "Catalog name."
  value       = databricks_catalog.this.name
}

output "catalog_id" {
  description = "Catalog ID."
  value       = databricks_catalog.this.id
}

output "schema_ids" {
  description = "Map of schema name -> schema ID."
  value       = { for k, v in databricks_schema.this : k => v.id }
}
