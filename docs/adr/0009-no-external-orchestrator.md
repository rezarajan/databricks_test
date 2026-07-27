# ADR-0009: No external orchestrator — Databricks Lakeflow Jobs orchestrate

Status: Accepted (2026-07-27)

## Context

`instructions.md`: "Do not introduce Dagster merely for redundancy. Add an
external orchestrator only if a demonstrated workflow cannot be reasonably
orchestrated through Databricks or requires cross-platform control that
materially justifies it." The platform's end-to-end workflow is:
ingest → dbt build (silver/gold) → dbt test → quality load → catalogue
sync → (Superset dataset refresh is pull-based, not a scheduled step). Every
step in that chain is either a Databricks-native workload (dbt run via
Databricks SQL/clusters) or a CLI invocation with no internal scheduling
needs of its own (`edu-cdc`, `edu-quality load`, catalogue sync scripts).

An external orchestrator (Airflow, Dagster, Azure Data Factory) would add:
a second scheduling system to operate and secure, a second place workflow
logic could leak into (violating "no business logic in shell
scripts/YAML"), and cross-platform coordination the current workflow does
not need — every step already runs on or is triggered from Databricks (or,
locally, a manually/`just`-triggered CLI in the same host network).

## Decision

Use **Databricks Lakeflow Jobs** to schedule and sequence the Azure
production workflow (ingestion trigger → dbt build → dbt test → quality
load → catalogue sync), with job task dependencies expressing the DAG.
Locally, the equivalent sequencing is the `justfile`'s thin command
wrappers, run manually or via a single shell/CI script — no scheduler
process runs by default.

No standalone orchestrator (Airflow, Dagster, Azure Data Factory, Step
Functions-equivalent) is deployed.

Criteria that would justify introducing one later (documented so this
decision is revisited on evidence, not by default):

* A workflow needs to coordinate steps across platforms Databricks cannot
  trigger or observe directly (e.g., orchestrating a non-Databricks
  Kubernetes batch job, a SaaS API workflow, or another cloud's compute)
  where Lakeflow Jobs' triggers/task types do not reach.
  and requires the ordering/retry/backfill semantics of a general-purpose
  workflow engine.
* Multiple independent teams/pipelines need shared, cross-cutting
  scheduling policy (e.g., global backfill coordination, SLA-based
  alerting across pipelines owned by different platforms) that
  per-platform job schedulers cannot express.
* A demonstrated operational failure mode (e.g., Lakeflow Jobs' retry/backfill
  model proves insufficient for a real incident) rather than a
  hypothetical one.

Rejected alternatives:

* **Dagster** — explicitly named and rejected by `instructions.md` absent
  a materially justifying workflow; none exists in this reference
  implementation's current scope.
* **Apache Airflow (self-hosted or Azure-managed)** — capable and
  widely used, but is exactly the "second control plane for no
  demonstrated need" this ADR's criteria gate against; would also need
  its own infra (metadata DB, scheduler, workers), which is redundant with
  Lakeflow Jobs for an all-Databricks-triggered DAG.
* **Azure Data Factory** — native Azure orchestration, but overlaps
  entirely with Lakeflow Jobs for this workflow and adds a second
  scheduling surface with its own IAM/networking footprint for no
  additional capability the current DAG requires.

## Consequences

* One fewer piece of infrastructure to provision, secure, and operate;
  the orchestration DAG lives as Lakeflow Job definitions (or locally, the
  `justfile`/CI invocation order), not a separate service.
* Cross-platform triggering (e.g., "run this the moment a non-Databricks
  system finishes something") is not supported today; if a future
  workflow genuinely needs it, this ADR's criteria are the checklist for
  justifying an external orchestrator, and the decision would be recorded
  as a new ADR superseding this one, not a silent addition.
* Locally, there is no scheduler at all (each `just` target is run
  on demand or wired into a single CI/validation script) — this is
  intentional; the local stack proves the workflow's correctness, not its
  production scheduling behavior.
