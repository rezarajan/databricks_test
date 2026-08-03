output "environment_id" {
  description = "Container Apps Environment resource ID (the shared env this app runs in)."
  value       = var.container_app_environment_id
}

output "app_id" {
  description = "Lightdash Container App resource ID."
  value       = azurerm_container_app.lightdash.id
}

output "app_fqdn" {
  description = "Lightdash ingress FQDN (internal or external, depending on var.ingress_external)."
  value       = azurerm_container_app.lightdash.ingress[0].fqdn
}

output "site_url" {
  description = "Computed SITE_URL (https://<app>.<environment default_domain>) wired into the container -- the same value an operator uses for `lightdash login`/`LIGHTDASH_URL`."
  value       = local.site_url
}

output "lightdash_secret_name" {
  description = "Key Vault secret name holding the generated LIGHTDASH_SECRET (never the value itself)."
  value       = azurerm_key_vault_secret.lightdash_secret.name
}
