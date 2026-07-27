# resource-group

Thin wrapper around `azurerm_resource_group`.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Resource group name |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |

## Outputs

| Name | Description |
|---|---|
| id | Resource group ID |
| name | Resource group name |
| location | Resource group location |

## Example

```hcl
module "rg" {
  source   = "../../modules/resource-group"
  name     = module.naming.names["resource_group"]
  location = "eastus2"
  tags     = module.naming.tags
}
```
