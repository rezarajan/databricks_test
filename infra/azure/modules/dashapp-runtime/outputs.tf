output "app_id" {
  description = "Dashapp Container App resource ID."
  value       = azurerm_container_app.dashapp.id
}

output "app_fqdn" {
  description = "Dashapp ingress FQDN (internal or external, depending on var.ingress_external)."
  value       = azurerm_container_app.dashapp.ingress[0].fqdn
}
