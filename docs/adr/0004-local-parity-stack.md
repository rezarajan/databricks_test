# ADR-0004: Local parity stack — kind + MinIO + Lakekeeper (Iceberg REST) + Trino

Status: Accepted (2026-07-27)

## Context

`instructions.md` requires a local Kubernetes-based implementation that
"exercises the same architectural concepts before Azure infrastructure is
purchased" and explicitly states it "does not need to emulate Databricks
internally; it must validate the portable contracts and boundaries." The
build environment is memory-constrained (16 cores, ~8 GiB free RAM — see
`TASK_PROGRESS.md` environment facts), which rules out anything resembling
a full Databricks-equivalent runtime locally and puts a hard ceiling on how
many JVM-heavy services can run concurrently.

The local stack must provide, at minimum: an object store, an
Iceberg-compatible catalog, a SQL query engine, a CDC-capable operational
source, a catalogue/lineage tool, and Superset — while leaving headroom for
dbt, the CDC service, and the datagen tool to run as regular processes
alongside the cluster.

## Decision

Local stack = a single kind cluster (`edu-platform`, namespace
`data-platform`) running:

* **MinIO** as the ADLS Gen2 stand-in (S3-compatible object storage).
* **Lakekeeper** as the Iceberg REST catalog — the direct architectural
  analogue of Unity Catalog's Iceberg REST endpoint, so the same REST
  catalog contract that dbt/Trino use locally is what they would use
  against Unity Catalog on Azure (same connector class, different URI/auth).
* **Trino** as the query engine — a single-node, JVM-based, SQL-standard
  engine that dbt (`dbt-trino`) and ad hoc queries can use, without needing
  a Spark cluster or Databricks Connect emulation.
* **PostgreSQL 16** (`debezium/postgres` image, `wal_level=logical`) as the
  operational source, chosen specifically because it ships the `wal2json`
  logical decoding plugin needed by the local CDC service (ADR-0005).

This combination is deliberately the *minimum* set of services that
exercises every contract boundary (ingestion → bronze envelope, dbt →
Iceberg REST catalog, catalogue → same tables, Superset → gold/dq) without
needing a resource-hungry general-purpose compute cluster.

Rejected alternatives:

* **Databricks Community Edition / free-tier Databricks** — would be
  closer to the real target, but is an external hosted dependency (not
  reproducible offline, not what "before Azure infrastructure is
  purchased" means), and does not expose Unity Catalog's governance
  surface in the free tier — defeats the purpose of a local parity stack
  that must validate catalogue/lineage/governance workflows.
* **Apache Spark (standalone or on k8s) instead of Trino** — a closer
  compute-model analogue to Databricks clusters, but materially heavier
  (driver + executor JVMs) for a single-node 8 GiB budget, and dbt's
  Spark-Thrift/Spark-Connect adapters are less mature for this use case
  than `dbt-trino`. Trino was chosen for lower footprint and first-class
  Iceberg REST catalog support; Spark remains available as a Databricks
  compute equivalent to validate later if needed.
* **Nessie instead of Lakekeeper** as the Iceberg REST catalog — both are
  viable; Lakekeeper was chosen for straightforward Postgres-backed
  deployment and warehouse/bootstrap semantics that map cleanly onto a
  single `lakehouse` warehouse per the platform contract. This is a
  reversible choice (any Iceberg REST catalog implementation is
  swappable behind the same protocol) and is not a hard architectural
  dependency.
* **k3d/minikube instead of kind** — comparable; `kind` was already the
  team's chosen tool (see `TASK_PROGRESS.md` environment facts, `kind
  0.31` pre-installed) and supports the `extraPortMappings` needed for a
  fixed local port map without additional tooling.

## Consequences

* The local stack proves the ingestion contract, the bronze/silver/gold
  dbt build, the catalogue/lineage workflow, the quality model, and
  Superset dashboards end-to-end on a laptop-class machine, before any
  Azure spend.
* Two named overlay profiles (`profiles/core`, `profiles/catalog`) exist
  purely to manage the ~8 GiB RAM ceiling — OpenMetadata + OpenSearch are
  the most memory-hungry components and can be started/stopped
  independently of the core data path. This is an operational
  accommodation, not an architectural layer; both profiles belong to the
  same logical stack (see `platform/contracts/platform-contract.md`).
* Because Trino and Lakekeeper are not Databricks/Unity Catalog, some
  Databricks-specific behaviors (cluster-level performance tuning,
  Databricks SQL-specific functions, Unity Catalog's native audit log
  format) cannot be validated locally and remain Azure-only verification
  items (tracked in `docs/migration-azure.md`).
