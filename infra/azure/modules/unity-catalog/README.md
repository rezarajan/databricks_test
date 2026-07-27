# unity-catalog

Unity Catalog governance layer over the ADLS Gen2 lakehouse: access
connector, metastore (create-or-reuse), storage credential, one external
location per container, the `lakehouse` catalog, `bronze/silver/gold/dq`
schemas, and variable-driven grants.

## Provider aliases

This module requires **two** `databricks` provider configurations, passed in
via the `providers = {}` block by the caller (reusable modules never declare
`provider` blocks themselves):

* `databricks.account` — account-level auth (`https://accounts.azuredatabricks.net`),
  used only for `databricks_metastore` and `databricks_metastore_assignment`.
* `databricks.workspace` — workspace-level auth
  (`host = module.databricks_workspace.workspace_url`), used for the storage
  credential, external locations, catalog, schemas, and grants.

See `envs/dev/providers.tf` for both configurations.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| access_connector_name | string | — | Access connector name |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| create_metastore | bool | true | Create vs. reuse an existing metastore |
| metastore_name | string | "" | Required when create_metastore = true |
| metastore_storage_root | string | "" | abfss:// root, required when create_metastore = true |
| metastore_region | string | "" | Required when create_metastore = true |
| metastore_id | string | null | Required when create_metastore = false |
| workspace_id | string | — | Numeric workspace ID to assign |
| external_locations | map(string) | {} | key -> abfss URL |
| catalog_name | string | "lakehouse" | Catalog name |
| schemas | list(string) | bronze/silver/gold/dq | Schemas to create |
| catalog_grants | list(object) | [] | `{ principal, privileges }` at catalog scope |
| schema_grants | map(list(object)) | {} | `{ principal, privileges }` per schema |

## Outputs

`access_connector_id`, `access_connector_principal_id` (grant Storage Blob
Data Contributor on ADLS via the `identity` module), `metastore_id`,
`storage_credential_name`, `external_location_ids` (map), `catalog_name`,
`catalog_id`, `schema_ids` (map).

## Example

```hcl
module "unity_catalog" {
  source                = "../../modules/unity-catalog"
  access_connector_name = module.naming.names["databricks_access_connector"]
  resource_group_name   = module.resource_group.name
  location              = "eastus2"
  tags                  = module.naming.tags

  create_metastore       = true
  metastore_name         = "lakehouse-metastore"
  metastore_storage_root = "${module.storage.primary_dfs_endpoint}uc-metastore/"
  metastore_region       = "eastus2"
  workspace_id           = module.databricks_workspace.workspace_numeric_id

  external_locations = {
    bronze       = "${module.storage.primary_dfs_endpoint}bronze/"
    silver       = "${module.storage.primary_dfs_endpoint}silver/"
    gold         = "${module.storage.primary_dfs_endpoint}gold/"
    dq           = "${module.storage.primary_dfs_endpoint}dq/"
    uc-metastore = "${module.storage.primary_dfs_endpoint}uc-metastore/"
  }

  catalog_grants = [
    { principal = "data-platform", privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE"] },
  ]

  providers = {
    databricks.account   = databricks.account
    databricks.workspace = databricks.workspace
  }
}
```
