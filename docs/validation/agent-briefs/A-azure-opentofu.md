# Slice A — Azure OpenTofu infrastructure

Persona: `.claude/agents/iac-engineer.md` (read it and follow its standards).
Also read: `instructions.md` (Infrastructure section), `CLAUDE.md`,
`platform/contracts/platform-contract.md`.

## Deliverables (all under `infra/azure/`)

Reusable modules in `infra/azure/modules/` (each: main.tf, variables.tf,
outputs.tf, versions.tf, README.md):

1. `naming` — deterministic naming: inputs project/env/location → outputs a
   name map + common tags. All other modules take names/tags from it.
2. `resource-group`
3. `network` — VNet; subnets: `databricks-host`, `databricks-container` (both
   delegated to `Microsoft.Databricks/workspaces` + NSG per Databricks vnet-injection
   requirements), `private-endpoints`, `apps` (delegated for Container Apps);
   private DNS zones (`privatelink.dfs.core.windows.net`, `blob`, `vaultcore`,
   `postgres.database.azure.com`, `redis.cache.windows.net`, `azurecr.io`) +
   VNet links.
4. `log-analytics` — workspace + a reusable `diagnostic-settings` submodule (or
   variable-driven resource) other modules use to ship logs/audit.
5. `storage-adls` — ADLS Gen2 (HNS on), containers `bronze`,`silver`,`gold`,
   `dq`,`uc-metastore`; private endpoints (dfs+blob); lifecycle + versioning
   options; diagnostics.
6. `key-vault` — RBAC-mode vault, private endpoint, diagnostics.
7. `identity` — user-assigned managed identities + service principal-less RBAC
   role assignments (Storage Blob Data Contributor scoped to containers, ACR
   pull, KV secrets user); explicit inputs for principal→role→scope tuples.
8. `databricks-workspace` — vnet-injected, secure cluster connectivity, premium
   tier, diagnostics to Log Analytics.
9. `unity-catalog` — using pinned `databricks` provider: access connector,
   metastore (or `create_metastore=false` to reuse), storage credential,
   external locations for each container, catalog `lakehouse` + schemas
   `bronze/silver/gold/dq`, grants (variable-driven principal→privileges).
10. `databricks-sql` — SQL warehouse (serverless if available, else pro),
    auto_stop_mins, small size default.
11. `acr` — private endpoint, diagnostics, admin disabled.
12. `postgres-flexible` — PG 16 flexible server, private access (delegated
    subnet or PE — choose PE), db `superset`, password generated via
    `random_password` and stored in Key Vault.
13. `redis` — Azure Cache for Redis (Basic/Standard by variable), private endpoint.
14. `superset-runtime` — Azure Container Apps environment (workload profile
    Consumption) + Superset app + init job; image from ACR (variable); env/secrets
    from Key Vault via managed identity; scale rules; ingress internal or
    external by variable.

Environment composition `infra/azure/envs/dev/`:
- providers.tf (azurerm ~> 4.x pinned exact minor, databricks ~> 1.x, random),
  backend "azurerm" present but with placeholder values in
  `backend.hcl.example` and README instructions for state bootstrap
  (`tofu init -backend-config=backend.hcl`); default workable without remote state.
- main.tf wiring all modules; variables with sane dev defaults;
  `example.tfvars`; outputs (workspace URL, storage endpoints, KV URI, etc.).
- Cost-sensitive defaults (smallest SKUs) — flag production-sizing variables.

Also create `scripts/tofu-validate.sh`: for every module and env run
`tofu fmt -check`, `tofu init -backend=false`, `tofu validate`; non-zero exit on
any failure. `tofu` is at `~/.local/bin/tofu` (add to PATH in script).

## Definition of done
`./scripts/tofu-validate.sh` passes end-to-end. Write your report (what was
built, decisions, actual validate output tail, anything UNTESTED) to
`docs/validation/agent-reports/A-azure-opentofu.md`. Do NOT edit
TASK_PROGRESS.md (orchestrator owns it).
