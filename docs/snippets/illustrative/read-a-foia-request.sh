#!/bin/sh
# Reads the stored state of one FOIA request. Pass the requestId as the first argument.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_EDITOR or higher).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
REQUEST_ID="${1:-foia-2026-014}"

curl -sS "$BASE/foia/$REQUEST_ID" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
