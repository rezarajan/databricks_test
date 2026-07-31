# Superset runtime: a Consumption-workload-profile Container Apps Environment
# (VNet-integrated via the delegated `apps` subnet), the Superset web app, and
# a one-shot init job (db migration + `superset init` + admin bootstrap).
#
# Secrets (Flask SECRET_KEY, initial admin password, Postgres password) are
# referenced from Key Vault via the caller-supplied user-assigned identity —
# no plaintext secret ever appears in the Container App/Job spec or state
# beyond the two values this module itself generates and immediately stores
# in Key Vault.

resource "random_password" "flask_secret_key" {
  length  = 42
  special = false
}

resource "random_password" "admin_password" {
  length           = 20
  special          = true
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!#$%&*-_="
}

resource "azurerm_key_vault_secret" "flask_secret_key" {
  name         = "${var.name_app}-secret-key"
  value        = random_password.flask_secret_key.result
  key_vault_id = var.key_vault_id
  content_type = "text/plain"
}

resource "azurerm_key_vault_secret" "admin_password" {
  name         = "${var.name_app}-admin-password"
  value        = random_password.admin_password.result
  key_vault_id = var.key_vault_id
  content_type = "text/plain"
}

locals {
  # Superset's docker image reads its Postgres/Redis/secret-key config from
  # environment variables via a superset_config.py that the reporting/superset
  # slice provides; this module only guarantees the variables exist.
  #
  # Databricks env vars are appended only when databricks_token_secret_id is
  # set (optional/additive -- callers that don't wire a Databricks connection,
  # e.g. local kind via its own ConfigMap-mounted superset_config.py, are
  # unaffected). Host/http_path/catalog/schema are plain values; the PAT
  # itself is a Key Vault-backed secret env var (DATABRICKS_TOKEN), read by
  # superset_config.py's SQLALCHEMY_CUSTOM_PASSWORD_STORE hook.
  common_env = concat(
    [
      { name = "DATABASE_DIALECT", value = "postgresql+psycopg2", secret_name = null },
      { name = "DATABASE_HOST", value = var.postgres_host, secret_name = null },
      { name = "DATABASE_PORT", value = tostring(var.postgres_port), secret_name = null },
      { name = "DATABASE_DB", value = var.postgres_db, secret_name = null },
      { name = "DATABASE_USER", value = var.postgres_user, secret_name = null },
      { name = "DATABASE_PASSWORD", value = null, secret_name = "db-password" },
      { name = "REDIS_HOST", value = var.redis_host, secret_name = null },
      { name = "REDIS_PORT", value = tostring(var.redis_port), secret_name = null },
      { name = "REDIS_SSL", value = "true", secret_name = null },
      { name = "SUPERSET_SECRET_KEY", value = null, secret_name = "superset-secret-key" },
    ],
    var.databricks_token_secret_id != null ? [
      { name = "DATABRICKS_HOST", value = var.databricks_host, secret_name = null },
      { name = "DATABRICKS_HTTP_PATH", value = var.databricks_http_path, secret_name = null },
      { name = "DATABRICKS_CATALOG", value = var.databricks_catalog, secret_name = null },
      { name = "DATABRICKS_SCHEMA", value = var.databricks_schema, secret_name = null },
      { name = "DATABRICKS_TOKEN", value = null, secret_name = "databricks-token" },
    ] : []
  )

  init_env = concat(local.common_env, [
    { name = "ADMIN_PASSWORD", value = null, secret_name = "admin-password" },
  ])

  # Extra `secret {}` blocks (beyond the two always-present ones below),
  # populated only when a Databricks token secret is wired in.
  databricks_secrets = var.databricks_token_secret_id != null ? [
    { name = "databricks-token", key_vault_secret_id = var.databricks_token_secret_id },
  ] : []
}

resource "azurerm_container_app_environment" "this" {
  name                = var.name_environment
  resource_group_name = var.resource_group_name
  location            = var.location

  log_analytics_workspace_id     = var.log_analytics_workspace_id
  infrastructure_subnet_id       = var.subnet_id_apps
  internal_load_balancer_enabled = !var.ingress_external

  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  tags = var.tags
}

resource "azurerm_container_app" "superset" {
  name                         = var.name_app
  resource_group_name          = var.resource_group_name
  container_app_environment_id = azurerm_container_app_environment.this.id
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
    name                = "superset-secret-key"
    key_vault_secret_id = azurerm_key_vault_secret.flask_secret_key.id
    identity            = var.user_assigned_identity_id
  }

  secret {
    name                = "db-password"
    key_vault_secret_id = var.postgres_password_secret_id
    identity            = var.user_assigned_identity_id
  }

  dynamic "secret" {
    for_each = local.databricks_secrets
    content {
      name                = secret.value.name
      key_vault_secret_id = secret.value.key_vault_secret_id
      identity            = var.user_assigned_identity_id
    }
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    container {
      name   = "superset"
      image  = var.image
      cpu    = var.cpu
      memory = var.memory

      dynamic "env" {
        for_each = local.common_env
        content {
          name        = env.value.name
          value       = env.value.value
          secret_name = env.value.secret_name
        }
      }

      liveness_probe {
        transport = "HTTP"
        port      = 8088
        path      = "/health"
      }

      readiness_probe {
        transport = "HTTP"
        port      = 8088
        path      = "/health"
      }
    }

    http_scale_rule {
      name                = "http-concurrency"
      concurrent_requests = 20
    }
  }

  ingress {
    external_enabled = var.ingress_external
    target_port      = 8088
    transport        = "auto"

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }
}

resource "azurerm_container_app_job" "init" {
  name                         = var.name_init_job
  resource_group_name          = var.resource_group_name
  location                     = var.location
  container_app_environment_id = azurerm_container_app_environment.this.id
  workload_profile_name        = "Consumption"
  tags                         = var.tags

  replica_timeout_in_seconds = 1800
  replica_retry_limit        = 1

  manual_trigger_config {
    parallelism              = 1
    replica_completion_count = 1
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [var.user_assigned_identity_id]
  }

  registry {
    server   = var.acr_login_server
    identity = var.user_assigned_identity_id
  }

  secret {
    name                = "superset-secret-key"
    key_vault_secret_id = azurerm_key_vault_secret.flask_secret_key.id
    identity            = var.user_assigned_identity_id
  }

  secret {
    name                = "db-password"
    key_vault_secret_id = var.postgres_password_secret_id
    identity            = var.user_assigned_identity_id
  }

  secret {
    name                = "admin-password"
    key_vault_secret_id = azurerm_key_vault_secret.admin_password.id
    identity            = var.user_assigned_identity_id
  }

  dynamic "secret" {
    for_each = local.databricks_secrets
    content {
      name                = secret.value.name
      key_vault_secret_id = secret.value.key_vault_secret_id
      identity            = var.user_assigned_identity_id
    }
  }

  template {
    container {
      name    = "superset-init"
      image   = var.image
      cpu     = var.cpu
      memory  = var.memory
      command = ["/bin/sh", "-c", var.init_command]

      dynamic "env" {
        for_each = local.init_env
        content {
          name        = env.value.name
          value       = env.value.value
          secret_name = env.value.secret_name
        }
      }
    }
  }
}
