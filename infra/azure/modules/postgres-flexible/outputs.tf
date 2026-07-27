output "server_id" {
  description = "Flexible server resource ID."
  value       = azurerm_postgresql_flexible_server.this.id
}

output "server_fqdn" {
  description = "Server FQDN."
  value       = azurerm_postgresql_flexible_server.this.fqdn
}

output "database_name" {
  description = "Application database name."
  value       = azurerm_postgresql_flexible_server_database.this.name
}

output "administrator_login" {
  description = "Administrator login name."
  value       = azurerm_postgresql_flexible_server.this.administrator_login
}

output "admin_password_secret_id" {
  description = "Key Vault secret ID (versioned) holding the generated administrator password — read this via a Key Vault reference, never the password itself."
  value       = azurerm_key_vault_secret.admin_password.id
}

output "admin_password_secret_name" {
  description = "Key Vault secret name holding the generated administrator password."
  value       = azurerm_key_vault_secret.admin_password.name
}
