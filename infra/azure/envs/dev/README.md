# envs/dev

Environment composition wiring the live modules in `infra/azure/modules/`
into a single deployable dev-sized Azure data platform: resource group,
network (VNet/subnets/NSGs/private DNS), Log Analytics, ADLS Gen2, Key
Vault, Databricks workspace, Unity Catalog (metastore/catalog/schemas/
grants), Databricks SQL warehouse, least-privilege RBAC for the Unity
Catalog access connector, a scheduled dbt build job, native Databricks AI/BI
(Lakeview) dashboards, and the persona access model (account groups + demo
service principals with row/schema-scoped grants).

The SIS system-of-record is Databricks Lakebase (`lakebase.tf`) — a
Databricks-managed Postgres project whose built-in Change Data Feed lands
changes straight into Unity Catalog (`bronze_lb`/`bronze_adm` schemas). No
Azure-hosted database, cache, or container-app runtime remains: the earlier
Postgres Flexible Server, Redis, ACR, and Superset/Lightdash/Briefer/dashapp
Container Apps bake-off are all retired (module sources kept under
`../../modules/` for reference; see main.tf's retirement notes for why each
came down).

## Prerequisites

* `tofu` (OpenTofu) on PATH.
* For a real `apply`: an authenticated Azure CLI session (`az login`) with
  Contributor + User Access Administrator on the target subscription, and a
  Databricks account-admin identity for the `databricks.account` provider.
  This repo currently has **no Azure credentials** — modules are authored and
  `tofu validate`d only (`scripts/tofu-validate.sh`), never applied.

## Offline validation (no credentials required)

```sh
export PATH="$HOME/.local/bin:$PATH"
tofu fmt -check
tofu init -backend=false
tofu validate
```

Or, for every module + this env in one shot: `../../../../scripts/tofu-validate.sh`
(`./scripts/tofu-validate.sh` from the repo root).

## Remote-state bootstrap (for a real deployment)

1. Create (out-of-band, or via a tiny separate one-off local-state `tofu`
   config) a storage account + container to hold this env's state.
2. Copy `backend.hcl.example` to `backend.hcl` (gitignored) and fill in the
   real resource group/storage account/container/key.
3. `tofu init -backend-config=backend.hcl`.

Without step 3, `tofu init` (no `-backend=false`) still works and keeps state
local — fine for a single operator, not for a team.

## Variables

Copy `dev.example.tfvars` to `dev.tfvars` (gitignored) and fill in the values
that have no safe default (`azure_subscription_id`,
`databricks_account_id`, `key_vault_administrator_object_ids`, and the Unity
Catalog metastore choice). Every SKU/size variable defaults to the
cost-sensitive dev sizing already; see each module's README for the
production-sizing variables to raise.

## Plan / apply / destroy

```sh
tofu init -backend-config=backend.hcl   # or plain `tofu init` for local state
tofu plan  -var-file=dev.tfvars
tofu apply -var-file=dev.tfvars
tofu destroy -var-file=dev.tfvars
```

(`just azure-plan`, `just azure-apply`, `just azure-destroy` wrap these.)

## Post-apply manual steps (documented, not hidden)

* Enable the workspace's "Lakebase Change Data Feed" preview (Previews page)
  before setting `lakebase_enable_cdf` / `lakebase_enable_admissions_cdf` to
  `true` — the CDF config resources fail to apply without it.
* Seed the Lakebase `sis` (and, once loaded, `admissions`) Postgres schema
  BEFORE arming its CDF config — the feed is schema-scoped and skips
  empty/absent tables. See `docs/lakebase-runbook.md`.

## Known gaps / UNTESTED

No `tofu apply`/`tofu plan` has been run anywhere in this environment (no
Azure or Databricks credentials exist here) — only `tofu validate` against
syntax/types. Real-world correctness of specific Azure API arguments (exact
diagnostic-setting category names per resource type, Container Apps
cpu/memory pairing limits, Databricks serverless SQL availability in a given
subscription/region) is not verified by `tofu validate` and would only
surface on a live `plan`/`apply`.
