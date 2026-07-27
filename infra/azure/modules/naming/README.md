# naming

Deterministic naming and common-tag module. No Azure resources are created;
this module is pure locals/outputs so it has no provider requirements.

## Purpose

Every other module in `infra/azure/modules/` takes its resource name(s) and
base tags from this module's outputs, so renaming conventions change in
exactly one place.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| project | string | — | Short project slug (2-11 lowercase alphanumeric chars) |
| environment | string | — | Environment slug (dev/test/prod) |
| location | string | — | Azure region name |
| instance | string | "01" | Ordinal to disambiguate parallel deployments |
| extra_tags | map(string) | {} | Extra tags merged over the common set |
| cost_center | string | "" | Optional CostCenter tag |
| owner | string | "data-platform" | Owner tag |

## Outputs

| Name | Description |
|---|---|
| names | Map of resource-type key → deterministic name |
| tags | Common tag map (Project, Environment, ManagedBy, Owner, CostCenter) |
| location_short | Abbreviated region token |
| prefix | Generic dash-delimited prefix |
| compact_prefix | Alnum-only prefix (storage/ACR/KV) |

## Example

```hcl
module "naming" {
  source      = "../../modules/naming"
  project     = "edu"
  environment = "dev"
  location    = "eastus2"
}

resource "azurerm_resource_group" "this" {
  name     = module.naming.names["resource_group"]
  location = "eastus2"
  tags     = module.naming.tags
}
```
