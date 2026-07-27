# Slice F report — Architecture documentation, ADRs, runbook, migration, cost

## What was built

Grounded in `instructions.md`, `TASK_PROGRESS.md` (Key decisions),
`platform/contracts/{platform-contract.md, cdc-envelope.md,
source-schema.sql}`, and all six Phase-1 agent briefs
(`docs/validation/agent-briefs/A-azure-opentofu.md` through
`F-docs.md`, which were also read for cross-referencing what other slices
will contain). No other component's actual code was inspected (nothing
outside `docs/` was touched, and other slices are `todo`/in progress per
`TASK_PROGRESS.md`), so this documentation describes contracts and planned
shapes from the briefs, not verified implementation — flagged inline
wherever relevant (e.g. runbook commands for `scripts/validate.py`,
`.env.example`, `reporting/superset/`, `catalog/sync.sh` describe the
intended command surface per the briefs; those files do not exist yet).

Files written:

* `docs/architecture.md` — layers table (source→bronze→silver→gold→
  metrics→dashboards), governance overlay, ingestion substitution
  boundary, local parity stack topology, Azure target topology, explicit
  Databricks-dependency/portability-boundary section (compute/catalog/
  orchestration swaps), two embedded mermaid diagrams.
* `docs/diagrams/architecture.mmd` — standalone layered architecture
  diagram (local + Azure component mapping in one flowchart, `classDef`
  styling to distinguish local vs. Azure nodes).
* `docs/diagrams/dataflow.mmd` — standalone lineage worked example
  (attendance `status` → bronze → silver → gold → metric → dashboard).
  Deliberately corrects `instructions.md`'s illustrative bronze column
  name (`status_code`) to match the actual contract (bronze is verbatim
  per `cdc-envelope.md`; the rename + derived flags happen in the silver
  staging model per the Slice E brief) — noted explicitly in
  `architecture.md` §8.2 so the discrepancy isn't mistaken for an error.
* `docs/adr/0001-record-architecture-decisions.md` through
  `docs/adr/0010-layered-data-quality-architecture.md` — 10 ADRs, each
  Status/Context/Decision/Consequences with explicit rejected
  alternatives, matching the exact list and content in the F-docs brief
  (ADR practice; OpenTofu vs Terraform/Bicep; ADLS+Iceberg boundary incl.
  UC-managed-table trade-off; local parity stack; wal2json CDC vs
  Airbyte; dbt-owns-transformation-and-metrics; Unity
  Catalog/OpenMetadata; Superset on Container Apps; no external
  orchestrator; layered DQ architecture).
* `docs/runbook.md` — start/stop/reset, seed/tick, ingest, dbt build/test,
  quality load, superset-init/catalog-sync, end-to-end validate, 5 common
  failure/recovery procedures (pod OOM, slot lag/growth, failed dbt test
  triage, Superset import conflicts, kind teardown), Azure equivalents
  table, state-recovery and key-rotation pointers.
* `docs/migration-azure.md` — component mapping table, what stays
  identical vs. what changes, 9-step stepwise migration plan (fresh-start
  and carry-forward data paths), explicit Databricks lock-in register
  table with per-item portability boundary and swap cost.
* `docs/azure-cost-guidance.md` — dated (2026-07), explicitly-caveated SKU
  table with rough $/month estimates, 6 prioritized cost levers
  (auto-stop, workspace tier/cluster sizing, private endpoint count, Log
  Analytics ingestion, ACA consumption/scale-to-zero, storage lifecycle),
  dev-vs-prod sizing table.

## Verification performed

* Both `.mmd` files and the embedded mermaid block in `architecture.md`:
  confirmed subgraph/`end` counts match (7/7), all bracket pairs
  `()`/`[]`/`{}` balanced, and quote counts even (no unterminated quoted
  labels) via a small script — `mmdc`/npx mermaid-cli could not run in
  this sandbox (no network for the puppeteer dependency install), so
  syntax was hand-validated against mermaid flowchart grammar
  (`id[(text)]` cylinder shape, `-. label .->` dotted labeled edges,
  `subgraph ... end`, per-subgraph `direction`) rather than rendered.
* Checked no markdown-style `[text](path)` links were introduced (all
  cross-references use backtick-quoted paths); spot-checked that
  referenced *existing* files (`instructions.md`, `TASK_PROGRESS.md`,
  `platform/contracts/*`, `justfile`, `README.md`, `CLAUDE.md`) are
  present at those paths.
* Confirmed no writes touched anything outside `docs/` except the
  excluded `docs/validation/agent-briefs/` (untouched) and
  `docs/validation/VALIDATION.md` (untouched, does not exist yet).
  `TASK_PROGRESS.md` and `README.md` were read only, never edited.

## Open questions / things a later slice or the orchestrator should confirm

1. **dbt semantic-layer vs. gold metric-mart duplication (ADR-0006)**: I
   documented the deliberate two-artifact approach (semantic YAML +
   materialized mart, single macro source) as the resolution to
   MetricFlow's limited Trino support. If Slice E lands the semantic
   layer differently (e.g. skips MetricFlow YAML entirely), ADR-0006 may
   need a status update — it currently describes an intended design, not
   verified dbt project content.
2. **Cost figures in `docs/azure-cost-guidance.md`** are explicitly
   marked as rough, dated estimates per the brief's instruction, not
   sourced from a live pricing API call (none available in this
   environment) — recommend a follow-up pass with the Azure Pricing
   Calculator before any real budget decision, as the document itself
   states.
3. **Azure key-rotation runbook section** is written as a pointer (Key
   Vault + managed identity is the intended mechanism) rather than a
   verified step-by-step, since `infra/azure/` module details (Slice A)
   were still in progress at time of writing — flagged inline in
   `docs/runbook.md` §10.
4. Diagrams were hand-validated, not rendered — if a mermaid renderer
   becomes available later, worth a quick `mmdc -i docs/diagrams/*.mmd -o
   /tmp/out.svg` sanity pass as cheap extra confidence.
