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

# Microsoft Entra (for the runner app registration + service principal that runs
# the Lakeflow jobs). Note: the Databricks Git folder uses a PUBLIC GitHub repo
# (demo shortcut), so no SP-authed databricks provider / azuredevops provider /
# federated Git credential is needed. Production reverts to a private Azure
# DevOps repo + Entra-federated SP Git access (see docs/azure-demo-plan.md).
provider "azuread" {}
