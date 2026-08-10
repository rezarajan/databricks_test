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

Databricks **Lakebase Postgres** is the canonical database source (ADR-0011);
the local kind stack, Trino, edu-cdc, OpenMetadata, and the retired BI
runtimes have been removed. VCS is **jj** (colocated with git).

* `infra/azure/` — OpenTofu modules + `envs/` composition (author + validate; no Azure creds here). Includes Lakebase project + CDF configs, UC, dashboards, dbt job.
* `datagen/` — seeded SIS data generator (uv project). Deterministic; injects documented DQ defects. Targets Lakebase (`just lakebase-seed`).
* `ingestion/admissions/` — `adm-load`: replicates the real admissions CSV exports (`priv/`, gitignored PII — never commit) into the Lakebase `admissions` landing schema with pandas-inferred DDL.
* `transform/dbt/` — dbt project (dbt-databricks). Owns all business logic and metrics. Two domains: `stg_sis__*` (synthetic) and `stg_adm__*` (real admissions). On-run-end PII guard blocks PII columns in gold/pub. Local engine: **dbt Fusion (v2)** via `just dbt-build`; the uv env pins dbt-core/dbt-databricks 1.10.x mirroring the scheduled Databricks job — `uv run dbt` reproduces the job engine.
* `quality/` — dbt artifacts → `dq.*` warehouse tables loader (Databricks engine).
* `reporting/databricks/` — Lakeview dashboards as code (deployed via tofu).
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

`just` is the command surface (see `justfile`): bootstrap, lakebase-seed,
lakebase-tick, admissions-load, dbt-build, test, quality, pii-leak-demo,
azure-plan/apply/destroy, azure-validate.
