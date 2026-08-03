# PostgreSQL Flexible Server backing Superset's metadata database. Public
# network access is disabled; connectivity is exclusively through the shared
# private-endpoints subnet. The administrator password is generated and
# stored in Key Vault — never in state-visible plain variables.

resource "random_password" "admin" {
  length      = 24
  special     = true
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
  min_special = 2
  # Restrict to characters PostgreSQL flexible server accepts in passwords.
  override_special = "!#$%&*()-_=+[]"
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location

  version    = var.postgres_version
  sku_name   = var.sku_name
  storage_mb = var.storage_mb

  administrator_login    = var.administrator_login
  administrator_password = random_password.admin.result

  backup_retention_days        = var.backup_retention_days
  geo_redundant_backup_enabled = var.geo_redundant_backup_enabled

  # Private-endpoint-only by default. bootstrap_public_access opens the public
  # endpoint (password + TLS) so serverless Databricks (Lakeflow Connect gateway)
  # can reach it for CDC. Re-lock for prod (NCC).
  public_network_access_enabled = var.bootstrap_public_access

  tags = var.tags

  lifecycle {
    ignore_changes = [zone]
  }
}

# Logical replication (CDC source for Lakeflow Connect). Static params → the
# azurerm provider restarts the server to apply. Gated so other uses are unaffected.
resource "azurerm_postgresql_flexible_server_configuration" "wal_level" {
  count     = var.enable_logical_replication ? 1 : 0
  name      = "wal_level"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "logical"
}

resource "azurerm_postgresql_flexible_server_configuration" "max_worker_processes" {
  count     = var.enable_logical_replication ? 1 : 0
  name      = "max_worker_processes"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "16"
}

# Allow-list extensions (e.g. pgvector for Briefer) at the server level. A
# database-level `CREATE EXTENSION` still has to run afterwards (done by the
# consumer's own migration, e.g. Briefer's `prisma migrate deploy` job) --
# this resource only unlocks that it's permitted to.
resource "azurerm_postgresql_flexible_server_configuration" "azure_extensions" {
  count     = length(var.azure_extensions) > 0 ? 1 : 0
  name      = "azure.extensions"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = join(",", var.azure_extensions)
}

# Allow Azure-internal traffic (incl. Databricks serverless) when bootstrapped open.
resource "azurerm_postgresql_flexible_server_firewall_rule" "azure_services" {
  count            = var.bootstrap_public_access ? 1 : 0
  name             = "allow-azure-services"
  server_id        = azurerm_postgresql_flexible_server.this.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

resource "azurerm_postgresql_flexible_server_database" "this" {
  name      = var.database_name
  server_id = azurerm_postgresql_flexible_server.this.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

# Additional databases (e.g. the SIS CDC source).
resource "azurerm_postgresql_flexible_server_database" "extra" {
  for_each  = toset(var.extra_databases)
  name      = each.value
  server_id = azurerm_postgresql_flexible_server.this.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

resource "azurerm_private_endpoint" "this" {
  name                = "pe-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.subnet_id_private_endpoints
  tags                = var.tags

  private_service_connection {
    name                           = "psc-${var.name}"
    private_connection_resource_id = azurerm_postgresql_flexible_server.this.id
    subresource_names              = ["postgresqlServer"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "postgres"
    private_dns_zone_ids = [var.private_dns_zone_id_postgres]
  }
}

resource "azurerm_key_vault_secret" "admin_password" {
  name         = "${var.name}-admin-password"
  value        = random_password.admin.result
  key_vault_id = var.key_vault_id

  content_type = "text/plain"
}

module "diagnostics" {
  count  = var.enable_diagnostics ? 1 : 0
  source = "../diagnostic-settings"

  name                       = "diag-${var.name}"
  target_resource_id         = azurerm_postgresql_flexible_server.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id
  log_category_groups        = ["allLogs"]
  metric_categories          = ["AllMetrics"]
}
