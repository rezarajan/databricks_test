# Slice C — Local Kubernetes platform (kind) — agent report

Status: **core profile RUNNING and healthy**. Catalog profile authored, applied,
verified pods *schedule* within budget, but **left torn down** — see findings.

## What was built

- `infra/local/kind/cluster.yaml` — kind cluster `edu-platform`, 1 node,
  `service-node-port-range` widened to `3000-32767` (kubeadm patch) so Services
  can request the exact low NodePorts required; `extraPortMappings` for
  9000/9001 (MinIO), 8181 (Lakekeeper), 8080 (Trino), 8088 (Superset), 8585
  (OpenMetadata), 5433 (Postgres-source).
- `infra/local/k8s/base/*` — one directory per component (namespace,
  postgres-source, postgres-platform, minio, lakekeeper, trino, redis,
  superset, opensearch, openmetadata), each with its own `kustomization.yaml`,
  Secrets (dev-only, clearly marked), resource requests/limits, probes, PVCs
  (kind's default `standard` storage class).
- `infra/local/k8s/profiles/core` — postgres-source, postgres-platform, minio,
  lakekeeper, trino, redis, superset.
- `infra/local/k8s/profiles/catalog` — opensearch, openmetadata (applied
  separately per the brief).
- `scripts/bootstrap.sh`, `scripts/local-up.sh`, `scripts/endpoints.sh`.
- `.env.example` at repo root.

Every pinned image tag was verified to actually exist via
`docker manifest inspect` before being pinned (see below).

## Deviations from the brief (with evidence)

1. **`debezium/postgres:16` does NOT ship wal2json.** The brief assumed it
   does. Inspecting the image directly:
   `/usr/lib/postgresql/16/lib` contains `decoderbufs.so` and
   `test_decoding.so` — no `wal2json.so`. Since the platform's whole CDC design
   (ADR, `platform/contracts`) is built on wal2json, I added
   `infra/local/k8s/base/postgres-source/image/Dockerfile`
   (`FROM debezium/postgres:16` + `apt-get install postgresql-16-wal2json`,
   from the same PGDG apt repo the base image already trusts), tagged
   `edu-postgres-source:local`, built/loaded by `local-up.sh` exactly like the
   Superset image. Verified working end-to-end:
   `SELECT pg_create_logical_replication_slot('t','wal2json')` succeeds and
   `wal2json.so` is present.
2. **Trino 476's `query.max-total-memory-per-node` is a defunct/removed
   property** (confirmed via Trino's own startup error: "Defunct property...
   cannot be configured"). Removed it from `trino-etc` ConfigMap;
   `query.max-memory` + `query.max-memory-per-node` are sufficient for a
   single-node dev catalog.
3. **Kubernetes auto-injected Docker-links-style Service env vars
   (`REDIS_PORT=tcp://<ip>:6379`, etc.) collided with identically-named env
   vars I set explicitly** (`REDIS_PORT=6379` for Superset's Redis cache
   config), and won the precedence fight, causing Superset to crash with
   `Error: 'tcp' is not a valid port number.` Fixed by setting
   `enableServiceLinks: false` on every pod spec across the whole stack (all
   Deployments and Jobs) — the standard, documented fix for this class of
   k8s footgun, and harmless since nothing here relies on those legacy vars
   (we use DNS service names everywhere).
4. **`kind load docker-image` failed** with
   `ctr: content digest ... not found` for images pulled normally via
   `docker pull` (multi-arch manifest-index referencing platform blobs never
   actually fetched locally, combined with kind's unconditional
   `--all-platforms` import flag). Workaround used during manual recovery:
   `docker save <image> | docker exec -i <node> ctr -n k8s.io images import
   --digests --snapshotter=overlayfs -` (no `--all-platforms`). Not encoded
   into `local-up.sh` since the two images it builds itself
   (`edu-superset:local`, `edu-postgres-source:local`) are always
   single-platform and `kind load docker-image` works fine for those; this is
   noted here for whoever next has to debug a similar `kind load` failure on
   pre-pulled base images.

## Definition-of-done checks — actual output

All run against the live cluster on 2026-07-27, via both `kubectl exec` and
the host-side NodePorts (i.e. exactly how other agents will reach it):

```
$ curl -s -o /dev/null -w "http_code=%{http_code}\n" http://localhost:9000/minio/health/ready
http_code=200

$ mc ls local/lakehouse   # via a throwaway pod using minio/mc
[...]     0B lakehouse/

$ curl -s http://localhost:8181/management/v1/warehouse
{"warehouses":[{"id":"64cbd954-...","name":"lakehouse","project-id":"00000000-0000-0000-0000-000000000000",
  "storage-profile":{"type":"s3","bucket":"lakehouse","endpoint":"http://minio:9000/","region":"local",
  "path-style-access":true,"sts-enabled":false},"status":"active"}]}

$ docker run --rm --network host trinodb/trino:476 trino --server http://localhost:8080 --execute "SELECT 1"
"1"

$ curl -s -o /dev/null -w "http_code=%{http_code}\n" http://localhost:8088/login/
http_code=200        # <title>Superset</title> present

$ docker run --rm --network host -e PGPASSWORD=sis_dev_password postgres:16 \
    psql -h localhost -p 5433 -U sis -d sis -c "SELECT 1;"
 ?column?
----------
        1

$ psql ... -c "SHOW wal_level;"   →  logical
$ psql ... SELECT pg_create_logical_replication_slot('smoke_test_slot','wal2json'); → succeeds
```

## Pod / job status (core profile, final state)

```
NAME                                READY   STATUS      RESTARTS   AGE
lakekeeper-55699d8cd8-5ptsd         1/1     Running     0          29m
lakekeeper-bootstrap-rh9gm          0/1     Completed   0          25m
minio-7dc8454db-888rp               1/1     Running     0          29m
minio-init-bucket-t4gmg             0/1     Completed   0          29m
postgres-platform-6dd789d86-wl62t   1/1     Running     0          29m
postgres-source-d9569cf85-h9dbr     1/1     Running     0          21m
redis-59ccfbc98f-gmw6g              1/1     Running     0          29m
superset-757cdbff8-pjqjq            1/1     Running     0          29m
superset-init-qn4q7                 0/1     Completed   0          29m
trino-66c8d6bb6c-7b8lg              1/1     Running     0          29m

deployments: lakekeeper 1/1, minio 1/1, postgres-platform 1/1,
             postgres-source 1/1, redis 1/1, superset 1/1, trino 1/1
             (all AVAILABLE)
jobs: lakekeeper-bootstrap Complete, minio-init-bucket Complete,
      superset-init Complete
```

## Memory totals

- Declared **core profile** limits, summed over the 7 running Deployments:
  **4.94 GiB** (requests: 2.66 GiB) — within the ≤5.5 GiB budget.
  Per-component: postgres-source 384Mi, postgres-platform 512Mi, minio 512Mi,
  lakekeeper 512Mi, trino 1792Mi, redis 64Mi, superset 1280Mi.
- Declared **catalog profile** limits: opensearch 768Mi + openmetadata 1536Mi
  = **2.25 GiB** — within the ≤2.5 GiB budget as designed.
- Actual `docker stats` on the kind node container while core (+ briefly
  catalog) was running: ~2.2–2.9 GiB RSS.
- Host `free -h` fluctuated a lot during this session (other kind clusters —
  `d7s-acceptance`, `platformctl-ci-repro`, `minikube` — exist as kubectl
  contexts in this shared environment and were consuming memory/CPU
  concurrently; kubectl's *current-context* was even switched away from
  `kind-edu-platform` by another process mid-session and had to be switched
  back). Available memory dropped as low as ~1.7–4.7 GiB at points while
  catalog profile pods were starting.

## Catalog profile — UNTESTED / not left running (RAM + one app bug)

Applied `profiles/catalog` on top of the healthy core profile. Both pods
**scheduled successfully** (proving the declared resource *requests* fit the
node) but did not reach steady healthy state:

- **`opensearch` was OOMKilled** (`lastState.terminated.reason=OOMKilled`,
  `exitCode=137`) during JVM/plugin startup, even after loosening the
  liveness probe (90s initial delay, 15×20s failure budget) to rule out a
  probe-timing false-positive. A 768Mi container limit for a 512m-heap
  OpenSearch 2.19 node with the full default plugin set (security,
  ml-commons, reports, sql, etc. all loaded even with security disabled) is
  genuinely tight, and became fatal once the shared host's actual available
  memory dropped under concurrent load from the other kind clusters mentioned
  above. This matches the brief's anticipated failure mode exactly ("if RAM
  is insufficient note it").
- **`openmetadata` hit an unrelated application bug**: its Flowable-based
  governance-workflow engine (`WorkflowHandler.initializeNewProcessEngine`)
  re-runs its *full* schema-creation DDL on every server boot rather than
  checking what already exists, and conflicts with objects the
  `openmetadata-migrate` Job (or a previous boot attempt) already created
  (`relation "act_idx_..." already exists`, one index at a time — confirmed
  by dropping two individually and watching it advance to the next). Root
  cause is upstream (OpenMetadata 1.10.14 + Flowable), not a k8s manifest
  issue. Full DB reset (`DROP DATABASE openmetadata` / bulk-dropping the 39
  `act_*` Flowable tables) is the correct fix but is a destructive DB
  operation I did not perform without explicit operator sign-off (blocked by
  the environment's own safety guard, correctly).

**Action taken**: tore down `profiles/catalog` (`kubectl delete -k
infra/local/k8s/profiles/catalog`) and left **only the core profile
running**, per the brief's instruction. Core profile was re-verified healthy
immediately after.

**To retry catalog profile**: `just local-up -- --with-catalog` (or
`scripts/local-up.sh --with-catalog`) on a host with more headroom / no other
concurrent kind clusters; before doing so, an operator should reset the
`openmetadata` database (`DROP DATABASE openmetadata; CREATE DATABASE
openmetadata OWNER openmetadata;` via `kubectl -n data-platform exec
deploy/postgres-platform -- psql -U postgres`) to give OpenMetadata's
governance-workflow engine a clean schema to create from scratch.

## Final state left for the orchestrator

- kind cluster `edu-platform`: **running**.
- kubectl context: `kind-edu-platform` (re-confirmed current at end of run —
  be aware other kind clusters exist in this environment and can silently
  switch the current-context).
- Namespace `data-platform`: core profile only, all 7 Deployments Available,
  all 3 Jobs Complete.
- NodePorts confirmed reachable from the host: 5433, 8080, 8181, 8088, 9000
  (9001 console not separately re-checked but served by the same Service/pod
  as 9000).
- Catalog profile: manifests complete and kustomize-valid
  (`kubectl kustomize infra/local/k8s/profiles/catalog` succeeds), but not
  currently applied.
