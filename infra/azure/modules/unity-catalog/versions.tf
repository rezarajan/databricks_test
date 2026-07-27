terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.15"
    }
    databricks = {
      source                = "databricks/databricks"
      version               = "~> 1.55"
      configuration_aliases = [databricks.account, databricks.workspace]
    }
  }
}
