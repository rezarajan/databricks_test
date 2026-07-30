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

## Write sinks

`snapshot.py`/`stream.py` write bronze rows through a `Sink` (see
`src/edu_cdc/sink.py`: a small `Protocol` with `ensure_ready`, `exists`,
`create`, `drop`, `arrow_schema`, `append`, `has_snapshot_rows`) rather than
talking to a specific table format directly. The wal2json parsing, LSN
handling, and at-least-once replication-feedback ordering are unchanged
regardless of sink; only the write target changes.

Two implementations exist:

* `sink_iceberg.IcebergSink` -- the default. Writes `bronze.<table>` Iceberg
  tables via the local Lakekeeper REST catalog, exactly as before this
  refactor. The CLI (`edu-cdc snapshot`/`edu-cdc stream`) always uses this;
  it never takes a sink argument, so local behavior is unchanged.
* `sink_delta.SparkDeltaSink` -- for running `edu-cdc` as a continuous job on
  Databricks. Writes `<catalog>.<schema>.<table>` Delta tables into Unity
  Catalog via a `SparkSession` passed in by the caller. pyspark is provided
  by the Databricks runtime and is deliberately **not** a dependency of this
  project; every pyspark import in `sink_delta.py` is lazy (inside methods).

`edu_cdc.schema.build_arrow_schema` and `edu_cdc.typemap.pg_type_to_spark_ddl`
back the Delta sink's schema construction, mirroring
`build_iceberg_schema`/`pg_type_to_iceberg`'s type coverage and
nullability rules (source columns nullable, the 4 envelope columns from
`platform/contracts/cdc-envelope.md` non-nullable).

See `infra/azure/databricks/cdc_stream.py` for the Databricks entry notebook
that wires `SparkDeltaSink` into `run_snapshot`/`run_stream` and runs the
stream continuously (`once=False`, blocks forever) as the body of an
always-on Databricks Job.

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
