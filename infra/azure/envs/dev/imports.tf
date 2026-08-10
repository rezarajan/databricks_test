# Disaster-recovery import blocks.
#
# CONTEXT (historical, 2026-08-03): the local backend's terraform.tfstate was
# deleted and replaced by a fresh serial-1 state; this file imported every
# already-existing Azure/Databricks resource so a subsequent `tofu apply`
# would only CREATE genuinely-new resources instead of failing on name
# collisions. Import blocks for resources belonging to modules retired since
# then (postgres, superset, lightdash, briefer, dashapp, acr, the "edu"
# Databricks secret scope) have been pruned below -- those addresses no
# longer exist in this configuration, and a stale import block targeting a
# nonexistent config address fails `tofu validate`/`plan`. Git history
# (pre-2026-08-10) has the full original notes if reconstructing this DR
# event is ever needed.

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

# databricks_connection.sis_postgres_query / databricks_secret_scope.kv /
# databricks_secret.pg_admin_password / module.acr.* / module.briefer.* /
# module.dashapp.* import notes REMOVED (Lakebase migration + prior
# retirement sweeps): the Lakeflow query-based Postgres connector, the "edu"
# Databricks secret scope (held the retired Postgres admin password), ACR,
# Briefer, and dashapp are all gone from the configuration — none of their
# resource addresses exist anymore, so import blocks/notes for them would
# reference addresses absent from config. See git history (pre-2026-08-10)
# for the full prior notes if reconstructing this DR event is ever needed.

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
# module.identity -- role assignments 0-4 are the pre-existing storage
# container grants (confirmed present in az-roles.json) and stay at the same
# indices post-cleanup. The former indices 5-7 (superset AcrPull/KV +
# storage delegator) and the never-applied 8-13 (lightdash/briefer/dashapp
# AcrPull+KV-Secrets-User grants) are ALL gone from config now — superset's
# grants are retired, and the delegator grant (still live/needed) shifted
# down to index 5 as a result. No import block is added for the delegator at
# its new index 5: it's already in state at the OLD address (index 7), and
# `tofu apply` will destroy-then-recreate it under the new address (see the
# migration report's destroy-plan section) rather than needing a fresh
# import. The "superset" user-assigned identity itself (module.identity's
# `identities` map) is also gone -- no live workload references it anymore.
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

# Former this["5"] (ACR/superset AcrPull), this["6"] (KeyVault/superset KV
# Secrets User), this["7"] (storage account/delegator, OLD address) import
# blocks REMOVED -- none of those addresses exist in config anymore (see the
# module.identity comment above). The delegator grant is still live at the
# old address; it will be destroyed there and recreated at the new address
# this["5"] by the next apply, not imported.
#
# The "superset" user-assigned identity import block (former
# module.identity.azurerm_user_assigned_identity.this["superset"]) is
# REMOVED too -- `identities = {}` now, so that address no longer exists in
# config. The real Azure UAI (id-edu-dev-eus-01-superset) will be destroyed
# on the next apply.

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

# module.lightdash notes REMOVED -- the module is retired (Lakebase
# migration sweep); no module.lightdash.* address exists in config anymore.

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
  to = module.network.module.diagnostics_vnet[0].azurerm_monitor_diagnostic_setting.this
  id = "/subscriptions/6140888a-8a0b-4efe-8d2f-eb228dbb6027/resourceGroups/Databricks/providers/Microsoft.Network/virtualNetworks/vnet-edu-dev-eus-01|diag-vnet-edu-dev-eus-01"
}

# module.postgres import blocks REMOVED -- the Azure Postgres Flexible
# Server module is retired (replaced by Lakebase, lakebase.tf); no
# module.postgres.* address exists in config anymore.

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

# module.superset notes REMOVED -- Superset is retired; no module.superset.*
# address exists in config anymore.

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

# this["bronze"] / this["bronze_current"] import blocks REMOVED -- both
# schemas are trimmed from var.uc_schemas' default (Lakebase migration:
# `bronze_lb`/`bronze_adm` are the live CDF destinations now). Those two
# addresses no longer exist in config; the next apply DESTROYS the two
# now-empty legacy schemas in Unity Catalog (see the migration report).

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
