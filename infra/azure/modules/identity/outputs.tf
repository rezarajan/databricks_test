output "identity_ids" {
  description = "Map of logical key -> user-assigned identity resource ID."
  value       = { for k, v in azurerm_user_assigned_identity.this : k => v.id }
}

output "identity_principal_ids" {
  description = "Map of logical key -> principal (object) ID, for use in role assignments and other identities' access policies."
  value       = { for k, v in azurerm_user_assigned_identity.this : k => v.principal_id }
}

output "identity_client_ids" {
  description = "Map of logical key -> client ID, for use in workload configuration (e.g. Container Apps managed-identity env vars)."
  value       = { for k, v in azurerm_user_assigned_identity.this : k => v.client_id }
}
