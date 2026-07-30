# Live CDC ingestion (edu-cdc): Postgres wal2json logical decoding -> Delta bronze.
#
# WHY NOT LAKEFLOW CONNECT: the managed Lakeflow Connect Postgres CDC connector
# is a preview gated at the workspace level ("CDC: This mode is not available in
# this workspace" / "contact Databricks account team to enroll"). It is NOT
# self-serve (no account/workspace Previews toggle) and NOT enable-able via API/
# Terraform, which violates the fully-automatable requirement. So we run the
# project's OWN proven CDC engine (ingestion/cdc, `edu-cdc`) instead. It produces
# the IDENTICAL CDC envelope (platform/contracts/cdc-envelope.md), so no dbt change.
#
# The gated Lakeflow gateway/ingestion pipelines + UC connection were retired
# (see scratchpad lakeflow_ingestion.tf.retired). Re-enable them if Databricks
# enrolls the account in the preview (production-faithful path).

resource "databricks_notebook" "cdc_stream" {
  provider = databricks.workspace
  source   = "${path.module}/../../databricks/cdc_stream.py"
  path     = "/Shared/edu/cdc_stream"
  language = "PYTHON"
}

resource "databricks_job" "cdc" {
  provider = databricks.workspace
  name     = "edu-sis-cdc"

  # Continuous: Databricks keeps exactly one run active and restarts the stream
  # if it ever exits. edu-cdc is at-least-once (replication feedback is sent only
  # after a batch is durably written), so a restart re-reads, never drops.
  continuous {
    pause_status = "UNPAUSED"
  }

  # Cap restart storms if the source/creds are misconfigured.
  max_concurrent_runs = 1

  task {
    task_key = "cdc"

    notebook_task {
      notebook_path = databricks_notebook.cdc_stream.path
      base_parameters = {
        pg_host = module.postgres.server_fqdn
        pg_user = module.postgres.administrator_login
        # Password read from the KV-backed secret scope (redacted), never inline.
        pg_secret_scope = databricks_secret_scope.kv.name
        pg_secret_key   = databricks_secret.pg_admin_password.key
        pg_database     = var.uc_sis_source_database
      }
    }

    # Classic VNet-injected cluster: lands in our VNet, so it reaches the PRIVATE
    # Postgres (wal2json logical replication) + ADLS via the existing private
    # endpoints. Serverless can't. (data.databricks_spark_version.lts is defined
    # in seed_job.tf.)
    new_cluster {
      num_workers   = 1
      spark_version = data.databricks_spark_version.lts.id
      node_type_id  = "Standard_F4s"
    }
  }
}
