# Deterministic naming module.
#
# Every other module/resource in this codebase derives its name from
# `module.naming.names[<key>]` and its tags from `module.naming.tags`, so that
# renaming conventions only ever need to change in one place.

locals {
  # Common Azure region abbreviations. Falls back to a truncated slug for any
  # region not in the map so the module never fails on an unlisted region.
  location_abbreviations = {
    eastus        = "eus"
    eastus2       = "eus2"
    centralus     = "cus"
    westus        = "wus"
    westus2       = "wus2"
    westus3       = "wus3"
    northeurope   = "neu"
    westeurope    = "weu"
    uksouth       = "uks"
    ukwest        = "ukw"
    southeastasia = "sea"
    eastasia      = "ea"
    australiaeast = "aue"
    canadacentral = "cac"
    brazilsouth   = "brs"
    japaneast     = "jpe"
    centralindia  = "cin"
  }

  location_short = lookup(
    local.location_abbreviations,
    lower(var.location),
    substr(lower(replace(var.location, "/[^a-z0-9]/", "")), 0, 6)
  )

  # Generic dash-delimited prefix usable by any resource type that allows
  # hyphens (most do): <project>-<env>-<location>-<instance>-<suffix>
  prefix = "${var.project}-${var.environment}-${local.location_short}-${var.instance}"

  # Compact alnum-only token for resource types that forbid hyphens and/or
  # enforce short max lengths (storage accounts, Key Vault, ACR, ADLS).
  compact_prefix = "${var.project}${var.environment}${local.location_short}${var.instance}"

  names = {
    resource_group              = "rg-${local.prefix}"
    vnet                        = "vnet-${local.prefix}"
    nsg_databricks_host         = "nsg-${local.prefix}-dbx-host"
    nsg_databricks_container    = "nsg-${local.prefix}-dbx-ctr"
    nsg_private_endpoints       = "nsg-${local.prefix}-pe"
    nsg_apps                    = "nsg-${local.prefix}-apps"
    subnet_databricks_host      = "snet-${local.prefix}-dbx-host"
    subnet_databricks_container = "snet-${local.prefix}-dbx-ctr"
    subnet_private_endpoints    = "snet-${local.prefix}-pe"
    subnet_apps                 = "snet-${local.prefix}-apps"
    log_analytics               = "log-${local.prefix}"
    storage_account             = substr("st${local.compact_prefix}", 0, 24)
    key_vault                   = substr("kv-${local.prefix}", 0, 24)
    databricks_workspace        = "dbw-${local.prefix}"
    databricks_managed_rg       = "rg-${local.prefix}-dbw-managed"
    databricks_access_connector = "dbac-${local.prefix}"
    databricks_sql_warehouse    = "dbsql-${local.prefix}"
    acr                         = substr("acr${local.compact_prefix}", 0, 50)
    postgres                    = "psql-${local.prefix}"
    redis                       = "redis-${local.prefix}"
    container_apps_env          = "cae-${local.prefix}"
    superset_app                = "ca-${local.prefix}-superset"
    superset_init_job           = "caj-${local.prefix}-superset-init"
    lightdash_app               = "ca-${local.prefix}-lightdash"
    lightdash_environment       = "cae-${local.prefix}-lightdash"
    dashapp_app                 = "ca-${local.prefix}-dashapp"
    identity_workload           = "id-${local.prefix}-workload"
    identity_superset           = "id-${local.prefix}-superset"
    identity_lightdash          = "id-${local.prefix}-lightdash"
    identity_dashapp            = "id-${local.prefix}-dashapp"
    unity_catalog               = "lakehouse"

    # Stream D -- Briefer (docs/plans/phase-next.md). Its own Container Apps
    # Environment (isolated blast radius from Superset's, matching the
    # per-stream "distinct resource names" rule) hosting three resources: the
    # user-facing app tier (nginx+web+api+ai sidecars), the Python/Jupyter
    # execution runtime (where Databricks python-block queries actually run),
    # and a one-shot Prisma migration job.
    briefer_container_apps_env = "cae-${local.prefix}-briefer"
    briefer_app                = "ca-${local.prefix}-briefer"
    # Suffixes abbreviated (-jup/-mig) to keep these under Azure Container
    # Apps' 32-char name limit: "...-briefer-jupyter"/"-briefer-migrate" are
    # 33/34 chars. These are internal sub-resources (Briefer's Jupyter runtime
    # + a one-shot Prisma migration job), not the user-facing app.
    briefer_jupyter_app        = "ca-${local.prefix}-briefer-jup"
    briefer_migrate_job        = "caj-${local.prefix}-briefer-mig"
    identity_briefer           = "id-${local.prefix}-briefer"
  }

  common_tags = merge(
    {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "OpenTofu"
      Owner       = var.owner
    },
    var.cost_center != "" ? { CostCenter = var.cost_center } : {},
    var.extra_tags,
  )
}
