# identity

User-assigned managed identities plus explicit least-privilege RBAC role
assignments. No service principals or client secrets are created; every
workload authenticates as a UAMI.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| resource_group_name | string | — | Resource group for the identities |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| identities | map(string) | — | key -> UAMI name to create |
| role_assignments | list(object) | [] | `{ principal_key or principal_id, role_definition_name, scope }` tuples |

## Outputs

`identity_ids`, `identity_principal_ids`, `identity_client_ids` — all maps
keyed by the same logical key used in `var.identities`.

## Example

```hcl
module "identity" {
  source              = "../../modules/identity"
  resource_group_name = module.resource_group.name
  location            = "eastus2"
  tags                = module.naming.tags

  identities = {
    superset = module.naming.names["identity_superset"]
  }

  role_assignments = [
    {
      principal_key         = "superset"
      role_definition_name  = "AcrPull"
      scope                 = module.acr.id
    },
    {
      principal_key         = "superset"
      role_definition_name  = "Key Vault Secrets User"
      scope                 = module.key_vault.id
    },
    {
      # external principal (e.g. Unity Catalog access connector's own
      # system identity, created outside this module)
      principal_id          = module.unity_catalog.access_connector_principal_id
      role_definition_name  = "Storage Blob Data Contributor"
      scope                 = module.storage.id
    },
  ]
}
```
