# Government Records Agent: usage guide

For integrators and operators. Each task starts from a project with the extension installed and ends in a result you can check. Placeholders: `<gateway-url>`, `<project-slug>` and `<operator-token>` (see the [README](README.md#8-placeholders)). The snippets read them from `K9O_GATEWAY_URL`, `K9O_PROJECT_SLUG` and `K9O_OPERATOR_TOKEN`.

Operators reach this extension only through the extension forwarder, signed in with a Console or CLI session. A personal access token is refused.

## Contents

1. [Concept: a decision is a proposal](#1-concept-a-decision-is-a-proposal)
   - [Create the collections](#create-the-collections)
2. [Classify the first record and read the proposal](#2-classify-the-first-record-and-read-the-proposal)
3. [Approve the proposal and list records](#3-approve-the-proposal-and-list-records)
4. [Take in a FOIA request](#4-take-in-a-foia-request)
5. [Propose redactions and read the package](#5-propose-redactions-and-read-the-package)
6. [Approve the response package](#6-approve-the-response-package)
7. [Erase a request's records](#7-erase-a-requests-records)
8. [Change what the agent is told](#8-change-what-the-agent-is-told)

## 1. Concept: a decision is a proposal

`POST /records` and `POST /foia/:request_id/redactions` queue a proposal and answer `pending` at once. An admin approves or rejects it in the platform approval queue. Until then the read routes do not return it: `GET /records` lists approved records only. The call that queued the proposal is the maker; the person who approves is the checker. The agent also keeps working state in its own tables (see [Tables](api-reference.md#3-tables)): a disposition row per record and a request row per FOIA request.

### Create the collections

An operator creates the two collections the agent uses, in the Console under Data > Collections, before first use. The agent never creates them:

- `_ext_government_records_agent.records`: read by `GET /records`, proposed to by `POST /records`.
- `_ext_government_records_agent.foia_responses`: proposed to by `POST /foia/:request_id/redactions`, read and deleted by the erase route.

A route that reaches a collection that does not exist answers HTTP 409 with `code` `COLLECTION_MISSING` and the collection's name in `collection`. Create that collection and call again.

## 2. Classify the first record and read the proposal

**Goal.** Send one record and read the classification and retention expiry the model proposes.

**Before you start.**
- The extension is installed and `phi-3-mini` is available to the project.
- You hold a `PROJECT_EDITOR` operator token.
- You have the record's id and its text. The first 1000 characters of the text reach the model.

**Steps.**
1. Call [`POST /records`](api-reference.md#post-records) with `record_id` and `content` (both required). Add `source`, `created_at` and `title` if you have them; `created_at` starts the retention clock.
2. Read the answer: [`POST /records`](api-reference.md#post-records) lists `classification`, `retention_expiry`, `rationale`, `status`, `pending_change_id` and `anomalies`. The values come from the model and differ between runs; the keys and types do not. `retention_expiry` is `created_at` plus the retention period.

**Check.** `status` is `pending` and `pending_change_id` is an id. `GET /records` does not list the record yet.

**When it goes wrong.**
- 400 `K9O_VALIDATION_ERROR`: the `error` text names the field, for example `record_id must be a string of 1 to 128 characters`. Fix that field.
- 503 `GOVERNMENT_RECORDS_AGENT_SETTINGS_UNAVAILABLE`: the install settings could not be read, or one is not valid, so nothing was sent to the model. Fix the setting, or send it again.
- 409 `GOVERNMENT_RECORDS_AGENT_SETTING_REFUSES_REQUEST`: the default model is not on the allowed models list. Change one of the two install settings.
- 502 `GOVERNMENT_RECORDS_AGENT_CLASSIFICATION_FAILED`: the model call, the table write or the proposal failed. Send it again.
- `classification` is `Confidential`, `rationale` says the output could not be parsed, and `retention_expiry` is a date 7 years out: the model's answer was unreadable and the agent proposed its fallback. Send the record again, or reject the proposal.
- `anomalies` holds `Classification downgrade rejected: prior=Confidential proposed=Internal; retaining prior classification.` You sent `prior_classification` and the model answered lower. The proposal carries the prior level.

**Next.** [Approve the proposal and list records](#3-approve-the-proposal-and-list-records).

## 3. Approve the proposal and list records

**Goal.** Make the classification a record that `GET /records` returns.

**Before you start.** Task 2 is done. An admin approves it in the platform approval queue.

**Steps.**
1. Open the project's Approvals queue in the Console.
2. Find the pending change that targets the `_ext_government_records_agent.records` collection and matches `pending_change_id`.
3. Read the proposed document: `classification`, `retentionPeriod`, `retentionExpiresAt`, `legalHold`, `classificationRationale`.
4. Approve it, or reject it with a reason.
5. List approved records with [`GET /records`](api-reference.md#get-records) (`snippets/illustrative/list-records.sh`, twin `.sh`). Follow `next_cursor` until it is absent. `created_at` in each item is the time the decision was proposed.

`snippets/illustrative/list-records.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
# Lists one page of approved classified records.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_VIEWER or higher).
# For the next page, add &cursor=<next_cursor from the answer>.
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"

curl -sS "$BASE/records?limit=100&classification=Secret" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
```

**Check.** The record you classified is in `items`. Add `classification=Secret` to list one level only.

**When it goes wrong.**
- The record is missing: its proposal is not approved yet, or it was rejected.
- 400 `K9O_VALIDATION_ERROR` with `classification must be one of Public, Internal, Confidential, Secret, Top Secret` or `limit must be an integer from 1 to 500`: fix the parameter.

**Next.** [Take in a FOIA request](#4-take-in-a-foia-request).

## 4. Take in a FOIA request

**Goal.** Record a FOIA request so redactions can be proposed against it.

**Before you start.** You hold a `PROJECT_EDITOR` token. You have your own reference for the request (`request_id`: letters, digits and `. _ : -`, up to 128 characters; not a name or an email) and the request text.

**Steps.**
1. Call [`POST /foia`](api-reference.md#post-foia) with `request_id`, `requester_name` and `request_text` (all required); `requester_id` and `created_at` are optional. The shape of the call is in `snippets/illustrative/intake-a-foia-request.sh` (twin `.sh`). The answer carries `request_id`, `stage`, `status` and `created`.

`snippets/illustrative/intake-a-foia-request.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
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
```
2. Read the request back with [`GET /foia/:request_id`](api-reference.md#get-foiarequest_id) (`snippets/illustrative/read-a-foia-request.sh`, twin `.sh`). `requester_name` is checked and not stored by the intake call, so it is not returned. Send it again with the redactions.

`snippets/illustrative/read-a-foia-request.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
# Reads the stored state of one FOIA request. Pass the requestId as the first argument.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_EDITOR or higher).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
REQUEST_ID="${1:-foia-2026-014}"

curl -sS "$BASE/foia/$REQUEST_ID" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
```

**Check.** `created` is `true` the first time. Sending the same body again answers `created: false` and changes nothing.

**When it goes wrong.**
- 412 `GOVERNMENT_RECORDS_AGENT_REQUEST_REF_CONFLICT`: `request_id` already exists for a different requester or text. Use a new `request_id`. The agent also tries to emit the event `extension.government-records-agent.foia.request_ref_conflict`; the platform does not accept extension audit events yet, so none is written until it does.
- 400 `K9O_VALIDATION_ERROR` with `request_id must be 1 to 128 characters from A-Z a-z 0-9 . _ : -`: fix the id.
- 502 `GOVERNMENT_RECORDS_AGENT_INTAKE_FAILED`: the row was not written. Send it again; it is safe to repeat.

**Next.** [Propose redactions and read the package](#5-propose-redactions-and-read-the-package).

## 5. Propose redactions and read the package

**Goal.** Have the model name the spans to redact in the records you supply, and queue the response package.

**Before you start.** Task 4 is done and the request is still at status `received`. You have 1 to 10 records as text. A record under legal hold is marked `legal_hold: true`.

**Steps.**
1. Call [`POST /foia/:request_id/redactions`](api-reference.md#post-foiarequest_idredactions) with `requester_name` and `records` (1 to 10 entries, each with `record_id` and `text`). Set `legal_hold: true` on a record to withhold it. `jurisdiction` and `state_code` are optional; `state` and `local` are accepted only after an admin adds them to the install setting `enabled_jurisdictions` (see [install settings](api-reference.md#6-install-settings)), otherwise the call answers 409 and nothing is sent to the model. The shape of the call is in `snippets/illustrative/propose-redactions.sh` (twin `.sh`). The answer lists one proposal per redacted span, with `redaction_kind`, `exemption`, `span` and `rationale`, plus `anomalies`. A span the model names is redacted at every place it occurs, so one name gives several proposals. `rationale` is a fixed sentence from the rule that fired.

`snippets/illustrative/propose-redactions.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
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
```
2. Read the request again with [`GET /foia/:request_id`](api-reference.md#get-foiarequest_id). `status` is `redacted` and `pending_change_id` is present.

**Check.** `status` is `redacted` and `pending_change_id` names the response-package proposal. The package holds the redacted text, with each span replaced by `[REDACTED:<exemption or kind>]`. The route answers with spans and reasons only, not text.

**When it goes wrong.**
- 404 `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_FOUND`: take the request in first (task 4).
- 412 `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_OPEN`: the request already has a package. The call runs once per request; to start again, erase the request (task 7) and take it in again.
- 400 `K9O_VALIDATION_ERROR` with `records must hold 1 to 10 entries` or `records[0].text must be a string of 1 to 20000 characters`: fix the body.
- 502 `GOVERNMENT_RECORDS_AGENT_REDACTION_FAILED`: a model call, a table write or the proposal failed. The request stays at `received`; send it again.
- Text past the first 2000 characters of a record never reaches the model. Split long records and send the parts as separate records.

**Next.** [Approve the response package](#6-approve-the-response-package).

## 6. Approve the response package

**Goal.** Make the response package a record in `foia_responses`.

**Before you start.** Task 5 is done. An admin approves it in the platform approval queue.

**Steps.**
1. Open the project's Approvals queue and find the pending change that targets `_ext_government_records_agent.foia_responses` and matches `pending_change_id`.
2. Read the document: `redactedText` per record, `spans`, `coverLetter`, `anomalies`. The Console's review panel for the extension shows the request id, requester, jurisdiction, subject, counts, cover letter and pending change id.
3. Approve it, or reject it with a reason.

**Check.** The package is a record in `foia_responses`. The agent does not send it to the requester and does not change the request's status: the request stays at `redacted`.

**When it goes wrong.**
- A span was not redacted: it is listed in `anomalies` as not found verbatim. Reject the proposal, erase the request and run tasks 4 and 5 again, or fix the text by hand outside the agent.
- A record you expected is missing from the package: it was under legal hold and is named in `anomalies`.

**Next.** [Erase a request's records](#7-erase-a-requests-records).

## 7. Erase a request's records

**Goal.** Remove one FOIA request's approved response packages and its request row.

**Before you start.** You hold a `PROJECT_ADMIN` token. Pending proposals are not reachable from this route: reject them in the Approvals queue first.

**Steps.**
1. Call [`DELETE /foia/:request_id/responses`](api-reference.md#delete-foiarequest_idresponses) with the request's `request_id` (`snippets/illustrative/erase-a-foia-request.sh`, twin `.sh`). The answer carries `request_id`, `deleted` and `request_row_removed`.

When the platform erases a subject, it calls the agent's erasure hook, `POST /erasure`, which no operator can call. The hook erases the requests whose requester id equals the subject's platform id, with their response packages, and answers with `outcome.deleted`, and `outcome.not_found: 1` when nothing matched. Requests of other requester ids stay. If the receipt shows `not_found`, erase them with this task, once for each `request_id` that belongs to the subject.

`snippets/illustrative/erase-a-foia-request.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
# Deletes one FOIA request's approved response packages and its request row.
# Pass the requestId as the first argument.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_ADMIN role).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
REQUEST_ID="${1:-foia-2026-014}"

curl -sS -X DELETE "$BASE/foia/$REQUEST_ID/responses" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
```

**Check.** `GET /foia/:request_id` answers 404 for that id. Running the erase again answers 200 with `deleted` `0` and `request_row_removed` `false`.

**When it goes wrong.**
- 409 `GOVERNMENT_RECORDS_AGENT_ERASE_QUEUED`: a project approval policy on `foia_responses` queued a delete instead of applying it. The erasure is not complete and the request row is still there. Approve the queued change or lift the policy, then run the call again.

- 502 `GOVERNMENT_RECORDS_AGENT_ERASE_FAILED`: the removal stopped part-way. Call again.
- Classified records stay: the `records` collection holds no requester data and this route does not touch it.

**Next.** [Change what the agent is told](#8-change-what-the-agent-is-told).

## 8. Change what the agent is told

**Goal.** Change the inputs that steer a classification or a redaction.

**Before you start.** Tasks 2 and 5 work.

**Steps.** The agent has no setting for its prompt, its model, its retention periods or its exemption list. What you control is the request:
1. To steer classification, change `title`, `source` and the start of `content`. Only the first 1000 characters of `content` reach the model.
2. To keep a level from dropping, send `prior_classification`. The agent keeps the higher level and reports it in `anomalies`.
3. To change the retention clock, send `created_at`. The expiry is `created_at` plus the model's period.
4. To keep a record out of a FOIA response, send it with `legal_hold: true`. It is withheld in full and never sent to the model.
5. To steer redaction, write `request_text` so it says what the requester wants, and send `jurisdiction` and `state_code`. They go into the model's prompt and the cover letter.
6. Send the request again. A model answer is not the same twice.

**Check.** The new proposal reflects the change.

**When it goes wrong.** A body that sets `model` is accepted and the field is ignored; the agent always requests `phi-3-mini`. `GET /stages/:stage/transitions` (`snippets/illustrative/read-stage-transitions.sh`) lists the stage names; it changes nothing.

`snippets/illustrative/read-stage-transitions.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
# Prints the next FOIA stage after a stage. Pass the stage as the first argument.
# Needs: K9O_GATEWAY_URL, K9O_PROJECT_SLUG, K9O_OPERATOR_TOKEN (PROJECT_VIEWER or higher).
set -eu

BASE="$K9O_GATEWAY_URL/@$K9O_PROJECT_SLUG/extensions/government-records-agent/api"
STAGE="${1:-received}"

curl -sS "$BASE/stages/$STAGE/transitions" \
  -H "Authorization: Bearer $K9O_OPERATOR_TOKEN"
```
