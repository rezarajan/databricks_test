output "id" {
  description = "SQL warehouse ID."
  value       = databricks_sql_endpoint.this.id
}

output "name" {
  description = "SQL warehouse name."
  value       = databricks_sql_endpoint.this.name
}

output "jdbc_url" {
  description = "JDBC connection URL for the warehouse."
  value       = databricks_sql_endpoint.this.jdbc_url
}

output "odbc_params" {
  description = "ODBC connection parameters (host/path/port) for the warehouse."
  value       = databricks_sql_endpoint.this.odbc_params
}
