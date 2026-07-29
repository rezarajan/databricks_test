# ADLS Gen2 (hierarchical namespace) storage account — the durable data-storage
# boundary for the lakehouse (bronze/silver/gold/dq) and the Unity Catalog
# metastore root.

resource "azurerm_storage_account" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location

  account_kind             = "StorageV2"
  account_tier             = var.account_tier
  account_replication_type = var.account_replication_type
  is_hns_enabled           = true # ADLS Gen2

  min_tls_version = "TLS1_2"
  # Private-endpoint-only by default. bootstrap_public_access opens the public
  # endpoint (still Entra-RBAC-gated via the UC access connector) so serverless
  # Databricks compute can reach the lakehouse. Re-lock to false for prod (NCC).
  public_network_access_enabled   = var.bootstrap_public_access
  allow_nested_items_to_be_public = false

  blob_properties {
    # Blob versioning is incompatible with hierarchical namespace (ADLS Gen2),
    # which this module always enables — Azure rejects versioning_enabled = true
    # when is_hns_enabled = true. ADLS relies on soft-delete (below) instead.
    # see: https://learn.microsoft.com/en-us/azure/storage/blobs/versioning-overview#how-blob-versioning-works
    versioning_enabled = false

    delete_retention_policy {
      days = 14
    }

    container_delete_retention_policy {
      days = 14
    }
  }

  tags = var.tags
}

resource "azurerm_storage_container" "this" {
  for_each = toset(var.containers)

  name                  = each.value
  storage_account_id    = azurerm_storage_account.this.id
  container_access_type = "private"
}

resource "azurerm_storage_management_policy" "this" {
  count = length(var.lifecycle_rules) > 0 ? 1 : 0

  storage_account_id = azurerm_storage_account.this.id

  dynamic "rule" {
    for_each = var.lifecycle_rules
    content {
      name    = rule.value.name
      enabled = true

      filters {
        prefix_match = rule.value.prefix_match
        blob_types   = ["blockBlob"]
      }

      actions {
        base_blob {
          tier_to_cool_after_days_since_modification_greater_than    = rule.value.tier_to_cool_after_days
          tier_to_archive_after_days_since_modification_greater_than = rule.value.tier_to_archive_after_days
          delete_after_days_since_modification_greater_than          = rule.value.delete_after_days
        }
      }
    }
  }
}

resource "azurerm_private_endpoint" "dfs" {
  name                = "pe-${var.name}-dfs"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.subnet_id_private_endpoints
  tags                = var.tags

  private_service_connection {
    name                           = "psc-${var.name}-dfs"
    private_connection_resource_id = azurerm_storage_account.this.id
    subresource_names              = ["dfs"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "dfs"
    private_dns_zone_ids = [var.private_dns_zone_id_dfs]
  }
}

resource "azurerm_private_endpoint" "blob" {
  name                = "pe-${var.name}-blob"
  resource_group_name = var.resource_group_name
  location            = var.location
  subnet_id           = var.subnet_id_private_endpoints
  tags                = var.tags

  private_service_connection {
    name                           = "psc-${var.name}-blob"
    private_connection_resource_id = azurerm_storage_account.this.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "blob"
    private_dns_zone_ids = [var.private_dns_zone_id_blob]
  }
}

// Storage-account-level diagnostic categories (StorageRead/Write/Delete) only
// exist on the blobServices sub-resource, not the account itself.
module "diagnostics_blob" {
  count  = var.enable_diagnostics ? 1 : 0
  source = "../diagnostic-settings"

  name                       = "diag-${var.name}-blob"
  target_resource_id         = "${azurerm_storage_account.this.id}/blobServices/default"
  log_analytics_workspace_id = var.log_analytics_workspace_id
  log_category_groups        = ["allLogs"]
  metric_categories          = ["Transaction"]
}
