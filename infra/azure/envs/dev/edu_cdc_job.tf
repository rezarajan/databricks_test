# Live CDC ingestion (edu-cdc): Postgres wal2json logical decoding -> Delta bronze.
#
# STATUS (2026-07-31): SUPERSEDED as the primary ingestion path by the GA
# Lakeflow Connect QUERY-BASED Postgres connector (infra/azure/envs/dev/lakeflow_ingestion.tf).
# This job is kept PAUSED as a documented fallback -- see
# docs/lakeflow-query-ingestion-runbook.md for when/how to fail back to it.
#
# WHY NOT LAKEFLOW CONNECT (history): the managed Lakeflow Connect Postgres
# CDC (gateway + replication-slot) connector is STILL a preview gated at the
# workspace level ("CDC: This mode is not available in this workspace" /
# "contact Databricks account team to enroll") as of 2026-07-31 -- verified
# against https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/postgresql-pipeline,
# which still carries the Public Preview banner. It is NOT self-serve and NOT
# enable-able via API/Terraform, which is why this self-hosted CDC engine
# (ingestion/cdc, `edu-cdc`) was built in the first place: it produces the
# IDENTICAL CDC envelope (platform/contracts/cdc-envelope.md), so no dbt
# change was needed.
#
# That gated CDC-connector attempt (gateway/ingestion pipelines + UC
# connection) was retired (see scratchpad lakeflow_ingestion.tf.retired
# referenced from earlier history) and is NOT what lakeflow_ingestion.tf
# implements now. The connector adopted in lakeflow_ingestion.tf is a
# DIFFERENT one -- QUERY-BASED, not CDC -- which is confirmed GA (no preview
# banner, no enrollment gate) and lands current-row state instead of an
# r/c/u/d envelope. See that file's header comment for the full network-path
# and bronze-semantics rationale. Re-enable THIS job (flip `pause_status` to
# "UNPAUSED") only if you need true CDC fidelity (full change history, hard
# deletes) back, or if the query-based pipeline is broken.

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
  #
  # PAUSED (2026-07-31): the always-on classic cluster was burning DBUs 24/7. We
  # are migrating live ingestion to the GA Lakeflow Connect query-based Postgres
  # connector (serverless, UC-governed). This self-hosted CDC engine is kept as a
  # selectable fallback (code + IaC intact); a PAUSED continuous job holds no
  # active run and spins up no cluster, so it costs nothing. Flip back to
  # "UNPAUSED" to resume. See infra/azure/envs/dev/lakeflow_ingestion.tf.
  continuous {
    pause_status = "PAUSED"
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
