# Databricks SQL warehouse. Defaults to serverless (fully managed, fastest
# start, no idle cluster to pay for beyond the auto-stop window); falls back
# to a small PRO classic warehouse where serverless SQL isn't enabled for the
# subscription/region.

resource "databricks_sql_endpoint" "this" {
  provider = databricks.workspace

  name             = var.name
  cluster_size     = var.cluster_size
  min_num_clusters = var.min_num_clusters
  max_num_clusters = var.max_num_clusters
  auto_stop_mins   = var.auto_stop_mins

  enable_serverless_compute = var.enable_serverless
  warehouse_type            = var.enable_serverless ? "PRO" : var.warehouse_type

  spot_instance_policy = "COST_OPTIMIZED"

  dynamic "tags" {
    for_each = length(var.tags) > 0 ? [var.tags] : []
    content {
      dynamic "custom_tags" {
        for_each = tags.value
        content {
          key   = custom_tags.key
          value = custom_tags.value
        }
      }
    }
  }
}
