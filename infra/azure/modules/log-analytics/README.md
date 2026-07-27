# log-analytics

Log Analytics workspace used as the shared audit/diagnostics sink for every
other module. Pair with the sibling `diagnostic-settings` module to attach
per-resource diagnostic settings.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Workspace name |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| sku | string | "PerGB2018" | Pricing tier |
| retention_in_days | number | 30 | Log retention |
| daily_quota_gb | number | 1 | Daily ingestion cap (cost guard; -1 disables) |

## Outputs

| Name | Description |
|---|---|
| id | Workspace resource ID |
| name | Workspace name |
| workspace_id | Workspace GUID |
| primary_shared_key | Primary shared key (sensitive) |

## Example

```hcl
module "log_analytics" {
  source              = "../../modules/log-analytics"
  name                = module.naming.names["log_analytics"]
  resource_group_name = module.resource_group.name
  location            = "eastus2"
  tags                = module.naming.tags
}

module "diag_storage" {
  source                     = "../../modules/diagnostic-settings"
  name                       = "diag-storage"
  target_resource_id         = module.storage.id
  log_analytics_workspace_id = module.log_analytics.id
}
```
