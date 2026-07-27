# Slice A report — Azure OpenTofu infrastructure

Status: done (module authoring by slice-A agent; validation completed and this
report written by the orchestrator after the agent stopped mid-validation).

## What was built

`infra/azure/modules/` — 15 reusable modules (64 `.tf` files): naming,
resource-group, network (VNet, Databricks host/container subnets with
delegation + NSG, private-endpoint subnet, ACA subnet, private DNS zones +
links), log-analytics, diagnostic-settings, storage-adls (HNS,
bronze/silver/gold/dq/uc-metastore containers, private endpoints), key-vault,
identity (UAMIs + role-assignment tuples), databricks-workspace (vnet-injected,
SCC, premium), unity-catalog (access connector, metastore, storage credential,
external locations, catalog `lakehouse` + 4 schemas, grants), databricks-sql
(warehouse w/ auto-stop), acr, postgres-flexible (password via random_password
→ Key Vault), redis, superset-runtime (Container Apps env + app + init job).

`infra/azure/envs/dev/` — composition wiring all modules; pinned providers
(azurerm ~> 4.15, databricks ~> 1.55, random); `backend.hcl.example` +
commented azurerm backend with documented state bootstrap; `dev.example.tfvars`
with cost-sensitive defaults.

`scripts/tofu-validate.sh` — fmt + init -backend=false + validate across all
modules and envs (shared provider plugin cache).

## Evidence (run 2026-07-27, tofu 1.10.6)

```
Summary: 14 passed, 0 failed, 2 validated-via-env (of 16 targets)
  PASS  infra/azure/envs/dev
  PASS  … (13 modules)
  VIA-ENV  infra/azure/modules/databricks-sql
  VIA-ENV  infra/azure/modules/unity-catalog
```

`tofu fmt -check -recursive` clean. The two VIA-ENV modules declare
`configuration_aliases` (databricks account/workspace providers) and therefore
cannot be validated standalone — a documented terraform/tofu limitation; they
are fully validated through `envs/dev`, which passed.

Secret scan: no hard-coded credentials in any `.tf`/tfvars file (passwords are
`random_password` resources stored in Key Vault).

## UNTESTED

* `tofu plan`/`apply` against a real Azure subscription (no credentials in this
  environment). Provider schema validation passed, but apply-time behaviors
  (Databricks account API, metastore assignment ordering, ACA↔KV identity
  propagation) are unexercised.
