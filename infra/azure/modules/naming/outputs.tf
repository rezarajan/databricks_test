output "names" {
  description = "Map of deterministic resource names, keyed by logical resource type (e.g. names[\"resource_group\"])."
  value       = local.names
}

output "tags" {
  description = "Common tag set (Project, Environment, ManagedBy, Owner, optional CostCenter) merged with extra_tags. Modules should merge module-specific tags over this map."
  value       = local.common_tags
}

output "location_short" {
  description = "Abbreviated region token used to build names."
  value       = local.location_short
}

output "prefix" {
  description = "Generic dash-delimited naming prefix for resource types that allow hyphens."
  value       = local.prefix
}

output "compact_prefix" {
  description = "Alnum-only naming prefix for resource types that forbid hyphens (storage, ACR, Key Vault)."
  value       = local.compact_prefix
}
