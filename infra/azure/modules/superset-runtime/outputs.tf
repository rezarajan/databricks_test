output "environment_id" {
  description = "Container Apps Environment resource ID."
  value       = azurerm_container_app_environment.this.id
}

output "app_id" {
  description = "Superset Container App resource ID."
  value       = azurerm_container_app.superset.id
}

output "app_fqdn" {
  description = "Superset ingress FQDN (internal or external, depending on var.ingress_external)."
  value       = azurerm_container_app.superset.ingress[0].fqdn
}

output "init_job_id" {
  description = "Superset init Container App Job resource ID. Trigger manually (az containerapp job start) after the first apply and after image upgrades that include migrations."
  value       = azurerm_container_app_job.init.id
}
