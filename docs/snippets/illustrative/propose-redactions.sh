#!/bin/sh
# Proposes redactions over the records you supply, and proposes the response package.
# The request must already exist (see intake-a-foia-request.sh) and be at stage "received".
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_EDITOR or higher).
# "state" works only once the install setting enabled_jurisdictions lists it; only "federal" is on until then (409 otherwise).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
REQUEST_ID="foia-2026-014"

curl -sS -X POST "$BASE/foia/$REQUEST_ID/redactions" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "requester_name": "Jordan Lee",
    "jurisdiction": "state",
    "state_code": "CA",
    "records": [
      { "record_id": "rec-2001", "text": "Permit 8812 was approved for Jane Roe at 14 Elm Street. Jane Roe signed on 2026-03-02. Staff discussion: lean toward approval." },
      { "record_id": "rec-2002", "text": "Sealed investigation note.", "legal_hold": true }
    ]
  }'
