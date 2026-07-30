# Unblocking a full Azure deploy of `infra/azure/envs/dev`

**Status:** the environment has only ever been `tofu validate`d. The first
credentialed `tofu plan` (2026-07-28, operator `Reza.Rajan@moe.gov.tt`, sub
`Enterprise` / `6140888a-8a0b-4efe-8d2f-eb228dbb6027`) surfaced the blockers
below. This runbook is the ordered path from "validates" to "applied, verified,
destroyed." Nothing here has been executed beyond the plan.

Work the four tracks in order. Tracks 1–3 are prerequisites; Track 4 is the
apply/verify/teardown itself.

---

## Track 1 — Access (external; you cannot self-serve these)

| Need | Why | Check / request |
|---|---|---|
| **Contributor at subscription scope** | The composition creates a *new* resource group `edu-dev-eus2-01`; you currently have Contributor on `resourceGroups/Databricks` only. | `az role assignment list --assignee b6a74db3-d833-4122-91e7-306278ebfdde --all -o table` |
| **User Access Administrator** (subscription) | The L6 `identity` module creates `azurerm_role_assignment`s (UC connector → Storage Blob Data Contributor per container **+ Storage Blob Delegator at the storage-account scope**; Superset UAMI → AcrPull + KV Secrets User). Contributor alone cannot write role assignments. | Request alongside Contributor. |
| **Storage Blob Delegator** for the UC access connector, at **storage-account** scope | UC credential vending mints a *user-delegation SAS* so VNet compute can write **managed tables**; that needs the account-level `generateUserDelegationKey` action, which the connector's per-container `Storage Blob Data Contributor` grants cannot authorize. Symptom: first managed-table write fails `PERMISSION_DENIED: Request for user delegation key is not authorized`. Declared in code (`main.tf` `storage_role_assignments`); needs an identity with role-assignment rights to apply. | See the plain-language request below; `az role assignment create` in `/tmp/storage-delegator-ask.md`. |
| **(Phase 2 only) Databricks account ID** | `unity_catalog` metastore + assignment run against `accounts.azuredatabricks.net`. **Not needed for Phase 1.** On Azure the Databricks account is auto-bound to the Entra tenant and only becomes real once the first workspace exists — so this UUID is *discoverable only after Phase 1 creates the workspace.* Then: workspace → Manage account → **Account ID**. | Leave `databricks_account_id = ""` for Phase 1; fill it in before Phase 2. |
| **(Phase 2 only) Databricks account admin** | Creating/assigning a metastore is an account-admin operation. The first account admin is bootstrapped from an **Entra Global Administrator**. | After Phase 1, an Entra Global Admin logs into the account console, self-grants/confirms account admin (and can delegate), then runs Phase 2 or grants the applying identity. |
| **(Phase 2 only) Metastore-per-region check for `eastus2`** | Azure allows exactly **one** metastore per region; `uc_create_metastore = true` fails if one exists. | In the account console → Catalog/Metastores, or `databricks metastores list` (account CLI). If one exists: set `uc_create_metastore = false` + `uc_existing_metastore_id`. Greenfield tenant → likely none → keep `true`. |

**Plain-language request for the storage role (no abbreviations):** Grant the
Unity Catalog access connector managed identity named `dbac-edu-dev-eus-01` the
role named Storage Blob Delegator, scoped to the storage account named
`stedudeveus01`, so that this managed identity can generate user delegation keys,
which the Unity Catalog credential-vending mechanism requires in order to write
managed tables from compute running inside the virtual network.

**Automatability note:** every role assignment in this environment — including
the Storage Blob Delegator grant above — is already declared in Terraform, so
the entire stack applies from code end to end *provided the applying identity
holds the User Access Administrator role on the resource group (or subscription)*.
The interactive operator holds only Contributor plus Key Vault Administrator, so
role assignments must be performed by a continuous-integration or platform
identity that has User Access Administrator; there is no manual step in the code,
only this one permission on whichever identity runs the apply.

The RP-registration 403 we hit is already handled in code
(`resource_provider_registrations = "none"` in `providers.tf`) — assumes the
target subscription's resource providers are pre-registered, which for this
subscription they are.

---

## Track 2 — Code fixes (two real defects the plan found) — ✅ DONE

Both defects below are **fixed and confirmed** by a staged substrate plan
(`Plan: 56 to add, 0 to change, 0 to destroy`, zero errors) and a full
`./scripts/tofu-validate.sh` (14 passed, 0 failed). Kept here for the record.

### Defect A — invalid `dq` storage container name — FIXED
`azurerm_storage_container` names must be **3–63 chars**; the default
`storage_containers` ships `"dq"` (2 chars) → apply aborts. `dq` is also a
first-class contract layer (`platform/contracts/platform-contract.md`), so the
*schema/namespace* `dq` must stay (Iceberg/UC/Trino allow 2-char schema names).
Only the **ADLS container** is illegal.

**Applied fix:** the default `storage_containers` entry `dq` → `dq-quality` in
both `envs/dev/variables.tf` and `modules/storage-adls/variables.tf`. The UC
schema stays `dq` (`uc_schemas` is a separate list). No mapping structure was
needed — the external-location key and RBAC scope follow the container name
automatically and stay internally consistent; the data components address the
UC schema `lakehouse.dq`, not a container path, so they're unaffected. If a
contract owner prefers `quality` or a full layer rename, that's a follow-up.

### Defect B — diagnostics `count` can't be evaluated on a first plan — FIXED
All 7 modules that call the `diagnostic-settings` submodule gate it with
`count = var.log_analytics_workspace_id != null ? 1 : 0` (network, storage,
key-vault, acr, postgres, redis, databricks-workspace). On a from-scratch plan
`module.log_analytics.id` is *known-after-apply*, so the `!= null` is
indeterminate → `Error: Invalid count argument`. (This gate is *also* what lets
each module `tofu validate` standalone with diagnostics off — so don't just
delete it.) Two fixes:

**Applied fix (single-pass clean):** added `variable "enable_diagnostics" { type
= bool; default = false }` to each of the 7 modules, changed the gate to `count
= var.enable_diagnostics ? 1 : 0` (statically known at plan), and the
composition now passes `enable_diagnostics = true` to each. Default `false`
keeps standalone `tofu validate` green (modules skip diagnostics); the
composition opts in. All 7 diagnostic settings now plan cleanly, and Phase 0
staging (below) is no longer required.

---

## Track 3 — Remote state backend (out-of-band, one-time)

The `backend "azurerm" {}` block can't bootstrap its own storage — create it
first. **Remove `envs/dev/backend_local_override.tf`** (the gitignored
local-state shim) before doing this, or you'll keep writing local state.

```sh
az group create -n rg-tfstate -l eastus2
az storage account create -n sttfstateedudev -g rg-tfstate -l eastus2 \
  --sku Standard_LRS --min-tls-version TLS1_2 --allow-blob-public-access false
az storage container create -n tfstate --account-name sttfstateedudev --auth-mode login
cp infra/azure/envs/dev/backend.hcl.example infra/azure/envs/dev/backend.hcl
# edit backend.hcl: resource_group_name, storage_account_name, container_name, key
```

(For a single operator you *may* keep local state instead and skip this — but
remote state is required for any shared/team apply.)

---

## Track 4 — Apply, verify, teardown

`dev.tfvars` already has the sub id and your object id; finalize
`databricks_account_id` and the metastore choice (Track 1) first.

The deploy is inherently **multi-phase** because the `databricks.workspace`
provider's `host` is computed from the workspace — it cannot configure until the
workspace exists. So Databricks-provider resources (`unity_catalog`,
`databricks_sql`) apply *after* the Azure substrate.

```sh
cd infra/azure/envs/dev
rm -f backend_local_override.tf            # if going to remote state
tofu init -backend-config=backend.hcl      # or plain `tofu init` for local state

# Phase 1 — Azure substrate incl. the Databricks workspace (azurerm only):
# (Defect B is fixed, so no separate log_analytics pre-apply is needed.)
tofu apply -var-file=dev.tfvars \
  -target=module.resource_group -target=module.network -target=module.storage \
  -target=module.key_vault -target=module.acr -target=module.databricks_workspace \
  -target=module.postgres -target=module.redis -target=module.identity \
  -target=module.superset

# Phase 1.5 — publish the Superset image to ACR. The IaC only *references*
# <acr>/superset:4.1.2; it does not build or push it. The image is the custom
# build in infra/local/k8s/base/superset/image (Superset 4.1.2 + Trino dialect +
# psycopg2 — the same image the local kind stack uses). Server-side build+push:
ACR_NAME=$(tofu output -raw acr_login_server | cut -d. -f1)
az acr build -r "$ACR_NAME" -t superset:4.1.2 infra/local/k8s/base/superset/image
# WRINKLE: ACR is Premium + private-endpoint-only with public access disabled,
# so ACR Tasks / docker push can be blocked from outside the VNet. For the dev
# bootstrap, either run this from a VNet-connected agent/jump host, or briefly
# open the registry for the push and re-lock it:
#   az acr update -n "$ACR_NAME" --public-network-enabled true
#   az acr build -r "$ACR_NAME" -t superset:4.1.2 infra/local/k8s/base/superset/image
#   az acr update -n "$ACR_NAME" --public-network-enabled false
# (Or set acr_enable_private_endpoint = false in dev.tfvars for a dev-only ACR.)

# Phase 2 — Unity Catalog + SQL warehouse (databricks providers now configurable):
tofu apply -var-file=dev.tfvars           # full apply, converges everything

# Post-apply manual step — the Superset init job is manual_trigger (not auto-run):
az containerapp job start --ids "$(tofu output -raw superset_init_job_id)"
```

### Verify
- `tofu output` — resource group, storage account, KV URI, workspace URL, SQL
  JDBC URL, catalog name, Superset FQDN.
- Confirm the `lakehouse` catalog + bronze/silver/gold/dq schemas exist in the
  Databricks workspace.
- Superset ingress is **internal by default** (`superset_ingress_external =
  false`) — reachable only from inside the VNet; use a jump host / Bastion, or
  set the flag true and front it with App Gateway/Front Door to reach it
  externally.

### Teardown
```sh
tofu destroy -var-file=dev.tfvars
```
Watch for: Key Vault **purge protection** is on — a destroyed vault soft-deletes
and its name is reserved during the retention window (recover, or wait, before
reusing the name). The metastore uses `force_destroy = false`; if you created it
this run, destroy detaches/deletes it, but a *pre-existing* shared metastore
(`uc_create_metastore = false`) is not yours to delete.

---

## Checklist

- [ ] Subscription Contributor + User Access Administrator granted (Track 1)
- [ ] Storage Blob Delegator granted to the UC access connector MI at storage-account scope (Track 1) — required for managed-table writes
- [ ] `databricks_account_id` obtained + applying identity is account admin
- [ ] Metastore-per-region checked → `uc_create_metastore` set correctly
- [ ] Superset image published to ACR (Phase 1.5) — built + validated locally as `superset:4.1.2`
- [x] Defect A (dq container → `dq-quality`) fixed
- [x] Defect B (diagnostics count → static toggle) fixed
- [x] `./scripts/tofu-validate.sh` green after fixes (14 passed, 0 failed)
- [ ] State backend created; `backend_local_override.tf` removed; `backend.hcl` filled
- [ ] Phase 1 → Phase 2 apply clean; `superset_init_job_id` started
- [ ] Outputs + catalog/schemas verified
- [ ] `tofu destroy` clean
