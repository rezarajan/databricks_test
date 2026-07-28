# Reusable diagnostic-settings module. Every module that ships logs/metrics to
# Log Analytics (storage-adls, key-vault, acr, postgres-flexible, redis,
# databricks-workspace, network, log-analytics's own workspace insights, ...)
# calls this module once per target resource rather than repeating the
# azurerm_monitor_diagnostic_setting block.

resource "azurerm_monitor_diagnostic_setting" "this" {
  name                       = var.name
  target_resource_id         = var.target_resource_id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  dynamic "enabled_log" {
    for_each = var.log_category_groups
    content {
      category_group = enabled_log.value
    }
  }

  dynamic "enabled_log" {
    for_each = var.log_categories
    content {
      category = enabled_log.value
    }
  }

  dynamic "enabled_metric" {
    for_each = var.metric_categories
    content {
      category = enabled_metric.value
    }
  }
}
