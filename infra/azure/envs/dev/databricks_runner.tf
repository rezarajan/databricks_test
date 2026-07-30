# Phase 2 — job-runner service principal + Entra-federated Git access, fully as
# code (no PAT, no UI). See docs/azure-demo-plan.md. Two applies:
#   apply 1: create the identity/access below; then
#   apply 2: feed outputs runner_client_id/secret back as tfvars and create the
#            SP's Git credential + Git folder (gated on runner_client_secret).
# The split exists because a provider block can't reference a resource output.

# --- Apply 1: identity & access ------------------------------------------------

resource "azuread_application" "runner" {
  display_name = "sp-${module.naming.prefix}-databricks-runner"
}

# Azure AD is eventually consistent: a freshly-created app isn't immediately
# visible to the service-principal / password create calls, surfacing as a
# transient 403. Wait for replication before creating dependents.
resource "time_sleep" "runner_app_replication" {
  depends_on      = [azuread_application.runner]
  create_duration = "60s"
}

resource "azuread_service_principal" "runner" {
  client_id  = azuread_application.runner.client_id
  depends_on = [time_sleep.runner_app_replication]
}

resource "azuread_application_password" "runner" {
  application_id = azuread_application.runner.id
  display_name   = "databricks-runner-secret"
  depends_on     = [time_sleep.runner_app_replication]
}

resource "azurerm_key_vault_secret" "runner_client_secret" {
  name         = "databricks-runner-client-secret"
  value        = azuread_application_password.runner.value
  key_vault_id = module.key_vault.id
  content_type = "text/plain"
}

# Add the runner SP to the Azure DevOps org (Basic) so it can access repos.
resource "azuredevops_service_principal_entitlement" "runner" {
  origin_id            = azuread_service_principal.runner.object_id
  origin               = "aad"
  account_license_type = "express"
}

# Register the SP in Databricks (Entra-managed) + workspace access + UC grants.
resource "databricks_service_principal" "runner" {
  provider             = databricks.account
  application_id       = azuread_application.runner.client_id
  display_name         = "sp-${module.naming.prefix}-databricks-runner"
  allow_cluster_create = true
}

resource "databricks_mws_permission_assignment" "runner" {
  provider     = databricks.account
  workspace_id = module.databricks_workspace.workspace_numeric_id
  principal_id = databricks_service_principal.runner.id
  permissions  = ["USER"]
}

resource "databricks_grants" "runner_catalog" {
  provider = databricks.workspace
  catalog  = module.unity_catalog.catalog_name

  grant {
    principal  = azuread_application.runner.client_id
    privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE", "CREATE_SCHEMA"]
  }

  depends_on = [module.unity_catalog]
}

output "runner_client_id" {
  description = "Runner SP client id — feed to apply 2 as runner_client_id."
  value       = azuread_application.runner.client_id
}

output "runner_client_secret" {
  description = "Runner SP client secret — feed to apply 2 as runner_client_secret."
  value       = azuread_application_password.runner.value
  sensitive   = true
}

# --- Apply 2: the SP's own Git credential + Git folder (gated) -----------------

resource "databricks_git_credential" "runner_ado" {
  count                   = var.runner_client_secret != "" ? 1 : 0
  provider                = databricks.runner
  git_provider            = "azureDevOpsServicesAad"
  is_default_for_provider = true
}

resource "databricks_repo" "edu" {
  count      = var.runner_client_secret != "" ? 1 : 0
  provider   = databricks.runner
  url        = var.azure_devops_repo_url
  depends_on = [databricks_git_credential.runner_ado]
}
