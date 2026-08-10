output "vnet_id" {
  description = "Virtual network ID."
  value       = azurerm_virtual_network.this.id
}

output "vnet_name" {
  description = "Virtual network name."
  value       = azurerm_virtual_network.this.name
}

output "subnet_ids" {
  description = "Map of subnet IDs keyed by role: databricks_host, databricks_container, private_endpoints, apps."
  value = {
    databricks_host      = azurerm_subnet.databricks_host.id
    databricks_container = azurerm_subnet.databricks_container.id
    private_endpoints    = azurerm_subnet.private_endpoints.id
    apps                 = azurerm_subnet.apps.id
  }
}

output "subnet_names" {
  description = "Map of subnet names keyed by role, for modules (e.g. databricks-workspace) that need the name rather than the ID."
  value = {
    databricks_host      = azurerm_subnet.databricks_host.name
    databricks_container = azurerm_subnet.databricks_container.name
    private_endpoints    = azurerm_subnet.private_endpoints.name
    apps                 = azurerm_subnet.apps.name
  }
}

output "nsg_ids" {
  description = "Map of NSG IDs keyed by role."
  value = {
    databricks_host      = azurerm_network_security_group.databricks_host.id
    databricks_container = azurerm_network_security_group.databricks_container.id
  }
}

output "databricks_host_nsg_association_id" {
  description = "NSG association ID for the Databricks host subnet (required by databricks-workspace custom_parameters)."
  value       = azurerm_subnet_network_security_group_association.databricks_host.id
}

output "databricks_container_nsg_association_id" {
  description = "NSG association ID for the Databricks container subnet (required by databricks-workspace custom_parameters)."
  value       = azurerm_subnet_network_security_group_association.databricks_container.id
}

output "private_dns_zone_ids" {
  description = "Map of private DNS zone IDs keyed by short name: adls_dfs, adls_blob, keyvault, postgres, acr. The postgres and acr zones are currently unconsumed (their private-endpoint-connected modules, postgres-flexible and acr, are retired/unwired in envs/dev) but stay defined here for a future workload that needs them."
  value       = { for k, z in azurerm_private_dns_zone.this : k => z.id }
}

output "private_dns_zone_names" {
  description = "Map of private DNS zone names keyed by short name."
  value       = { for k, z in azurerm_private_dns_zone.this : k => z.name }
}
