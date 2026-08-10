# key-vault

RBAC-authorization-mode Key Vault (no access policies), private-endpoint only,
with diagnostics. Every generated secret in this platform (the demo persona
service principals' OAuth secrets, the Databricks runner SP's client secret,
etc.) is written here by the module/resource that generates it — never
hard-coded.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Vault name (<=24 chars) |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| tenant_id | string | — | Azure AD tenant ID |
| subnet_id_private_endpoints | string | — | PE subnet |
| private_dns_zone_id_vaultcore | string | — | `privatelink.vaultcore.azure.net` zone ID |
| sku_name | string | "standard" | standard or premium |
| soft_delete_retention_days | number | 7 | Soft-delete retention |
| log_analytics_workspace_id | string | null | Enables diagnostics when set |
| administrator_object_ids | list(string) | [] | Principals granted Key Vault Administrator (break-glass) |

## Outputs

`id`, `name`, `uri`, `private_endpoint_id`.

## Example

```hcl
module "key_vault" {
  source                        = "../../modules/key-vault"
  name                           = module.naming.names["key_vault"]
  resource_group_name            = module.resource_group.name
  location                       = "eastus2"
  tags                           = module.naming.tags
  tenant_id                      = data.azurerm_client_config.current.tenant_id
  subnet_id_private_endpoints    = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_vaultcore  = module.network.private_dns_zone_ids["keyvault"]
  log_analytics_workspace_id     = module.log_analytics.id
}
```

Application/service access to secrets is granted separately via the
`identity` module (e.g. "Key Vault Secrets User" scoped to this vault's ID),
not through this module's `administrator_object_ids`.
