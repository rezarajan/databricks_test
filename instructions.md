Build a production-oriented hybrid Azure data platform reference implementation, using OpenTofu exclusively for infrastructure-as-code and preserving portability outside Databricks wherever practical.

## Goal

Implement an end-to-end data platform that demonstrates:

operational source → CDC/ingestion → lakehouse → dbt transformation → governed/catalogued data → quality checks → metrics → Superset reporting

with a seeded sample dataset and working dashboards.

The implementation must be suitable as an enterprise proof of concept and as the architectural baseline for a later production deployment.

## Architectural principles

* Azure is the infrastructure boundary.
* ADLS Gen2 is the durable data-storage boundary; do not make Databricks proprietary storage the architectural source of truth.
* Azure Databricks is the primary managed analytical compute platform.
* Unity Catalog is mandatory from the first data asset and must provide governance, ownership, auditing, discovery, and lineage.
* Prefer Apache Iceberg where practical to preserve table portability.
* dbt Core owns transformation logic, model dependencies, contracts, tests, documentation, and governed metric definitions.
* Databricks executes dbt workloads and may orchestrate Databricks-native work through Lakeflow Jobs.
* Apache Superset is the reporting/dashboard layer.
* Ingestion must be abstracted so managed Databricks ingestion, Airbyte, or another CDC implementation can be substituted without changing downstream models.
* Do not introduce Dagster merely for redundancy. Add an external orchestrator only if a demonstrated workflow cannot be reasonably orchestrated through Databricks or requires cross-platform control that materially justifies it.
* All infrastructure must be declarative and reproducible through OpenTofu. Do not use Terraform-specific hosted services or manually provisioned infrastructure.
* Configuration, secrets, environments, and platform-specific assumptions must remain cleanly separated.
* Avoid unnecessary vendor-specific transformation logic. Prefer SQL, dbt, Iceberg, standard Spark interfaces, and documented APIs.
* Every production-facing dataset must be catalogued, documented, quality-checked, and traceable to its source.

## Infrastructure

Create OpenTofu modules for at least:

* Azure resource groups
* networking, subnets, private connectivity, DNS, and required endpoints
* ADLS Gen2 storage
* Azure Databricks workspace
* Unity Catalog infrastructure and storage credentials/external locations as applicable
* Databricks SQL/compute required by the reference workload
* identities, service principals or managed identities and RBAC
* Key Vault
* Azure Container Registry
* runtime infrastructure for Apache Superset
* PostgreSQL backing store for Superset
* Redis or equivalent where required by Superset production operation
* Azure Monitor / Log Analytics
* relevant diagnostic settings and audit sinks

Use reusable modules, explicit inputs/outputs, environment composition, pinned provider versions, remote-state readiness, least privilege, and deterministic naming.

There must be no infrastructure that requires undocumented portal configuration after `tofu apply`.

## Local development and validation

Provide a local Kubernetes-based implementation that exercises the same architectural concepts before Azure infrastructure is purchased.

Use appropriate open-source equivalents, for example:

* MinIO for object storage
* Apache Iceberg
* Spark and/or Trino for compute/query
* dbt Core
* Apache Superset
* OpenMetadata or another appropriate catalogue capable of validating catalogue, lineage, quality, ownership, and discovery workflows
* Airbyte OSS or another suitable CDC implementation
* PostgreSQL/MySQL sample operational sources

The local implementation does not need to emulate Databricks internally; it must validate the portable contracts and boundaries that Databricks will later implement.

Keep local and Azure implementations aligned through shared contracts, schemas, dbt projects, data models, seed data, and tests rather than duplicated business logic.

## Reference data domain

Create a realistic seeded education-reporting domain sufficient to demonstrate enterprise reporting.

At minimum include:

* schools
* districts
* students
* enrolments
* classes/forms
* attendance events
* assessment/results data

Generate enough history and variation to exercise incremental loading, CDC, aggregation, quality failures, and reporting.

Include deliberately controlled data-quality cases such as:

* duplicate records
* missing identifiers
* invalid attendance status
* orphaned foreign keys
* late-arriving records
* inconsistent school/district mappings

These cases must be identifiable through automated tests and surfaced through the platform rather than silently corrected.

## Data architecture

Implement clear data layers, for example:

source → raw/bronze → conformed/silver → reporting/gold

Preserve source fidelity in raw/bronze.

Use dbt for transformation from raw data onward.

Create representative models including:

* student enrolment
* daily attendance
* school attendance
* district attendance
* assessment performance
* attendance by grade/form
* student participation or related cross-domain model

Define appropriate keys, grain, contracts, tests, descriptions, freshness expectations, ownership, and lineage.

## Metrics

Create a governed metrics layer rather than embedding calculations individually in dashboards.

Include representative metrics such as:

* attendance rate
* present count
* absent count
* enrolled student count
* chronic absenteeism rate
* assessment participation rate
* average assessment result
* school and district aggregates

Metric definitions must live in version-controlled code and be reusable across reports.

Do not make Superset the authoritative location for metric definitions.

## Data quality

Implement layered quality controls covering:

* schema contracts
* nullability
* uniqueness
* referential integrity
* accepted values
* source freshness
* volume anomalies
* business invariants
* metric validity

Quality failures must be visible and attributable to affected assets.

Do not treat a pipeline execution as successful merely because SQL completed.

## Catalogue and lineage

Catalogue functionality is mandatory, not a later enhancement.

Demonstrate:

* source-system registration
* tables and columns
* descriptions
* ownership
* domains or logical grouping
* classifications/tags
* data-quality state
* upstream/downstream lineage
* column-level lineage
* transformation context
* downstream reporting assets

The target Azure implementation should use Unity Catalog where it provides these capabilities.

The local implementation should prove the same operational governance workflow using an appropriate open-source catalogue.

Aim for lineage such as:

source attendance.status
→ bronze attendance.status_code
→ silver attendance.is_present
→ gold school_daily_attendance.present_count
→ attendance_rate metric
→ Superset dashboard

## Reporting

Deploy Apache Superset and provide working dashboards against the seeded dataset.

Include at least:

1. Executive overview

   * national attendance
   * enrolment
   * assessment performance
   * trend indicators

2. Attendance operations

   * school/district comparisons
   * attendance by grade/form
   * chronically absent students or aggregated equivalents
   * historical trends

3. Data quality

   * failing checks
   * affected datasets
   * freshness
   * anomalies
   * remediation context where available

Dashboards must query governed gold models and metrics rather than reconstructing business logic independently.

## Portability

Explicitly identify Databricks-specific dependencies.

Design boundaries so that a future migration could replace:

Databricks compute → Spark/Trino/another engine
Unity Catalog → another catalogue/governance system
Databricks orchestration → external orchestrator

without rewriting the core dbt business models or relocating all persisted data.

Do not sacrifice operational quality solely for theoretical portability, but avoid unnecessary lock-in.

## Developer experience

Provide a small, coherent command surface for:

* bootstrap
* local deployment
* Azure plan
* Azure deployment
* seed data
* run ingestion
* run dbt
* run tests
* open/report service endpoints
* teardown
* validate the platform

Prefer `just` or equivalent thin task wrappers around real tooling.

Do not hide business logic in shell scripts or YAML.

## Repository quality

Treat this as an extensible open-source-quality platform baseline.

Requirements:

* modular architecture
* clear component boundaries
* concise documentation
* ADRs for consequential decisions
* pinned dependencies
* deterministic configuration
* no milestone-specific scaffolding left in production code
* no hard-coded credentials
* no manual post-deployment configuration that can reasonably be automated
* meaningful automated tests
* lint/format/static checks
* documented failure and recovery paths

## Deliverables

Produce:

1. architecture documentation
2. architecture diagram
3. OpenTofu Azure modules
4. local Kubernetes deployment
5. seeded operational data generator/load process
6. ingestion/CDC implementation
7. Iceberg/lakehouse layout
8. dbt project
9. data-quality rules
10. catalogue and lineage integration
11. Superset deployment
12. seeded dashboards
13. observability/audit configuration
14. local-to-Azure migration notes
15. cost-sensitive Azure configuration guidance
16. operational runbook
17. ADRs
18. automated validation proving the end-to-end flow

## Acceptance test

A fresh environment should be able to:

1. provision or start the platform declaratively;
2. create the seeded source systems;
3. ingest source changes;
4. persist raw data;
5. build dbt models;
6. run quality checks;
7. register and document assets in the catalogue;
8. expose table and column lineage;
9. calculate governed metrics;
10. serve working Superset dashboards;
11. trace a reported metric back through its transformations to source columns;
12. destroy and recreate the environment without undocumented manual intervention.

## Execution approach

First inspect the repository and existing architecture before changing anything.

Reuse sound existing components rather than replacing them unnecessarily.

Document architectural gaps and implementation decisions incrementally in the repository so work can resume safely if the session ends.

Implement in coherent vertical slices, keeping the repository runnable after each slice.

Prioritise a working end-to-end path over broad but incomplete scaffolding.

Do not claim completion until the acceptance path has actually been exercised and evidence of the result is recorded.
