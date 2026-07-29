resource "azurerm_container_registry" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = var.sku

  admin_enabled = false
  # Public endpoint is off whenever a private endpoint is used, EXCEPT during a
  # from-outside bootstrap image push (bootstrap_public_access = true), which
  # opens the public endpoint without removing the private endpoint. Push is
  # still Entra-RBAC-gated (admin disabled). Re-lock afterwards.
  public_network_access_enabled = var.bootstrap_public_access || !var.enable_private_endpoint

  tags = var.tags
}

resource "azurerm_private_endpoint" "this" {
  count = var.enable_private_endpoint ? 1 : 0

  name                = "pe-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.subnet_id_private_endpoints
  tags                = var.tags

  private_service_connection {
    name                           = "psc-${var.name}"
    private_connection_resource_id = azurerm_container_registry.this.id
    subresource_names              = ["registry"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "acr"
    private_dns_zone_ids = [var.private_dns_zone_id_acr]
  }
}

module "diagnostics" {
  count  = var.enable_diagnostics ? 1 : 0
  source = "../diagnostic-settings"

  name                       = "diag-${var.name}"
  target_resource_id         = azurerm_container_registry.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id
  log_category_groups        = ["allLogs"]
  metric_categories          = ["AllMetrics"]
}
