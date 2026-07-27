# Slice H — Superset assets-as-code

Persona: `.claude/agents/analytics-engineer.md`. Read:
`platform/contracts/platform-contract.md`, the REAL gold/dq model schemas in
`transform/dbt/models/marts/` and `models/dq/` (as built by slice E — column
names must match exactly), and slice C's superset deployment.

## Deliverables (under `reporting/superset/`)

1. `assets/` — Superset importable bundle (YAML, metadata.yaml + databases/ +
   datasets/ + charts/ + dashboards/) version-controlled:
   - Database `Lakehouse` → `trino://dbt@trino:8080/lakehouse`
     (in-cluster DNS; sqlalchemy uri without secrets — trino no-auth locally).
   - Datasets over gold marts + dq tables ONLY (no silver/bronze): the
     attendance/assessment metric marts, agg tables, dim_school/district,
     dq.check_results, dq.run_summary, dq.asset_freshness,
     gold dq_source_defect_summary. Dataset metrics may only ALIAS
     already-materialized metric columns (e.g. AVG over attendance_rate is
     forbidden — use the mart's grain correctly); business math stays in dbt.
   - Dashboard 1 "Executive Overview": national attendance rate trend,
     enrolled students, assessment average + participation, district
     comparison, trend indicators (big-number + timeseries + bar).
   - Dashboard 2 "Attendance Operations": school/district comparison table,
     attendance by grade, chronic absenteeism aggregates, daily trend with
     school filter.
   - Dashboard 3 "Data Quality": failing/warning checks by layer+owner, injected
     vs detected defect summary, source freshness, run summary trend,
     row-count anomalies if slice E built such a model.
   Use stable UUIDs (hardcoded, deterministic) across all YAML files.
2. `import_assets.py` — python script (uv project or plain script w/ inline
   deps via `uv run --with requests`): logs into Superset REST API
   (localhost:8088, admin creds from env SUPERSET_ADMIN_USER/PASSWORD w/ dev
   defaults), zips assets/, POSTs to /api/v1/assets/import/ (or
   dashboard/import with overwrite=true), verifies dashboards exist via API.
   Idempotent.
3. `README.md` — how assets were authored/exported, how to re-export after UI
   edits (`superset export-dashboards` guidance), naming/UUID conventions.

## Definition of done
YAML validates (python yaml load); import script runs against live Superset if
up (slice C) — else UNTESTED. Charts must reference only columns that exist in
slice E's models — verify by reading the model SQL/YAML, and note any mismatch
you had to resolve. Report to docs/validation/agent-reports/H-superset.md. Do
NOT edit TASK_PROGRESS.md. Touch only reporting/ and your report.
