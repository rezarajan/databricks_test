# Azure demo build plan — cloud-native, serverless, Lakeflow-orchestrated

Plan to make the deployed Azure platform run an end-to-end education-reporting
demo. Read `docs/azure-lessons-learned.md` first (traps), and
`docs/azure-deploy-unblock.md` for how the base platform was deployed.

## Principles (non-negotiable, per stakeholder)

- **Serverless** compute (serverless SQL warehouse + serverless pipelines/jobs).
- **All workflows orchestrated in the cloud via Databricks Lakeflow** — nothing
  runs on an operator laptop.
- **Developers work entirely inside the workspace** — the repo is a Databricks
  Git folder; edit/run notebooks + jobs there.

## Architecture

```
Azure DevOps repo ──(Entra SP, OIDC federated)──▶ Databricks Git folder
                                                        │
Databricks workspace (serverless):                      │
  Lakeflow Job "edu-pipeline" (service principal run-as):
    1. seed        datagen → Azure Postgres `sis` (+ publication/slot)
    2. ingest      Lakeflow Connect Postgres CDC: sis.* → lakehouse.bronze.*
    3. dbt          native dbt task → lakehouse.silver.* / gold.* (+ 11 metrics)
    4. quality      dq artifacts → lakehouse.dq.*
  Serverless SQL warehouse
          │
Superset (Container Apps) ──▶ serverless SQL ──▶ 3 dashboards
```

## Decisions (locked 2026-07-29)

- **A = open ADLS** (RBAC-gated; NCC is the prod alternative).
- **B = faithful** ingestion: Azure Postgres `sis` source + **Lakeflow Connect
  Postgres CDC** → bronze. Connector is a docs-gated preview but **verified
  available** on this account.
- **C = Azure DevOps** repo (remote `devops`, already pushed), accessed by
  Databricks via **Microsoft Entra service principal (OIDC federated
  credentials), no PAT**.
- **D = service principal** as the job runner (and the Git identity).
- Warehouse stays **serverless** → ADLS + Postgres are opened (bootstrap) so
  serverless compute can reach them.

## Current state

Base platform deployed + converged (see the other docs). **Phase 1 authored**
(open-ADLS + open-Postgres toggles, PG logical replication, `sis` database).
Everything below Phase 1 is not yet built.

## Phases

### Phase 1 — infra enablers (authored; apply)
`storage-adls` gets `bootstrap_public_access`; `postgres-flexible` gets
`enable_logical_replication` (wal_level=logical + max_worker_processes=16, **server
restart**), an `extra_databases=["sis"]` source DB, and `bootstrap_public_access`
+ Azure-services firewall. Composition/tfvars set `adls_bootstrap_open=true`,
`postgres_bootstrap_open=true`.
```sh
tofu apply -var-file=dev.tfvars -target=module.storage -target=module.postgres
```

### Phase 2 — job-runner service principal + Git folder

**DEMO decision (2026-07-30): use a PUBLIC GitHub repo for the Git folder.**
Databricks clones public repos anonymously, so this needs **no Git credential and
no Azure DevOps org membership** — it bypasses the `Add Users`/PCA gate entirely.
What's built for the demo:
- `azuread_application`/`_service_principal`/`_application_password` (secret → KV):
  the **job-runner** identity (runs Lakeflow jobs).
- `databricks_service_principal` (Entra-managed) + workspace assignment + UC
  grants on `lakehouse`.
- `databricks_repo` → `var.git_repo_url` (public GitHub), **no credential**,
  created via the workspace provider.
Verified no credentials are committed (state/tfvars gitignored); only non-secret
IDs appear in docs. **This is a demo shortcut** — see the production approach next.

#### Production approach (do NOT ship the public-repo shortcut)
Private Azure DevOps repo + the runner SP with **Entra-federated Git** — fully
IaC, no PAT, no UI. Three providers:
- **`azuread`**: `azuread_application` + `azuread_service_principal` +
  `azuread_application_password` (client secret → Key Vault). This is the
  job-runner + Git identity.
- **`azuredevops`**: `azuredevops_user_entitlement` to add the SP to the org
  (Basic access) + repo permission — the "org membership" as code. (Provider
  needs org-admin / Project Collection Administrator credentials.)
- **`databricks`** authenticated *as the SP* (`azure_client_id/secret/tenant`):
  ```hcl
  resource "databricks_git_credential" "sp_ado" {
    git_provider            = "azureDevOpsServicesAad"  # Entra-backed, no PAT, no UI
    is_default_for_provider = true
  }
  resource "databricks_repo" "this" { url = var.ado_repo_url }
  ```
  The `azureDevOpsServicesAad` provider makes Databricks use the SP's own Entra
  identity for Azure DevOps — no federated-credential copy-paste.
- Also register the SP in Databricks (`databricks_service_principal`, Entra-managed
  via `application_id`) + workspace assignment + UC grants (USE CATALOG/SCHEMA,
  SELECT, MODIFY, CREATE_TABLE/SCHEMA on `lakehouse`).
- **Structural note:** a provider block can't reference a resource-created secret,
  so split into two applies (create SP+secret → configure the SP-authed git
  credential + repo). Same pattern as the Databricks docs; fully automated in CI.

Ref: [Manage Git folders with Terraform](https://learn.microsoft.com/en-us/azure/databricks/repos/automate-with-terraform)
(`azureDevOpsServicesAad`).

#### Phase 2 status + gotchas (applied 2026-07-29/30)
Applied and in state: Entra app+SP (with `owners = [caller]` — the provider
creates ownerless apps otherwise, which then 403 on SP/password creation),
`azuread_application_password` → Key Vault, Databricks SP registration,
workspace assignment, UC grants. Two `time_sleep`s handle AAD replication +
AAD→Azure-DevOps sync races.

**The one gated step: adding the runner SP to the Azure DevOps org.** This needs
the org `Add Users` permission (Project Collection Administrator). Do NOT grant a
*person* PCA. Canonical access design — pick one:

- **Option B (dedicated automation SP, CI-managed):** a purpose-built, non-human
  automation SP holds the org user-management right (PCA, or Member Entitlement
  Management if the org delegates it); CI auths the `azuredevops` provider as it
  via Entra OIDC federation, and it adds the runner SP from code. Elevated right
  lives on a locked-down automation identity, never a human.
- **Option C (identity-governed, separation of duties):** IT adds the runner SP
  (and devs) to an Entra security group synced to the org via a group rule
  (Basic + repo read); we DROP `azuredevops_service_principal_entitlement` and
  just reference the SP. Our pipeline holds no org-admin rights at all.

C is the cleaner posture if the org already does Entra-group→ADO governance;
B keeps org membership self-managed by the pipeline. The admin request for both
is drafted (see the team's `ado-admin-request` note). Also delete two ownerless
orphan apps left by earlier failed runs.

### Phase 3 — Lakeflow Connect ingestion (sis → bronze)
- **`databricks_connection`** type `POSTGRESQL` (options: host/port/user/password/
  trustServerCertificate — NOT `database`), creds from Key Vault.
- **Gateway pipeline** (`databricks_pipeline` with `gateway_definition`,
  continuous) — extracts CDC to a UC staging volume.
- **Ingestion pipeline** (`databricks_pipeline` with `ingestion_definition`,
  `source_type=POSTGRESQL`) mapping `sis.*` → `lakehouse.bronze.*`, with
  `slot_config { slot_name, publication_name }`.
- Reference: [PostgreSQL ingestion pipeline](https://learn.microsoft.com/en-us/azure/databricks/ingestion/lakeflow-connect/postgresql-pipeline)
  and the [lakeflow-connect-terraform](https://github.com/databricks-solutions/lakeflow-connect-terraform/) example repo.

### Phase 4 — seed + transform + quality, chained in one Lakeflow Job
- **Seed task** — runs datagen (notebook/wheel from the Git folder) against the
  `sis` DB, sets tables to replica identity DEFAULT/FULL, and creates the
  **publication + replication slot** the connector references.
- **dbt task** — native Databricks `dbt` task against the serverless warehouse,
  project from the Git folder; enable the (currently commented) `databricks`
  profile in `transform/dbt/profiles.yml` and supply `DBT_DATABRICKS_HOST/
  HTTP_PATH/TOKEN` (SP/warehouse).
- **quality task** — the quality loader adapted to write `dq.*` via the warehouse
  (add a Databricks connection path; today it's Trino-only).
- Wire seed → (gateway/ingestion running) → dbt → quality as a **`databricks_job`**,
  run-as the SP, serverless.

### Phase 5 — Superset → serverless SQL
Replace the Trino connection asset (`reporting/superset/assets/databases/
lakehouse.yaml`, currently `trino://dbt@trino:8080`) with a **Databricks SQL**
connection (host/http_path/token to the serverless warehouse); re-import assets.
Superset runs in the `apps` subnet and reaches the workspace URL outbound.

### Phase 6 — run + verify
Trigger the Lakeflow Job; confirm `bronze → silver → gold → dq` populate and the
3 dashboards (Executive Overview, Attendance Ops, Data Quality) render.

## Open prerequisites

- Repo pushed to Azure DevOps `devops` ✅ (done).
- The job-runner SP needs **Basic+ access in the Azure DevOps org** (external).
- Confirm the serverless warehouse can read ADLS once `adls_bootstrap_open` is
  applied (first query is the test).

## Production follow-ups (not in the demo)

- Re-lock ADLS/Postgres/KV/ACR to private-only via a **jump host / in-VNet CI
  runner** + NCC (Bastion was ruled too costly for dev).
- Wire Azure Redis into Superset (access key → KV → `REDIS_PASSWORD`; on
  SimpleCache today).
- Clean the stray `rg-permcheck-deleteme` RG.
