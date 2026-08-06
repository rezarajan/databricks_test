# VNet, subnets (Databricks host/container, private-endpoints, Container Apps),
# NSGs, and the private DNS zones required by the private-endpoint-connected
# services in this stack.

resource "azurerm_virtual_network" "this" {
  name                = var.names["vnet"]
  resource_group_name = var.resource_group_name
  location            = var.location
  address_space       = var.address_space
  tags                = var.tags
}

# ---------------------------------------------------------------------------
# Network security groups
#
# The Databricks host/container NSGs are intentionally left with no custom
# rules: Azure Databricks' control plane injects the platform-required
# inbound/outbound rules into these NSGs automatically at workspace-create
# time once they are associated with the delegated subnets (secure cluster
# connectivity / "no public IP" vnet injection). Hand-authoring those rules
# here would drift from what Databricks manages.
# ---------------------------------------------------------------------------

resource "azurerm_network_security_group" "databricks_host" {
  name                = var.names["nsg_databricks_host"]
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_network_security_group" "databricks_container" {
  name                = var.names["nsg_databricks_container"]
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_network_security_group" "private_endpoints" {
  name                = var.names["nsg_private_endpoints"]
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_network_security_group" "apps" {
  name                = var.names["nsg_apps"]
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

# ---------------------------------------------------------------------------
# Subnets
# ---------------------------------------------------------------------------

resource "azurerm_subnet" "databricks_host" {
  name                 = var.names["subnet_databricks_host"]
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.subnet_databricks_host_address_prefix]

  delegation {
    name = "databricks-host-delegation"
    service_delegation {
      name = "Microsoft.Databricks/workspaces"
      # Azure Databricks VNet injection requires all three delegation actions;
      # declaring only join/action leaves a perpetual diff as Azure adds the
      # prepare/unprepare ones at workspace-create time.
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
        "Microsoft.Network/virtualNetworks/subnets/prepareNetworkPolicies/action",
        "Microsoft.Network/virtualNetworks/subnets/unprepareNetworkPolicies/action",
      ]
    }
  }
}

resource "azurerm_subnet" "databricks_container" {
  name                 = var.names["subnet_databricks_container"]
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.subnet_databricks_container_address_prefix]

  delegation {
    name = "databricks-container-delegation"
    service_delegation {
      name = "Microsoft.Databricks/workspaces"
      # Azure Databricks VNet injection requires all three delegation actions;
      # declaring only join/action leaves a perpetual diff as Azure adds the
      # prepare/unprepare ones at workspace-create time.
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
        "Microsoft.Network/virtualNetworks/subnets/prepareNetworkPolicies/action",
        "Microsoft.Network/virtualNetworks/subnets/unprepareNetworkPolicies/action",
      ]
    }
  }
}

resource "azurerm_subnet" "private_endpoints" {
  name                 = var.names["subnet_private_endpoints"]
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.subnet_private_endpoints_address_prefix]

  private_endpoint_network_policies = "Disabled"
}

resource "azurerm_subnet" "apps" {
  name                 = var.names["subnet_apps"]
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.subnet_apps_address_prefix]

  delegation {
    name = "container-apps-delegation"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "databricks_host" {
  subnet_id                 = azurerm_subnet.databricks_host.id
  network_security_group_id = azurerm_network_security_group.databricks_host.id
}

resource "azurerm_subnet_network_security_group_association" "databricks_container" {
  subnet_id                 = azurerm_subnet.databricks_container.id
  network_security_group_id = azurerm_network_security_group.databricks_container.id
}

resource "azurerm_subnet_network_security_group_association" "private_endpoints" {
  subnet_id                 = azurerm_subnet.private_endpoints.id
  network_security_group_id = azurerm_network_security_group.private_endpoints.id
}

resource "azurerm_subnet_network_security_group_association" "apps" {
  subnet_id                 = azurerm_subnet.apps.id
  network_security_group_id = azurerm_network_security_group.apps.id
}

# ---------------------------------------------------------------------------
# Private DNS zones + VNet links
# ---------------------------------------------------------------------------

locals {
  private_dns_zones = {
    adls_dfs  = "privatelink.dfs.core.windows.net"
    adls_blob = "privatelink.blob.core.windows.net"
    keyvault  = "privatelink.vaultcore.azure.net"
    postgres  = "privatelink.postgres.database.azure.com"
    # redis zone removed 2026-08-06 with the retired (unused) Redis cache.
    acr = "privatelink.azurecr.io"
  }
}

resource "azurerm_private_dns_zone" "this" {
  for_each = local.private_dns_zones

  name                = each.value
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each = local.private_dns_zones

  name                  = "link-${each.key}"
  resource_group_name   = var.resource_group_name
  private_dns_zone_name = azurerm_private_dns_zone.this[each.key].name
  virtual_network_id    = azurerm_virtual_network.this.id
  registration_enabled  = false
  tags                  = var.tags
}

# ---------------------------------------------------------------------------
# Diagnostics
# ---------------------------------------------------------------------------

module "diagnostics_vnet" {
  count  = var.enable_diagnostics ? 1 : 0
  source = "../diagnostic-settings"

  name                       = "diag-${var.names["vnet"]}"
  target_resource_id         = azurerm_virtual_network.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id
  log_category_groups        = ["allLogs"]
  metric_categories          = ["AllMetrics"]
}
