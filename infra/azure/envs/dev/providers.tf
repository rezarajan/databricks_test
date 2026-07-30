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
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    azuredevops = {
      source  = "microsoft/azuredevops"
      version = "~> 1.5"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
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
# catalog, schemas, grants, SQL warehouse). The host is driven by a VARIABLE,
# not the workspace module output, on purpose: wiring it to the computed
# workspace_url makes the provider config "unknown until apply", which breaks
# every whole-graph operation (import, un-targeted plan) during the Phase 1
# substrate bring-up — even for azurerm-only resources. Two-phase flow: leave
# databricks_workspace_url = "" for Phase 1 (substrate + workspace), then set it
# to the workspace URL (tofu output databricks_workspace_url) before Phase 2
# (Unity Catalog + SQL). Auth defaults to Azure CLI/managed-identity (no PATs);
# set ARM_* / DATABRICKS_* env vars for the identity running `tofu apply`.
provider "databricks" {
  alias = "workspace"
  host  = var.databricks_workspace_url != "" ? var.databricks_workspace_url : null
}

# Account-scoped Databricks auth, needed only for the metastore + metastore
# assignment resources (account-level Unity Catalog operations).
provider "databricks" {
  alias      = "account"
  host       = "https://accounts.azuredatabricks.net"
  account_id = var.databricks_account_id != "" ? var.databricks_account_id : null
}

# Databricks authenticated AS the runner service principal, used ONLY to create
# the SP's own Git credential + Git folder (Phase 2, apply 2). Its client secret
# is produced by apply 1 (azuread_application_password → Key Vault) and fed back
# as a variable, because a provider block can't reference a resource output.
provider "databricks" {
  alias               = "runner"
  host                = var.databricks_workspace_url != "" ? var.databricks_workspace_url : null
  azure_client_id     = var.runner_client_id != "" ? var.runner_client_id : null
  azure_client_secret = var.runner_client_secret != "" ? var.runner_client_secret : null
  azure_tenant_id     = data.azurerm_client_config.current.tenant_id
}

# Microsoft Entra (for the runner app registration + service principal).
provider "azuread" {}

# Azure DevOps org (to add the runner SP to the org as code). Authenticates via
# the az-CLI Entra session of the operator (Project Collection Administrator).
provider "azuredevops" {
  org_service_url = var.azure_devops_org_url
}
