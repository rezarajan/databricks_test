# redis

Azure Cache for Redis, SSL-only, private-endpoint-only, sized Basic/C0 by
default. Backs Superset's cache/celery-broker layer.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Cache name |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| subnet_id_private_endpoints | string | — | PE subnet |
| private_dns_zone_id_redis | string | — | `privatelink.redis.cache.windows.net` zone ID |
| sku_name | string | "Basic" | Basic/Standard/Premium |
| family | string | "C" | C (Basic/Standard) or P (Premium) |
| capacity | number | 0 | Size within the family |
| log_analytics_workspace_id | string | null | Enables diagnostics when set |

## Outputs

`id`, `hostname`, `ssl_port`, `primary_access_key` (sensitive),
`private_endpoint_id`.

## Example

```hcl
module "redis" {
  source                       = "../../modules/redis"
  name                         = module.naming.names["redis"]
  resource_group_name          = module.resource_group.name
  location                     = "eastus2"
  tags                         = module.naming.tags
  subnet_id_private_endpoints  = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_redis    = module.network.private_dns_zone_ids["redis"]
  log_analytics_workspace_id   = module.log_analytics.id
}
```
