# Permissions required to run the entire deployment pipeline end to end

This document lists every permission an automated deployment pipeline (a
"continuous integration and continuous delivery" pipeline — software that builds,
tests, and deploys the platform without a human running commands by hand) needs
to stand up `infra/azure/envs/dev` from nothing to a running, verified platform,
and to keep it running.

It is written for a reader who is **not** a native Microsoft Azure developer.
Every Azure-specific concept is explained the first time it appears, and no term
is abbreviated.

---

## Background concepts (read once)

- **Subscription** — the billing-and-boundary container in Microsoft Azure.
  Everything is created inside a subscription. Ours is
  `6140888a-8a0b-4efe-8d2f-eb228dbb6027`.
- **Resource group** — a folder inside a subscription that holds related
  resources (storage, databases, and so on). Ours is `Databricks`.
- **Azure Role-Based Access Control** — the system Azure uses to decide who may
  do what. You grant a **role** (a named bundle of allowed actions) to a
  **principal** (a user, a group, or a machine identity) at a **scope** (a
  subscription, a resource group, or a single resource). A grant is called a
  **role assignment**.
- **Control plane versus data plane** — the *control plane* is managing the
  resource itself (create a storage account, create a database). The *data plane*
  is using what is inside it (read a secret, write a file into storage). Azure
  Role-Based Access Control governs both, but with different roles.
- **Managed identity** — an identity for a machine or service that Azure creates
  and rotates automatically, so no password is ever stored. A *system-assigned*
  managed identity is tied to one resource's lifecycle; a *user-assigned* managed
  identity is a standalone object you attach to resources.
- **Service principal** — an identity for an application or automation to sign in,
  created from an **application registration** in **Microsoft Entra ID** (Azure's
  identity directory, formerly called Azure Active Directory). The pipeline itself
  signs in as a service principal.
- **Resource provider** — the Azure sub-service that implements a resource type
  (for example `Microsoft.Databricks` implements Databricks workspaces). A
  provider must be *registered* on a subscription before its resources can be
  created.

---

## 1. Microsoft Azure control-plane permissions (creating the infrastructure)

| Capability the pipeline needs | Role to grant | Scope | Plain explanation |
|---|---|---|---|
| Create the resource group (only if `create_resource_group = true`) | **Contributor** | Subscription | Contributor can create and manage any resource but **cannot** grant roles to others. Not needed if you deploy into an existing resource group. |
| Create every resource (storage, Key Vault, container registry, network, PostgreSQL, Redis, the Databricks workspace, Container Apps) | **Contributor** | The target resource group (`Databricks`) | The one role that lets the pipeline build the substrate. The interactive operator already has this on the resource group. |
| Register resource providers (for example `Microsoft.Databricks`, `Microsoft.App`) | **Contributor** at subscription scope, or a custom role granting the `.../register/action` | Subscription | Only needed if providers are not already registered. We avoid needing this by setting `resource_provider_registrations = "none"` and assuming the subscription's providers are pre-registered by a platform team. |

---

## 2. The permission that keeps blocking us: creating role assignments

Several parts of the platform need one machine identity to be granted access to
another resource. Terraform declares all of these, but **creating a role
assignment is itself a privileged action** that plain Contributor cannot perform.

| Capability | Role to grant to the **pipeline identity** | Scope | Why it is needed |
|---|---|---|---|
| Grant the Unity Catalog access connector data access to storage; grant it the delegation-key action; grant the Superset workload identity access to the container registry and Key Vault | **User Access Administrator** (the role whose whole purpose is to create role assignments; it does **not** grant data access itself) | The resource group (or subscription) | Without this, every `azurerm_role_assignment` in the code fails with an authorization error, and the deploy stalls waiting for a human administrator. |

The specific role assignments the code makes (all applied automatically once the
pipeline identity has User Access Administrator):

1. **Unity Catalog access connector managed identity → Storage Blob Data
   Contributor**, scoped to each individual storage container. *Unity Catalog* is
   Databricks' governance layer; the *access connector* is the managed identity
   Databricks uses to reach the storage account. "Storage Blob Data Contributor"
   lets it read and write files in a container.
2. **Unity Catalog access connector managed identity → Storage Blob Delegator**,
   scoped to the storage **account**. This single-action role lets the identity
   *generate a user-delegation key*. A *user-delegation key* is a short-lived key
   Databricks uses to sign temporary access tokens so that compute inside the
   private network can write **managed tables**. This action lives at the storage
   account level, so a container-scoped grant cannot authorize it — which is the
   exact failure we hit on the first table write.
3. **Superset workload identity → AcrPull**, scoped to the container registry.
   Lets the reporting application download its container image.
4. **Superset workload identity → Key Vault Secrets User**, scoped to the Key
   Vault. Lets the reporting application read its database password at runtime.

---

## 3. Key Vault data-plane permissions (writing and reading secrets)

*Azure Key Vault* is the managed secret store. This vault uses **Role-Based
Access Control authorization** (rather than the older "access policy" model), so
access is granted with roles, not policies.

| Capability | Role | Scope | Explanation |
|---|---|---|---|
| Write the generated secrets during deployment (database passwords, application keys) | **Key Vault Administrator** (or the narrower **Key Vault Secrets Officer**) | The Key Vault | The pipeline generates secrets and stores them here. The operator has Key Vault Administrator. |
| The running applications read their secrets | **Key Vault Secrets User** (granted to the workload identity, see section 2) | The Key Vault | Read-only access to secret values. |

---

## 4. Azure Container Registry permissions (publishing the Superset image)

*Azure Container Registry* is a private store for container images. The
infrastructure code only *references* the Superset image; a build step must
publish it.

| Capability | Role | Scope | Explanation |
|---|---|---|---|
| Build and push the Superset container image | **AcrPush** | The container registry | Needed by whichever identity runs the image build. The registry is private, so the build must run from inside the virtual network or the registry must be briefly opened. |

---

## 5. Databricks permissions (two separate levels)

Databricks has **two** administrative levels, which is a frequent source of
confusion:

- The **account** (at `accounts.azuredatabricks.net`) — the top level that owns
  the **metastore** (the single per-region catalog-of-catalogs that Unity Catalog
  governance hangs from).
- The **workspace** (the `adb-…` address) — where catalogs, schemas, jobs,
  notebooks, secret scopes, and warehouses live.

| Capability | Required standing | Explanation |
|---|---|---|
| Create or attach the metastore, assign it to the workspace | **Databricks account administrator** | The first account administrator is bootstrapped from a **Microsoft Entra ID Global Administrator** (the top identity-directory administrator). Only an account administrator can manage the metastore. |
| Create catalogs, schemas, grants, jobs, notebooks, secret scopes, SQL warehouses | **Databricks workspace administrator** plus the relevant Unity Catalog privileges (for example `CREATE CATALOG` on the metastore, `CREATE SCHEMA` on the catalog) | These are the day-to-day build operations. The pipeline identity must be a workspace administrator. |
| Enroll in a gated Public Preview feature (for example the managed PostgreSQL change-data-capture connector) | **Databricks account team engagement** (a human request to the vendor) | This one **cannot** be automated. It is not a self-service toggle and there is no application-programming-interface for it. See the post-mortem. |

---

## 6. Microsoft Entra ID permissions (creating the automation identities)

The platform creates a **service principal** to run the Databricks jobs (the
"runner"). Creating identities in the directory is privileged.

| Capability | Required standing | Explanation |
|---|---|---|
| Create an application registration and its service principal, set an owner, create a client secret | **Application Administrator** (or an equivalent directory role that can create applications) | Creating an application without an owner caused Azure to refuse to create the matching service principal ("the backing application must be in the local tenant"); the fix was to set the current identity as the application owner. The pipeline identity needs rights to create these directory objects. |

---

## 7. Source-code repository permissions

| Capability | Required standing | Explanation |
|---|---|---|
| The Databricks jobs clone the code repository at run time | **Read access to the repository** (currently a public repository, so no credential is needed) | For production this becomes a private repository reached through a Microsoft Entra ID service principal with federated credentials — no long-lived password. |
| The pipeline pushes new commits | **Push access to the repository** | Standard developer access. |

---

## Minimal recommended grant for a single automated pipeline identity

To run the **entire** platform from code with no human hand-offs, one automation
service principal should hold:

- **Contributor** on the subscription (to create the resource group) or on the
  target resource group (if the group already exists).
- **User Access Administrator** on the target resource group — so it can create
  the role assignments in section 2. (This is the single most important addition;
  its absence is what forced every manual hand-off in this project.)
- **Key Vault Administrator** (or Key Vault Secrets Officer) on the Key Vault.
- **AcrPush** on the container registry (or run the image build on a separate
  build identity).
- **Databricks account administrator** and **workspace administrator** standing.
- **Application Administrator** in Microsoft Entra ID (to create the runner
  service principal).

Everything except the gated Databricks Public Preview enrollment (section 5) then
applies from code with no manual step.
