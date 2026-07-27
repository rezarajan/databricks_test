output "id" {
  description = "Redis cache resource ID."
  value       = azurerm_redis_cache.this.id
}

output "hostname" {
  description = "Redis hostname."
  value       = azurerm_redis_cache.this.hostname
}

output "ssl_port" {
  description = "SSL port."
  value       = azurerm_redis_cache.this.ssl_port
}

output "primary_access_key" {
  description = "Primary access key (sensitive)."
  value       = azurerm_redis_cache.this.primary_access_key
  sensitive   = true
}

output "private_endpoint_id" {
  description = "Private endpoint ID."
  value       = azurerm_private_endpoint.this.id
}
