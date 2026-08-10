# Dev environment composition — wires every reusable module in
# infra/azure/modules/ into one deployable Azure data platform.

module "naming" {
  source = "../../modules/naming"

  project     = var.project
  environment = var.environment
  location    = var.location
  instance    = var.instance
  cost_center = var.cost_center
  owner       = var.owner
}

# Create the resource group, or deploy into a pre-existing one. RG-scoped
# credentials (Contributor on an existing RG only) can't create a subscription-
# level RG, so set create_resource_group = false + existing_resource_group_name.
module "resource_group" {
  count  = var.create_resource_group ? 1 : 0
  source = "../../modules/resource-group"

  name     = module.naming.names["resource_group"]
  location = var.location
  tags     = module.naming.tags
}

data "azurerm_resource_group" "existing" {
  count = var.create_resource_group ? 0 : 1
  name  = var.existing_resource_group_name
}

locals {
  resource_group_name = var.create_resource_group ? module.resource_group[0].name : data.azurerm_resource_group.existing[0].name
}

module "log_analytics" {
  source = "../../modules/log-analytics"

  name                = module.naming.names["log_analytics"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags
  retention_in_days   = var.log_retention_days
}

module "network" {
  source = "../../modules/network"

  names               = module.naming.names
  tags                = module.naming.tags
  resource_group_name = local.resource_group_name
  location            = var.location
  address_space       = var.vnet_address_space

  log_analytics_workspace_id = module.log_analytics.id
  enable_diagnostics         = true
}

module "storage" {
  source = "../../modules/storage-adls"

  name                = module.naming.names["storage_account"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  subnet_id_private_endpoints = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_dfs     = module.network.private_dns_zone_ids["adls_dfs"]
  private_dns_zone_id_blob    = module.network.private_dns_zone_ids["adls_blob"]

  containers                 = var.storage_containers
  account_replication_type   = var.storage_replication_type
  bootstrap_public_access    = var.adls_bootstrap_open
  log_analytics_workspace_id = module.log_analytics.id
  enable_diagnostics         = true
}

module "key_vault" {
  source = "../../modules/key-vault"

  name                = module.naming.names["key_vault"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags
  tenant_id           = data.azurerm_client_config.current.tenant_id

  subnet_id_private_endpoints   = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_vaultcore = module.network.private_dns_zone_ids["keyvault"]

  administrator_object_ids      = var.key_vault_administrator_object_ids
  public_network_access_enabled = var.key_vault_bootstrap_open
  network_acls_default_action   = var.key_vault_bootstrap_open ? "Allow" : "Deny"
  network_acls_ip_rules         = var.key_vault_bootstrap_ip_rules
  log_analytics_workspace_id    = module.log_analytics.id
  enable_diagnostics            = true
}

# ACR RETIRED (Lakebase migration sweep): its only consumers were the
# retired viz-bake-off runtimes (Superset's image, Lightdash's + its MinIO/mc
# sidecars' mirrored images) via the role-assignment locals and
# module.lightdash below. Nothing in the live Lakebase -> Databricks stack
# pulls a container image from a private registry (Databricks dashboards and
# jobs run on Databricks-managed compute). Module source kept at
# modules/acr/ for a future workload that needs it.

module "databricks_workspace" {
  source = "../../modules/databricks-workspace"

  name                = module.naming.names["databricks_workspace"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  managed_resource_group_name = module.naming.names["databricks_managed_rg"]

  vnet_id                           = module.network.vnet_id
  public_subnet_name                = module.network.subnet_names["databricks_host"]
  private_subnet_name               = module.network.subnet_names["databricks_container"]
  public_subnet_nsg_association_id  = module.network.databricks_host_nsg_association_id
  private_subnet_nsg_association_id = module.network.databricks_container_nsg_association_id

  log_analytics_workspace_id = module.log_analytics.id
  enable_diagnostics         = true
}

# Azure Postgres Flexible Server RETIRED (Lakebase migration): it hosted the
# CDC source database "sis" (now Lakebase project edu-sis-dev, lakebase.tf)
# plus Lightdash/Briefer/Superset's own app-metadata databases (all three
# UIs retired in the same sweep — Lightdash below, Superset/Briefer earlier).
# Nothing in the live stack needs an Azure-managed Postgres server anymore;
# the SIS system-of-record IS Postgres, but it's Databricks-managed Lakebase.
# Module source kept at modules/postgres-flexible/ for reference.

# Azure Cache for Redis RETIRED 2026-08-06 (unused-compute sweep): the Azure
# Superset image falls back to in-memory SimpleCache whenever
# REDIS_PASSWORD is absent (see infra/local/k8s/base/superset/image/
# superset_config.py) and the password was never wired into the Container
# App — the cache had zero users since deploy. The cache, its private
# endpoint, diagnostics, and the redis private DNS zone were destroyed by
# removing this block (module source kept at modules/redis for a future
# production re-wire).

module "unity_catalog" {
  source = "../../modules/unity-catalog"

  access_connector_name = module.naming.names["databricks_access_connector"]
  resource_group_name   = local.resource_group_name
  location              = var.location
  tags                  = module.naming.tags

  create_metastore = var.uc_create_metastore
  metastore_name   = var.uc_metastore_name != "" ? var.uc_metastore_name : "${module.naming.prefix}-metastore"
  # Unity Catalog uses the ADLS Gen2 abfss:// scheme (container as authority),
  # not the raw https:// dfs endpoint.
  metastore_storage_root = "abfss://uc-metastore@${module.storage.name}.dfs.core.windows.net/"
  metastore_region       = var.location
  metastore_id           = var.uc_existing_metastore_id

  workspace_id = module.databricks_workspace.workspace_numeric_id

  external_locations = {
    for c in var.storage_containers : c => "abfss://${c}@${module.storage.name}.dfs.core.windows.net/"
  }

  # The ADLS is private-endpoint-only, so the Databricks control plane can't
  # reach it to validate at create time; access is real via the connector's
  # RBAC from VNet compute. Skip the create-time validation.
  skip_external_location_validation = true

  catalog_name = module.naming.names["unity_catalog"]
  # Dedicated managed root within the uc-metastore external location (the
  # attached metastore has no storage root of its own).
  catalog_storage_root = "abfss://uc-metastore@${module.storage.name}.dfs.core.windows.net/lakehouse-managed/"
  schemas              = var.uc_schemas
  catalog_grants       = var.uc_catalog_grants

  providers = {
    databricks.account   = databricks.account
    databricks.workspace = databricks.workspace
  }
}

module "databricks_sql" {
  source = "../../modules/databricks-sql"

  name = module.naming.names["databricks_sql_warehouse"]
  tags = module.naming.tags

  cluster_size      = var.databricks_sql_cluster_size
  enable_serverless = var.databricks_sql_serverless
  auto_stop_mins    = var.databricks_sql_auto_stop_mins

  providers = {
    databricks.workspace = databricks.workspace
  }

  depends_on = [module.unity_catalog]
}

locals {
  # Least-privilege RBAC: the Unity Catalog access connector reaches ADLS
  # scoped to each individual container (not the whole storage account).
  storage_role_assignments = [
    for name, id in module.storage.container_ids : {
      principal_id         = module.unity_catalog.access_connector_principal_id
      role_definition_name = "Storage Blob Data Contributor"
      scope                = id
    }
  ]

  # UC credential vending mints a user-delegation SAS to let VNet compute
  # write managed tables. That requires the account-level
  # generateUserDelegationKey action, which a CONTAINER-scoped assignment
  # cannot authorize (the action targets the blobService/account, an
  # ancestor of the container). "Storage Blob Delegator" is exactly that one
  # action; assigned at the storage-ACCOUNT scope it unblocks managed-table
  # writes while data access stays least-privilege / container-scoped above.
  #
  # Kept in its OWN local and concatenated LAST (see module.identity below) so
  # it occupies a new trailing for_each index instead of being inserted
  # mid-list. The identity module keys role assignments by list position
  # (idx => ra), so inserting an element mid-list would renumber every
  # following assignment and force a destroy/recreate of already-applied
  # grants on the next apply. With the superset/lightdash/dashapp grants
  # retired, this local now lands at index 5, right after the 5 storage
  # container grants (0-4) — see module.identity's comment for the one-time
  # index-shift consequence of that removal.
  storage_delegator_role_assignment = [
    {
      principal_id         = module.unity_catalog.access_connector_principal_id
      role_definition_name = "Storage Blob Delegator"
      scope                = module.storage.id
    }
  ]

  # Viz-layer sweep (Lakebase migration): the superset/lightdash/dashapp
  # least-privilege role-assignment sets (AcrPull + Key Vault Secrets User
  # for their respective Container Apps identities, scoped to module.acr /
  # module.key_vault) are GONE — every one of those runtimes is retired
  # (Superset/dashapp/briefer earlier, Lightdash in this sweep, replaced by
  # native Databricks AI/BI dashboards). Nothing left in this composition
  # needs a Container-Apps workload identity.
}

module "identity" {
  source = "../../modules/identity"

  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  # No workload identities remain: Lightdash (the last consumer of the
  # "superset" user-assigned identity) is retired below. The only RBAC this
  # module still grants is for the Unity Catalog access connector's OWN
  # managed identity (storage_role_assignments /
  # storage_delegator_role_assignment above), which isn't one of the
  # identities created here — it's referenced directly by principal_id.
  identities = {}

  # storage_delegator_role_assignment must stay concatenated LAST so future
  # additions take new trailing indices without renumbering it (the identity
  # module keys role assignments by list position). It previously sat after
  # the now-removed superset/lightdash/dashapp grants at index 7; with those
  # gone it lands at index 5 on the next apply — a one-time destroy/recreate
  # of this grant (same role/scope/principal, new address). See the
  # migration report for the exact resource addresses affected.
  role_assignments = concat(
    local.storage_role_assignments,
    local.storage_delegator_role_assignment,
  )
}

# BI-runtime history (all retired; code REMOVED from the repo 2026-08-10 per
# ADR-0011 "Lakebase Postgres is canonical; legacy stack retired"):
#   * Superset (2026-08-06) -- reference implementation, lost the bake-off.
#   * Lightdash (Lakebase sweep) -- production candidate until the project
#     standardized on the native databricks_dashboard (Lakeview/AI-BI)
#     mirrors in databricks_dashboards.tf as the sole reporting surface.
#   * Briefer (2026-08-06) -- content had no export/import API surface
#     (briefercloud/briefer#55), failing the everything-as-code bar. The
#     out-of-band KV secret databricks-briefer-pat remains at rest
#     (revoke/delete manually if desired).
#   * dashapp (2026-08-06) -- bespoke Next.js frontend, not worth
#     hand-maintaining vs off-the-shelf BI.
# Their Container Apps, init jobs, generated KV secrets, shared Container
# Apps Environment, and workload identities were destroyed via module-block
# removal at the time; the module dirs + reporting assets are deleted from
# the repo. Full narrative: git history + TASK_PROGRESS.md.
