# storage-adls

ADLS Gen2 (hierarchical namespace) storage account: the durable
data-storage boundary. Creates the `bronze`/`silver`/`gold`/`dq`/`uc-metastore`
containers, private endpoints (dfs + blob), lifecycle management, and
diagnostics.

Unity Catalog (see `unity-catalog` module) accesses this account via an
access-connector managed identity (OAuth), not storage account keys, so
`public_network_access_enabled = false` and private-endpoint-only access is
the default posture.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Storage account name (<=24 chars, lowercase alnum) |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| subnet_id_private_endpoints | string | — | PE subnet |
| private_dns_zone_id_dfs | string | — | `privatelink.dfs.core.windows.net` zone ID |
| private_dns_zone_id_blob | string | — | `privatelink.blob.core.windows.net` zone ID |
| containers | list(string) | bronze/silver/gold/dq/uc-metastore | Containers to create |
| account_tier | string | "Standard" | Performance tier |
| account_replication_type | string | "LRS" | Replication (raise to ZRS/GZRS for prod) |
| enable_versioning | bool | true | Blob versioning |
| lifecycle_rules | list(object) | bronze → cool@30d/archive@90d | Lifecycle management policy rules |
| log_analytics_workspace_id | string | null | Enables diagnostics when set |

## Outputs

`id`, `name`, `primary_dfs_endpoint`, `primary_blob_endpoint`,
`container_ids` (map), `container_names` (list), `private_endpoint_ids` (map).

## Example

```hcl
module "storage" {
  source                      = "../../modules/storage-adls"
  name                        = module.naming.names["storage_account"]
  resource_group_name         = module.resource_group.name
  location                    = "eastus2"
  tags                        = module.naming.tags
  subnet_id_private_endpoints = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_dfs     = module.network.private_dns_zone_ids["adls_dfs"]
  private_dns_zone_id_blob    = module.network.private_dns_zone_ids["adls_blob"]
  log_analytics_workspace_id  = module.log_analytics.id
}
```
