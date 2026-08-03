# dashapp-runtime: the bespoke Next.js/Tailwind/DaisyUI analytics front-end,
# as a single Container App on an existing (shared) Consumption Container
# Apps Environment. Unlike superset-runtime, there is no init job (Next.js
# has no migration/bootstrap step) and no app-owned Postgres/Redis -- the
# only backing service is the Databricks SQL warehouse, reached server-side
# over the REST Statement Execution API using a Key Vault-backed token.
#
# Security posture (this is the point of Stream E): the Databricks token
# never appears in the browser. It is injected as a Container Apps `secret`
# sourced from Key Vault, exposed to the container ONLY as the
# DATABRICKS_TOKEN env var, and read server-side by lib/databricks.ts (a
# Next.js `server-only` module). The app's Server Components call that
# module directly -- there is no client-callable "run arbitrary SQL" API
# route; the allow-listed query registry (lib/queries.ts) is the only code
# path to the warehouse.

resource "azurerm_container_app" "dashapp" {
  name                         = var.name_app
  resource_group_name          = var.resource_group_name
  container_app_environment_id = var.container_app_environment_id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [var.user_assigned_identity_id]
  }

  registry {
    server   = var.acr_login_server
    identity = var.user_assigned_identity_id
  }

  secret {
    name                = "databricks-token"
    key_vault_secret_id = var.databricks_token_secret_id
    identity            = var.user_assigned_identity_id
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    container {
      name   = "dashapp"
      image  = var.image
      cpu    = var.cpu
      memory = var.memory

      env {
        name  = "DATABRICKS_HOST"
        value = var.databricks_host
      }
      env {
        name  = "DATABRICKS_WAREHOUSE_ID"
        value = var.databricks_warehouse_id
      }
      env {
        name  = "DATABRICKS_CATALOG"
        value = var.databricks_catalog
      }
      env {
        name  = "DATABRICKS_GOLD_SCHEMA"
        value = var.databricks_gold_schema
      }
      env {
        name  = "DATABRICKS_DQ_SCHEMA"
        value = var.databricks_dq_schema
      }
      env {
        name        = "DATABRICKS_TOKEN"
        secret_name = "databricks-token"
      }
      env {
        name  = "PORT"
        value = "8080"
      }
      env {
        name  = "HOSTNAME"
        value = "0.0.0.0"
      }

      liveness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/api/health"
      }

      readiness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/api/health"
      }
    }

    http_scale_rule {
      name                = "http-concurrency"
      concurrent_requests = 30
    }
  }

  ingress {
    external_enabled = var.ingress_external
    target_port      = 8080
    transport        = "auto"

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }
}
