#!/bin/sh
# Sends one record to the agent and prints the proposed classification.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN in the environment
# (an operator token with the PROJECT_EDITOR role or higher).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"

curl -sS -X POST "$BASE/records" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "record_id": "rec-2001",
    "title": "Permit review memo",
    "content": "Internal review of permit 8812.",
    "source": "permits",
    "created_at": "2026-03-01T09:00:00Z",
    "legal_hold": false
  }'
