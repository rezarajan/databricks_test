# Local → Azure migration notes

How the local kind-based parity stack maps onto the Azure target
architecture, what stays byte-for-byte identical across the two, what
changes, a stepwise migration plan, and the explicit Databricks lock-in
register required by `instructions.md`'s portability section. Component
names/endpoints below follow `platform/contracts/platform-contract.md`;
treat that file as authoritative if this document drifts from it.

## 1. Component mapping

| Concept | Local | Azure | Migration action |
|---|---|---|---|
| Object storage | MinIO, bucket `lakehouse` | ADLS Gen2, containers `bronze`/`silver`/`gold`/`dq`/`uc-metastore` | Copy or re-land data (see §4); update storage endpoint config only |
| Iceberg/lakehouse catalog | Lakekeeper (Iceberg REST), warehouse `lakehouse` | Unity Catalog (Iceberg REST endpoint), catalog `lakehouse`, schemas `bronze/silver/gold/dq` | Re-register existing Iceberg tables as Unity Catalog external tables (external locations over the same ADLS containers) |
| Compute / query engine | Trino | Databricks SQL warehouse / clusters | Change dbt `target` from `local` (dbt-trino) to `databricks` (dbt-databricks); no model SQL changes required by default |
| CDC ingestion | `ingestion/cdc` (`edu-cdc`, wal2json → Iceberg) | Databricks Lakeflow Connect (or Airbyte OSS if a required source type is uncovered) | Swap ingestion implementation only; both must land `bronze.<table>` with the same envelope columns — no dbt source change |
| Orchestration | `justfile` targets, manual/CI-invoked | Databricks Lakeflow Jobs | Wire the same command sequence (ingest → dbt build → dbt test → quality load → catalogue sync) as Lakeflow Job tasks with dependencies |
| Catalogue / lineage | OpenMetadata (+ OpenSearch), ingesting dbt artifacts + Trino + Superset | Unity Catalog, native lineage capture + dbt artifact ingestion | Re-point governance tooling; dbt project and its `manifest.json`/`catalog.json` are the shared input to both |
| Data quality persistence | `quality/` loader → `dq.*` via Trino | Same loader → `dq.*` via Databricks SQL | Swap the loader's SQL connection target only |
| Reporting | Superset (k8s: Postgres + Redis backing) | Superset (Azure Container Apps: PostgreSQL Flexible + Azure Cache for Redis) | Same container image and dbt-governed datasets; change the DB connection string from Trino to Databricks SQL |
| Secrets | k8s Secrets + `.env` (dev-only defaults) | Azure Key Vault (RBAC mode), consumed via managed identity | No local secret values carry over; Azure secrets are generated fresh (e.g. `random_password` in OpenTofu) and stored in Key Vault |
| Identities | None (local, no-auth dev stack) | User-assigned managed identities + RBAC role assignments | New on Azure; local stack has no equivalent (documented gap, not a migration step) |
| Networking | kind's flat pod network, NodePort/port-forward | VNet, delegated subnets, private endpoints, private DNS | New on Azure; no local equivalent to migrate from |

## 2. What stays identical

These are the actual portability guarantees — verify them by literally
reusing the same artifact, not by re-implementing an equivalent:

* **The dbt project** (`transform/dbt/`): same models, same
  `models/staging/`, `models/marts/`, `models/semantics/`, same
  `macros/metrics.sql`. Only `profiles.yml`'s `target` changes
  (`local` → `databricks`); the `databricks` target is a commented
  profile block already present in `profiles.yml` documenting the Azure
  shape (host, HTTP path, catalog, schema).
* **Seed data / datagen** (`datagen/`): `edu-datagen seed`/`tick` produce
  the same SIS schema and history regardless of which Postgres instance
  (local container or an Azure-hosted Postgres used for the demo source)
  they run against.
* **The bronze envelope contract** (`platform/contracts/cdc-envelope.md`):
  identical four envelope columns, identical append-only/source-fidelity
  rules, regardless of which ingestion tool produces bronze rows.
* **Silver/gold schemas and metric definitions**: identical column names,
  types, tests, and metric SQL (`macros/metrics.sql`,
  `models/semantics/`) — these do not change based on which engine or
  catalogue executes them.
* **Superset dashboard/dataset definitions** (`reporting/superset/`):
  same dashboards-as-code definitions; only the underlying database
  connection changes from Trino to Databricks SQL.

## 3. What changes

* **dbt profile target**: `local` (dbt-trino, host `localhost:8080`) →
  `databricks` (dbt-databricks, Databricks SQL warehouse HTTP path,
  catalog/schema unchanged in name).
* **Ingestion implementation**: `edu-cdc` → Lakeflow Connect/Airbyte —
  the bronze table shape is identical, but the *process* that produces it
  changes entirely (managed connector vs. custom wal2json service).
* **Catalogue implementation**: OpenMetadata → Unity Catalog — governance
  UI, grant model, and lineage capture mechanism all change; the
  underlying dbt-sourced descriptions/lineage graph does not.
* **Storage endpoint / auth**: MinIO path-style S3 + static keys → ADLS
  Gen2 + managed identity/storage credential — this is purely
  configuration (endpoint URIs, auth method), not a schema or table
  format change, since both are Iceberg over object storage.
* **Secrets management**: `.env`/k8s Secrets (dev-only, documented
  defaults) → Key Vault-issued, rotated secrets consumed via managed
  identity — no plaintext secret should exist in Azure config the way
  local dev defaults intentionally do.
* **Reporting runtime**: k8s Deployment/Service → Azure Container Apps
  app + job; PostgreSQL/Redis move from in-cluster containers to managed
  PaaS (Flexible Server / Azure Cache for Redis).

## 4. Stepwise migration plan

1. **Provision Azure infrastructure**: `just azure-plan` then
   `just azure-apply` against `infra/azure/envs/dev` (or a production
   env composition) — creates networking, ADLS Gen2, Databricks workspace,
   Unity Catalog objects, Key Vault, ACR, Superset's Container Apps
   environment, PostgreSQL Flexible Server, Azure Cache for Redis, and Log
   Analytics.
2. **Bootstrap Unity Catalog**: confirm the `unity-catalog` module has
   created the metastore (or attached to an existing one), storage
   credential, external locations for each ADLS container, and the
   `lakehouse` catalog with `bronze/silver/gold/dq` schemas.
3. **Land or migrate data**:
   - *Fresh start* (recommended for a first Azure deployment of this
     reference implementation): re-run `edu-datagen seed` against an
     Azure-hosted (or still-local, network-permitting) Postgres source,
     then run the chosen ingestion tool's initial snapshot into the
     Azure `bronze` container — this exercises the full path exactly as
     `instructions.md`'s acceptance test describes, without a storage
     migration step.
   - *Carry-forward* (if preserving already-accumulated local history
     matters): copy the local MinIO `lakehouse` bucket's Iceberg
     data/metadata files into the equivalent ADLS Gen2 container paths,
     then register each table with Unity Catalog against its existing
     metadata location (`CREATE TABLE ... USING ICEBERG LOCATION ...` or
     the Unity Catalog external-table registration path) rather than
     re-writing data — this only works because both environments use the
     same Iceberg table format (ADR-0003); no table needs to be rebuilt
     from source data.
4. **Point dbt at Databricks**: switch `profiles.yml` target to
   `databricks`, run `dbt deps && dbt build` — models compile unchanged;
   only the SQL dialect/connection differs.
5. **Run quality load**: `edu-quality load` against the Databricks SQL
   connection, populating `dq.*` in the Azure `lakehouse` catalog.
6. **Configure catalogue**: enable Unity Catalog's lineage capture for the
   Databricks SQL warehouse/dbt runs; ingest dbt's `manifest.json`/
   `catalog.json` the same way OpenMetadata did locally, so ownership/
   descriptions/domains are populated from the same source, not
   re-authored.
7. **Deploy Superset**: build/push the Superset image to ACR, apply the
   `superset-runtime` module, run its init job, then run the same
   dashboards-as-code import (`reporting/superset/`) pointed at the
   Databricks SQL connection instead of Trino.
8. **Wire orchestration**: create Databricks Lakeflow Jobs replicating the
   `justfile`'s command sequence (ingest → `dbt build` → `dbt test` →
   quality load → catalogue sync) with task-level dependencies.
9. **Validate**: run the equivalent of `just validate`'s acceptance checks
   against the Azure environment and record evidence, per
   `instructions.md`'s acceptance test (steps 1–12).

## 5. Databricks lock-in register

Explicit list of what is Databricks-specific today, and the portability
boundary that bounds each one (see `docs/architecture.md` §7 for the full
rationale):

| Databricks-specific element | Portability boundary | Swap cost if removed |
|---|---|---|
| Unity Catalog metastore, storage credentials, external locations, grants | Governance/catalogue layer over ADLS-resident Iceberg tables, not the storage or commit path (ADR-0003) | Re-point governance tooling (e.g. to OpenMetadata) at the same dbt artifacts; no data migration |
| Databricks SQL warehouse / cluster runtime | dbt targets the warehouse through a standard SQL adapter (`dbt-databricks`); models avoid Databricks-only SQL where practical | Change dbt `target` to another Iceberg-capable engine (Trino, Spark); no model rewrite expected, but re-validate any Databricks-specific SQL functions if introduced later |
| Databricks Lakeflow Jobs | Orchestrates already-portable CLI invocations; no business logic in job definitions (ADR-0009) | Re-create the same task DAG in another scheduler (Airflow/Dagster/ADF) |
| Databricks Lakeflow Connect (if used for ingestion) | Produces the same bronze envelope contract as any other ingestion tool (`cdc-envelope.md`) | Swap for Airbyte or another CDC tool; zero dbt source changes |
| Unity Catalog-managed tables / UniForm (explicitly NOT used as the system of record, per ADR-0003) | N/A — deliberately avoided | N/A |
| Databricks-native lineage capture (automatic from SQL/notebook/job execution) | Supplementary to, not a replacement for, dbt-artifact-derived lineage, which any catalogue can ingest | Lose the automatic execution-level lineage; retain the dbt-model-graph lineage regardless of catalogue |
| Photon / Databricks runtime-specific query acceleration | Performance-only; no correctness dependency, no model syntax dependency | Lose acceleration; query semantics unaffected on a standard-SQL engine |

Anything **not** in this table (dbt project, seeds, bronze/silver/gold
schemas, metric definitions, Superset dashboard definitions, the ingestion
envelope contract) is, by design, not Databricks-specific and requires no
rewrite to migrate compute, catalogue, or orchestration independently.
