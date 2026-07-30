# In-workspace seed job: populate the Azure SIS Postgres + set up CDC
# (publication + slot). Runs on a classic, VNet-injected cluster so it reaches
# the PRIVATE Postgres via the private endpoint (serverless can't). Trigger it
# once before starting the Lakeflow gateway.

resource "databricks_notebook" "seed_sis" {
  provider = databricks.workspace
  source   = "${path.module}/../../databricks/seed_sis.py"
  path     = "/Shared/edu/seed_sis"
  language = "PYTHON"
}

data "databricks_spark_version" "lts" {
  provider          = databricks.workspace
  long_term_support = true
}

resource "databricks_job" "seed" {
  provider = databricks.workspace
  name     = "edu-sis-seed"

  task {
    task_key = "seed"

    notebook_task {
      notebook_path = databricks_notebook.seed_sis.path
      base_parameters = {
        pg_host     = module.postgres.server_fqdn
        pg_user     = module.postgres.administrator_login
        pg_password = data.azurerm_key_vault_secret.pg_admin_for_cdc.value
        pg_database = var.uc_sis_source_database
      }
    }

    new_cluster {
      num_workers   = 1
      spark_version = data.databricks_spark_version.lts.id
      node_type_id  = "Standard_F4s"
    }
  }
}
