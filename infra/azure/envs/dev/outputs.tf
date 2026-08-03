output "resource_group_name" {
  description = "Resource group name."
  value       = local.resource_group_name
}

output "storage_account_name" {
  description = "ADLS Gen2 storage account name."
  value       = module.storage.name
}

output "storage_dfs_endpoint" {
  description = "ADLS Gen2 (dfs) endpoint."
  value       = module.storage.primary_dfs_endpoint
}

output "storage_containers" {
  description = "Created ADLS containers."
  value       = module.storage.container_names
}

output "key_vault_uri" {
  description = "Key Vault URI."
  value       = module.key_vault.uri
}

output "acr_login_server" {
  description = "ACR login server."
  value       = module.acr.login_server
}

output "databricks_workspace_url" {
  description = "Databricks workspace URL."
  value       = module.databricks_workspace.workspace_url
}

output "databricks_sql_jdbc_url" {
  description = "Databricks SQL warehouse JDBC URL."
  value       = module.databricks_sql.jdbc_url
}

output "unity_catalog_name" {
  description = "Unity Catalog catalog name."
  value       = module.unity_catalog.catalog_name
}

output "postgres_fqdn" {
  description = "Superset Postgres FQDN."
  value       = module.postgres.server_fqdn
}

output "postgres_admin_password_secret_name" {
  description = "Key Vault secret name holding the generated Postgres admin password."
  value       = module.postgres.admin_password_secret_name
}

output "redis_hostname" {
  description = "Redis hostname."
  value       = module.redis.hostname
}

output "superset_fqdn" {
  description = "Superset Container App ingress FQDN."
  value       = module.superset.app_fqdn
}

output "superset_init_job_id" {
  description = "Superset init job resource ID — trigger with `az containerapp job start` after first apply."
  value       = module.superset.init_job_id
}

output "lightdash_fqdn" {
  description = "Lightdash Container App ingress FQDN."
  value       = module.lightdash.app_fqdn
}

output "lightdash_site_url" {
  description = "Lightdash SITE_URL (also usable as LIGHTDASH_URL for the CLI / reporting/lightdash deploy scripts)."
  value       = module.lightdash.site_url
}

output "dashapp_fqdn" {
  description = "Dashapp Container App ingress FQDN."
  value       = module.dashapp.app_fqdn
}

output "briefer_fqdn" {
  description = "Briefer Container App ingress FQDN."
  value       = module.briefer.app_fqdn
}
