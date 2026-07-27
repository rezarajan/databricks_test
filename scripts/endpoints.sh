#!/usr/bin/env bash
# Print the local platform's endpoint table (see platform/contracts/
# platform-contract.md) plus live readiness state for every Deployment/Job in
# the data-platform namespace.
set -euo pipefail

NAMESPACE="data-platform"
CLUSTER_NAME="edu-platform"

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  echo "kind cluster '$CLUSTER_NAME' does not exist. Run: just local-up" >&2
  exit 1
fi

echo "=== Endpoints (in-cluster / localhost via kind NodePort) ==="
printf '%-22s %-32s %-32s\n' "COMPONENT" "IN-CLUSTER" "LOCALHOST"
printf '%-22s %-32s %-32s\n' "---------" "----------" "---------"
printf '%-22s %-32s %-32s\n' "MinIO (S3 API)"   "http://minio:9000"              "http://localhost:9000"
printf '%-22s %-32s %-32s\n' "MinIO (console)"  "http://minio:9001"              "http://localhost:9001"
printf '%-22s %-32s %-32s\n' "Lakekeeper"       "http://lakekeeper:8181/catalog" "http://localhost:8181"
printf '%-22s %-32s %-32s\n' "Trino"            "http://trino:8080"              "http://localhost:8080"
printf '%-22s %-32s %-32s\n' "Postgres (source)" "postgres-source:5432 (db sis)" "localhost:5433"
printf '%-22s %-32s %-32s\n' "Superset"         "http://superset:8088"           "http://localhost:8088"
printf '%-22s %-32s %-32s\n' "OpenMetadata"     "http://openmetadata:8585"       "http://localhost:8585"
printf '%-22s %-32s %-32s\n' "Postgres (platform)" "postgres-platform:5432 (n/a)" "-- (not exposed)"
printf '%-22s %-32s %-32s\n' "Redis"            "redis:6379"                     "-- (not exposed)"

echo
echo "=== Deployment readiness (namespace: $NAMESPACE) ==="
if kubectl get ns "$NAMESPACE" >/dev/null 2>&1; then
  kubectl -n "$NAMESPACE" get deployments \
    -o custom-columns='NAME:.metadata.name,DESIRED:.spec.replicas,READY:.status.readyReplicas,AVAILABLE:.status.availableReplicas,UP-TO-DATE:.status.updatedReplicas' \
    2>/dev/null || echo "(no deployments found)"

  echo
  echo "=== Job completion (namespace: $NAMESPACE) ==="
  kubectl -n "$NAMESPACE" get jobs \
    -o custom-columns='NAME:.metadata.name,COMPLETIONS:.status.succeeded,FAILED:.status.failed' \
    2>/dev/null || echo "(no jobs found)"

  echo
  echo "=== Pods not Running/Completed ==="
  kubectl -n "$NAMESPACE" get pods --field-selector=status.phase!=Running,status.phase!=Succeeded 2>/dev/null \
    | grep -v '^No resources found' || echo "(none — all pods Running or Succeeded)"
else
  echo "namespace '$NAMESPACE' does not exist yet. Run: just local-up"
fi
