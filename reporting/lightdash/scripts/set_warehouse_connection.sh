#!/usr/bin/env bash
# Set (or update) a Lightdash project's Databricks warehouse connection via
# the REST API. Needed because `lightdash deploy --create` only pushes the
# compiled dbt project (models/metrics/joins) -- warehouse CREDENTIALS are a
# property of the Lightdash "project" object, set separately (UI, or this
# script). See reporting/lightdash/README.md for the full deploy sequence.
#
# BEST-EFFORT / UNTESTED: authored from Lightdash's documented REST
# conventions (api/v1/org/projects/:projectUuid), not verified against a
# live instance (none is deployed from this branch -- IaC is validate-only
# per docs/plans/phase-next.md's global rules). If the payload shape below
# 400s against your actual Lightdash version, the reliable fallback is the
# UI: Project settings -> Warehouse connection -> Databricks, paste the same
# values this script would have sent (printed below before the curl call).
#
# PRODUCTION: Lightdash's Databricks connector supports OAuth machine-to-
# machine (client id/secret) as a first-class auth method alongside personal
# access tokens. Swap PAT_SECRET_NAME's value for the runner SP's client
# id/secret (envs/dev/databricks_runner.tf -- appId
# 333ec9ea-6c95-49e0-ad0e-336ba0f89819, secret in Key Vault as
# databricks-runner-client-secret) and change the `authenticationType` /
# credential fields accordingly instead of `personalAccessToken`.
set -euo pipefail

: "${LIGHTDASH_URL:?Set LIGHTDASH_URL, e.g. https://ca-edu-dev-eus-01-lightdash.<env>.<region>.azurecontainerapps.io}"
: "${LIGHTDASH_API_KEY:?Set LIGHTDASH_API_KEY (personal access token from Lightdash: Settings > Personal Access Tokens)}"
: "${LIGHTDASH_PROJECT_UUID:?Set LIGHTDASH_PROJECT_UUID (uuid of the 'education' project created by \`lightdash deploy --create\`)}"

DATABRICKS_HOST="${DATABRICKS_HOST:?Set DATABRICKS_HOST, e.g. adb-7405615494492878.18.azuredatabricks.net (no scheme)}"
DATABRICKS_HTTP_PATH="${DATABRICKS_HTTP_PATH:?Set DATABRICKS_HTTP_PATH, e.g. /sql/1.0/warehouses/e62e2fe023b9a49b}"
DATABRICKS_CATALOG="${DATABRICKS_CATALOG:-lakehouse}"

# KV secret name holding the demo PAT (mirrors databricks-superset-pat's
# out-of-band minting pattern -- see envs/dev/main.tf's comment on
# data.azurerm_key_vault_secret.databricks_pat).
KV_VAULT_NAME="${AZURE_KEY_VAULT_NAME:-kv-edu-dev-eus-01}"
KV_SECRET_NAME="${AZURE_KEY_VAULT_LIGHTDASH_SECRET_NAME:-databricks-lightdash-pat}"

if [[ -n "${DATABRICKS_TOKEN:-}" ]]; then
  PAT="${DATABRICKS_TOKEN}"
else
  echo "Resolving Databricks PAT from Key Vault (${KV_VAULT_NAME}/${KV_SECRET_NAME})..." >&2
  PAT="$(az keyvault secret show --vault-name "${KV_VAULT_NAME}" --name "${KV_SECRET_NAME}" --query value -o tsv)"
fi

PAYLOAD=$(cat <<JSON
{
  "warehouseConnection": {
    "type": "databricks",
    "serverHostName": "${DATABRICKS_HOST}",
    "httpPath": "${DATABRICKS_HTTP_PATH}",
    "catalog": "${DATABRICKS_CATALOG}",
    "personalAccessToken": "${PAT}"
  }
}
JSON
)

echo "PATCH ${LIGHTDASH_URL}/api/v1/projects/${LIGHTDASH_PROJECT_UUID}" >&2
echo "Payload (token redacted):" >&2
echo "${PAYLOAD}" | sed -E 's/"personalAccessToken": ".*"/"personalAccessToken": "***REDACTED***"/' >&2

curl -sS -X PATCH \
  -H "Authorization: ApiKey ${LIGHTDASH_API_KEY}" \
  -H "Content-Type: application/json" \
  -d "${PAYLOAD}" \
  "${LIGHTDASH_URL}/api/v1/projects/${LIGHTDASH_PROJECT_UUID}"
echo
