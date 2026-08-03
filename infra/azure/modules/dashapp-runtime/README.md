# dashapp-runtime

A single Azure Container App running the bespoke Next.js + Tailwind +
DaisyUI dashboard (`reporting/dashapp/`) on an existing Consumption-workload
Container Apps Environment (reuses `module.superset`'s environment rather
than standing up a second one — cheaper, still a fully distinct app/name/
scale policy).

No app-owned database: the only backend is the Databricks serverless SQL
warehouse, reached server-side over the REST **Statement Execution API**
(not JDBC/ODBC), so this module needs `databricks_host` +
`databricks_warehouse_id` rather than an `http_path`.

## Security posture

The Databricks token is wired exactly like Superset's: a `secret` block
sourcing a Key Vault secret via the workload's user-assigned identity,
exposed to the container only as `DATABRICKS_TOKEN`. The app's server-only
query layer (`lib/databricks.ts`, `lib/queries.ts`) is the only code that
ever reads it; no browser request can reach it, and there is no
client-callable "run arbitrary SQL" endpoint — dashboard filters navigate to
new URLs and Next.js re-runs allow-listed, parameterized Server Component
queries.

**DEMO SHORTCUT**: `databricks_token_secret_id` here is expected to point at
a Key-Vault-stored personal access token (same `databricks-superset-pat`
secret Superset uses, or a dedicated one).

**PRODUCTION**: replace the PAT with Databricks OAuth machine-to-machine
(client_credentials grant) against the runner service principal
(appId `333ec9ea-6c95-49e0-ad0e-336ba0f89819`): mint
`DATABRICKS_CLIENT_ID`/`DATABRICKS_CLIENT_SECRET` (both KV-backed) instead,
exchange them for a short-lived bearer token in `lib/databricks.ts` (cache
~55 min, refresh on 401), and drop the long-lived PAT entirely. The
Container App wiring (`registry`/`identity`/`secret` blocks) is unchanged
either way — only the env vars and the token-acquisition code change.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name_app | string | — | Container App name |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| container_app_environment_id | string | — | Existing CAE to deploy into |
| image | string | — | Fully qualified image ref |
| acr_login_server | string | — | ACR login server |
| user_assigned_identity_id | string | — | Identity for ACR pull + KV secret refs |
| databricks_host | string | — | Workspace hostname, no scheme |
| databricks_warehouse_id | string | — | Serverless SQL warehouse id |
| databricks_catalog | string | "lakehouse" | UC catalog |
| databricks_gold_schema | string | "gold" | Marts schema |
| databricks_dq_schema | string | "dq" | Quality schema |
| databricks_token_secret_id | string | — | KV secret id for the token |
| cpu / memory | number / string | 0.5 / "1Gi" | Container sizing |
| min_replicas / max_replicas | number | 0 / 2 | Scale-to-zero by default (demo) |
| ingress_external | bool | false | Public ingress vs. VNet-internal |

## Outputs

`app_id`, `app_fqdn`.

## Example

```hcl
module "dashapp" {
  source = "../../modules/dashapp-runtime"

  name_app             = module.naming.names["dashapp_app"]
  resource_group_name  = local.resource_group_name
  location             = var.location
  tags                 = module.naming.tags

  container_app_environment_id = module.superset.environment_id

  image            = "${module.acr.login_server}/${var.dashapp_image_repository}:${var.dashapp_image_tag}"
  acr_login_server = module.acr.login_server

  user_assigned_identity_id = module.identity.identity_ids["dashapp"]

  databricks_host          = module.databricks_workspace.workspace_url
  databricks_warehouse_id  = module.databricks_sql.id
  databricks_token_secret_id = data.azurerm_key_vault_secret.databricks_pat.id

  ingress_external = var.dashapp_ingress_external
}
```
