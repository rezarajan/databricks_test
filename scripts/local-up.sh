#!/usr/bin/env bash
# Bring up the local education data platform on kind.
#
#   scripts/local-up.sh                # core profile only
#   scripts/local-up.sh --with-catalog # core + catalog (OpenSearch/OpenMetadata)
#
# Idempotent: safe to re-run against an already-running cluster (creates the
# cluster/loads the image/applies manifests only if needed; kubectl apply is
# always a no-op-or-converge).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KIND_DIR="$REPO_ROOT/infra/local/kind"
K8S_DIR="$REPO_ROOT/infra/local/k8s"
CLUSTER_NAME="edu-platform"
NAMESPACE="data-platform"
SUPERSET_IMAGE="edu-superset:local"
POSTGRES_SOURCE_IMAGE="edu-postgres-source:local"

WITH_CATALOG=0
for arg in "$@"; do
  case "$arg" in
    --with-catalog) WITH_CATALOG=1 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

log() { printf '\n==> %s\n' "$1"; }

fail_job() {
  local job="$1"
  echo "!! job/$job did not complete in time. Diagnostics:" >&2
  kubectl -n "$NAMESPACE" describe "job/$job" >&2 || true
  kubectl -n "$NAMESPACE" logs "job/$job" --all-containers --tail=200 >&2 || true
  exit 1
}

fail_deploy() {
  local deploy="$1"
  echo "!! deployment/$deploy did not become available in time. Diagnostics:" >&2
  kubectl -n "$NAMESPACE" describe "deployment/$deploy" >&2 || true
  kubectl -n "$NAMESPACE" get pods -l "app.kubernetes.io/name=$deploy" >&2 || true
  local pod
  pod="$(kubectl -n "$NAMESPACE" get pods -l "app.kubernetes.io/name=$deploy" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
  if [[ -n "$pod" ]]; then
    kubectl -n "$NAMESPACE" logs "$pod" --all-containers --tail=200 >&2 || true
  fi
  exit 1
}

wait_deploy() {
  local deploy="$1" timeout="${2:-300s}"
  log "waiting for deployment/$deploy (timeout ${timeout})"
  kubectl -n "$NAMESPACE" wait --for=condition=available "deployment/$deploy" --timeout="$timeout" \
    || fail_deploy "$deploy"
}

wait_job() {
  local job="$1" timeout="${2:-300s}"
  log "waiting for job/$job (timeout ${timeout})"
  kubectl -n "$NAMESPACE" wait --for=condition=complete "job/$job" --timeout="$timeout" \
    || fail_job "$job"
}

# ── 1. kind cluster ───────────────────────────────────────────────────────────
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  log "kind cluster '$CLUSTER_NAME' already exists"
else
  log "creating kind cluster '$CLUSTER_NAME'"
  kind create cluster --config "$KIND_DIR/cluster.yaml"
fi
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null

# ── 2. locally-built images: build + load into kind (never pushed anywhere) ──
# edu-postgres-source adds wal2json to debezium/postgres:16, which ships only
# its own decoderbufs plugin (verified against the image; see
# base/postgres-source/image/Dockerfile).
log "building $SUPERSET_IMAGE"
docker build -t "$SUPERSET_IMAGE" "$K8S_DIR/base/superset/image"
log "building $POSTGRES_SOURCE_IMAGE"
docker build -t "$POSTGRES_SOURCE_IMAGE" "$K8S_DIR/base/postgres-source/image"

log "loading images into kind cluster '$CLUSTER_NAME'"
kind load docker-image "$SUPERSET_IMAGE" --name "$CLUSTER_NAME"
kind load docker-image "$POSTGRES_SOURCE_IMAGE" --name "$CLUSTER_NAME"

# ── 3. core profile ───────────────────────────────────────────────────────────
log "applying profiles/core"
kubectl apply -k "$K8S_DIR/profiles/core"

wait_deploy postgres-source
wait_deploy postgres-platform
wait_deploy minio
wait_deploy redis
wait_job minio-init-bucket 180s

wait_deploy lakekeeper 300s
wait_job lakekeeper-bootstrap 180s

wait_deploy trino 300s

wait_job superset-init 300s
wait_deploy superset 300s

log "core profile is up."

# ── 4. catalog profile (optional; RAM-heavy) ──────────────────────────────────
if [[ "$WITH_CATALOG" -eq 1 ]]; then
  log "applying profiles/catalog (OpenSearch + OpenMetadata)"
  kubectl apply -k "$K8S_DIR/profiles/catalog"

  wait_deploy opensearch 300s
  wait_job openmetadata-migrate 600s
  wait_deploy openmetadata 600s

  log "catalog profile is up."
fi

log "local-up.sh complete. Run scripts/endpoints.sh (or 'just endpoints') for the endpoint table."
