output "id" {
  description = "ACR resource ID."
  value       = azurerm_container_registry.this.id
}

output "name" {
  description = "ACR name."
  value       = azurerm_container_registry.this.name
}

output "login_server" {
  description = "ACR login server (registry hostname)."
  value       = azurerm_container_registry.this.login_server
}

output "private_endpoint_id" {
  description = "Private endpoint ID, or null if enable_private_endpoint = false."
  value       = try(azurerm_private_endpoint.this[0].id, null)
}
