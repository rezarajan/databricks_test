variable "project" {
  description = "Short project slug used as the first naming token (e.g. \"edu\"). Lowercase alphanumeric only."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,10}$", var.project))
    error_message = "project must be 2-11 lowercase alphanumeric characters, starting with a letter."
  }
}

variable "environment" {
  description = "Environment slug (e.g. dev, test, prod)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,8}$", var.environment))
    error_message = "environment must be 2-9 lowercase alphanumeric characters, starting with a letter."
  }
}

variable "location" {
  description = "Azure region name (e.g. eastus2)."
  type        = string
}

variable "instance" {
  description = "Instance/ordinal suffix, used to disambiguate parallel deployments in the same env+location."
  type        = string
  default     = "01"

  validation {
    condition     = can(regex("^[a-z0-9]{1,4}$", var.instance))
    error_message = "instance must be 1-4 lowercase alphanumeric characters."
  }
}

variable "extra_tags" {
  description = "Additional tags merged over the common tag set (module-specific values win)."
  type        = map(string)
  default     = {}
}

variable "cost_center" {
  description = "Optional cost-center tag value for chargeback reporting."
  type        = string
  default     = ""
}

variable "owner" {
  description = "Owning team/contact tag value."
  type        = string
  default     = "data-platform"
}
