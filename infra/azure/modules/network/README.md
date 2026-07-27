# network

VNet with the four subnets this platform needs, their NSGs, and the private
DNS zones (+ VNet links) used by every private-endpoint-connected data
service.

## Subnets

| Role | Purpose | Delegation |
|---|---|---|
| `databricks_host` | Databricks "public" vnet-injection subnet | `Microsoft.Databricks/workspaces` |
| `databricks_container` | Databricks "private" vnet-injection subnet | `Microsoft.Databricks/workspaces` |
| `private_endpoints` | Shared subnet for all private endpoints (storage, KV, ACR, Postgres, Redis) | none (PE network policies disabled) |
| `apps` | Container Apps Environment (workload-profile, vnet-integrated) | `Microsoft.App/environments` |

The Databricks NSGs are created with no custom rules on purpose: the
Databricks control plane injects the platform-required rules into an
associated NSG automatically at workspace-creation time (secure cluster
connectivity / "no public IP" injection). See `databricks-workspace` module.

## Private DNS zones

`privatelink.dfs.core.windows.net`, `privatelink.blob.core.windows.net`,
`privatelink.vaultcore.azure.net`, `privatelink.postgres.database.azure.com`,
`privatelink.redis.cache.windows.net`, `privatelink.azurecr.io` — each linked
to this VNet. Consumers (storage-adls, key-vault, postgres-flexible, redis,
acr modules) read `private_dns_zone_ids["<key>"]` to build their private
endpoint's `private_dns_zone_group`.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| names | map(string) | — | Full `module.naming.names` map |
| tags | map(string) | {} | Tags |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| address_space | list(string) | ["10.20.0.0/16"] | VNet CIDR |
| subnet_databricks_host_address_prefix | string | "10.20.0.0/24" | Databricks host subnet CIDR |
| subnet_databricks_container_address_prefix | string | "10.20.1.0/24" | Databricks container subnet CIDR |
| subnet_private_endpoints_address_prefix | string | "10.20.2.0/26" | Private endpoints subnet CIDR |
| subnet_apps_address_prefix | string | "10.20.3.0/27" | Container Apps subnet CIDR |
| log_analytics_workspace_id | string | null | Enables VNet diagnostics when set |

## Outputs

`vnet_id`, `vnet_name`, `subnet_ids` (map), `subnet_names` (map), `nsg_ids`
(map), `databricks_host_nsg_association_id`,
`databricks_container_nsg_association_id`, `private_dns_zone_ids` (map),
`private_dns_zone_names` (map).

## Example

```hcl
module "network" {
  source                     = "../../modules/network"
  names                      = module.naming.names
  tags                       = module.naming.tags
  resource_group_name        = module.resource_group.name
  location                   = "eastus2"
  log_analytics_workspace_id = module.log_analytics.id
}
```
