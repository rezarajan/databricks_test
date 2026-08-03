# Disaster-recovery import blocks.
#
# CONTEXT: the local backend's terraform.tfstate was deleted and replaced by a
# fresh serial-1 state containing only 13 resources (see the "already-in-state"
# note below). Every other resource this configuration manages already exists
# in Azure/Databricks -- this file imports them so a subsequent `tofu apply`
# only CREATES the genuinely-new visualization-stack resources (Lightdash,
# Briefer, Dashapp + their two new Postgres databases) instead of trying (and
# failing, on name collisions) to recreate the entire platform.
#
# Already in state (do NOT duplicate here):
#   module.identity.azurerm_user_assigned_identity.this["briefer"|"dashapp"|"lightdash"]
#   module.briefer.random_id.* (8 secrets)
#   module.lightdash.random_password.lightdash_secret
#   module.postgres.random_password.admin
#
# Deliberately NOT imported (see report for full reasoning):
#   - random_* / time_sleep.* resources: values are not recoverable from the
#     provider on read, so importing them is not possible/meaningful.
#   - Resources confirmed genuinely absent from Azure/Databricks (verified via
#     `az`/Databricks REST, not assumed): the Lightdash/Briefer/Dashapp runtime
#     resources + their KV secrets, the two new Postgres databases
#     ("lightdash", "briefer"), the identity role assignments for those three
#     UAMIs, databricks_grants.runner_catalog, and databricks_repo.edu.
#
# LANDMINE (flagged, not fixed): module.postgres.random_password.admin is
# ALREADY in state (created fresh, post-loss) with a value that does NOT match
# the real Postgres admin password. Because module.postgres.azurerm_key_vault_secret.admin_password
# is imported below with its REAL current value, the next `tofu plan` will show
# that KV secret wanting to update to the (wrong) regenerated random value --
# i.e. apply would try to ROTATE the live Postgres admin password. Same failure
# mode applies to module.superset.random_password.{admin_password,flask_secret_key}
# (NOT yet in state at all -- see report) feeding the imported
# module.superset.azurerm_key_vault_secret.{admin_password,flask_secret_key}.
# The real current values are retrievable via `az keyvault secret show
# --vault-name kv-edu-dev-eus-01 --name <secret>` for manual reconciliation
# before any apply.

# ---------------------------------------------------------------------------
# Root: databricks_runner.tf (job-runner Entra app/SP + Databricks registration)
# ---------------------------------------------------------------------------
#
# NOTE: Azure AD currently holds THREE apps/SPs named
# "sp-edu-dev-eus-01-databricks-runner" (churn from earlier failed applies).
# Only ONE is wired end-to-end (has a password credential, a Databricks
# account-level SP, and a workspace USER permission assignment) -- that is the
# one imported below. The other two (Entra app ids
# f7d3f31e-3fb9-4d24-bd35-fcf94ed14582 / appId 4bc554a7-745a-4591-8f92-0f518dfbdee7,
# and 92e06346-b758-4524-9d08-dc7260f8061a / appId f9d06caf-b888-4686-8736-d65230b881b8,
# plus their inactive Databricks account SPs 146955586269104 / 147391612674967)
# are orphaned duplicates -- flagged for manual cleanup in the report, not
# touched here.

import {
  to = azuread_application.runner
  id = "/applications/4d14545c-993a-4b62-ab4e-849523680f31" # object id of the wired app (appId 337794cb-6f2e-486c-a7cc-12dab6b92951)
}

import {
  to = azuread_service_principal.runner
  id = "/servicePrincipals/9a09241d-ad6f-4dda-8a7f-22a035e77643"
}

# azuread_application_password.runner: SKIPPED. `tofu plan` confirms this
# resource type does not support import at all ("resource azuread_application_password
# doesn't support import") -- same non-importable class as random_*/time_sleep.
# LANDMINE: `tofu apply` will therefore CREATE A NEW password credential on the
# existing app (the old keyId 8eca5070-bcf6-49c8-ad85-c8bb7e424af6 stays valid
# in Entra unless separately revoked) and overwrite
# azurerm_key_vault_secret.runner_client_secret with that new value. Any CI
# consumer already using the OLD secret value directly (not re-reading from KV)
# would need to pick up the new one.

import {
  to = azurerm_key_vault_secret.runner_client_secret
  id = "https://kv-edu-dev-eus-01.vault.azure.net/secrets/databricks-runner-client-secret/fdc6b285c8204357a68e5b885d7150c1"
}

import {
  to = databricks_service_principal.runner
  id = "148377800050660" # Databricks account-level SP id (active=true, matches appId 337794cb-...)
}

import {
  to = databricks_mws_permission_assignment.runner
  id = "7405615494492878|148377800050660" # <workspace_id>|<principal_id>
}

# databricks_grants.runner_catalog: SKIPPED. Verified via
# GET /api/2.1/unity-catalog/permissions/catalog/lakehouse -- only the
# "account users" grant (owned by module.unity_catalog.databricks_grants.catalog[0]
# below) exists; no grant for the runner SP's client id is present. This
# resource was never successfully applied before the state was lost --
# genuinely new, left for `tofu apply` to create.

# databricks_repo.edu: SKIPPED. Verified via GET /api/2.0/repos -- returns no
# repos. Genuinely new, left for `tofu apply` to create.

# time_sleep.runner_app_replication: SKIPPED per rule (time_sleep resources
# hold no importable remote state -- next apply just re-waits 60s, harmless).

import {
  to = databricks_notebook.cdc_stream
  id = "/Shared/edu/cdc_stream"
}

import {
  to = databricks_job.cdc
  id = "511427796135708"
}

# databricks_connection.sis_postgres_query: MANUAL -- confirmed EXISTS
# (connection_id b2c08776-6a85-4d4e-b138-e3327323e978, name "edu-sis-postgres-query",
# USERNAME_PASSWORD credential type) but CANNOT be imported with this provider
# version (databricks/databricks ~1.55): both the name and the connection_id
# UUID reproducibly hit "The provider returned a resource missing an
# identifier during ImportResourceState ... this is generally a bug in the
# resource implementation for import" -- isolated by bisecting every other
# import block out of the plan (see report). This looks like a provider bug
# specific to POSTGRESQL/USERNAME_PASSWORD connections (the API never returns
# the password back on read, which likely breaks the import path's SetId
# call). Consequence: `tofu apply` will try to CREATE a new connection named
# "edu-sis-postgres-query", which will fail ("already exists") since the real
# one is still there -- this needs either a provider upgrade/patch or a
# human-run `tofu import` (out of scope for this recovery pass, which is
# plan-only) before apply can succeed for this resource and its dependents
# (databricks_pipeline.sis_query_ingestion, databricks_job.sis_query_ingestion_schedule
# -- both DO import cleanly on their own, they just depend on this connection
# existing by name in config).

import {
  to = databricks_pipeline.sis_query_ingestion
  id = "1e38ab12-fcbd-42cd-ae99-8e224adcc508"
}

import {
  to = databricks_job.sis_query_ingestion_schedule
  id = "355794021730821"
}

import {
  to = databricks_notebook.seed_sis
  id = "/Shared/edu/seed_sis"
}

import {
  to = databricks_job.seed
  id = "1009985184296007"
}

import {
  to = databricks_secret_scope.kv
  id = "edu"
}

# databricks_secret import ID format is "<scope-name>|||<key>" (three pipes).
# If this format is wrong, `tofu plan` will surface a clear read error --
# see report if so (would need MANUAL handling).
import {
  to = databricks_secret.pg_admin_password
  id = "edu|||pg-admin-password"
}

# ---------------------------------------------------------------------------
# module.acr
# ---------------------------------------------------------------------------

import {
  to = module.acr.azurerm_container_registry.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.ContainerRegistry/registries/acredudeveus01"
}

import {
  to = module.acr.azurerm_private_endpoint.this[0]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateEndpoints/pe-acredudeveus01"
}

import {
  to = module.acr.module.diagnostics[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.ContainerRegistry/registries/acredudeveus01|diag-acredudeveus01"
}

# ---------------------------------------------------------------------------
# module.briefer -- ALL genuinely new (no cae/ca/caj-*-briefer* resource and no
# briefer-prefixed KV secret exists in Azure/Key Vault; confirmed via
# az-resources.json and `az keyvault secret list`). Left unimported for
# `tofu apply` to create.
# ---------------------------------------------------------------------------
# module.briefer.azurerm_container_app.app
# module.briefer.azurerm_container_app.jupyter
# module.briefer.azurerm_container_app_environment.this
# module.briefer.azurerm_container_app_job.migrate
# module.briefer.azurerm_key_vault_secret.generated["ai-basic-auth-password"]
# module.briefer.azurerm_key_vault_secret.generated["ai-basic-auth-username"]
# module.briefer.azurerm_key_vault_secret.generated["auth-jwt-secret"]
# module.briefer.azurerm_key_vault_secret.generated["datasources-encryption-key"]
# module.briefer.azurerm_key_vault_secret.generated["env-vars-encryption-key"]
# module.briefer.azurerm_key_vault_secret.generated["jupyter-token"]
# module.briefer.azurerm_key_vault_secret.generated["login-jwt-secret"]
# module.briefer.azurerm_key_vault_secret.generated["workspace-secrets-enc-key"]
# module.briefer.azurerm_key_vault_secret.postgres_password_copy
# module.briefer.azurerm_key_vault_secret.postgres_prisma_url

# ---------------------------------------------------------------------------
# module.dashapp -- genuinely new (no ca-*-dashapp Container App exists).
# ---------------------------------------------------------------------------
# module.dashapp.azurerm_container_app.dashapp

# ---------------------------------------------------------------------------
# module.databricks_sql
# ---------------------------------------------------------------------------

import {
  to = module.databricks_sql.databricks_sql_endpoint.this
  id = "e62e2fe023b9a49b" # warehouse named "dbsql-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.databricks_workspace
# ---------------------------------------------------------------------------

import {
  to = module.databricks_workspace.azurerm_databricks_workspace.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Databricks/workspaces/dbw-edu-dev-eus-01"
}

import {
  to = module.databricks_workspace.module.diagnostics[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Databricks/workspaces/dbw-edu-dev-eus-01|diag-dbw-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.identity -- role assignments 0-7 are the pre-existing storage/
# superset/delegator grants (confirmed present in az-roles.json); 8-13 are the
# lightdash/briefer/dashapp AcrPull+KV-Secrets-User grants, confirmed ABSENT
# from az-roles.json (their identities exist, but no role assignment for them
# does) -- genuinely new, left for `tofu apply`. Index math: storage
# containers (bronze, dq-quality, gold, silver, uc-metastore) = 0-4, superset
# AcrPull/KV = 5-6, storage delegator = 7, lightdash AcrPull/KV = 8-9, briefer
# AcrPull/KV = 10-11, dashapp AcrPull/KV = 12-13.
# ---------------------------------------------------------------------------

import {
  to = module.identity.azurerm_role_assignment.this["0"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/bronze/providers/Microsoft.Authorization/roleAssignments/13bfc07f-035c-e658-fca8-1d676d776914"
}

import {
  to = module.identity.azurerm_role_assignment.this["1"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/dq-quality/providers/Microsoft.Authorization/roleAssignments/5fe6add3-3224-2dc7-f339-d9d27db41b67"
}

import {
  to = module.identity.azurerm_role_assignment.this["2"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/gold/providers/Microsoft.Authorization/roleAssignments/5424a970-002e-bda5-036a-e58db67f9f9e"
}

import {
  to = module.identity.azurerm_role_assignment.this["3"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/silver/providers/Microsoft.Authorization/roleAssignments/d1faa5ee-f880-ac1d-6b97-5e76b40e344f"
}

import {
  to = module.identity.azurerm_role_assignment.this["4"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/uc-metastore/providers/Microsoft.Authorization/roleAssignments/9251f29b-5020-fc83-136e-c792496a77ca"
}

import {
  to = module.identity.azurerm_role_assignment.this["5"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.ContainerRegistry/registries/acredudeveus01/providers/Microsoft.Authorization/roleAssignments/9c4ac04e-54e3-b6e6-7b4f-c75a59d4aac6"
}

import {
  to = module.identity.azurerm_role_assignment.this["6"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.KeyVault/vaults/kv-edu-dev-eus-01/providers/Microsoft.Authorization/roleAssignments/3dcfa49f-1b59-3e8a-e79b-f8617390d8ea"
}

import {
  to = module.identity.azurerm_role_assignment.this["7"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/providers/Microsoft.Authorization/roleAssignments/adc6a735-a156-4c10-a13f-68eea72dff11"
}

# module.identity.azurerm_role_assignment.this["8"]  -- lightdash AcrPull  (new)
# module.identity.azurerm_role_assignment.this["9"]  -- lightdash KV Secrets User (new)
# module.identity.azurerm_role_assignment.this["10"] -- briefer AcrPull (new)
# module.identity.azurerm_role_assignment.this["11"] -- briefer KV Secrets User (new)
# module.identity.azurerm_role_assignment.this["12"] -- dashapp AcrPull (new)
# module.identity.azurerm_role_assignment.this["13"] -- dashapp KV Secrets User (new)

import {
  to = module.identity.azurerm_user_assigned_identity.this["superset"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-edu-dev-eus-01-superset"
}

# ---------------------------------------------------------------------------
# module.key_vault
# ---------------------------------------------------------------------------

import {
  to = module.key_vault.azurerm_key_vault.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.KeyVault/vaults/kv-edu-dev-eus-01"
}

import {
  to = module.key_vault.azurerm_private_endpoint.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateEndpoints/pe-kv-edu-dev-eus-01"
}

import {
  to = module.key_vault.azurerm_role_assignment.administrators["b6a74db3-d833-4122-91e7-306278ebfdde"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.KeyVault/vaults/kv-edu-dev-eus-01/providers/Microsoft.Authorization/roleAssignments/b069f2d9-da60-dc2e-da5f-1fd484421501"
}

import {
  to = module.key_vault.module.diagnostics[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.KeyVault/vaults/kv-edu-dev-eus-01|diag-kv-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.lightdash -- ALL genuinely new (no cae/ca-*-lightdash resource and no
# lightdash-secret KV secret exists). Left unimported.
# ---------------------------------------------------------------------------
# module.lightdash.azurerm_container_app.lightdash
# module.lightdash.azurerm_container_app_environment.this
# module.lightdash.azurerm_key_vault_secret.lightdash_secret

# ---------------------------------------------------------------------------
# module.log_analytics
# ---------------------------------------------------------------------------

import {
  to = module.log_analytics.azurerm_log_analytics_workspace.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.OperationalInsights/workspaces/log-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.network
# ---------------------------------------------------------------------------

import {
  to = module.network.azurerm_virtual_network.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01"
}

import {
  to = module.network.azurerm_network_security_group.databricks_host
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/networkSecurityGroups/nsg-edu-dev-eus-01-dbx-host"
}

import {
  to = module.network.azurerm_network_security_group.databricks_container
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/networkSecurityGroups/nsg-edu-dev-eus-01-dbx-ctr"
}

import {
  to = module.network.azurerm_network_security_group.private_endpoints
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/networkSecurityGroups/nsg-edu-dev-eus-01-pe"
}

import {
  to = module.network.azurerm_network_security_group.apps
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/networkSecurityGroups/nsg-edu-dev-eus-01-apps"
}

import {
  to = module.network.azurerm_subnet.databricks_host
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-dbx-host"
}

import {
  to = module.network.azurerm_subnet.databricks_container
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-dbx-ctr"
}

import {
  to = module.network.azurerm_subnet.private_endpoints
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-pe"
}

import {
  to = module.network.azurerm_subnet.apps
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-apps"
}

# azurerm_subnet_network_security_group_association's import ID is the
# SUBNET's own resource ID (the association has no separate ARM object).
import {
  to = module.network.azurerm_subnet_network_security_group_association.databricks_host
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-dbx-host"
}

import {
  to = module.network.azurerm_subnet_network_security_group_association.databricks_container
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-dbx-ctr"
}

import {
  to = module.network.azurerm_subnet_network_security_group_association.private_endpoints
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-pe"
}

import {
  to = module.network.azurerm_subnet_network_security_group_association.apps
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01/subnets/snet-edu-dev-eus-01-apps"
}

import {
  to = module.network.azurerm_private_dns_zone.this["acr"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.azurecr.io"
}

import {
  to = module.network.azurerm_private_dns_zone.this["adls_blob"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
}

import {
  to = module.network.azurerm_private_dns_zone.this["adls_dfs"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.dfs.core.windows.net"
}

import {
  to = module.network.azurerm_private_dns_zone.this["keyvault"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.vaultcore.azure.net"
}

import {
  to = module.network.azurerm_private_dns_zone.this["postgres"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
}

import {
  to = module.network.azurerm_private_dns_zone.this["redis"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.redis.cache.windows.net"
}

import {
  to = module.network.azurerm_private_dns_zone_virtual_network_link.this["acr"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.azurecr.io/virtualNetworkLinks/link-acr"
}

import {
  to = module.network.azurerm_private_dns_zone_virtual_network_link.this["adls_blob"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net/virtualNetworkLinks/link-adls_blob"
}

import {
  to = module.network.azurerm_private_dns_zone_virtual_network_link.this["adls_dfs"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.dfs.core.windows.net/virtualNetworkLinks/link-adls_dfs"
}

import {
  to = module.network.azurerm_private_dns_zone_virtual_network_link.this["keyvault"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.vaultcore.azure.net/virtualNetworkLinks/link-keyvault"
}

import {
  to = module.network.azurerm_private_dns_zone_virtual_network_link.this["postgres"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com/virtualNetworkLinks/link-postgres"
}

import {
  to = module.network.azurerm_private_dns_zone_virtual_network_link.this["redis"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateDnsZones/privatelink.redis.cache.windows.net/virtualNetworkLinks/link-redis"
}

import {
  to = module.network.module.diagnostics_vnet[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01|diag-vnet-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.postgres
#
# LANDMINE: azurerm_key_vault_secret.admin_password's value comes from
# random_password.admin, which IS in state but with a fresh (post-loss)
# regenerated value that does NOT match the real administrator password on
# the live server. Importing the KV secret below brings in the REAL value;
# the next `tofu plan` will show it wanting to change back to the mismatched
# regenerated one. See file header + report.
# ---------------------------------------------------------------------------

import {
  to = module.postgres.azurerm_postgresql_flexible_server.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01"
}

import {
  to = module.postgres.azurerm_postgresql_flexible_server_configuration.wal_level[0]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01/configurations/wal_level"
}

import {
  to = module.postgres.azurerm_postgresql_flexible_server_configuration.max_worker_processes[0]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01/configurations/max_worker_processes"
}

import {
  to = module.postgres.azurerm_postgresql_flexible_server_configuration.azure_extensions[0]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01/configurations/azure.extensions"
}

import {
  to = module.postgres.azurerm_postgresql_flexible_server_firewall_rule.azure_services[0]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01/firewallRules/allow-azure-services"
}

import {
  to = module.postgres.azurerm_postgresql_flexible_server_database.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01/databases/superset"
}

import {
  to = module.postgres.azurerm_postgresql_flexible_server_database.extra["sis"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01/databases/sis"
}

# module.postgres.azurerm_postgresql_flexible_server_database.extra["lightdash"] -- NEW (confirmed absent via `az postgres flexible-server db list`)
# module.postgres.azurerm_postgresql_flexible_server_database.extra["briefer"]   -- NEW (confirmed absent)

import {
  to = module.postgres.azurerm_private_endpoint.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateEndpoints/pe-psql-edu-dev-eus-01"
}

import {
  to = module.postgres.azurerm_key_vault_secret.admin_password
  id = "https://kv-edu-dev-eus-01.vault.azure.net/secrets/psql-edu-dev-eus-01-admin-password/77227c0e533c4c3b93605bb404dde00a"
}

import {
  to = module.postgres.module.diagnostics[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.DBforPostgreSQL/flexibleServers/psql-edu-dev-eus-01|diag-psql-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.redis
# ---------------------------------------------------------------------------

import {
  to = module.redis.azurerm_redis_cache.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Cache/redis/redis-edu-dev-eus-01"
}

import {
  to = module.redis.azurerm_private_endpoint.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateEndpoints/pe-redis-edu-dev-eus-01"
}

import {
  to = module.redis.module.diagnostics[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Cache/redis/redis-edu-dev-eus-01|diag-redis-edu-dev-eus-01"
}

# ---------------------------------------------------------------------------
# module.storage
# ---------------------------------------------------------------------------

import {
  to = module.storage.azurerm_storage_account.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01"
}

import {
  to = module.storage.azurerm_storage_container.this["bronze"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/bronze"
}

import {
  to = module.storage.azurerm_storage_container.this["silver"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/silver"
}

import {
  to = module.storage.azurerm_storage_container.this["gold"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/gold"
}

import {
  to = module.storage.azurerm_storage_container.this["dq-quality"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/dq-quality"
}

import {
  to = module.storage.azurerm_storage_container.this["uc-metastore"]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default/containers/uc-metastore"
}

import {
  to = module.storage.azurerm_storage_management_policy.this[0]
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/managementPolicies/default"
}

import {
  to = module.storage.azurerm_private_endpoint.dfs
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateEndpoints/pe-stedudeveus01-dfs"
}

import {
  to = module.storage.azurerm_private_endpoint.blob
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/privateEndpoints/pe-stedudeveus01-blob"
}

import {
  to = module.storage.module.diagnostics_blob[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Storage/storageAccounts/stedudeveus01/blobServices/default|diag-stedudeveus01-blob"
}

# ---------------------------------------------------------------------------
# module.superset
#
# LANDMINE: module.superset.random_password.{admin_password,flask_secret_key}
# are NOT in the recovered state at all (fully absent -- unlike postgres's,
# whose random_password at least exists in state). The Container App,
# Container App Job, Container Apps Environment, and both KV secrets below
# ALREADY EXIST (confirmed in az-resources.json), created by an earlier,
# now-lost apply. Importing the KV secrets brings in their REAL current
# values; `tofu apply` will regenerate BOTH random_password values fresh and
# try to overwrite ca-edu-dev-eus-01-superset-secret-key (Flask SECRET_KEY --
# rotating this invalidates all live sessions) and
# ca-edu-dev-eus-01-superset-admin-password (only consumed by the init job,
# lower risk) with values that don't match what's actually running. Real
# values are retrievable via `az keyvault secret show` for reconciliation.
# ---------------------------------------------------------------------------

import {
  to = module.superset.azurerm_container_app_environment.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.App/managedEnvironments/cae-edu-dev-eus-01"
}

import {
  to = module.superset.azurerm_container_app.superset
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.App/containerApps/ca-edu-dev-eus-01-superset"
}

import {
  to = module.superset.azurerm_container_app_job.init
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.App/jobs/caj-edu-dev-eus-01-superset-init"
}

import {
  to = module.superset.azurerm_key_vault_secret.flask_secret_key
  id = "https://kv-edu-dev-eus-01.vault.azure.net/secrets/ca-edu-dev-eus-01-superset-secret-key/959db48bcbc74fcdb031d78a7d0e9d0f"
}

import {
  to = module.superset.azurerm_key_vault_secret.admin_password
  id = "https://kv-edu-dev-eus-01.vault.azure.net/secrets/ca-edu-dev-eus-01-superset-admin-password/3ff6b0e34b094161ae56d6e18f982634"
}

# module.superset.random_password.admin_password  -- not importable (see landmine note above)
# module.superset.random_password.flask_secret_key -- not importable (see landmine note above)

# ---------------------------------------------------------------------------
# module.unity_catalog
# ---------------------------------------------------------------------------

import {
  to = module.unity_catalog.azurerm_databricks_access_connector.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Databricks/accessConnectors/dbac-edu-dev-eus-01"
}

import {
  to = module.unity_catalog.databricks_metastore_assignment.this
  id = "7405615494492878|50c1377c-1254-4e3b-b7c4-62b5f6966926" # <workspace_id>|<metastore_id>
}

import {
  to = module.unity_catalog.databricks_storage_credential.this
  id = "dbac-edu-dev-eus-01-cred"
}

import {
  to = module.unity_catalog.databricks_external_location.this["bronze"]
  id = "bronze"
}

import {
  to = module.unity_catalog.databricks_external_location.this["silver"]
  id = "silver"
}

import {
  to = module.unity_catalog.databricks_external_location.this["gold"]
  id = "gold"
}

import {
  to = module.unity_catalog.databricks_external_location.this["dq-quality"]
  id = "dq-quality"
}

import {
  to = module.unity_catalog.databricks_external_location.this["uc-metastore"]
  id = "uc-metastore"
}

import {
  to = module.unity_catalog.databricks_catalog.this
  id = "lakehouse"
}

import {
  to = module.unity_catalog.databricks_schema.this["bronze"]
  id = "lakehouse.bronze"
}

import {
  to = module.unity_catalog.databricks_schema.this["bronze_current"]
  id = "lakehouse.bronze_current"
}

import {
  to = module.unity_catalog.databricks_schema.this["silver"]
  id = "lakehouse.silver"
}

import {
  to = module.unity_catalog.databricks_schema.this["gold"]
  id = "lakehouse.gold"
}

import {
  to = module.unity_catalog.databricks_schema.this["dq"]
  id = "lakehouse.dq"
}

import {
  to = module.unity_catalog.databricks_default_namespace_setting.this[0]
  id = "default"
}

import {
  to = module.unity_catalog.databricks_grants.catalog[0]
  id = "catalog/lakehouse"
}

# Orphan recovery (2026-08-03): the dashapp Container App shell was created by
# the first failed apply (its revision failed on the secret fetch) but never
# entered state. Import it so the apply updates it to a working revision
# (Superset identity + correct image) instead of erroring "already exists".
import {
  to = module.dashapp.azurerm_container_app.dashapp
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.App/containerApps/ca-edu-dev-eus-01-dashapp"
}
