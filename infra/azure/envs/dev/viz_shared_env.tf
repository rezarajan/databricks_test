# Shared Container Apps Environment for the viz layer.
#
# Historically created INSIDE the superset-runtime module (Superset was the
# first Container App); every later UI reused it via module.superset outputs
# because Azure allows only one environment per delegated subnet. When
# Superset was retired (2026-08-06, unused after the bake-off — Lightdash +
# Databricks AI/BI are the surviving surfaces), the environment had to
# outlive the module: the `moved` block below re-homed the EXISTING Azure
# resource to this root address with zero destroy/recreate (Lightdash keeps
# running on it throughout).
resource "azurerm_container_app_environment" "shared" {
  name                = module.naming.names["container_apps_env"]
  resource_group_name = local.resource_group_name
  location            = var.location

  log_analytics_workspace_id = module.log_analytics.id
  infrastructure_subnet_id   = module.network.subnet_ids["apps"]
  # The env fronts public ingress for the surviving UIs (same TEMPORARY dev
  # posture as before; superset_ingress_external historically drove this).
  internal_load_balancer_enabled = false

  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  tags = module.naming.tags
}

moved {
  from = module.superset.azurerm_container_app_environment.this
  to   = azurerm_container_app_environment.shared
}
