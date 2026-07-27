#!/usr/bin/env bash
# Print the OpenMetadata ingestion-bot JWT for the local stack.
#
# Usage:  export OM_JWT_TOKEN=$(./scripts/om-token.sh)
#
# Logs in with the local-dev admin (basic auth), resolves the ingestion-bot
# user, and prints its bot JWT. Local development only: credentials below are
# the documented dev defaults from infra/local/k8s (see .env.example); nothing
# is stored on disk.
set -euo pipefail

OM_URL="${OPENMETADATA_URL:-http://localhost:8585}"
OM_ADMIN_EMAIL="${OM_ADMIN_EMAIL:-admin@open-metadata.org}"
OM_ADMIN_PASSWORD="${OM_ADMIN_PASSWORD:-admin}"

b64pw=$(printf '%s' "${OM_ADMIN_PASSWORD}" | base64)

access_token=$(curl -sf -X POST "${OM_URL}/api/v1/users/login" \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"${OM_ADMIN_EMAIL}\",\"password\":\"${b64pw}\"}" | jq -r .accessToken)

bot_user=$(curl -sf "${OM_URL}/api/v1/bots/name/ingestion-bot" \
  -H "Authorization: Bearer ${access_token}" | jq -r .botUser.id)

curl -sf "${OM_URL}/api/v1/users/auth-mechanism/${bot_user}" \
  -H "Authorization: Bearer ${access_token}" | jq -r .config.JWTToken
