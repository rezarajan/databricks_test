# ADR-0005: Lightweight wal2json CDC service locally instead of Airbyte

Status: Accepted (2026-07-27)

## Context

`instructions.md` calls for ingestion to be abstracted so that "managed
Databricks ingestion, Airbyte, or another CDC implementation can be
substituted without changing downstream models," and explicitly lists
Airbyte OSS as an example local CDC tool. The build host has ~8 GiB free
RAM (`TASK_PROGRESS.md` environment facts). Airbyte OSS's deployment
footprint (its own Kubernetes-native or docker-compose control plane:
server, worker, temporal, webapp, its own Postgres, plus per-connection
sync pods) is large relative to that budget and would compete directly
with MinIO/Lakekeeper/Trino/Superset/OpenMetadata for the same headroom,
on top of adding a second orchestration control plane to reason about
locally.

What actually needs proving locally is the *contract*: a CDC
implementation lands one bronze table per source table with full fidelity
plus the four envelope columns, and downstream dbt models never see the
ingestion tool's internals.

## Decision

Implement local CDC as a small, purpose-built Python service
(`ingestion/cdc`, console script `edu-cdc`) that:

* Performs an initial snapshot per table (`information_schema` introspection
  → typed Iceberg schema → bulk read → Iceberg append with `_cdc_op='r'`).
* Creates a Postgres logical replication slot (`wal2json` plugin,
  format-version 2) **before** snapshotting, so no changes are lost between
  snapshot and streaming start.
* Streams subsequent inserts/updates/deletes via `wal2json` into the same
  bronze tables with `_cdc_op` = `c`/`u`/`d`.
* Writes directly to Iceberg via PyIceberg against the Lakekeeper REST
  catalog — no separate sync/orchestration control plane.

The ingestion contract (`platform/contracts/platform-contract.md`,
`cdc-envelope.md`) is written and enforced independently of this
implementation specifically so Airbyte (or Databricks Lakeflow Connect on
Azure) remains a drop-in replacement: any tool that lands
`bronze.<table>` with the envelope columns satisfies every downstream dbt
source.

Rejected alternatives:

* **Airbyte OSS** — the instructions' own suggested example, and the
  right choice if the local host had headroom for a second control plane;
  rejected here specifically for the 8 GiB constraint on this build
  host, not on architectural grounds. Because the ingestion contract is
  tool-agnostic, adding Airbyte later (or on a less constrained host) is a
  substitution, not a rewrite — this ADR only governs *this*
  environment's default.
* **Debezium (Kafka Connect) directly** — mature CDC tooling and the same
  underlying wal2json/pgoutput mechanics, but requires a Kafka (or
  Kafka-compatible) broker as an intermediate durable log, which is
  another JVM-heavy stateful service this environment cannot afford
  alongside Trino/OpenMetadata/Superset. The custom service reads the
  replication slot directly and writes straight to Iceberg, skipping the
  broker hop entirely for the local case.
* **Databricks Lakeflow Connect locally** — not available outside
  Databricks; not applicable to a pre-Azure-spend local stack by
  definition.

## Consequences

* Local CDC has a materially smaller footprint than Airbyte (a single
  Python process, no worker/temporal/webapp/control-plane Postgres), fitting
  the memory budget.
* The local implementation is bespoke and therefore carries more
  maintenance burden per feature (no community connectors, no built-in
  retry/backoff UI, no schema-change UI) than Airbyte would — acceptable
  because its scope is deliberately narrow (one hard-coded source: the SIS
  Postgres schema, 9 allow-listed tables).
* At-least-once delivery is the documented guarantee (replication feedback
  is only sent after a batch is durably appended to Iceberg); dbt's
  CDC-resolution logic (latest row per PK by `(_cdc_lsn,
  _cdc_extracted_at)`) is what makes at-least-once safe for downstream
  models — this is a property the *contract* provides regardless of which
  ingestion tool produces bronze rows.
* Replication slot growth if the consumer stops running for an extended
  period is an operational risk specific to logical-replication-based CDC;
  documented with recovery steps in `docs/runbook.md`.
