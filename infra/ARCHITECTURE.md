# OpenTofu Project — Architecture Rundown

Onboarding guide to `infra/azure/`, the OpenTofu codebase that provisions the
target-state Azure data platform.

`infra/` has two halves. **`infra/azure/`** is the OpenTofu project (target-state
Azure platform); **`infra/local/`** is the kind + kustomize parity stack that
stands in for it during development. This document covers the OpenTofu half in
depth, with a note at the end on how the two map onto each other.

---

## 1. Layered architecture diagram

```mermaid
flowchart TB

%% ============================================================
%% L0 — AUTHORING / STATE PLANE (not Azure resources)
%% ============================================================
subgraph L0["L0 · Authoring &amp; State Plane — envs/dev/"]
  direction LR
  TFVARS["dev.tfvars<br/><i>gitignored; only *.example.tfvars tracked</i>"]
  BACKEND["backend.hcl → backend &quot;azurerm&quot; {}<br/><i>empty block; -backend-config at init</i>"]
  LOCK[".terraform.lock.hcl ×15<br/><i>committed: azurerm 4.81.0 · databricks 1.122.0 · random 3.9.0</i>"]
  PAZ["provider azurerm<br/><i>default alias</i>"]
  PDBW["provider databricks.workspace<br/><i>host = workspace_url</i>"]
  PDBA["provider databricks.account<br/><i>accounts.azuredatabricks.net</i>"]
end

%% ============================================================
%% L1 — FOUNDATION
%% ============================================================
subgraph L1["L1 · Foundation — names, container, telemetry sink"]
  direction LR
  NAMING["<b>naming</b><br/>pure-logic, zero resources<br/>names{} + tags{} + prefix"]
  RG["<b>resource-group</b><br/>azurerm_resource_group"]
  LAW["<b>log-analytics</b><br/>workspace · 30d retention"]
end

%% ============================================================
%% L2 — NETWORK
%% ============================================================
subgraph L2["L2 · Network — private-by-default perimeter · 10.20.0.0/16"]
  direction LR
  VNET["<b>network</b> · VNet + 4 NSGs"]
  SNDBH["snet dbx-host /24<br/><i>delegated Microsoft.Databricks</i>"]
  SNDBC["snet dbx-ctr /24<br/><i>delegated Microsoft.Databricks</i>"]
  SNPE["snet private-endpoints /26<br/><i>PE net-policies disabled</i>"]
  SNAPP["snet apps /27<br/><i>delegated Microsoft.App</i>"]
  DNS["6 × private DNS zones + VNet links<br/><i>dfs · blob · vaultcore · postgres · redis · azurecr</i>"]
  VNET --- SNDBH & SNDBC & SNPE & SNAPP & DNS
end

%% ============================================================
%% L3 — DURABLE STATE
%% ============================================================
subgraph L3["L3 · Durable State — data, secrets, artifacts · all public access = false"]
  direction LR
  ADLS["<b>storage-adls</b><br/>HNS=true · TLS1.2 · 14d soft-delete<br/>containers: bronze silver gold dq uc-metastore<br/>lifecycle: bronze→cool@30d<br/>PE ×2 (dfs, blob)"]
  KV["<b>key-vault</b><br/>RBAC auth · purge protection<br/>network_acls deny · PE"]
  ACR["<b>acr</b> · Premium<br/>admin_enabled=false · PE"]
end

%% ============================================================
%% L4 — LAKEHOUSE COMPUTE & GOVERNANCE
%% ============================================================
subgraph L4["L4 · Lakehouse Compute &amp; Governance"]
  direction LR
  DBW["<b>databricks-workspace</b><br/>VNet-injected · no_public_ip<br/>managed RG"]
  UC["<b>unity-catalog</b><br/>access connector (SystemAssigned MI)<br/>metastore → storage credential<br/>→ external locations ×5<br/>→ catalog &quot;lakehouse&quot;<br/>→ schemas bronze/silver/gold/dq<br/>→ grants"]
  SQL["<b>databricks-sql</b><br/>serverless PRO 2X-Small<br/>auto_stop 10m · COST_OPTIMIZED"]
end

%% ============================================================
%% L5 — APP BACKING SERVICES
%% ============================================================
subgraph L5["L5 · Superset Backing Services"]
  direction LR
  PG["<b>postgres-flexible</b> · B1ms<br/>random_password → Key Vault<br/>public access = false · PE"]
  REDIS["<b>redis</b> · Basic C0<br/>non-SSL port off · PE"]
end

%% ============================================================
%% L6 — IDENTITY / RBAC
%% ============================================================
subgraph L6["L6 · Identity &amp; Least-Privilege RBAC — no service principals, no Owner/Contributor"]
  direction LR
  ID["<b>identity</b><br/>UAMI: superset<br/>+ explicit principal→role→scope tuples"]
  RBAC1["UC connector → Storage Blob Data Contributor<br/><i>per container, not account-wide</i>"]
  RBAC2["superset UAMI → AcrPull @ ACR"]
  RBAC3["superset UAMI → KV Secrets User @ Vault"]
  ID --- RBAC1 & RBAC2 & RBAC3
end

%% ============================================================
%% L7 — SERVING
%% ============================================================
subgraph L7["L7 · Serving"]
  direction LR
  CAE["<b>superset-runtime</b><br/>Container Apps Env · Consumption profile<br/>internal LB when ingress_external=false"]
  APP["Container App: superset<br/>:8088 · liveness/readiness /health<br/>http scale rule · 1–2 replicas"]
  JOB["Container App Job: superset-init<br/>manual trigger · db upgrade + init + admin<br/><i>⚠ must be started by hand post-apply</i>"]
  CAE --- APP & JOB
end

%% ============================================================
%% CROSS-CUTTING
%% ============================================================
subgraph XC["Cross-cutting"]
  DIAG["<b>diagnostic-settings</b><br/>nested submodule, count-gated on LAW id<br/>called by network·storage·kv·acr·pg·redis·dbw"]
end

%% ---------- EDGES ----------
PDBW -.->|host from workspace| DBW
PDBA -.->|account-scoped ops| UC

NAMING ==>|names + tags| RG
NAMING ==>|names + tags| L2 & L3 & L4 & L5 & L6 & L7
RG ==>|container| L2 & L3 & L4 & L5 & L6 & L7
LAW -->|diag sink| DIAG
DIAG -.->|attached to| L2 & L3 & L4 & L5

SNPE ==>|PE subnet| ADLS & KV & ACR & PG & REDIS
DNS ==>|zone ids| ADLS & KV & ACR & PG & REDIS
SNDBH & SNDBC ==>|subnet names + NSG assoc ids| DBW
SNAPP ==>|delegated subnet| CAE

ADLS ==>|dfs endpoint → storage_root<br/>+ external locations| UC
ADLS ==>|container_ids as RBAC scopes| ID
DBW ==>|workspace_numeric_id| UC
UC ==>|access_connector_principal_id| ID
UC -.->|depends_on| SQL

KV ==>|vault id: secret store + RBAC scope| PG
KV ==>|vault id| CAE
ACR ==>|login_server + RBAC scope| ID
ACR ==>|image reference| APP
PG ==>|fqdn · db · user · password secret id| CAE
REDIS ==>|hostname · ssl_port| CAE
ID ==>|UAMI id: ACR pull + KV secret refs| CAE

classDef pure fill:#eef7ff,stroke:#4a90d9,stroke-width:2px
classDef sec fill:#fff4e6,stroke:#e08b00,stroke-width:2px
classDef warn fill:#ffecec,stroke:#c94040,stroke-width:2px
class NAMING pure
class KV,ID,RBAC1,RBAC2,RBAC3 sec
class JOB warn
```

**Reading the edges:** `==>` is a real module-to-module data dependency in
`infra/azure/envs/dev/main.tf` (an output feeding an input, which is what
OpenTofu uses to build its DAG). `-.->` is a provider binding or an explicit
`depends_on`. Every layer only ever depends downward — there are no upward or
sideways edges within a layer.

---

## 2. What this project is, and what it is not

`infra/azure/` is a **14-module OpenTofu codebase with one environment
composition** (`envs/dev/`). It provisions the target-state platform: an ADLS
Gen2 lakehouse governed by Unity Catalog, Databricks compute, and Superset
serving — all inside one private VNet.

Two things to internalize before you touch it:

1. **It has never been applied.** `infra/azure/envs/dev/README.md` says so
   explicitly. There are no Azure or Databricks credentials in this repo. The
   entire quality bar is `tofu fmt -check` + `tofu init -backend=false` +
   `tofu validate`, run over every module *and* the env by
   `scripts/tofu-validate.sh`. That catches syntax, types, and reference errors
   — it does **not** catch wrong Azure API argument values (exact diagnostic
   category names per resource type, valid Container Apps cpu/memory pairings,
   whether serverless SQL is even enabled in your subscription/region). Expect
   the first real `plan` to surface a handful of those.
2. **Business logic does not live here.** Per `CLAUDE.md`, all transformation
   logic is in `transform/dbt/`. This project provisions the substrate —
   storage, catalog, compute, identity, serving — and nothing else.

---

## 3. Layer-by-layer, with the reasoning

### L0 — Authoring & state plane

Three provider configurations, and the split matters:

* **`azurerm`** (default) — subscription-scoped, `subscription_id` optional so an
  `az`-selected subscription or `ARM_SUBSCRIPTION_ID` works.
* **`databricks.workspace`** — `host = module.databricks_workspace.workspace_url`.
  This is a **computed** host, which is why the provider can't be configured
  until the workspace exists.
* **`databricks.account`** — points at `accounts.azuredatabricks.net`. Only the
  metastore and metastore-assignment resources use it, because those are
  account-level, not workspace-level, operations.

That two-alias split is the single most confusing thing in the codebase for a
newcomer, and it's deliberate: Unity Catalog is a two-tier API. Metastores live
at the account; catalogs, schemas, credentials, external locations, and grants
live at the workspace's view of that metastore. Mixing them under one provider
fails at apply time with opaque 403s.

The `backend "azurerm" {}` block is intentionally empty. Two init modes:

```sh
tofu init -backend=false                    # offline authoring/validation — the repo default
tofu init -backend-config=backend.hcl       # real deployment, remote state
```

The backend can't bootstrap its own storage account, so `backend.hcl.example`
tells you to create it out-of-band first. Standard chicken-and-egg, handled by
documentation rather than a clever hack.

**Pinning:** `providers.tf` uses pessimistic ranges (`~> 4.15`, `~> 1.55`), but
all **15 `.terraform.lock.hcl` files are committed** — that's where the exactness
comes from (azurerm 4.81.0, databricks 1.122.0, random 3.9.0). Both the env and
each module carry a lock, because `tofu-validate.sh` inits every module
standalone.

### L1 — Foundation

**`naming`** is a pure-logic module: zero resources, no provider requirement
beyond a `versions.tf` stub. It emits a `names` map keyed by logical resource
type plus a common `tags` map. Every other module receives
`module.naming.names["<key>"]` rather than constructing its own name.

It maintains two prefixes because Azure naming rules are not uniform:

| | Form | Used by |
|---|---|---|
| `prefix` | `edu-dev-eus2-01` | anything allowing hyphens |
| `compact_prefix` | `edudeveus201` → `stedudeveus201` truncated to 24 | storage account, Key Vault, ACR |

Region abbreviation falls back to a truncated slug for unlisted regions, so an
unusual region degrades gracefully instead of failing the plan. If you ever need
to change a naming convention, `modules/naming/main.tf` is the only file you
edit.

**`log-analytics`** is created *early*, because almost every downstream module
takes a `log_analytics_workspace_id` input.

### L2 — Network

One VNet at `10.20.0.0/16`, four subnets:

| Subnet | CIDR | Why it's shaped this way |
|---|---|---|
| dbx-host | `10.20.0.0/24` | delegated to `Microsoft.Databricks/workspaces` |
| dbx-ctr | `10.20.1.0/24` | delegated; the "private"/container side of VNet injection |
| private-endpoints | `10.20.2.0/26` | `private_endpoint_network_policies = "Disabled"` — required for PEs |
| apps | `10.20.3.0/27` | delegated to `Microsoft.App/environments`; /27 is the workload-profile minimum |

The four NSGs are **intentionally ruleless**, and `main.tf` documents why: Azure
Databricks' control plane injects its own required rules into the host/container
NSGs at workspace-create time (secure cluster connectivity). Hand-authoring them
would guarantee drift. That comment is worth trusting — don't "helpfully" add
rules there.

Six private DNS zones (`dfs`, `blob`, `vaultcore`, `postgres`, `redis`,
`azurecr`) are created and VNet-linked with `registration_enabled = false`.
They're exported as a map, and every PE-connected module takes its zone ID as an
input. This is what makes `public_network_access_enabled = false` actually
workable everywhere downstream: names still resolve, but only from inside the
VNet.

The module also emits two outputs that look odd until you need them:
`databricks_host_nsg_association_id` and
`databricks_container_nsg_association_id`. The `azurerm_databricks_workspace`
resource requires the **association IDs**, not the NSG IDs, in
`custom_parameters` — and it needs them to sequence workspace creation after the
associations exist.

### L3 — Durable state

All three resources here share one posture: **no public network access, private
endpoint only.**

**`storage-adls`** is the durable data boundary (see ADR 0003).
`is_hns_enabled = true` makes it ADLS Gen2, which Unity Catalog external
locations require. Containers come from a variable defaulting to
`["bronze","silver","gold","dq","uc-metastore"]` — the first four mirror
`platform/contracts/`, and `uc-metastore` is the UC metastore root. **Two**
private endpoints, because ADLS Gen2 exposes both `dfs` and `blob`
sub-resources and clients use both.

Two details worth flagging:

* Diagnostics target `${storage_account_id}/blobServices/default`, not the
  account ID, with an inline comment explaining why: `StorageRead/Write/Delete`
  categories only exist on the sub-resource.
* `lifecycle_rules` defaults to tiering bronze to cool after 30 days — cost
  control baked into the default, not left as an exercise.

**`key-vault`** uses `rbac_authorization_enabled = true` (RBAC, not legacy access
policies) with `purge_protection_enabled` and
`network_acls { default_action = "Deny" }`.
`key_vault_administrator_object_ids` defaults to `[]` — deliberately empty, so
nobody gets standing admin by accident. You must add your own object ID before
apply or you'll lock yourself out of break-glass secret access.

**`acr`** is Premium because private endpoints require it, and
`admin_enabled = false` because pulls go through the managed identity in L6. Its
PE is toggleable via `acr_enable_private_endpoint`, and
`public_network_access_enabled` is derived as the inverse — one flag, no way to
set an inconsistent pair.

### L4 — Lakehouse compute & governance

**`databricks-workspace`** is VNet-injected (`virtual_network_id` + both subnet
names + both NSG association IDs) with `no_public_ip`. Its `workspace_url` output
feeds the `databricks.workspace` provider, and `workspace_numeric_id` feeds the
metastore assignment.

**`unity-catalog`** is the densest module. Its chain, in dependency order:

1. `azurerm_databricks_access_connector` with a **SystemAssigned** identity — the
   Azure-native way for Databricks to reach ADLS without any secret.
2. `databricks_metastore` (account provider), `count`-gated on
   `create_metastore`. The variable exists because most orgs already have one
   metastore per region; set it `false` and pass `uc_existing_metastore_id`
   instead. A `locals.metastore_id` resolves either branch to one value.
3. `databricks_metastore_assignment` (account provider) binds metastore ↔
   workspace and sets `lakehouse` as the default catalog.
4. `databricks_storage_credential` wrapping the access connector — with an
   explicit `depends_on` the assignment, since the credential can't exist before
   the workspace has a metastore.
5. `databricks_external_location` per ADLS container, built in the env
   composition as a comprehension over `var.storage_containers`. **Add a
   container to the variable and its external location appears automatically** —
   no second edit.
6. `databricks_catalog "lakehouse"` → `databricks_schema` for
   bronze/silver/gold/dq → `databricks_grants` driven entirely from variables.

The whole permission model is declarative here: grants are a
`list(object({principal, privileges}))`, so changing who can read gold is a
tfvars change, not a code change.

**`databricks-sql`** defaults to serverless (`enable_serverless = true` forces
`warehouse_type = "PRO"`, which serverless requires), 2X-Small, 10-minute
auto-stop, `COST_OPTIMIZED` spot policy. It carries
`depends_on = [module.unity_catalog]` in the composition — the warehouse is
useless before the catalog exists.

### L5 — Superset backing services

Postgres (metadata DB) and Redis (cache/results backend), both
private-endpoint-only, both sized at the cheapest usable tier
(`B_Standard_B1ms`, Basic C0).

The Postgres password pattern is the one to copy elsewhere: `random_password` →
written straight to `azurerm_key_vault_secret` → the **secret ID** (not the
value) is what's exported and passed to the Superset module. `override_special`
is restricted to characters Postgres Flexible Server actually accepts, with a
comment saying so. There's also `lifecycle { ignore_changes = [zone] }`, because
Azure assigns the availability zone itself and would otherwise show a perpetual
diff.

### L6 — Identity & RBAC

The `identity` module is small but it's where the security model is enforced. It
creates UAMIs from a `map(string)` and takes `role_assignments` as explicit
`principal → role → scope` tuples. The `principal_key` / `principal_id` union
lets one module grant roles both to identities it created *and* to foreign
principals (the UC access connector's system-assigned identity), with a
`validation` block enforcing exactly one of the two is set.

The composition builds three grants in `locals`:

```hcl
storage_role_assignments  = per-container "Storage Blob Data Contributor" → UC access connector
superset_role_assignments = "AcrPull" @ ACR, "Key Vault Secrets User" @ Vault → superset UAMI
```

Note the per-**container** scoping (`module.storage.container_ids`), not
account-level. The inline comment calls this out as least-privilege, and it's the
reason this module sits at L6 rather than L1 — it needs the storage, ACR, Key
Vault, *and* Unity Catalog outputs before it can express its scopes. No service
principals, no `Owner`, no `Contributor` anywhere in the codebase.

### L7 — Serving

`superset-runtime` builds a Consumption-profile Container Apps Environment on the
delegated `apps` subnet, with
`internal_load_balancer_enabled = !ingress_external` — and `ingress_external`
**defaults to `false`**, so Superset is VNet-internal unless you opt in.

The secret handling is the interesting part. The module generates two secrets
(`random_password` for the Flask `SECRET_KEY` and the initial admin password),
writes both to Key Vault, then references *all three* secrets (those two plus the
Postgres password from L5) in the Container App via `key_vault_secret_id` +
`identity`. Container Apps resolves them at runtime through the UAMI. The env var
list is built as a `local` where each entry is either `value` or `secret_name`,
never both — so **no plaintext secret ever lands in the app spec**, and the only
secret material in state is the two values this module itself generated.

The **init job** is the one manual step in the whole deployment.
`azurerm_container_app_job` with `manual_trigger_config` is not auto-started on
create, so after the first apply (and after any image upgrade carrying a DB
migration) you must run:

```sh
az containerapp job start --ids <superset_init_job_id output>
```

This is documented in the env README rather than hidden behind a `local-exec`
provisioner — a deliberate choice, and the right one.

### Cross-cutting — `diagnostic-settings`

A nested submodule called by seven other modules, each with
`count = var.log_analytics_workspace_id != null ? 1 : 0`. It supports both
`category_group` (e.g. `allLogs`, `audit`) and individual `category` entries via
two `dynamic "enabled_log"` blocks. The count-gate means every module stays
usable standalone with diagnostics off — which is exactly what
`tofu-validate.sh` relies on when it inits each module in isolation.

---

## 4. Conventions to follow when adding code

These are enforced by `CLAUDE.md` and consistently honored throughout:

1. **No `provider` blocks inside reusable modules.** Modules declare
   `required_providers` in `versions.tf` (including `configuration_aliases` for
   the Databricks ones) and receive configured providers from the composition via
   the `providers = { ... }` argument. `tofu-validate.sh` has a comment about the
   long-standing limitation that aliased-provider modules can't fully validate
   standalone.
2. **Every module has explicit `variables.tf` / `outputs.tf` / `versions.tf` /
   `README.md`.** All 14 do. No exceptions.
3. **All names and tags come from `naming`.** Never hardcode a resource name.
4. **Secrets are generated, stored in Key Vault, and passed by secret *ID*.**
   Never by value, never as a plain variable.
5. **Public network access defaults to disabled**; reachability comes from
   private endpoint + private DNS.
6. **Every SKU/size is a variable with a cost-sensitive dev default.**
   `dev.example.tfvars` re-lists them for visibility even though they're already
   the defaults.

---

## 5. Workflow

```sh
# Offline — no credentials; the repo default and what the validation gate runs
./scripts/tofu-validate.sh    # fmt -check -recursive, then init -backend=false + validate per module + env
just azure-validate

# Real deployment
cp infra/azure/envs/dev/backend.hcl.example  infra/azure/envs/dev/backend.hcl
cp infra/azure/envs/dev/dev.example.tfvars   infra/azure/envs/dev/dev.tfvars
# fill in: azure_subscription_id, databricks_account_id,
#          key_vault_administrator_object_ids, and the UC metastore choice
cd infra/azure/envs/dev
tofu init -backend-config=backend.hcl
tofu plan  -var-file=dev.tfvars
tofu apply -var-file=dev.tfvars
az containerapp job start --ids "$(tofu output -raw superset_init_job_id)"
```

Both `backend.hcl` and `dev.tfvars` are gitignored; only the `.example` variants
are tracked.

Applying requires **Contributor + User Access Administrator** on the subscription
(the latter because of the L6 role assignments), plus a Databricks
**account-admin** identity for the `databricks.account` provider.

The `just azure-*` recipes are thin wrappers and do **not** pass `-var-file` or
`-backend-config` — for a real deployment, run `tofu` directly or extend the
recipes.

---

## 6. Where to make common changes

| Change | Edit |
|---|---|
| Add a data layer/container | `storage_containers` in tfvars → container, external location, and RBAC scope all follow automatically |
| Add a UC schema | `uc_schemas` |
| Change who can read what | `uc_catalog_grants` (or `schema_grants` on the module) |
| Rename anything | `modules/naming/main.tf` — the only place |
| Expose Superset publicly | `superset_ingress_external = true` (then front it with App Gateway/Front Door) |
| Production sizing | `storage_replication_type` → ZRS/GZRS, `postgres_sku_name`, `redis_sku_name`, `databricks_sql_cluster_size`, `log_retention_days` |
| Add a new workload identity | `module.identity.identities` map + a `role_assignments` tuple in the composition's `locals` |
| Reuse an existing regional metastore | `uc_create_metastore = false` + `uc_existing_metastore_id` |

---

## 7. Relationship to `infra/local/`

`infra/local/` is not OpenTofu — it's a kind cluster (`kind/cluster.yaml`) plus
kustomize bases under `k8s/base/` and two profiles (`core`, `catalog`). It's the
parity stack (ADR 0004), and it substitutes component-for-component:

| Azure (OpenTofu) | Local (kind + kustomize) |
|---|---|
| ADLS Gen2 | MinIO |
| Unity Catalog | Lakekeeper (Iceberg REST catalog) |
| Databricks SQL warehouse | Trino |
| Postgres Flexible Server | `postgres-platform` + `postgres-source` (wal2json) |
| Azure Cache for Redis | Redis |
| Superset on Container Apps | Superset Deployment + init Job |
| — | OpenMetadata + OpenSearch (`catalog` profile) |

The dbt project targets `dbt-trino` locally and `dbt-databricks` on Azure, which
is what makes the swap work without rewriting models. `docs/migration-azure.md`
covers the crossing in detail.

---

## 8. Caveats to carry into your first week

* **Validate-only, never applied.** Treat the first `tofu plan` against a real
  subscription as a debugging session, not a formality. The env README names the
  likely failure classes: diagnostic-setting category names, Container Apps
  cpu/memory pairings, serverless SQL availability.
* **The two Databricks providers are not interchangeable.** Metastore +
  assignment are account-scoped; everything else is workspace-scoped. Putting a
  resource under the wrong alias fails with an unhelpful error.
* **The Superset init job needs a manual start.** It's not a bug; it's Container
  Apps' `manual_trigger_config` semantics, documented in the env README.
* **`key_vault_administrator_object_ids` defaults to empty.** Populate it before
  apply.
* **`envs/dev/` is the only environment.** A `staging`/`prod` would be a sibling
  directory reusing the same modules with different tfvars — the module
  boundaries are already drawn for it.

---

## 9. Further reading

* `infra/azure/envs/dev/README.md` — prerequisites, backend bootstrap, known gaps.
* Each `infra/azure/modules/*/README.md` — per-module inputs/outputs and
  production-sizing notes.
* `docs/architecture.md`, `docs/migration-azure.md`, `docs/azure-cost-guidance.md`.
* ADRs: 0002 (OpenTofu over Terraform), 0003 (ADLS/Iceberg as the durable
  boundary), 0004 (local parity stack), 0007 (Unity Catalog + OpenMetadata),
  0008 (Superset on Container Apps).
