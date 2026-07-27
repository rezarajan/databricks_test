# User-assigned managed identities + least-privilege RBAC role assignments.
#
# Deliberately service-principal-less: every workload identity in this stack
# (Superset Container App, Databricks access connector, etc.) is a UAMI whose
# role assignments are explicit principal -> role -> scope tuples declared by
# the environment composition, not broad Owner/Contributor grants.

resource "azurerm_user_assigned_identity" "this" {
  for_each = var.identities

  name                = each.value
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "this" {
  for_each = {
    for idx, ra in var.role_assignments : idx => ra
  }

  scope                = each.value.scope
  role_definition_name = each.value.role_definition_name
  principal_id         = each.value.principal_key != null ? azurerm_user_assigned_identity.this[each.value.principal_key].principal_id : each.value.principal_id
}
