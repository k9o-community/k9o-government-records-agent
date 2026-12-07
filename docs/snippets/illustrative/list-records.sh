#!/bin/sh
# Lists one page of approved classified records.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_VIEWER or higher).
# For the next page, add &cursor=<next_cursor from the answer>.
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"

curl -sS "$BASE/records?limit=100&classification=Secret" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
