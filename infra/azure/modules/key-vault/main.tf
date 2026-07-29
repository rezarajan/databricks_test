resource "azurerm_key_vault" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  tenant_id           = var.tenant_id
  sku_name            = var.sku_name

  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = var.soft_delete_retention_days
  public_network_access_enabled = var.public_network_access_enabled

  network_acls {
    # NOTE: ip_rules and a "Deny" default are only honored when public access is
    # ENABLED (Selected-networks mode); with public access Disabled the vault is
    # private-endpoint-only and this whole block is moot. For a from-outside
    # bootstrap that writes the generated secrets, the caller sets
    # public_network_access_enabled = true plus either default_action = "Allow"
    # (any Entra-authenticated caller; simplest when the operator IP is dynamic)
    # or "Deny" + ip_rules (a known, stable operator IP). Re-lock afterwards.
    default_action = var.network_acls_default_action
    bypass         = "AzureServices"
    ip_rules       = var.network_acls_ip_rules
  }

  tags = var.tags
}

resource "azurerm_role_assignment" "administrators" {
  for_each = toset(var.administrator_object_ids)

  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Administrator"
  principal_id         = each.value
}

resource "azurerm_private_endpoint" "this" {
  name                = "pe-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.subnet_id_private_endpoints
  tags                = var.tags

  private_service_connection {
    name                           = "psc-${var.name}"
    private_connection_resource_id = azurerm_key_vault.this.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "vaultcore"
    private_dns_zone_ids = [var.private_dns_zone_id_vaultcore]
  }
}

module "diagnostics" {
  count  = var.enable_diagnostics ? 1 : 0
  source = "../diagnostic-settings"

  name                       = "diag-${var.name}"
  target_resource_id         = azurerm_key_vault.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id
  log_category_groups        = ["audit"]
  metric_categories          = ["AllMetrics"]
}
