terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.15"
    }
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.55"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Remote-state bootstrap: this block is intentionally left without inline
  # values. Copy backend.hcl.example to backend.hcl (gitignored — it will
  # contain your real storage account name), then run:
  #
  #   tofu init -backend-config=backend.hcl
  #
  # Offline authoring/validation (no Azure credentials, this repo's default)
  # uses `tofu init -backend=false` instead, which ignores this block
  # entirely and keeps state local-only (untracked).
  backend "azurerm" {}
}

provider "azurerm" {
  # Resource providers are assumed pre-registered on the target subscription;
  # auto-registration needs subscription-scope rights a least-privilege
  # operator won't have (surfaces as a 403 during provider startup otherwise).
  resource_provider_registrations = "none"

  features {
    key_vault {
      purge_soft_delete_on_destroy    = false
      recover_soft_deleted_key_vaults = true
    }
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }

  subscription_id = var.azure_subscription_id != "" ? var.azure_subscription_id : null
}

data "azurerm_client_config" "current" {}

# Workspace-scoped Databricks auth (storage credential, external locations,
# catalog, schemas, grants, SQL warehouse). Host is only known once the
# workspace exists, hence the module dependency. Auth defaults to Azure
# CLI/managed-identity (no PATs); set ARM_* / DATABRICKS_* env vars per
# https://registry.terraform.io/providers/databricks/databricks/latest/docs#authentication
# for the identity actually running `tofu apply`.
provider "databricks" {
  alias = "workspace"
  host  = module.databricks_workspace.workspace_url
}

# Account-scoped Databricks auth, needed only for the metastore + metastore
# assignment resources (account-level Unity Catalog operations).
provider "databricks" {
  alias      = "account"
  host       = "https://accounts.azuredatabricks.net"
  account_id = var.databricks_account_id != "" ? var.databricks_account_id : null
}
