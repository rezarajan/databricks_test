# Slice G — Data-quality results loader

Persona: `.claude/agents/data-engineer.md`. Read: `platform/contracts/platform-contract.md`,
`transform/dbt/` (as built by slice E — inspect the real project), and this brief.

## Deliverables (under `quality/`)

uv project (package `edu_quality`, console script `edu-quality`, pinned deps:
`trino` client, `pyarrow` optional). No dbt dependency — parse artifacts as JSON.

`edu-quality load [--target-dir ../transform/dbt/target]`:
1. Reads `run_results.json` + `manifest.json` (+ `sources.json` if present from
   `dbt source freshness`).
2. Ensures schema `lakehouse.dq` exists (CREATE SCHEMA IF NOT EXISTS via Trino).
3. Writes (CREATE TABLE IF NOT EXISTS + INSERT via Trino, idempotent per
   invocation_id — delete existing rows for that invocation_id first):
   - `dq.check_results(invocation_id, run_started_at, node_id, node_name,
     resource_type, test_severity, status, failures, execution_time_s,
     model_refs, column_name, owner, layer)` — one row per executed test/model
     result; `model_refs` = comma-joined tested models; `owner` from node meta;
     `layer` derived from schema (silver/gold/dq/bronze-source).
   - `dq.asset_freshness(invocation_id, checked_at, source_name, table_name,
     max_loaded_at, age_seconds, status)` from sources.json when available.
   - `dq.run_summary(invocation_id, run_started_at, total, passed, warned,
     failed, skipped, models_built, models_failed)`.
4. Exit code 0 even when tests failed (loading results is the job); print a
   summary table.

Env: `TRINO_HOST` (localhost), `TRINO_PORT` (8080), `TRINO_USER` (dbt),
`TRINO_CATALOG` (lakehouse).

Unit tests with a small fixture run_results.json/manifest.json (no Trino).

## Definition of done
pytest + ruff clean; live load UNTESTED unless Trino reachable and dbt target/
exists. Report to docs/validation/agent-reports/G-quality-loader.md. Do NOT
edit TASK_PROGRESS.md. Touch only quality/ and your report.
