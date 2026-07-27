# Education Data Platform

A production-oriented hybrid Azure data platform reference implementation:
operational source → CDC ingestion → Iceberg lakehouse → dbt transformation →
governed catalogue/lineage → data quality → governed metrics → Superset
dashboards. Azure infrastructure is defined exclusively in OpenTofu; a local
Kubernetes (kind) stack exercises the same architectural contracts before any
Azure spend.

> Status: under active construction — see `TASK_PROGRESS.md` for live state and
> `docs/validation/` for acceptance evidence.

## Quick start (local)

```sh
just bootstrap    # check/install local prerequisites
just local-up     # kind cluster + platform services
just seed         # create + populate the SIS source database
just ingest       # CDC snapshot + stream into Iceberg bronze
just dbt-build    # build silver/gold models + run tests
just quality      # persist quality results to dq schema
just superset-init# import datasets + dashboards
just catalog-sync # OpenMetadata: assets, lineage, ownership, DQ state
just validate     # end-to-end acceptance checks
```

See `docs/architecture.md`, `docs/runbook.md`, and `docs/adr/` for design and
operations. Azure deployment: `infra/azure/` and `docs/migration-azure.md`.
