# Slice F — Architecture documentation, ADRs, runbook, migration, cost

Persona: `.claude/agents/platform-docs.md` (read it and follow its standards).
Also read: `instructions.md`, `TASK_PROGRESS.md` (Key decisions), all of
`platform/contracts/`, and the agent briefs in this directory (they describe
what each component will contain — components are being built in parallel).

## Deliverables (under `docs/`)

1. `docs/architecture.md` — target Azure architecture + local parity stack;
   layers source→bronze→silver→gold→metrics→dashboards; governance overlay
   (catalogue, ownership, lineage, DQ); the ingestion substitution boundary;
   explicit Databricks-specific dependency list + portability boundaries
   (compute swap, catalog swap, orchestration swap per instructions).
   Embed mermaid diagram(s); also save standalone in
   `docs/diagrams/architecture.mmd` (+ `dataflow.mmd` for the lineage example
   attendance.status → … → dashboard from instructions.md).
2. ADRs in `docs/adr/` (numbered, Status/Context/Decision/Consequences with
   rejected alternatives):
   - 0001 record architecture decisions (ADR practice)
   - 0002 OpenTofu, not Terraform/Bicep; remote state approach
   - 0003 ADLS Gen2 + Apache Iceberg as the durable, portable lakehouse
     boundary (not Databricks-managed tables as source of truth; note UC
     managed Iceberg trade-offs)
   - 0004 Local parity stack: kind + MinIO + Lakekeeper (Iceberg REST) + Trino
   - 0005 Lightweight wal2json CDC service locally instead of Airbyte;
     ingestion contract keeps Airbyte/Lakeflow Connect swappable
   - 0006 dbt Core owns transformations, contracts, tests, docs, and governed
     metric definitions (semantic layer + metric marts; Superset holds none)
   - 0007 Unity Catalog on Azure / OpenMetadata locally for catalogue+lineage
   - 0008 Superset on Azure Container Apps (vs AKS/App Service), with PG
     Flexible + Azure Cache for Redis
   - 0009 No external orchestrator: Databricks Lakeflow Jobs orchestrate;
     criteria that would justify adding one
   - 0010 Layered data-quality architecture (dbt tests + dq schema + catalogue
     surfacing; defects surfaced, never silently corrected)
3. `docs/runbook.md` — operations: start/stop/reset local; seed/tick; ingest;
   dbt build/test; quality load; superset/catalog sync; common failures &
   recovery (pod OOM, slot lag/growth, failed dbt tests triage, Superset import
   conflicts, kind teardown); Azure equivalents (tofu plan/apply, state
   recovery, key rotation pointers).
4. `docs/migration-azure.md` — local→Azure mapping table per component, the
   contracts that stay identical (dbt project, seeds, schemas, envelope,
   metrics), what changes (profiles target, ingestion impl, catalog), stepwise
   migration plan, explicit Databricks lock-in register.
5. `docs/azure-cost-guidance.md` — cost-sensitive configuration: SKU table w/
   rough monthly orders of magnitude (dated, estimates), biggest cost levers
   (SQL warehouse auto-stop, workspace tier, PE count, Log Analytics ingestion,
   ACA consumption, storage lifecycle), dev-vs-prod sizing guidance.

Ground everything in the actual repo contracts; where a parallel slice may
diverge, describe the contract not the implementation detail. No fabricated
command output.

## Definition of done
Files exist, mermaid syntax valid (```mermaid blocks parse — check
delimiters/arrows carefully), internal links resolve. Report to
`docs/validation/agent-reports/F-docs.md`. Do NOT edit TASK_PROGRESS.md.
