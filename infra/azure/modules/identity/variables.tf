variable "resource_group_name" {
  description = "Resource group to deploy user-assigned identities into."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "tags" {
  description = "Tags to apply."
  type        = map(string)
  default     = {}
}

variable "identities" {
  description = "Map of logical key -> user-assigned managed identity name to create. Reference the created identity from role_assignments/outputs by this same key."
  type        = map(string)
}

variable "role_assignments" {
  description = <<-EOT
    Explicit principal -> role -> scope tuples. Each entry assigns
    `role_definition_name` at `scope` to either an identity created by this
    module (`principal_key`, referencing a key in `var.identities`) or an
    external principal (`principal_id`, e.g. a service principal or another
    module's managed identity). Exactly one of principal_key/principal_id
    must be set.
  EOT
  type = list(object({
    principal_key        = optional(string)
    principal_id         = optional(string)
    role_definition_name = string
    scope                = string
  }))
  default = []

  validation {
    condition = alltrue([
      for r in var.role_assignments :
      (r.principal_key != null && r.principal_id == null) || (r.principal_key == null && r.principal_id != null)
    ])
    error_message = "Each role_assignments entry must set exactly one of principal_key or principal_id."
  }
}
