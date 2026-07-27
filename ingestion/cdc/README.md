# edu-cdc

Postgres logical replication (wal2json) -> Iceberg bronze CDC ingestion for
the edu data platform. See `platform/contracts/` (source-schema.sql,
cdc-envelope.md, platform-contract.md) for the binding contracts this project
implements, and `docs/validation/agent-reports/D-cdc-ingestion.md` for
verification evidence.

## Commands

```
uv run edu-cdc snapshot [--force] [--tables t1,t2]
uv run edu-cdc stream [--once] [--idle-timeout 10]
uv run edu-cdc status
```

`snapshot` creates the `edu_cdc` wal2json replication slot (idempotent),
bulk-loads the 9 `sis.*` tables into `bronze.<table>` Iceberg tables with
`_cdc_op='r'`, and skips tables that already have snapshot rows unless
`--force`.

`stream` consumes the `edu_cdc` slot and appends inserts/updates/deletes to
bronze, sending replication feedback only after a batch is durably appended
(at-least-once delivery).

`status` reports per-table row counts by `_cdc_op`, max LSN, and replication
slot lag.

## Configuration

All configuration is via environment variables (local-dev defaults shown);
see `src/edu_cdc/config.py`.

| Variable | Default |
|---|---|
| `SIS_PG_HOST` | `localhost` |
| `SIS_PG_PORT` | `5433` |
| `SIS_PG_USER` | `sis` |
| `SIS_PG_PASSWORD` | `sis_dev_password` |
| `SIS_PG_DATABASE` | `sis` |
| `ICEBERG_REST_URI` | `http://localhost:8181/catalog` |
| `ICEBERG_WAREHOUSE` | `lakehouse` |
| `S3_ENDPOINT` | `http://localhost:9000` |
| `S3_ACCESS_KEY` | `minio` |
| `S3_SECRET_KEY` | `minio_dev_password` |
| `S3_REGION` | `local` |
| `S3_PATH_STYLE` | `true` |

## Development

```
uv sync
uv run pytest
uv run ruff check .
```

Unit tests cover pure logic only (type mapping, wal2json envelope
conversion, LSN conversion, Iceberg schema construction, allowlist/DDL
integrity) — no external services required.
