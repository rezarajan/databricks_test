# Azure deployment — lessons learned (things that bit us)

Hard-won gotchas from taking `infra/azure/` from validate-only to a live,
converged deployment (2026-07-28/29). Each entry: **symptom → cause → fix**.
A future agent should skim this before touching the Azure path so the same
traps aren't re-hit. Cross-references: `docs/azure-deploy-unblock.md` (deploy
runbook), `docs/azure-demo-plan.md` (the cloud-native demo build).

**Meta-lesson:** verify against *current* docs / live state, not built-in
knowledge — cloud UIs, CLIs, and preview gates move fast, and several of the
items below contradicted the first thing we assumed.

---

## Permissions & identity

- **RG-scoped Contributor can't create the platform.** The operator had
  Contributor + User Access Administrator scoped to *one existing RG* only.
  Consequences: can't create a new resource group, can't do subscription-level
  role assignments, can't register resource providers. → Deploy into the
  existing RG (`create_resource_group=false` + a `data.azurerm_resource_group`),
  and get the specific extra grants below.
- **Resource-provider registration needs subscription scope.** `azurerm`
  auto-registers RPs on startup → 403 for a least-privileged operator. → Set
  `resource_provider_registrations = "none"` on the provider and have an admin
  pre-register the RPs. `Microsoft.App` (Container Apps) was the one not
  registered and blocked Superset; everything else was already registered.
- **Databricks workspace forces a subscription-level managed RG.** A classic
  workspace *always* creates a second, system-locked managed RG at subscription
  scope. There is **no single-RG option**. Creating it needs subscription
  Contributor/Owner *or* a custom role with
  `Microsoft.Resources/subscriptions/resourceGroups/write` (+ deployments/* +
  `Microsoft.Databricks/*`). RG-scoped rights are insufficient.
- **PIM "Eligible" ≠ "Active".** An eligible role does nothing until activated
  (JIT) — and `az role assignment list` only shows *active* roles, so an
  eligible grant looks absent. Activate via `entra.microsoft.com → Identity
  Governance → PIM → My roles → Azure resources` (the portal moved off
  `portal.azure.com`), or the `roleAssignmentScheduleRequests` API. In our case
  it turned out to be an *active* custom role (`MOE Data Manager`) that simply
  lacked `Microsoft.App/register/action` — inspect the role's actions before
  assuming activation is the problem.
- **Databricks account admin is not an Azure RBAC role.** On Azure the
  Databricks account is auto-bound to the Entra tenant (no separate signup);
  account admin is bootstrapped from an Entra Global Admin and lives in the
  Databricks account console — it will *never* show in `az role assignment`.
  Verify it via the account API (a metastores GET returning 200 = you're an
  account admin). The account ID only exists once a workspace exists.

## Networking & private endpoints

- **Data-plane writes fail from outside the VNet even with RBAC.** Key Vault
  secret writes 403'd (`ForbiddenByConnection`) because the operator ran `tofu`
  outside the VNet. This is a *network* rejection, not RBAC.
- **`ip_rules` are ignored while public access is Disabled.** Adding a KV
  firewall allowlist does nothing unless `public_network_access_enabled=true`
  (Selected-networks). And the egress IP was dynamic, so pinning one IP was
  unreliable → we used `default_action=Allow` (public but Entra-RBAC-gated) for
  the bootstrap. Same pattern applied to ACR and, for the demo, ADLS + Postgres.
- **Re-locking Key Vault breaks Terraform itself.** Every `tofu plan/apply`
  *reads* KV secret values (data plane). With KV private and tofu outside the
  VNet, even `plan` 403s. → KV can only go back to private-only once tofu runs
  *inside* the VNet (jump host / in-VNet CI runner). Bastion was ruled too
  costly for dev, so the bootstrap-open (RBAC-gated) posture is accepted for
  now; re-lock is a production task.
- **Serverless compute can't reach private storage/DB.** Serverless Databricks
  runs in Databricks' network, not our VNet, so it can't reach a private ADLS or
  Postgres. Options: open them (RBAC/password+TLS gated, the dev choice) or a
  Network Connectivity Config (NCC) with private endpoints (prod). A *classic*
  VNet-injected warehouse would reach them privately but we chose serverless.

## Terraform / OpenTofu mechanics

- **`tofu init -backend=false` is validate-only** — it does NOT permit
  `plan`/`apply`. For local-state operations while the `backend "azurerm" {}`
  block exists, drop a gitignored `backend_local_override.tf` with
  `terraform { backend "local" {} }` and `init -reconfigure`.
- **`count`/`for_each` can't depend on values known only after apply.** The
  diagnostics submodule gated `count` on the computed
  `log_analytics_workspace_id` → "Invalid count argument" on a from-scratch
  plan. → Gate on a *static* bool (`enable_diagnostics`) instead.
- **A provider whose config depends on a computed value breaks whole-graph ops.**
  `databricks.workspace` host = the workspace module output made the provider
  "unknown until apply", which broke `import` and un-targeted `plan`. → Drive the
  host from a variable (`databricks_workspace_url`), set from the workspace
  output between phases. Databricks greenfield is inherently a two-pass deploy.
- **Idempotent PUT resources get adopted by apply, not import.** The
  `databricks_metastore_assignment` (idempotent) was created by `apply` against
  an already-assigned workspace, so a later `import` failed "already managed."
  Don't pre-stage imports for upsert-style resources.
- **Interrupted applies orphan resources.** A killed apply left Redis created in
  Azure but absent from state → "already exists" → `tofu import` to reconcile.
- **`-target` leaves the config un-converged.** After phased `-target` applies,
  run a full `tofu plan` and expect/clean up in-place drift before declaring done.

## Azure resource specifics

- **Storage container names must be 3–63 chars.** The `dq` layer container was
  invalid → renamed the *container* to `dq-quality` (the UC *schema* stays `dq`;
  container name ≠ schema name).
- **Blob versioning is incompatible with hierarchical namespace (ADLS Gen2).**
  `versioning_enabled=true` + `is_hns_enabled=true` is rejected → versioning off
  (ADLS relies on soft-delete).
- **Databricks subnet delegation drifts.** Azure adds
  `prepare`/`unprepareNetworkPolicies` actions to the VNet-injection delegation
  at workspace-create time; declaring only `join/action` leaves a perpetual
  diff → declare all three.
- **Container App `workload_profile_name` drifts to null.** Azure assigns
  `Consumption` in a Consumption env; set it explicitly to match.
- **Azure PG Flexible logical replication** needs `wal_level=logical` +
  `max_worker_processes>=16` (server restart), a replication role, publications,
  and replication slots (the last two are data-plane SQL, done by the seed job).

## Databricks / Unity Catalog

- **One metastore per region, and new workspaces auto-attach.** An eastus
  metastore already existed (`metastore_azure_eastus`, System-created) and the
  new workspace was auto-assigned to it. → `uc_create_metastore=false` +
  `uc_existing_metastore_id`; adopt the auto-assignment (it's idempotent).
- **External-location URLs must be `abfss://`.** UC rejects the raw
  `https://<acct>.dfs.core.windows.net/<container>/` DFS endpoint. Use
  `abfss://<container>@<acct>.dfs.core.windows.net/`.
- **External-location validation fails against private ADLS.** The control plane
  can't reach a private storage to validate at create time → `skip_validation=true`
  (access is real from VNet/serverless compute via the connector's RBAC).
- **A Default-Storage metastore has no storage root**, so a catalog created
  without a location fails → give the catalog an explicit `storage_root` within
  an owned external location.
- **`databricks_metastore_assignment.default_catalog_name` is deprecated** → use
  `databricks_default_namespace_setting`.
- **Lakeflow Connect Postgres CDC is a workspace-gated Public Preview — the
  *connection* type is available but the *CDC ingestion pipeline* is not.**
  Creating a `POSTGRESQL` UC connection succeeds (that's Lakehouse Federation,
  query-based, GA; options host/port/user/password/trustServerCertificate, NOT
  `database`), which misled an earlier probe into thinking CDC was enabled. It is
  not: the gateway pipeline fails `Ingestion source 'POSTGRESQL' is not supported
  in your workspace`, the account/workspace Previews pages have no toggle (not
  self-serve, not Settings-API-enableable), and the Data Ingestion wizard says
  "CDC: This mode is not available in this workspace." Enabling it requires
  Databricks *account-team enrollment* — an external gate. We pivoted to running
  the project's own `edu-cdc` (wal2json → Delta) as a continuous Databricks job.
- **UC managed-table writes need `generateUserDelegationKey` at *storage-account*
  scope.** UC credential vending mints a user-delegation SAS for VNet compute;
  that action lives at the account/blobService level, so per-container
  `Storage Blob Data Contributor` grants can't authorize it — the first managed
  table fails `PERMISSION_DENIED: Request for user delegation key is not
  authorized`. Fix: add `Storage Blob Delegator` (that one action) at the storage
  *account* scope (least-privilege; data access stays container-scoped), or
  `Storage Blob Data Contributor` at account scope (Databricks' documented,
  broader pattern). `skip_validation=true` on the external location hides this
  until the first real write; nothing that only reads or creates schemas
  (Superset, serverless SQL, catalog/schema DDL) trips it.

## Superset (Container Apps)

- **Superset silently used SQLite.** The image had no `superset_config.py`, so
  the `DATABASE_*` env vars did nothing and Superset defaulted to ephemeral
  SQLite → the init job created the admin in a throwaway DB → login failed. → Bake
  an env-driven `superset_config.py` into the image (local k8s mounts its own
  over it). It must **URL-encode** the generated DB password, set Postgres
  `sslmode=require`, read `SECRET_KEY` from env, and be Redis-over-TLS aware.
- **The init job's `create-admin || true` masks failures.** The job reports
  "Succeeded" even if admin creation failed → "Succeeded" ≠ admin exists. Check
  the actual logs for `Admin User admin created` and `PostgresqlImpl` (not
  `SQLiteImpl`).
- **Image tag hygiene.** The Azure tag (`4.1.1`) didn't match the Dockerfile base
  (`4.1.2`); bump the tag on any image change so Container Apps pulls it.

## Automation discipline

- **Don't accept a UI walkthrough as the only path — find the IaC one.** The
  Databricks `automate-with-ms-entra` doc describes a manual copy-paste Entra
  federation handshake for Git; it looked un-automatable. But
  `automate-with-terraform` shows the fully-IaC path:
  `databricks_git_credential { git_provider = "azureDevOpsServicesAad" }`
  (Entra-backed, no PAT, no UI) applied via a `databricks` provider authed *as
  the SP*, plus the `azuread` and `azuredevops` providers for the app/SP and org
  membership. Rule: the entire stack must rebuild from `terraform apply` — if a
  step looks manual, dig for the API/provider resource before conceding.
- **Provider blocks can't reference resource-created secrets** → legitimately-IaC
  flows sometimes need two `apply`s (create SP+secret → configure the SP-authed
  provider). That's still full automation (CI runs both), not a manual step.

## Tooling & workflow

- **Terraform Registry pages are JS shells** for WebFetch (empty content). Fetch
  the provider docs from GitHub raw
  (`raw.githubusercontent.com/<provider>/.../docs/resources/<name>.md`).
- **Some `az` extensions may be absent** (`containerapp`, `log-analytics`) and
  pip-install can fail in the environment → query via REST (`az rest`, the Log
  Analytics `api.loganalytics.io/v1/query` endpoint) instead.
- **Azure Cache for Redis provisions slowly** (~15–30 min) — it shows in the
  portal instantly but `tofu` correctly blocks until `Succeeded`; not a hang.
- **Don't over-open by accident.** A permission-probe created a throwaway RG the
  operator couldn't delete (role had `resourceGroups/write` but not `/delete`) —
  the stray `rg-permcheck-deleteme` still needs admin cleanup.
