# ADR-0002: OpenTofu, not Terraform or Bicep, for all infrastructure-as-code

Status: Accepted (2026-07-27)

## Context

`instructions.md` mandates that "all infrastructure must be declarative and
reproducible" and explicitly forbids Terraform-specific hosted services or
manually provisioned infrastructure. The platform targets Azure exclusively
(no multi-cloud requirement), which makes Bicep/ARM a plausible native
alternative, and Terraform (HashiCorp, BSL-licensed since August 2023) a
plausible default choice given ecosystem maturity and the size of the
`azurerm` provider's module ecosystem.

Requirements that bear on this choice:

* No dependency on a specific vendor's hosted control plane (rules out
  Terraform Cloud/HCP Terraform as a mandatory component).
* Remote-state readiness without being locked to one vendor's state backend
  product.
* A single IaC tool for both Azure resources and Databricks
  workspace/Unity Catalog objects (via the `databricks` Terraform/OpenTofu
  provider), so the same tool authors networking, storage, identity, and
  Databricks/Unity Catalog configuration.

## Decision

Use **OpenTofu** (the Linux Foundation-governed, MPL-2.0-licensed fork of
Terraform 1.5.x) as the only IaC tool, via the standard `azurerm`,
`databricks`, and `random` providers (which OpenTofu consumes
unmodified — both tools share the Terraform provider protocol). Bicep/ARM
and HCP/Terraform Cloud-specific features are not used anywhere in
`infra/azure/`.

Rejected alternatives:

* **HashiCorp Terraform** — functionally near-identical at this point in
  the fork's life, but its post-BSL license terms restrict competing
  commercial use and its roadmap is vendor-controlled; OpenTofu gives the
  same HCL syntax and provider ecosystem under an OSI-approved license with
  no such restriction, at effectively no capability cost for this project's
  needs (pinned OpenTofu 1.10.6, provider versions pinned per module).
* **Azure Bicep/ARM** — first-class Azure integration and no provider
  plugin layer, but Azure-only by design and has no equivalent for managing
  Databricks workspace-internal objects (Unity Catalog metastore, storage
  credentials, external locations, catalog/schema grants) — those would
  still need Terraform/OpenTofu's `databricks` provider or manual
  configuration, which `instructions.md` explicitly disallows ("no
  infrastructure that requires undocumented portal configuration"). Using
  both Bicep and OpenTofu would violate the "declarative and reproducible
  through OpenTofu" requirement and split state across two tools.
* **Pulumi** — general-purpose language support is attractive, but adds a
  second language/runtime dependency (Node/Python/Go) for infra alone, and
  the `databricks` provider's Terraform-native documentation/examples are
  most directly reusable through OpenTofu/Terraform's HCL, minimizing
  translation risk for Unity Catalog resources that are still evolving.

## Consequences

* All infra lives under `infra/azure/` as OpenTofu HCL; `tofu fmt`,
  `tofu init -backend=false`, and `tofu validate` are the baseline CI gate
  (`scripts/tofu-validate.sh`), runnable without Azure credentials.
* Remote state uses the `azurerm` backend (state in an Azure Storage
  container) when credentials are available; `infra/azure/envs/dev/` ships
  a `backend.hcl.example` and defaults to local state so the module tree is
  usable before any state-storage bootstrap.
* Any future contributor proposing Terraform or Bicep for a new piece of
  infrastructure is deviating from this ADR and must supersede it, not
  silently mix tools.
* Risk accepted: OpenTofu is younger than Terraform; some provider
  documentation/examples are Terraform-branded but apply unchanged because
  of the shared provider protocol — this is a documentation friction cost,
  not a functional gap, as of this writing.
