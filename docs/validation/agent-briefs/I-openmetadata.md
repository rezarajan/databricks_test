# Slice I — Catalogue & lineage (OpenMetadata)

Persona: `.claude/agents/data-engineer.md`. Read:
`platform/contracts/platform-contract.md`, slice C's openmetadata deployment
(infra/local/k8s), slice E's dbt project, slice H's superset assets.

## Deliverables (under `catalog/`)

1. uv project or pinned-requirements dir for `openmetadata-ingestion` CLI
   (`metadata` command) matching the deployed OM server minor version.
2. `recipes/` YAML workflows (env-var'd endpoints/creds; OM at
   http://localhost:8585/api, JWT from env OM_JWT_TOKEN):
   - `postgres-source.yaml` — register the SIS Postgres (service `sis-postgres`,
     schema sis) with descriptions.
   - `trino-lakehouse.yaml` — service `lakehouse` via Trino: bronze/silver/
     gold/dq schemas, tables+columns, sample profiling on gold (row counts).
   - `dbt.yaml` — dbt artifacts ingestion (manifest/catalog/run_results from
     transform/dbt/target) → model descriptions, owners, table+column lineage,
     dbt test results attached to assets.
   - `superset.yaml` — dashboard service ingestion → dashboard assets + lineage
     dataset→chart→dashboard.
3. `bootstrap.py` — via OM REST API, idempotent: create domain `Education` and
   `Platform Quality`; teams `data-platform`, `education-analytics`; glossary
   tags/classification `PII` (student names/dob) and `Tier.Gold` for marts;
   assign domain+owner to the lakehouse gold/dq tables and dashboards.
4. `sync.sh` — thin runner: bootstrap.py then the recipes in dependency order
   (postgres → trino → dbt → superset). Fail loudly per step, continue where
   sensible, non-zero exit if any step failed.
5. `README.md` — how the lineage chain demonstrates
   attendance.status → bronze.attendance_events.status →
   silver.stg_sis__attendance_events.is_present →
   gold.agg_attendance_school_daily.present_count → attendance_rate metric →
   Executive dashboard; note Unity Catalog provides this natively on Azure.

## Definition of done
YAML recipes schema-valid for the pinned openmetadata-ingestion version
(`metadata` CLI parses them / dry-run where supported). Live sync UNTESTED
unless OM server is running (catalog profile may be RAM-gated — check
`kubectl get pods -n data-platform`; do not force it up). Report to
docs/validation/agent-reports/I-openmetadata.md. Do NOT edit TASK_PROGRESS.md.
Touch only catalog/ and your report.
