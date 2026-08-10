# The dbt build as a DATABRICKS JOB (Lakeflow Jobs UI) — user ask 2026-08-06:
# "how are the dbt tasks run? I don't see them in Databricks". Until now every
# dbt build ran from the operator's shell (dbt-databricks -> the SQL
# warehouse), invisible in the workspace. This job makes the transform layer
# a first-class, scheduled, observable Databricks workload:
#
#   * native dbt task, serverless job compute for the dbt CLI (dbt-databricks
#     pinned in the environment spec, same minor as transform/dbt),
#   * SQL executes on the shared serverless warehouse (warehouse_id) — the
#     task auto-generates a profiles.yml for the project's `education`
#     profile and passes --profiles-dir, so the repo's env-var-based
#     profiles.yml is bypassed (no secrets needed in the job),
#   * project from the PUBLIC GitHub mirror (same demo-shortcut git source
#     as the Databricks Git folder — see databricks_runner.tf's comment),
#     branch integrate/viz-layer, transform/dbt subdirectory,
#   * daily 03:15 local (job timezone UTC-4) + on-demand runs for demo
#     ticks; queued so overlapping runs don't stack.
resource "databricks_job" "dbt_build" {
  provider    = databricks.workspace
  name        = "edu-dbt-build"
  description = "dbt build of the education lakehouse (staging -> gold/dq/pub/rt + ~430 tests), sourced from Lakebase CDF bronze. Runs the same command the runbooks document."

  git_source {
    url      = var.git_repo_url
    provider = "gitHub"
    branch   = "integrate/viz-layer"
  }

  environment {
    environment_key = "dbt-cli"
    spec {
      client       = "3"
      dependencies = ["dbt-databricks==1.9.8"]
    }
  }

  task {
    task_key        = "dbt_build"
    environment_key = "dbt-cli"

    dbt_task {
      source            = "GIT"
      project_directory = "transform/dbt"
      warehouse_id      = module.databricks_sql.id
      catalog           = module.unity_catalog.catalog_name
      schema            = "silver"
      # NO --target flag: the dbt task auto-generates a profiles.yml whose
      # single target is named `databricks_cluster` (not `databricks`) and
      # passes --profiles-dir; requesting our repo profile's target name
      # fails with "profile 'education' does not have a target named
      # 'databricks'" (seen live, first run). The generated default target
      # points at warehouse_id above with the job's own auth.
      #
      # Plain `dbt build`: the bronze_source() macro no longer dispatches on
      # a `lakeflow_ingestion_mode` var (Lakebase CDF is the only ingestion
      # mode now — the Lakeflow query-connector / wal2json modes it used to
      # switch between are both retired). A parallel workstream is making the
      # macro tolerant of the var being absent during the transition.
      commands = [
        "dbt deps",
        "dbt build",
      ]
    }
  }

  schedule {
    quartz_cron_expression = "0 15 3 * * ?"
    timezone_id            = "America/Port_of_Spain"
    pause_status           = "UNPAUSED"
  }

  queue {
    enabled = true
  }
}

output "dbt_job_id" {
  description = "Databricks job id for the scheduled dbt build (visible under Jobs & Pipelines)."
  value       = databricks_job.dbt_build.id
}
