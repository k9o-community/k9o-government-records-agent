#!/bin/sh
# Deletes one FOIA request's approved response packages and its request row.
# Pass the requestId as the first argument.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_ADMIN role).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
REQUEST_ID="${1:-foia-2026-014}"

curl -sS -X DELETE "$BASE/foia/$REQUEST_ID/responses" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
