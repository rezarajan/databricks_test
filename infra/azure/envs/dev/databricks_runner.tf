# Phase 2 — job-runner service principal (a CI/automation identity for future
# Databricks job/pipeline ownership; the retired Lakeflow query-connector job
# was its original consumer) + a Databricks Git folder tracking a PUBLIC repo.
# See docs/azure-demo-plan.md.
#
# DEMO SHORTCUT (2026-07-30): the Git folder uses a public repo, so NO Git
# credential / Azure DevOps org membership is needed (Databricks clones public
# repos anonymously). This bypasses the org `Add Users`/PCA gate. PRODUCTION must
# revert to a private Azure DevOps repo + the runner SP with Entra-federated Git
# access (Option B/C in the plan doc). The runner SP is kept either way as the
# intended CI/automation identity, even though no live job currently runs as
# it -- the scheduled dbt job (dbt_job.tf) runs as the operator instead.

data "azuread_client_config" "current" {}

resource "azuread_application" "runner" {
  display_name = "sp-${module.naming.prefix}-databricks-runner"
  # Own the app as the calling principal. Without this the azuread provider
  # creates an ownerless app, and creating its service principal + password then
  # fails 403 ("backing application must be in the local tenant") because the
  # caller's manage-owned-objects right doesn't apply. Works for a user or an SP.
  owners = [data.azuread_client_config.current.object_id]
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

# DEFERRED (state-recovery, 2026-08-03): this grant was never applied and
# targets the same securable (catalog/lakehouse) as
# module.unity_catalog.databricks_grants.catalog -- databricks_grants is
# authoritative, so applying it would REPLACE the persona catalog grants
# declared in dev.tfvars' uc_catalog_grants (access_model.tf's provable
# per-persona scoping). Left commented until we reconcile catalog-grant
# authority deliberately -- the runner SP currently has no catalog access of
# its own; dbt runs as the operator (catalog owner) instead. See
# docs/plans/phase-next.md.
/*
resource "databricks_grants" "runner_catalog" {
  provider = databricks.workspace
  catalog  = module.unity_catalog.catalog_name

  grant {
    principal  = azuread_application.runner.client_id
    privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE", "CREATE_SCHEMA"]
  }

  depends_on = [module.unity_catalog]
}
*/

output "runner_client_id" {
  description = "Runner SP Entra client id (for CI to auth as the SP when running jobs)."
  value       = azuread_application.runner.client_id
}

output "runner_client_secret" {
  description = "Runner SP client secret (also stored in Key Vault); for CI job auth."
  value       = azuread_application_password.runner.value
  sensitive   = true
}

# --- Git folder (public repo, no credential) ----------------------------------

# Databricks clones a PUBLIC repo anonymously — no databricks_git_credential and
# no Azure DevOps org membership required (the demo shortcut). Created via the
# workspace provider. Production: private repo + Entra-federated SP Git access.
resource "databricks_repo" "edu" {
  provider = databricks.workspace
  url      = var.git_repo_url
}
