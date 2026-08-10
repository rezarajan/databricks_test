#!/usr/bin/env bash
# Load the admissions CSV exports (priv/) into the Lakebase landing zone
# (schema `admissions` in the mandatory databricks_postgres database).
#
# Same auth dance as lakebase-datagen.sh: mint a one-hour OAuth database
# credential from the workspace API, export the PG env vars the loader
# reads, exec the loader CLI.
#
# Usage:
#   ./scripts/lakebase-admissions-load.sh                 # newest priv/ exports
#   ./scripts/lakebase-admissions-load.sh --dry-run       # print inferred DDL
#   SCHOOLS_CSV=... PORTAL_CSV=... ./scripts/lakebase-admissions-load.sh
set -euo pipefail

cd "$(dirname "$0")/.."

WORKSPACE_URL="${DATABRICKS_WORKSPACE_URL:-https://adb-7405615494492878.18.azuredatabricks.net}"
LAKEBASE_ENDPOINT="${LAKEBASE_ENDPOINT:-projects/edu-sis-dev/branches/main/endpoints/primary}"
LAKEBASE_HOST="${LAKEBASE_HOST:-ep-muddy-cherry-e961a9h0.database.eastus.azuredatabricks.net}"
LAKEBASE_USER="${LAKEBASE_USER:-reza.rajan@moe.gov.tt}"

SCHOOLS_CSV="${SCHOOLS_CSV:-$(ls -t priv/schools_*.csv 2>/dev/null | head -1)}"
PORTAL_CSV="${PORTAL_CSV:-$(ls -t priv/parent_portal_*.csv 2>/dev/null | head -1)}"
if [[ -z "${SCHOOLS_CSV}" || -z "${PORTAL_CSV}" ]]; then
  echo "error: no priv/schools_*.csv / priv/parent_portal_*.csv exports found" >&2
  exit 1
fi

# --dry-run needs no credentials; skip the mint so it works offline.
if [[ " $* " != *" --dry-run "* ]]; then
  AAD_TOKEN=$(az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d --query accessToken -o tsv)
  PG_TOKEN=$(curl -sf --max-time 30 -X POST \
    -H "Authorization: Bearer ${AAD_TOKEN}" -H "Content-Type: application/json" \
    -d "{\"endpoint\":\"${LAKEBASE_ENDPOINT}\"}" \
    "${WORKSPACE_URL}/api/2.0/postgres/credentials" | python3 -c 'import json,sys;print(json.load(sys.stdin)["token"])')

  export ADM_PG_HOST="${LAKEBASE_HOST}"
  export ADM_PG_PORT=5432
  export ADM_PG_USER="${LAKEBASE_USER}"
  export ADM_PG_PASSWORD="${PG_TOKEN}"
  # Lakebase CDF limitation: tables must live in the default database.
  export ADM_PG_DATABASE=databricks_postgres
fi

cd ingestion/admissions
exec uv run adm-load --schools "../../${SCHOOLS_CSV}" --portal "../../${PORTAL_CSV}" "$@"
