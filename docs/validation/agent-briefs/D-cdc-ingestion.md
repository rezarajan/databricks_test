# Slice D — CDC ingestion service

Persona: `.claude/agents/data-engineer.md` (read it and follow its standards).
Also read: `platform/contracts/source-schema.sql`,
`platform/contracts/cdc-envelope.md`, `platform/contracts/platform-contract.md`.

## Deliverables (under `ingestion/cdc/`)

A uv project (python >=3.12, package `edu_cdc`, console script `edu-cdc`),
pinned deps: `psycopg2-binary` (needed for logical replication protocol),
`pyiceberg[s3fs,pyarrow]` pinned 0.9.x, `pyarrow`.

Config via env vars (defaults per platform contract):
`SIS_PG_HOST/PORT/USER/PASSWORD/DATABASE` (localhost:5433/sis/...),
`ICEBERG_REST_URI` (http://localhost:8181/catalog), `ICEBERG_WAREHOUSE`
(lakehouse), `S3_ENDPOINT` (http://localhost:9000), `S3_ACCESS_KEY`/`S3_SECRET_KEY`
(minio/minio_dev_password), `S3_REGION` (local), `S3_PATH_STYLE` (true).

Table allowlist = the 9 `sis.*` tables in source-schema.sql (including
`school_district_map` and `dq_injected_defects`). Derive the list from a single
constant module documenting the contract linkage.

Commands:

1. `edu-cdc snapshot [--force] [--tables t1,t2]`
   - Ensures namespace `bronze` exists in the Lakekeeper catalog.
   - For each table: introspect Postgres `information_schema` → build Iceberg
     schema (type map: bigint→long, int→int, text→string, date→date,
     timestamptz→timestamptz, numeric(p,s)→decimal(p,s), bool→boolean) + the 4
     envelope columns per cdc-envelope.md.
   - Creates the replication slot `edu_cdc` (wal2json) BEFORE snapshotting and
     records the slot's confirmed LSN, so changes during/after snapshot are not
     lost.
   - Bulk-reads each table (server-side cursor, batches of 10k) → pyarrow →
     Iceberg append with `_cdc_op='r'`, `_cdc_lsn=0`, `_cdc_extracted_at=now()`,
     `_cdc_source_table='sis.<t>'`.
   - Idempotent: skips tables whose bronze table already has snapshot rows
     unless `--force` (then replace table).
2. `edu-cdc stream [--once] [--idle-timeout 10]`
   - Consumes the `edu_cdc` slot via psycopg2 `start_replication`
     (wal2json format-version 2), maps insert/update/delete →
     `_cdc_op c/u/d`, `_cdc_lsn` = wal end LSN int; groups messages per table;
     appends batches to bronze; sends feedback (flush LSN) only AFTER a batch
     is durably appended (at-least-once).
   - `--once`: drain until idle for idle-timeout seconds, then exit 0.
   - wal2json emits dates/timestamps/numerics as strings — parse them using the
     same type map as snapshot. Delete events carry PK (REPLICA IDENTITY
     DEFAULT) — fill missing non-key columns with NULL.
3. `edu-cdc status` — per table: bronze row counts by `_cdc_op`, max lsn, slot lag.

Unit tests (pytest, no services): type mapper, wal2json message → envelope row
conversion (use captured sample JSON fixtures), allowlist integrity vs
source-schema.sql (parse the DDL file for table names).

## Definition of done
`uv run pytest` + `uv run ruff check .` clean; `--help` works. If the local
kind stack (slice C) is up, run a real snapshot+stream smoke test against it
(coordinate by checking `kubectl get pods -n data-platform` — services per
platform contract; else docker-run a throwaway debezium/postgres + note
Iceberg-side UNTESTED). Report to
`docs/validation/agent-reports/D-cdc-ingestion.md`. Do NOT edit TASK_PROGRESS.md.
