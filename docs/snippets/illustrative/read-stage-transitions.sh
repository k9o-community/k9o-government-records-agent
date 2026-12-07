#!/bin/sh
# Prints the next FOIA stage after a stage. Pass the stage as the first argument.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_VIEWER or higher).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
STAGE="${1:-received}"

curl -sS "$BASE/stages/$STAGE/transitions" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
