#!/usr/bin/env bash
# Sync the education data platform's OpenMetadata catalogue: bootstrap
# (domains/teams/tags/ownership) then the ingestion recipes, in dependency
# order (platform/contracts/platform-contract.md):
#
#   1. bootstrap.py              -- domains, teams, PII/Tier classifications
#   2. postgres-source.yaml      -- register sis-postgres (schema sis)
#   3. trino-lakehouse.yaml      -- register lakehouse (bronze/silver/gold/dq)
#                                    + gold row-count profiling
#   4. dbt.yaml                  -- dbt descriptions/owners/lineage/tests onto
#                                    the tables trino-lakehouse.yaml registered
#   5. superset.yaml             -- dashboards + dataset->chart->dashboard
#                                    lineage onto the same lakehouse tables
#   6. bootstrap.py (again)      -- domain/owner/tag assignment on the now-
#                                    ingested gold/dq tables + dashboards
#
# bootstrap.py runs twice on purpose: the first pass creates domains/teams/
# classifications that don't depend on any ingested asset; the second pass
# (after all four recipes) assigns them to tables/dashboards that only exist
# once ingestion has run. Both passes are idempotent.
#
# Fails loudly per step (clear banner + the tool's own error output) but
# keeps going, so one broken connector doesn't hide problems in the others.
# Exits non-zero if ANY step failed.
#
# Usage: ./sync.sh   (run from catalog/, e.g. via `just catalog-sync`)
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CATALOG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$CATALOG_DIR"

# ── env: local-dev defaults matching .env.example, overridable by the caller ─
if [[ -f "$REPO_ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$REPO_ROOT/.env"
  set +a
fi

: "${SIS_DB_HOST:=localhost}"
: "${SIS_DB_PORT:=5433}"
: "${SIS_DB_NAME:=sis}"
: "${SIS_DB_USER:=sis}"
: "${SIS_DB_PASSWORD:=sis_dev_password}"
: "${TRINO_HOST:=localhost}"
: "${TRINO_PORT:=8080}"
: "${TRINO_CATALOG:=lakehouse}"
: "${TRINO_USER:=dbt}"
: "${SUPERSET_URL:=http://localhost:8088}"
: "${SUPERSET_ADMIN_USERNAME:=admin}"
: "${SUPERSET_ADMIN_PASSWORD:=admin_dev_password}"
: "${OPENMETADATA_URL:=http://localhost:8585}"
: "${DBT_ARTIFACTS_DIR:=$REPO_ROOT/transform/dbt/target}"
export SIS_DB_HOST SIS_DB_PORT SIS_DB_NAME SIS_DB_USER SIS_DB_PASSWORD \
  TRINO_HOST TRINO_PORT TRINO_CATALOG TRINO_USER \
  SUPERSET_URL SUPERSET_ADMIN_USERNAME SUPERSET_ADMIN_PASSWORD \
  OPENMETADATA_URL DBT_ARTIFACTS_DIR

log()  { printf '\n==> %s\n' "$1"; }
fail() { printf '!! %s\n' "$1" >&2; }

FAILED_STEPS=()

if [[ -z "${OM_JWT_TOKEN:-}" ]]; then
  fail "OM_JWT_TOKEN is not set. Every step below needs it (bot/service-account JWT from the OpenMetadata server). Aborting."
  exit 1
fi

# Best-effort health check -- informational only; recipes/bootstrap still run
# (and fail loudly, per-step) if OM is down, per the catalog profile being
# RAM-gated in this local stack.
log "checking OpenMetadata health at ${OPENMETADATA_URL}"
if curl -fsS --max-time 5 "${OPENMETADATA_URL}/api/v1/system/version" >/dev/null 2>&1; then
  echo "OpenMetadata is reachable."
else
  fail "OpenMetadata is not reachable at ${OPENMETADATA_URL} -- steps below are expected to fail loudly. This is UNTESTED until the catalog profile is up (kubectl get pods -n data-platform)."
fi

# Splits a 2-document recipe (metadata + profiler) into two temp single-doc
# files, since `metadata ingest`/`metadata profile` each load exactly one
# YAML document via yaml.safe_load. See recipes/trino-lakehouse.yaml header.
split_multidoc() {
  local src="$1" out_prefix="$2"
  uv run python3 - "$src" "$out_prefix" <<'PY'
import sys
import yaml

src, out_prefix = sys.argv[1], sys.argv[2]
with open(src) as f:
    docs = list(yaml.safe_load_all(f))
for i, doc in enumerate(docs):
    with open(f"{out_prefix}.{i}.yaml", "w") as f:
        yaml.safe_dump(doc, f, sort_keys=False)
print(len(docs))
PY
}

run_step() {
  local name="$1"
  shift
  log "$name"
  if "$@"; then
    echo "OK: $name"
  else
    fail "$name FAILED"
    FAILED_STEPS+=("$name")
  fi
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

run_step "bootstrap (domains/teams/classifications)" \
  uv run python3 bootstrap.py

run_step "ingest: postgres-source (sis-postgres)" \
  uv run metadata ingest -c recipes/postgres-source.yaml

SPLIT_LOG="$TMP_DIR/split.log"
if split_multidoc recipes/trino-lakehouse.yaml "$TMP_DIR/trino-lakehouse" >"$SPLIT_LOG" 2>&1; then
  DOC_COUNT="$(tail -n1 "$SPLIT_LOG")"
  run_step "ingest: trino-lakehouse (metadata)" \
    uv run metadata ingest -c "$TMP_DIR/trino-lakehouse.0.yaml"
  if [[ "$DOC_COUNT" == "2" ]]; then
    run_step "profile: trino-lakehouse (gold row counts)" \
      uv run metadata profile -c "$TMP_DIR/trino-lakehouse.1.yaml"
  else
    fail "recipes/trino-lakehouse.yaml: expected 2 YAML documents (metadata + profiler), found ${DOC_COUNT}"
    FAILED_STEPS+=("trino-lakehouse split")
  fi
else
  fail "could not split recipes/trino-lakehouse.yaml into metadata/profiler documents:"
  cat "$SPLIT_LOG" >&2
  FAILED_STEPS+=("trino-lakehouse split")
fi

run_step "ingest: dbt artifacts (descriptions/owners/lineage/tests)" \
  uv run metadata ingest -c recipes/dbt.yaml

run_step "ingest: superset (dashboards + lineage)" \
  uv run metadata ingest -c recipes/superset.yaml

run_step "bootstrap (domain/owner/tag assignment on ingested assets)" \
  uv run python3 bootstrap.py

echo
if [[ "${#FAILED_STEPS[@]}" -gt 0 ]]; then
  fail "sync.sh: ${#FAILED_STEPS[@]} step(s) failed:"
  for s in "${FAILED_STEPS[@]}"; do
    printf '  - %s\n' "$s" >&2
  done
  exit 1
fi

echo "sync.sh: all steps succeeded."
