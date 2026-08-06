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

module "acr" {
  source = "../../modules/acr"

  name                = module.naming.names["acr"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  sku                         = var.acr_sku
  enable_private_endpoint     = var.acr_enable_private_endpoint
  bootstrap_public_access     = var.acr_bootstrap_open
  subnet_id_private_endpoints = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_acr     = module.network.private_dns_zone_ids["acr"]
  log_analytics_workspace_id  = module.log_analytics.id
  enable_diagnostics          = true
}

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

module "postgres" {
  source = "../../modules/postgres-flexible"

  name                = module.naming.names["postgres"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  subnet_id_private_endpoints  = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_postgres = module.network.private_dns_zone_ids["postgres"]
  key_vault_id                 = module.key_vault.id

  sku_name = var.postgres_sku_name
  # "sis" = the CDC source database (unrelated to app metadata below).
  # "lightdash" = Lightdash's own app-metadata database, "briefer" = Briefer's
  # -- both UI tools reuse this SAME flexible server instead of standing up a
  # second one; see infra/azure/modules/lightdash-runtime/README.md and
  # infra/azure/modules/briefer-runtime/README.md for the tradeoff/production
  # note. Same administrator_login/password as the "superset" database
  # (server-wide credential); each app gets its own KV-referenced secret for
  # its database exactly like Superset does.
  extra_databases            = ["sis", "lightdash", "briefer"]
  enable_logical_replication = true
  bootstrap_public_access    = var.postgres_bootstrap_open
  log_analytics_workspace_id = module.log_analytics.id
  enable_diagnostics         = true
  # Briefer's own `add_embedding_to_datasource_schema_table` Prisma migration
  # runs `CREATE EXTENSION IF NOT EXISTS vector;` -- Azure Postgres Flexible
  # Server requires the extension allow-listed server-wide first. Additive/
  # harmless to other databases on this server (Superset, sis, lightdash)
  # that don't use it. The rest are for Lightdash's knex migrations, which
  # CREATE EXTENSION one at a time (uuid_generate_v4 defaults, citext email
  # columns, ltree space hierarchies) -- PGCRYPTO/PG_TRGM included up front so
  # a later migration doesn't fail the whole boot again (allow-listing is
  # permission only; nothing is installed until a migration asks).
  azure_extensions = ["VECTOR", "UUID-OSSP", "CITEXT", "LTREE", "PGCRYPTO", "PG_TRGM"]
}

module "redis" {
  source = "../../modules/redis"

  name                = module.naming.names["redis"]
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  subnet_id_private_endpoints = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_redis   = module.network.private_dns_zone_ids["redis"]

  sku_name                   = var.redis_sku_name
  capacity                   = var.redis_capacity
  log_analytics_workspace_id = module.log_analytics.id
  enable_diagnostics         = true
}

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
  # scoped to each individual container (not the whole storage account); the
  # Superset workload identity gets only AcrPull + Key Vault Secrets User.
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
  # it occupies a new trailing for_each index instead of being inserted mid-list.
  # The identity module keys role assignments by list position (idx => ra), so
  # inserting an element mid-list would renumber every following assignment and
  # force a destroy/recreate of the Superset grants on the next apply. Appending
  # keeps the existing container (0-4) and Superset (5-6) keys stable; the
  # delegator simply takes index 7.
  storage_delegator_role_assignment = [
    {
      principal_id         = module.unity_catalog.access_connector_principal_id
      role_definition_name = "Storage Blob Delegator"
      scope                = module.storage.id
    }
  ]

  superset_role_assignments = [
    {
      principal_key        = "superset"
      role_definition_name = "AcrPull"
      scope                = module.acr.id
    },
    {
      principal_key        = "superset"
      role_definition_name = "Key Vault Secrets User"
      scope                = module.key_vault.id
    },
  ]

  # Stream C (Lightdash): same two grants as Superset (ACR pull for the
  # pinned lightdash/lightdash image, KV Secrets User for LIGHTDASH_SECRET +
  # its Postgres password reference). Kept in its OWN local, appended AFTER
  # the delegator below -- NOT inserted before it -- so it takes brand-new
  # trailing indices and does not renumber/disturb any existing assignment
  # (containers 0-4, Superset 5-6, delegator 7 all stay exactly where they
  # are). See the big comment on `storage_delegator_role_assignment` for why
  # index stability matters here (avoids destroy/recreate of live,
  # already-applied grants on the next apply).
  lightdash_role_assignments = [
    {
      principal_key        = "lightdash"
      role_definition_name = "AcrPull"
      scope                = module.acr.id
    },
    {
      principal_key        = "lightdash"
      role_definition_name = "Key Vault Secrets User"
      scope                = module.key_vault.id
    },
  ]

  # Stream D -- Briefer. Same least-privilege shape as Superset's. Appended
  # AFTER the delegator (same index-stability rationale as lightdash above).
  briefer_role_assignments = [
    {
      principal_key        = "briefer"
      role_definition_name = "AcrPull"
      scope                = module.acr.id
    },
    {
      principal_key        = "briefer"
      role_definition_name = "Key Vault Secrets User"
      scope                = module.key_vault.id
    },
  ]

  # Stream E: dashapp (reporting/dashapp/). Same least-privilege shape as
  # Superset's. Appended AFTER the delegator (same index-stability rationale
  # as lightdash/briefer above).
  dashapp_role_assignments = [
    {
      principal_key        = "dashapp"
      role_definition_name = "AcrPull"
      scope                = module.acr.id
    },
    {
      principal_key        = "dashapp"
      role_definition_name = "Key Vault Secrets User"
      scope                = module.key_vault.id
    },
  ]
}

module "identity" {
  source = "../../modules/identity"

  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  identities = {
    superset  = module.naming.names["identity_superset"]
    lightdash = module.naming.names["identity_lightdash"]
    briefer   = module.naming.names["identity_briefer"]
    dashapp   = module.naming.names["identity_dashapp"]
  }

  # Order matters: the identity module keys assignments by list index, so the
  # delegator MUST stay last among the PRE-EXISTING groups to keep those keys
  # (containers 0-4, Superset 5-6, delegator 7) stable. Every new UI-tool
  # group (lightdash, briefer, dashapp) is appended AFTER the delegator so
  # each only ever takes new trailing indices and never renumbers an
  # existing, already-applied grant.
  # NOTE (2026-08-03): the lightdash/briefer/dashapp role assignments are
  # dropped — the deploying operator has Contributor + Key Vault Administrator
  # but NOT User Access Administrator, so Microsoft.Authorization/roleAssignments/write
  # 403s. Instead the three viz apps RUN AS the existing Superset user-assigned
  # identity (module.identity.identity_ids["superset"]), which already holds
  # AcrPull + Key Vault Secrets User. The (now unused) lightdash/briefer/dashapp
  # identities are left in the map to avoid a destroy; re-enable per-app
  # least-privilege identities + these grants once an operator with UAA runs it.
  role_assignments = concat(
    local.storage_role_assignments,
    local.superset_role_assignments,
    local.storage_delegator_role_assignment,
  )
}

# Databricks personal access token for Superset's SQL warehouse connection
# (reporting/superset/assets/databases/lakehouse.databricks.yaml), minted
# out-of-band (az databricks token/create, an AAD-token-authenticated REST
# call -- not a Terraform-managed resource, since Terraform has no databricks
# PAT resource that doesn't require a human/service-principal AAD identity to
# already be configured) and stored in Key Vault. Mirrors secret_scope.tf's
# data.azurerm_key_vault_secret.pg_admin pattern for "read a KV secret
# created out-of-band, hand it to a resource that needs it."
#
# DEMO SHORTCUT: this is a 90-day PAT tied to a human AAD identity. Production
# should use Databricks OAuth M2M (client-credentials grant) against the
# runner service principal instead of a long-lived personal access token.
data "azurerm_key_vault_secret" "databricks_pat" {
  name         = "databricks-superset-pat"
  key_vault_id = module.key_vault.id
}

module "superset" {
  source = "../../modules/superset-runtime"

  name_environment = module.naming.names["container_apps_env"]
  name_app         = module.naming.names["superset_app"]
  name_init_job    = module.naming.names["superset_init_job"]

  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  subnet_id_apps             = module.network.subnet_ids["apps"]
  log_analytics_workspace_id = module.log_analytics.id
  ingress_external           = var.superset_ingress_external

  image            = "${module.acr.login_server}/${var.superset_image_repository}:${var.superset_image_tag}"
  acr_login_server = module.acr.login_server

  user_assigned_identity_id = module.identity.identity_ids["superset"]
  key_vault_id              = module.key_vault.id

  postgres_host               = module.postgres.server_fqdn
  postgres_db                 = module.postgres.database_name
  postgres_user               = module.postgres.administrator_login
  postgres_password_secret_id = module.postgres.admin_password_secret_id

  redis_host = module.redis.hostname
  redis_port = module.redis.ssl_port

  min_replicas = var.superset_min_replicas
  max_replicas = var.superset_max_replicas

  # Databricks SQL warehouse connection for the reporting/superset
  # "databricks" asset variant (SUPERSET_DB_VARIANT=databricks). Sourced from
  # module outputs rather than hardcoded strings: workspace_url is the exact
  # host the databricks provider itself uses; odbc_params carries the
  # warehouse's own http_path (avoids re-deriving it from the endpoint ID).
  databricks_token_secret_id = data.azurerm_key_vault_secret.databricks_pat.id
  databricks_host            = module.databricks_workspace.workspace_url
  databricks_http_path       = module.databricks_sql.odbc_params[0].path
  # databricks_catalog / databricks_schema left at module defaults ("lakehouse" / "gold").
}

# Stream C -- Lightdash (dbt-native semantic-layer BI), self-hosted on its own
# Container App. See infra/azure/modules/lightdash-runtime/README.md for the
# full design (no init job needed, reused Postgres, no Databricks env vars on
# the running container -- the warehouse connection is set at deploy time via
# reporting/lightdash/scripts/set_warehouse_connection.sh using a KV-stored
# PAT, PRODUCTION note: OAuth M2M via the runner SP in databricks_runner.tf).
module "lightdash" {
  source = "../../modules/lightdash-runtime"

  name_environment = module.naming.names["lightdash_environment"]
  name_app         = module.naming.names["lightdash_app"]

  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  # Reuse the shared Container App Environment (Azure allows only one env per
  # subnet; a dedicated env on the same `apps` subnet 400s ManagedEnvironmentSubnetInUse).
  container_app_environment_id             = module.superset.environment_id
  container_app_environment_default_domain = module.superset.environment_default_domain
  ingress_external                         = var.lightdash_ingress_external

  image            = "${module.acr.login_server}/${var.lightdash_image_repository}:${var.lightdash_image_tag}"
  minio_image      = "${module.acr.login_server}/${var.lightdash_minio_image_repository}:${var.lightdash_minio_image_tag}"
  mc_image         = "${module.acr.login_server}/${var.lightdash_mc_image_repository}:${var.lightdash_mc_image_tag}"
  acr_login_server = module.acr.login_server

  user_assigned_identity_id = module.identity.identity_ids["superset"] # shared identity (operator lacks UAA; see module.identity note)
  key_vault_id              = module.key_vault.id

  # Reuses the Postgres Flexible Server's "lightdash" extra database (added
  # above) rather than a second server -- see the module README.
  postgres_host               = module.postgres.server_fqdn
  postgres_db                 = "lightdash"
  postgres_user               = module.postgres.administrator_login
  postgres_password_secret_id = module.postgres.admin_password_secret_id

  min_replicas = var.lightdash_min_replicas
  max_replicas = var.lightdash_max_replicas
}

# Stream D -- Briefer (docs/plans/phase-next.md). Own Databricks PAT (not
# shared with Superset's) so each UI's credential can be rotated/revoked
# independently -- same out-of-band-minted, KV-stored, DEMO-shortcut pattern
# as data.azurerm_key_vault_secret.databricks_pat above. Consumed by
# edu_lakehouse.py inside the Briefer jupyter runtime, not by the app tier
# (Python blocks execute in jupyter, not api/web).
data "azurerm_key_vault_secret" "databricks_briefer_pat" {
  name         = "databricks-briefer-pat"
  key_vault_id = module.key_vault.id
}

module "briefer" {
  source = "../../modules/briefer-runtime"

  name_environment = module.naming.names["briefer_container_apps_env"]
  name_app         = module.naming.names["briefer_app"]
  name_jupyter_app = module.naming.names["briefer_jupyter_app"]
  name_migrate_job = module.naming.names["briefer_migrate_job"]

  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  # Reuse the shared Container App Environment (one env per subnet — see lightdash).
  container_app_environment_id = module.superset.environment_id
  ingress_external             = var.briefer_ingress_external

  acr_login_server = module.acr.login_server
  image_web        = "${module.acr.login_server}/${var.briefer_image_repository_prefix}-web:${var.briefer_image_tag}"
  image_api        = "${module.acr.login_server}/${var.briefer_image_repository_prefix}-api:${var.briefer_image_tag}"
  image_ai         = "${module.acr.login_server}/${var.briefer_image_repository_prefix}-ai:${var.briefer_image_tag}"
  image_jupyter    = "${module.acr.login_server}/${var.briefer_image_repository_prefix}-jupyter:${var.briefer_jupyter_image_tag}"

  user_assigned_identity_id = module.identity.identity_ids["superset"] # shared identity (operator lacks UAA; see module.identity note)
  key_vault_id              = module.key_vault.id

  postgres_host               = module.postgres.server_fqdn
  postgres_db                 = "briefer"
  postgres_user               = module.postgres.administrator_login
  postgres_password_secret_id = module.postgres.admin_password_secret_id

  app_min_replicas     = var.briefer_min_replicas
  app_max_replicas     = var.briefer_max_replicas
  jupyter_min_replicas = var.briefer_jupyter_replicas
  jupyter_max_replicas = var.briefer_jupyter_replicas

  # Databricks SQL warehouse connection, wired onto the jupyter runtime (see
  # module README "api <-> jupyter"). Same workspace/warehouse Superset uses.
  databricks_token_secret_id = data.azurerm_key_vault_secret.databricks_briefer_pat.id
  databricks_host            = module.databricks_workspace.workspace_url
  databricks_http_path       = module.databricks_sql.odbc_params[0].path
  # databricks_catalog left at module default ("lakehouse").
}

# Stream E: bespoke Next.js/Tailwind/DaisyUI dashboard (reporting/dashapp/).
# Deploys onto the SAME Consumption Container Apps Environment Superset
# already stands up (module.superset.environment_id) as its own Container
# App -- distinct name, identity, image, and scale policy, no second
# environment. Talks to Databricks over the REST Statement Execution API
# (host + warehouse_id only, no http_path/ODBC) with a KV-backed token that
# never leaves the server -- see infra/azure/modules/dashapp-runtime/README.md.
module "dashapp" {
  source = "../../modules/dashapp-runtime"

  name_app = module.naming.names["dashapp_app"]

  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = module.naming.tags

  container_app_environment_id = module.superset.environment_id

  image            = "${module.acr.login_server}/${var.dashapp_image_repository}:${var.dashapp_image_tag}"
  acr_login_server = module.acr.login_server

  user_assigned_identity_id = module.identity.identity_ids["superset"] # shared identity: operator lacks UAA to grant a dedicated one (see module.identity note)
  key_vault_id              = module.key_vault.id

  databricks_host         = module.databricks_workspace.workspace_url
  databricks_warehouse_id = module.databricks_sql.id
  # databricks_catalog / *_schema left at module defaults ("lakehouse" / "gold" / "dq").

  # DEMO SHORTCUT: reuses the same out-of-band PAT Superset uses (see the
  # data source above). PRODUCTION: OAuth M2M against the runner SP --
  # tracked in the module README, not wired here.
  databricks_token_secret_id = data.azurerm_key_vault_secret.databricks_pat.id

  min_replicas     = var.dashapp_min_replicas
  max_replicas     = var.dashapp_max_replicas
  ingress_external = var.dashapp_ingress_external
}
