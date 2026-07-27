# databricks-sql

A single Databricks SQL warehouse, serverless by default (small, auto-stopping
after 10 minutes idle) with a PRO/classic fallback.

## Provider alias

Requires `databricks.workspace` (workspace-level auth), passed via
`providers = { databricks.workspace = databricks.workspace }`.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Warehouse name |
| cluster_size | string | "2X-Small" | T-shirt size |
| enable_serverless | bool | true | Serverless vs. PRO/classic |
| min_num_clusters | number | 1 | Min clusters |
| max_num_clusters | number | 1 | Max clusters |
| auto_stop_mins | number | 10 | Idle auto-stop |
| warehouse_type | string | "PRO" | Used only when enable_serverless = false |
| tags | map(string) | {} | Custom tags |

## Outputs

`id`, `name`, `jdbc_url`, `odbc_params`.

## Example

```hcl
module "databricks_sql" {
  source = "../../modules/databricks-sql"
  name   = module.naming.names["databricks_sql_warehouse"]
  tags   = module.naming.tags

  providers = {
    databricks.workspace = databricks.workspace
  }
}
```
