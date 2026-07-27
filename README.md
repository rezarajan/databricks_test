# Education Data Platform

A production-oriented hybrid Azure data platform reference implementation:
operational source → CDC ingestion → Iceberg lakehouse → dbt transformation →
governed catalogue/lineage → data quality → governed metrics → Superset
dashboards. Azure infrastructure is defined exclusively in OpenTofu; a local
Kubernetes (kind) stack exercises the same architectural contracts before any
Azure spend.

> Status: acceptance test green — 12/12 automated checks pass end-to-end on the
> local stack (see `docs/validation/VALIDATION.md` for timestamped evidence and
> `TASK_PROGRESS.md` for the build log).

## Quick start (local)

```sh
just bootstrap                # check/install local prerequisites
just local-up                 # kind cluster + core platform services
just seed                     # create + populate the SIS source database
just ingest                   # CDC snapshot + stream into Iceberg bronze
just dbt-build                # build silver/gold models + run tests
just quality                  # persist quality results to dq schema
just superset-init            # import datasets + dashboards

# optional catalogue profile (OpenMetadata; needs ~2.5 GiB extra RAM):
./scripts/local-up.sh --with-catalog
export OM_JWT_TOKEN=$(./scripts/om-token.sh)
just catalog-sync             # assets, lineage, ownership, DQ state

just validate                 # 12-check end-to-end acceptance harness
```

Superset: http://localhost:8088 (dashboards: Executive Overview, Attendance
Operations, Data Quality) · OpenMetadata: http://localhost:8585 · Trino:
http://localhost:8080 · MinIO console: http://localhost:9001. Local dev
credentials are documented in `.env.example`.

See `docs/architecture.md`, `docs/runbook.md`, and `docs/adr/` for design and
operations. Azure deployment: `infra/azure/` and `docs/migration-azure.md`.
