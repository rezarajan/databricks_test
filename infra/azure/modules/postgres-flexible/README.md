# postgres-flexible

PostgreSQL 16 Flexible Server backing Superset's metadata store. Private
connectivity via a private endpoint (rather than delegated-subnet VNet
integration) so it shares the same `private-endpoints` subnet and DNS zone
pattern as every other data service. Administrator password is generated with
`random_password` and stored in Key Vault; it is never passed in as a
variable or committed anywhere.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| name | string | — | Server name |
| resource_group_name | string | — | Resource group |
| location | string | — | Azure region |
| tags | map(string) | {} | Tags |
| subnet_id_private_endpoints | string | — | PE subnet |
| private_dns_zone_id_postgres | string | — | `privatelink.postgres.database.azure.com` zone ID |
| key_vault_id | string | — | Vault to store the generated password in |
| administrator_login | string | "supersetadmin" | Admin login |
| postgres_version | string | "16" | PostgreSQL major version |
| sku_name | string | "B_Standard_B1ms" | Smallest burstable SKU |
| storage_mb | number | 32768 | Provisioned storage |
| backup_retention_days | number | 7 | Backup retention |
| geo_redundant_backup_enabled | bool | false | Geo-redundant backups |
| database_name | string | "superset" | App database name |
| extra_databases | list(string) | [] | Additional databases to create on the same server (e.g. "sis", "briefer") |
| enable_logical_replication | bool | false | wal_level=logical + max_worker_processes=16 (CDC) |
| azure_extensions | list(string) | [] | Extension names to allow-list via the server-wide `azure.extensions` param (e.g. ["VECTOR"] for Briefer's pgvector-dependent migration) |
| bootstrap_public_access | bool | false | TEMPORARY: open the public endpoint |
| log_analytics_workspace_id | string | null | Enables diagnostics when set |

## Outputs

`server_id`, `server_fqdn`, `database_name`, `administrator_login`,
`admin_password_secret_id`, `admin_password_secret_name`.

## Example

```hcl
module "postgres" {
  source                        = "../../modules/postgres-flexible"
  name                          = module.naming.names["postgres"]
  resource_group_name            = module.resource_group.name
  location                       = "eastus2"
  tags                           = module.naming.tags
  subnet_id_private_endpoints    = module.network.subnet_ids["private_endpoints"]
  private_dns_zone_id_postgres   = module.network.private_dns_zone_ids["postgres"]
  key_vault_id                   = module.key_vault.id
  log_analytics_workspace_id     = module.log_analytics.id
}
```
