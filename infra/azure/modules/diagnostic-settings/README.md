# diagnostic-settings

Reusable `azurerm_monitor_diagnostic_setting` wrapper. Every module that ships
audit/resource logs to Log Analytics calls this module once per resource
instead of duplicating the diagnostic-setting block.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Diagnostic setting name |
| target_resource_id | string | — | Resource the setting is attached to |
| log_analytics_workspace_id | string | — | Destination workspace |
| log_category_groups | list(string) | ["allLogs"] | Log category groups |
| log_categories | list(string) | [] | Explicit log categories |
| metric_categories | list(string) | ["AllMetrics"] | Metric categories |

## Outputs

| Name | Description |
|---|---|
| id | Diagnostic setting ID |

## Example

```hcl
module "diag_storage" {
  source                      = "../../modules/diagnostic-settings"
  name                        = "diag-${module.naming.names["storage_account"]}"
  target_resource_id          = module.storage.id
  log_analytics_workspace_id  = module.log_analytics.id
}
```

Callers typically make this conditional on an optional
`log_analytics_workspace_id` input using `count = var.log_analytics_workspace_id != null ? 1 : 0`.
