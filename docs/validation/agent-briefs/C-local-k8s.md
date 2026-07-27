# Slice C — Local Kubernetes platform (kind)

Persona: `.claude/agents/data-engineer.md` (read it and follow its standards).
Also read: `instructions.md` (Local development), `platform/contracts/platform-contract.md`.

## Deliverables (under `infra/local/` + `scripts/`)

1. `infra/local/kind/cluster.yaml` — kind cluster `edu-platform`, 1 node,
   extraPortMappings exposing NodePorts for: MinIO 9000/9001, Lakekeeper 8181,
   Trino 8080, Superset 8088, OpenMetadata 8585, Postgres-source 5433.
2. Kustomize tree `infra/local/k8s/`:
   - `base/` with one directory per component; `profiles/core` and
     `profiles/catalog` overlays (catalog = OpenSearch + OpenMetadata, applied
     separately because of RAM).
   Components (pinned image tags, resource requests/limits, probes, Secrets;
   PVCs via kind's default storage class):
   - `postgres-source`: image `debezium/postgres:16` (ships wal2json),
     `wal_level=logical`, db `sis`, user `sis`, NodePort 5433. Secret for password
     (`sis_dev_password` default, clearly marked dev-only).
   - `postgres-platform`: `postgres:16`, databases `superset`, `lakekeeper`,
     `openmetadata` (init script), 512Mi limit.
   - `minio`: `minio/minio:RELEASE.2025-04-22T22-12-26Z` (or similar pinned),
     root user `minio`/`minio_dev_password`, console 9001; init Job with `mc`
     creating bucket `lakehouse`.
   - `lakekeeper`: `quay.io/lakekeeper/catalog:v0.9.x` pinned; Postgres backend
     (postgres-platform/lakekeeper); bootstrap Job that (a) calls the bootstrap
     API and (b) creates warehouse `lakehouse` pointing at
     `s3://lakehouse/` on `http://minio:9000` (path style, region local,
     minio creds), auth disabled for local dev.
   - `trino`: `trinodb/trino:476` pinned, single node, JVM heap ≤1400m,
     limit 1.75Gi; catalog `lakehouse.properties` = iceberg connector,
     `iceberg.catalog.type=rest`, uri `http://lakekeeper:8181/catalog`,
     warehouse `lakehouse`, s3 endpoint minio path-style + creds via env from
     Secret; also enable `iceberg.register-table-procedure.enabled=true`.
   - `redis`: `redis:7.4-alpine`, 64Mi.
   - `superset`: build context `infra/local/k8s/base/superset/image/`
     (Dockerfile FROM `apache/superset:4.1.2`, pip install pinned
     `trino[sqlalchemy]` + `psycopg2-binary`), image tag `edu-superset:local`
     (loaded into kind by local-up.sh, never pushed); init Job running
     `superset db upgrade`, `superset init`, admin user from Secret
     (admin/admin_dev_password); SECRET_KEY from Secret; Redis cache config;
     no celery (async off); web limit 1.25Gi.
   - `catalog profile`: `opensearchproject/opensearch:2.19.x` single node,
     512m heap/768Mi limit, security disabled; `openmetadata/server:1.10.x`
     (use current stable 1.x tag; verify image exists with `docker manifest inspect`)
     against postgres-platform/openmetadata + opensearch, heap 1g, limit 1.5Gi;
     migration init Job (`openmetadata/server` bootstrap command or
     `openmetadata/ingestion-base`? — use the documented
     `./bootstrap/openmetadata-ops.sh migrate` pattern).
3. `scripts/bootstrap.sh` — verify docker, kind, kubectl, helm, just, uv, tofu;
   print actionable install hints; create `.env` from `.env.example` if absent.
4. `scripts/local-up.sh` — create cluster if absent; `docker build` + 
   `kind load docker-image` the superset image; apply `profiles/core`; wait for
   readiness with timeouts and clear failure output; `--with-catalog` flag also
   applies `profiles/catalog`. Idempotent.
5. `scripts/endpoints.sh` — print the endpoint table (per platform contract)
   and readiness state of each service.
6. `.env.example` at repo root — all local dev credentials/endpoints documented.

Total memory budget across core profile ≤ 5.5 GiB limits; catalog profile ≤ 2.5 GiB.

## Definition of done
`kind create cluster --config` + core profile comes up green on this machine
(RUN IT: you have docker/kind available; use `kubectl wait`). Verify: MinIO
bucket exists, Lakekeeper warehouse created, `SELECT 1` via Trino
(`kubectl exec` trino CLI), Superset login page responds. Catalog profile:
apply, but if RAM is insufficient note it and tear down after checking pods
schedule. Leave the cluster RUNNING (orchestrator continues with it). Report
actual outputs to `docs/validation/agent-reports/C-local-k8s.md`. Do NOT edit
TASK_PROGRESS.md.
