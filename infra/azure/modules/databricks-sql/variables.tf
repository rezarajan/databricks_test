variable "name" {
  description = "SQL warehouse display name."
  type        = string
}

variable "cluster_size" {
  description = "Warehouse t-shirt size."
  type        = string
  default     = "2X-Small"
}

variable "enable_serverless" {
  description = "Use serverless compute if available in the target region/subscription; falls back to pro (classic) otherwise."
  type        = bool
  default     = true
}

variable "min_num_clusters" {
  description = "Minimum number of clusters (multi-cluster load balancing)."
  type        = number
  default     = 1
}

variable "max_num_clusters" {
  description = "Maximum number of clusters."
  type        = number
  default     = 1
}

variable "auto_stop_mins" {
  description = "Minutes of inactivity before the warehouse auto-stops. 0 disables auto-stop (not recommended for dev cost control)."
  type        = number
  default     = 10
}

variable "warehouse_type" {
  description = "PRO or CLASSIC. Ignored (PRO required) when enable_serverless = true."
  type        = string
  default     = "PRO"
}

variable "tags" {
  description = "Custom tags applied to the warehouse (list of key/value pairs, per the databricks_sql_endpoint schema)."
  type        = map(string)
  default     = {}
}
