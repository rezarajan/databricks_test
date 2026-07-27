# acr

Azure Container Registry with admin auth disabled, private endpoint, and
diagnostics. Superset's runtime image (and its init job) are pulled from here
via the workload's managed identity (`AcrPull` role, granted through the
`identity` module) — no admin credentials or registry passwords anywhere.

Note: private endpoints require the **Premium** SKU, so this is the one
module in the platform that does not default to the cheapest SKU. Set
`enable_private_endpoint = false` and `sku = "Basic"` for a cheaper,
public-endpoint dev registry if private connectivity isn't needed yet.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Registry name (5-50 chars, alnum) |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| sku | string | "Premium" | Basic/Standard/Premium |
| enable_private_endpoint | bool | true | Requires sku = Premium |
| subnet_id_private_endpoints | string | null | Required when enabling the PE |
| private_dns_zone_id_acr | string | null | Required when enabling the PE |
| log_analytics_workspace_id | string | null | Enables diagnostics when set |

## Outputs

`id`, `name`, `login_server`, `private_endpoint_id`.

## Example

```hcl
module "acr" {
  source                      = "../../modules/acr"
  name                        = module.naming.names["acr"]
  resource_group_name         = module.resource_group.name
  location                    = "eastus2"
  tags                        = module.naming.tags
  subnet_id_private_endpoints = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_acr     = module.network.private_dns_zone_ids["acr"]
  log_analytics_workspace_id  = module.log_analytics.id
}
```
