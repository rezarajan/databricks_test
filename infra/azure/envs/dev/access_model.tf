# Persona access model (docs/analytics-catalog.md §1) -- the PROVABLE
# row/schema scoping demo:
#
#   edu-admins               -> everything (gold + dq + pub, unfiltered)
#   edu-district-supervisors -> gold, row-filtered to their district
#   edu-principals           -> gold, row-filtered to their school
#   edu-public               -> pub schema ONLY (suppressed aggregates)
#
# Enforcement lives in Unity Catalog: schema grants here + row-filter UDFs
# applied by dbt (see transform/dbt models gold.access_scope + the
# district/school filter macros). One demo service principal per non-admin
# persona so the demo can RUN THE SAME QUERY as each persona and show the
# row counts differ (docs/validation/access-model.md).
#
# Groups are account-level (workspace is identity-federated; the operator is
# a Databricks account admin).

locals {
  persona_groups = {
    admins      = "edu-admins"
    supervisors = "edu-district-supervisors"
    principals  = "edu-principals"
    public      = "edu-public"
  }

  # Demo principals: display name -> {group key, description}
  demo_principals = {
    "demo-supervisor-victoria" = { group = "supervisors", note = "District Supervisor persona, scoped to the Victoria education district (see gold.access_scope seed)." }
    "demo-principal-qrc"       = { group = "principals", note = "School Principal persona, scoped to Queen's Royal College." }
    "demo-public-parent"       = { group = "public", note = "Public/parent persona: pub schema aggregates only." }
  }
}

# Groups and demo SPs live at the ACCOUNT level -- Unity Catalog grants can
# only reference account-level principals (a workspace-local group fails
# "Could not find principal"). They're then assigned into this workspace via
# databricks_permission_assignment (identity federation).
resource "databricks_group" "persona" {
  provider     = databricks.account
  for_each     = local.persona_groups
  display_name = each.value
}

resource "databricks_service_principal" "demo" {
  provider     = databricks.account
  for_each     = local.demo_principals
  display_name = each.key
}

resource "databricks_group_member" "demo" {
  provider  = databricks.account
  for_each  = local.demo_principals
  group_id  = databricks_group.persona[each.value.group].id
  member_id = databricks_service_principal.demo[each.key].id
}

# The operator is a platform admin persona member.
data "databricks_user" "operator" {
  provider  = databricks.workspace
  user_name = "reza.rajan@moe.gov.tt"
}

resource "databricks_group_member" "operator_admin" {
  provider  = databricks.account
  group_id  = databricks_group.persona["admins"].id
  member_id = data.databricks_user.operator.id
}

# Assign every persona group into this workspace (identity federation).
resource "databricks_permission_assignment" "persona" {
  provider     = databricks.workspace
  for_each     = local.persona_groups
  principal_id = databricks_group.persona[each.key].id
  permissions  = ["USER"]
}

# The demo SPs also need DIRECT workspace assignment: the permissions API
# (warehouse ACLs) validates the SP exists as a workspace principal, which
# group-based assignment alone doesn't satisfy at write time.
resource "databricks_permission_assignment" "demo_sp" {
  provider     = databricks.workspace
  for_each     = local.demo_principals
  principal_id = databricks_service_principal.demo[each.key].id
  permissions  = ["USER"]
}

# OAuth secrets so the demo can authenticate AS each persona SP and prove
# the scoping (stored in Key Vault, never in state outputs).
resource "databricks_service_principal_secret" "demo" {
  provider             = databricks.account
  for_each             = local.demo_principals
  service_principal_id = databricks_service_principal.demo[each.key].id
}

resource "azurerm_key_vault_secret" "demo_sp_secret" {
  for_each     = local.demo_principals
  name         = "${each.key}-oauth-secret"
  value        = databricks_service_principal_secret.demo[each.key].secret
  key_vault_id = module.key_vault.id
  content_type = "text/plain"
}

# --- Schema-level grants -------------------------------------------------
# Catalog-level USE_CATALOG per persona lives in dev.tfvars'
# uc_catalog_grants: module.unity_catalog's databricks_grants (plural) is
# authoritative at catalog level and would wipe an additive grant declared
# here (it did, once). Schema-level grants below are databricks_grant
# (singular, per-principal additive) and safe to keep in this file.

# gold: admins/supervisors/principals SELECT (rows gated by filters).
resource "databricks_grant" "gold_select" {
  provider   = databricks.workspace
  for_each   = { for k, v in local.persona_groups : k => v if k != "public" }
  schema     = "${module.unity_catalog.catalog_name}.gold"
  principal  = each.value
  privileges = ["USE_SCHEMA", "SELECT"]

  depends_on = [databricks_group.persona]
}

# dq: admins only.
resource "databricks_grant" "dq_admins" {
  provider   = databricks.workspace
  schema     = "${module.unity_catalog.catalog_name}.dq"
  principal  = local.persona_groups.admins
  privileges = ["USE_SCHEMA", "SELECT"]

  depends_on = [databricks_group.persona]
}

# pub: everyone, including the public persona.
resource "databricks_grant" "pub_all" {
  provider   = databricks.workspace
  for_each   = local.persona_groups
  schema     = "${module.unity_catalog.catalog_name}.pub"
  principal  = each.value
  privileges = ["USE_SCHEMA", "SELECT"]

  depends_on = [databricks_group.persona]
}

# Personas also need to run SQL: grant the demo SPs access to the shared
# SQL warehouse.
resource "databricks_permissions" "warehouse_personas" {
  provider        = databricks.workspace
  sql_endpoint_id = module.databricks_sql.id

  dynamic "access_control" {
    for_each = local.demo_principals
    content {
      service_principal_name = databricks_service_principal.demo[access_control.key].application_id
      permission_level       = "CAN_USE"
    }
  }
}

output "demo_persona_principals" {
  description = "Demo persona service principals (application ids) for the access-model proof."
  value       = { for k, sp in databricks_service_principal.demo : k => sp.application_id }
}
