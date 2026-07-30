# Databricks secret scope for the PG admin password, so jobs read it via
# dbutils.secrets (redacted in logs/UI) instead of a plaintext job parameter.
#
# DESIGN NOTE: a Key Vault-BACKED scope (value never leaves KV, resolved at
# runtime) is the more ideal pattern, but creating one requires a
# "Key Vault Secrets User" role assignment to the AzureDatabricks first-party
# app — i.e. Microsoft.Authorization/roleAssignments/write — which the
# least-privilege operator (RG Contributor only) cannot perform. So we use a
# Databricks-MANAGED scope whose secret value is sourced FROM Key Vault at apply
# time. This still eliminates the plaintext job-parameter (the security issue
# raised) and keeps KV as the source of truth; the value transits tofu state
# (remote azurerm backend), exactly as any provider-read secret does. Revert to
# a KV-backed scope in production once a CI/operator identity with
# role-assignment rights exists.

# PG admin password from Key Vault (bootstrap-open, RBAC-gated; operator has read).
data "azurerm_key_vault_secret" "pg_admin" {
  name         = module.postgres.admin_password_secret_name
  key_vault_id = module.key_vault.id
}

resource "databricks_secret_scope" "kv" {
  provider = databricks.workspace
  name     = "edu"
}

resource "databricks_secret" "pg_admin_password" {
  provider     = databricks.workspace
  scope        = databricks_secret_scope.kv.name
  key          = "pg-admin-password"
  string_value = data.azurerm_key_vault_secret.pg_admin.value
}
