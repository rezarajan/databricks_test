# Education data platform — project guide for Claude

Hybrid Azure data platform reference implementation (OpenTofu + Databricks/Unity
Catalog target, kind-based local stack) with an education-reporting domain.

## Read first, in order

1. `instructions.md` — the requirements (authoritative).
2. `TASK_PROGRESS.md` — current state; update it after every completed step.
3. `platform/contracts/` — shared contracts (source schema, CDC envelope,
   naming/endpoints). Never contradict these; change them only deliberately and
   update all dependents.

## Layout

* `infra/azure/` — OpenTofu modules + `envs/` composition (author + validate; no Azure creds here).
* `infra/local/` — kind cluster + k8s manifests for MinIO, Lakekeeper, Trino, Postgres, Redis, Superset, OpenMetadata.
* `datagen/` — seeded SIS data generator (uv project). Deterministic; injects documented DQ defects.
* `ingestion/cdc/` — Postgres wal2json → Iceberg bronze CDC service (uv project).
* `transform/dbt/` — dbt Core project (dbt-trino locally; dbt-databricks on Azure). Owns all business logic and metrics.
* `quality/` — dbt artifacts → `dq.*` warehouse tables loader.
* `catalog/` — OpenMetadata ingestion recipes + governance bootstrap.
* `reporting/superset/` — dashboards/datasets as code + import script.
* `docs/` — architecture, ADRs, runbook, migration, cost guidance, validation evidence.

## Rules

* All business logic lives in dbt. Shell/justfile are thin wrappers only.
* Bronze preserves source fidelity — never "fix" data before silver; injected
  defects must surface via tests, not be silently corrected.
* No hard-coded credentials; local dev secrets live in k8s Secrets/`.env`
  (gitignored), documented in `.env.example`.
* Pin every dependency (providers, images, python packages, helm charts).
* Python: uv-managed per-component projects, `ruff` clean.
* IaC: `tofu fmt` + `tofu validate` must pass; modules have explicit
  inputs/outputs and no provider blocks inside reusable modules.
* Keep the repo runnable after each change; record evidence for claims of
  completion in `docs/validation/`.

## Commands

`just` is the command surface (see `justfile`): bootstrap, local-up, seed,
ingest, dbt-build, test, quality, catalog-sync, superset-init, validate,
azure-plan/apply/destroy, local-down.
