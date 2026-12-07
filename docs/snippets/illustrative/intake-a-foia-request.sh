#!/bin/sh
# Records a FOIA request at stage "received". Sending it again with the same content changes nothing.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_EDITOR or higher).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"

curl -sS -X POST "$BASE/foia" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "request_id": "foia-2026-014",
    "requester_name": "Jordan Lee",
    "request_text": "All permit review memos for permit 8812.",
    "requester_id": "req-77",
    "created_at": "2026-03-02T10:00:00Z"
  }'
