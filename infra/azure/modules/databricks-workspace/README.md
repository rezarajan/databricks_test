# databricks-workspace

VNet-injected, secure-cluster-connectivity (no public IP), premium-tier
Databricks workspace with diagnostics to Log Analytics. Premium tier is
enforced by variable validation because VNet injection, SCC, and Unity
Catalog all require it.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Workspace name |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| managed_resource_group_name | string | — | Name for the Databricks-managed RG |
| sku | string | "premium" | Must be "premium" |
| vnet_id | string | — | VNet to inject into |
| public_subnet_name | string | — | Databricks host subnet name |
| private_subnet_name | string | — | Databricks container subnet name |
| public_subnet_nsg_association_id | string | — | Forces ordering after NSG association |
| private_subnet_nsg_association_id | string | — | Forces ordering after NSG association |
| no_public_ip | bool | true | Secure cluster connectivity |
| log_analytics_workspace_id | string | null | Enables diagnostics when set |

## Outputs

`workspace_id` (ARM resource ID), `workspace_url` (host for the `databricks`
provider), `workspace_numeric_id` (for Unity Catalog metastore assignment),
`managed_resource_group_id`.

## Example

```hcl
module "databricks_workspace" {
  source                             = "../../modules/databricks-workspace"
  name                               = module.naming.names["databricks_workspace"]
  resource_group_name                = module.resource_group.name
  location                           = "eastus2"
  tags                               = module.naming.tags
  managed_resource_group_name        = module.naming.names["databricks_managed_rg"]
  vnet_id                            = module.network.vnet_id
  public_subnet_name                 = module.network.subnet_names["databricks_host"]
  private_subnet_name                = module.network.subnet_names["databricks_container"]
  public_subnet_nsg_association_id   = module.network.databricks_host_nsg_association_id
  private_subnet_nsg_association_id  = module.network.databricks_container_nsg_association_id
  log_analytics_workspace_id         = module.log_analytics.id
}
```

The `databricks` provider (used by `unity-catalog` and `databricks-sql`) is
configured in `envs/dev/providers.tf` with
`host = module.databricks_workspace.workspace_url` and Azure CLI/MSI auth —
no PAT tokens are stored anywhere.
