output "environment_id" {
  description = "Container Apps Environment resource ID (the shared env this app runs in)."
  value       = var.container_app_environment_id
}

output "app_id" {
  description = "Briefer app-tier Container App resource ID."
  value       = azurerm_container_app.app.id
}

output "app_fqdn" {
  description = "Briefer app-tier ingress FQDN (internal or external, depending on var.ingress_external). This is the URL report authors and viewers open."
  value       = azurerm_container_app.app.ingress[0].fqdn
}

output "jupyter_app_id" {
  description = "Jupyter runtime Container App resource ID."
  value       = azurerm_container_app.jupyter.id
}

output "jupyter_fqdn" {
  description = "Jupyter runtime internal ingress FQDN (what api's JUPYTER_HOST is set to)."
  value       = azurerm_container_app.jupyter.ingress[0].fqdn
}

output "migrate_job_id" {
  description = "Prisma migration Container App Job resource ID. Trigger manually (az containerapp job start) after the first apply and after image upgrades that include schema migrations -- same pattern as superset-runtime's init_job."
  value       = azurerm_container_app_job.migrate.id
}
