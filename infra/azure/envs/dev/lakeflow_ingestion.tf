# Phase 3 — Lakeflow Connect: CDC-ingest the Azure `sis` Postgres into
# lakehouse.bronze. A UC POSTGRESQL connection + a continuous gateway pipeline
# (extracts change data to a staging volume) + an ingestion pipeline (applies it
# to bronze streaming tables). See docs/azure-demo-plan.md.
#
# Prereq (done by the seed step, docs/azure-demo-plan.md Phase 4): the `sis` DB
# must have data + a publication + a replication slot matching the names below.

# PG admin password (KV is bootstrap-open, so readable here).
data "azurerm_key_vault_secret" "pg_admin_for_cdc" {
  name         = module.postgres.admin_password_secret_name
  key_vault_id = module.key_vault.id
}

resource "databricks_connection" "sis_postgres" {
  provider        = databricks.workspace
  name            = "edu-sis-postgres"
  connection_type = "POSTGRESQL"
  comment         = "CDC source: the education SIS Postgres."

  options = {
    host                   = module.postgres.server_fqdn
    port                   = "5432"
    user                   = module.postgres.administrator_login
    password               = data.azurerm_key_vault_secret.pg_admin_for_cdc.value
    trustServerCertificate = "true"
  }
}

# Gateway: continuous pipeline that extracts snapshot + CDC to a staging volume.
# Runs on a CLASSIC cluster — because the workspace is VNet-injected, this cluster
# lands in our VNet and reaches the PRIVATE Postgres + ADLS via the existing
# private endpoints (no public exposure). Serverless can't reach the private PG.
resource "databricks_pipeline" "sis_gateway" {
  provider   = databricks.workspace
  name       = "edu-sis-gateway"
  catalog    = "lakehouse"
  schema     = "bronze"
  continuous = true
  serverless = false

  gateway_definition {
    connection_name         = databricks_connection.sis_postgres.name
    gateway_storage_catalog = "lakehouse"
    gateway_storage_schema  = "bronze"
    gateway_storage_name    = "edu_sis_gateway_staging"
  }

  cluster {
    label        = "default"
    node_type_id = "Standard_F4s"
    num_workers  = 1
  }
}

# Ingestion: applies the staged change data into lakehouse.bronze streaming tables.
resource "databricks_pipeline" "sis_ingestion" {
  provider   = databricks.workspace
  name       = "edu-sis-ingestion"
  catalog    = "lakehouse"
  schema     = "bronze"
  serverless = true

  ingestion_definition {
    ingestion_gateway_id = databricks_pipeline.sis_gateway.id

    objects {
      schema {
        source_catalog      = var.uc_sis_source_database
        source_schema       = "sis"
        destination_catalog = "lakehouse"
        destination_schema  = "bronze"
      }
    }

    source_configurations {
      catalog {
        source_catalog = var.uc_sis_source_database
        postgres {
          slot_config {
            slot_name        = "databricks_slot"
            publication_name = "databricks_publication"
          }
        }
      }
    }
  }
}
