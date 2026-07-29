# Unity Catalog: access connector (Azure-native managed identity used for
# storage OAuth), metastore (or attachment to an existing one), storage
# credential, external locations for every ADLS container, the `lakehouse`
# catalog with bronze/silver/gold/dq schemas, and variable-driven grants.
#
# Metastore-level objects (databricks_metastore, databricks_metastore_assignment)
# are account-level operations, so they use the `databricks.account` provider
# alias configured in envs/dev/providers.tf. Everything scoped to a single
# workspace's view of the metastore (storage credential, external locations,
# catalog, schemas, grants) uses `databricks.workspace`.

resource "azurerm_databricks_access_connector" "this" {
  name                = var.access_connector_name
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  identity {
    type = "SystemAssigned"
  }
}

resource "databricks_metastore" "this" {
  count    = var.create_metastore ? 1 : 0
  provider = databricks.account

  name          = var.metastore_name
  storage_root  = var.metastore_storage_root
  region        = var.metastore_region
  force_destroy = false
}

locals {
  metastore_id = var.create_metastore ? databricks_metastore.this[0].id : var.metastore_id
}

resource "databricks_metastore_assignment" "this" {
  provider = databricks.account

  metastore_id = local.metastore_id
  workspace_id = var.workspace_id
}

resource "databricks_storage_credential" "this" {
  provider = databricks.workspace

  name = "${var.access_connector_name}-cred"

  azure_managed_identity {
    access_connector_id = azurerm_databricks_access_connector.this.id
  }

  comment    = "Managed-identity storage credential for ${var.access_connector_name}, backing external locations onto ADLS Gen2."
  depends_on = [databricks_metastore_assignment.this]
}

resource "databricks_external_location" "this" {
  for_each = var.external_locations
  provider = databricks.workspace

  name            = each.key
  url             = each.value
  credential_name = databricks_storage_credential.this.id
  comment         = "External location for ADLS container '${each.key}'."
  skip_validation = var.skip_external_location_validation
}

resource "databricks_catalog" "this" {
  provider = databricks.workspace

  name    = var.catalog_name
  comment = "Governed lakehouse catalog: bronze/silver/gold/dq schemas over ADLS Gen2 via Unity Catalog."

  # Explicit managed storage location (within an external location we own). The
  # attached metastore uses Databricks Default Storage with no customer root, so
  # a catalog created without a location fails; give it a dedicated ADLS path.
  storage_root = var.catalog_storage_root != "" ? var.catalog_storage_root : null

  depends_on = [databricks_external_location.this]
}

resource "databricks_schema" "this" {
  for_each = toset(var.schemas)
  provider = databricks.workspace

  catalog_name = databricks_catalog.this.name
  name         = each.value
  comment      = "${each.value} layer schema."
}

# Workspace default catalog (replaces the deprecated
# databricks_metastore_assignment.default_catalog_name).
resource "databricks_default_namespace_setting" "this" {
  count    = var.set_default_catalog ? 1 : 0
  provider = databricks.workspace

  namespace {
    value = databricks_catalog.this.name
  }
}

resource "databricks_grants" "catalog" {
  count    = length(var.catalog_grants) > 0 ? 1 : 0
  provider = databricks.workspace

  catalog = databricks_catalog.this.name

  dynamic "grant" {
    for_each = var.catalog_grants
    content {
      principal  = grant.value.principal
      privileges = grant.value.privileges
    }
  }
}

resource "databricks_grants" "schema" {
  for_each = var.schema_grants
  provider = databricks.workspace

  schema = "${databricks_catalog.this.name}.${each.key}"

  dynamic "grant" {
    for_each = each.value
    content {
      principal  = grant.value.principal
      privileges = grant.value.privileges
    }
  }

  depends_on = [databricks_schema.this]
}
