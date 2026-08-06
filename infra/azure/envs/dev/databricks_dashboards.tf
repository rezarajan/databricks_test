# Databricks AI/BI (Lakeview) dashboards -- the cloud-native, fully-IaC
# mirror of the Lightdash dashboard suite
# (reporting/lightdash/lightdash/dashboards/*.yml). See
# reporting/databricks/README.md for how the mirroring works and how the
# numbers reconcile against the governed dbt gold/dq marts.
#
# Adding an 11th dashboard (the geo/map workstream) = dropping one more
# reporting/databricks/dashboards/<slug>.serialized.json file next to these
# 10 -- this resource block needs no changes (for_each over the fileset).
#
# embed_credentials = false is the deliberate choice, not an oversight: it
# means every dashboard query runs as the VIEWER's own identity, so the
# same Unity Catalog row filters that scope Lightdash/Superset personas
# (macros/row_filters.sql, keyed off gold.access_scope) apply here too --
# an edu-district-supervisors viewer sees only their district's rows on the
# exact same dashboard definition an edu-admins viewer sees unfiltered.
# embed_credentials = true would run every query as the dashboard's OWNER,
# defeating that provable per-viewer scoping.

locals {
  # File name (without extension) doubles as both the Databricks display
  # name key and the dashboard's Lightdash-mirrored slug (executive,
  # attendance-operations, ...). fileset() re-globs on every plan, so a
  # dropped-in file is picked up with no other change.
  databricks_dashboard_dir   = "${path.module}/../../../../reporting/databricks/dashboards"
  databricks_dashboard_files = fileset(local.databricks_dashboard_dir, "*.serialized.json")
  databricks_dashboards = {
    for f in local.databricks_dashboard_files :
    trimsuffix(f, ".serialized.json") => f
  }
}

resource "databricks_directory" "edu_dashboards" {
  provider = databricks.workspace
  path     = "/Shared/edu-dashboards"
}

resource "databricks_dashboard" "this" {
  provider = databricks.workspace
  for_each = local.databricks_dashboards

  display_name         = title(replace(each.key, "-", " "))
  parent_path          = databricks_directory.edu_dashboards.path
  warehouse_id         = module.databricks_sql.id
  serialized_dashboard = file("${local.databricks_dashboard_dir}/${each.value}")
  embed_credentials    = false
  dataset_catalog      = module.unity_catalog.catalog_name
}

# CAN_READ to the persona groups that get gold/dq access elsewhere in the
# access model (access_model.tf) -- NOT edu-public, which is scoped to the
# pub schema's small-cell-suppressed aggregates only and has no business
# opening a dashboard built on gold/dq marts directly.
resource "databricks_permissions" "dashboard_readers" {
  provider = databricks.workspace
  for_each = local.databricks_dashboards

  dashboard_id = databricks_dashboard.this[each.key].id

  dynamic "access_control" {
    for_each = { for k, v in local.persona_groups : k => v if k != "public" }
    content {
      group_name       = access_control.value
      permission_level = "CAN_READ"
    }
  }

  depends_on = [databricks_group.persona]
}
