variable "name" {
  description = "Diagnostic setting name."
  type        = string
}

variable "target_resource_id" {
  description = "Resource ID the diagnostic setting is attached to."
  type        = string
}

variable "log_analytics_workspace_id" {
  description = "Log Analytics workspace ID logs/metrics are shipped to."
  type        = string
}

variable "log_category_groups" {
  description = "Diagnostic log category groups to enable (e.g. [\"allLogs\", \"audit\"]). Most Azure services support at least \"allLogs\"."
  type        = list(string)
  default     = ["allLogs"]
}

variable "log_categories" {
  description = "Explicit diagnostic log categories to enable, in addition to any category groups. Use when a resource type does not support category groups for a given category."
  type        = list(string)
  default     = []
}

variable "metric_categories" {
  description = "Metric categories to enable (almost always [\"AllMetrics\"] where supported)."
  type        = list(string)
  default     = ["AllMetrics"]
}
