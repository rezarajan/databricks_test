#!/usr/bin/env bash
# Run edu-datagen against the Lakebase SIS project (infra/azure/envs/dev/lakebase.tf).
#
# Lakebase is wire-compatible Postgres 17; the only special part is auth:
# the password is a ONE-HOUR OAuth database credential minted from the
# workspace API (docs: oltp/projects/authentication). This wrapper mints the
# credential, exports the SIS_PG_* env vars datagen already reads, and execs
# the datagen CLI.
#
# Usage:
#   ./scripts/lakebase-datagen.sh seed --seed 42 --drop
#   ./scripts/lakebase-datagen.sh tick --seed 42
#
# Auth: uses the operator's `az` login (AAD token for the Databricks
# workspace API). Non-interactive callers (jobs) should instead use the
# runner SP's OAuth M2M client credentials to call the same endpoint.
set -euo pipefail

WORKSPACE_URL="${DATABRICKS_WORKSPACE_URL:-https://adb-7405615494492878.18.azuredatabricks.net}"
LAKEBASE_ENDPOINT="${LAKEBASE_ENDPOINT:-projects/edu-sis-dev/branches/main/endpoints/primary}"
LAKEBASE_HOST="${LAKEBASE_HOST:-ep-muddy-cherry-e961a9h0.database.eastus.azuredatabricks.net}"
LAKEBASE_USER="${LAKEBASE_USER:-reza.rajan@moe.gov.tt}"

AAD_TOKEN=$(az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d --query accessToken -o tsv)
PG_TOKEN=$(curl -sf --max-time 30 -X POST \
  -H "Authorization: Bearer ${AAD_TOKEN}" -H "Content-Type: application/json" \
  -d "{\"endpoint\":\"${LAKEBASE_ENDPOINT}\"}" \
  "${WORKSPACE_URL}/api/2.0/postgres/credentials" | python3 -c 'import json,sys;print(json.load(sys.stdin)["token"])')

export SIS_PG_HOST="${LAKEBASE_HOST}"
export SIS_PG_PORT=5432
export SIS_PG_USER="${LAKEBASE_USER}"
export SIS_PG_PASSWORD="${PG_TOKEN}"
# Lakebase CDF limitation: tables MUST live in the default databricks_postgres
# database (schema stays `sis` per the contract).
export SIS_PG_DATABASE=databricks_postgres

cd "$(dirname "$0")/../datagen"
exec uv run edu-datagen "$@"
