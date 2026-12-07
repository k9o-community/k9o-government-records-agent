# Government Records Agent

Government Records Agent takes an inbound record and proposes a sensitivity classification with a retention expiry, and takes a Freedom of Information Act (FOIA) request plus the records you supply and proposes redactions and a response package. A language model makes each proposal, and an admin approves it in the platform approval queue before it exists as a record. It runs inside your project and calls no external system: records and requests arrive in the request body, and the model call goes through the gateway's `k9o.ai.generate`.

For evaluators and integrators. Operators read the [API reference](api-reference.md).

## Contents

1. [Quick start](#1-quick-start)
2. [What it does and does not do](#2-what-it-does-and-does-not-do)
3. [Requirements](#3-requirements)
4. [Install and configure](#4-install-and-configure)
5. [Troubleshooting](#5-troubleshooting)
6. [What it stores and where it sends data](#6-what-it-stores-and-where-it-sends-data)
7. [Limits](#7-limits)
8. [Placeholders](#8-placeholders)
9. [Where to go next](#9-where-to-go-next)

## 1. Quick start

You need five things in place before you call a route.

- **The extension is installed and enabled in the project**, with the permissions in [section 3](#3-requirements), and `phi-3-mini` is available to the project.
- **An operator token** with the role the route needs: `PROJECT_EDITOR` for `POST /records`, `POST /foia` and `POST /foia/:request_id/redactions`; `PROJECT_VIEWER` for `GET /records` and `GET /stages/:stage/transitions`, and `PROJECT_EDITOR` for `GET /foia/:request_id`; `PROJECT_ADMIN` for the erase.
- **An admin** to approve each proposal in the platform approval queue. Until an admin approves, `GET /records` lists nothing for that record.
- **The two collections exist.** `_ext_government_records_agent.records` and `_ext_government_records_agent.foia_responses` are created by the install. The agent proposes into them and writes nothing to them directly.
- **The environment variables set:** `K9O_GATEWAY_URL`, `K9O_PROJECT_SLUG` and `K9O_OPERATOR_TOKEN` ([section 8](#8-placeholders)).

The first route to call is [`POST /records`](api-reference.md#post-records). It requires `record_id` (1 to 128 characters) and `content` (1 to 50000 characters); `source`, `created_at`, `title`, `legal_hold` and `prior_classification` are optional. The call answers `pending` with a `pending_change_id`; an admin approves that change in the platform approval queue, and then [`GET /records`](api-reference.md#get-records) lists the record. For a FOIA request, call [`POST /foia`](api-reference.md#post-foia) first: it requires `request_id`, `requester_name` and `request_text`.

Make the first call:

Illustrative: shows the shape of the call. Replace the placeholders for your project.

```sh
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
```

The [usage guide](usage-guide.md) walks through each task, and [snippets/illustrative/classify-a-record.sh](snippets/illustrative/classify-a-record.sh) is the complete script for this call.

## 2. What it does and does not do

**Does**

- Classifies one record per call (`POST /records`) as `Public`, `Internal`, `Confidential`, `Secret` or `Top Secret`, with a retention period, a retention expiry date and a rationale. If you send a `prior_classification`, the answer is never lower than it, and the agent reports the kept level in `anomalies`.
- Records a FOIA request (`POST /foia`) at stage `received`, keyed by your own `request_id`, and reads it back (`GET /foia/:request_id`).
- Proposes redactions (`POST /foia/:request_id/redactions`) over up to 10 records you send. For each span the model names, the agent locates it in the text, stores its offsets and exemption code, and proposes a response package: cover letter, the redacted text of each record, and the spans. A record marked `legal_hold` is withheld in full and reported in `anomalies`.
- Queues every classification and every response package as a proposal. The call answers `pending`. Nothing is written to the agent's collections until an admin approves the proposal in the platform approval queue. "Approved" means an admin approved it; it does not name a records-officer role.
- Lists approved classified records (`GET /records`, cursor pages) and reports the next FOIA stage (`GET /stages/:stage/transitions`).
- Erases one FOIA request's approved response packages and its request row (`DELETE /foia/:request_id/responses`, PROJECT_ADMIN).
- Answers the platform's subject-erasure hook (`POST /erasure`): it erases the requests whose requester id is the subject's platform id and answers `not_found` when nothing matched, so an erasure receipt never shows a silent zero.
- Checks response deadlines once a day, when you turn it on (`POST /schedules/sla-check`, called by the platform scheduler, setting `scheduled_sla_check_enabled`, off by default). It proposes one breach record for each open request more than 20 business days past filing, and never more than 5 pages of 200 requests or 20 seconds per run. It reads and proposes only: it sends no message, calls no model and approves nothing.
- Shows a review panel in the Console at `/extensions/government-records-agent/*`. It displays the request id, requester, jurisdiction, subject, counts, cover letter and pending change id that the Console sends it. It has no controls and calls no route.
- Uses the model named by the install setting `default_inference_model` (`phi-3-mini` by default), which must be on `inference_models_allowlist`. The request body cannot change the model or any setting.

**Does not**

- Enforce retention. It computes `retention_expiry` and stores it. The one schedule it runs checks FOIA response deadlines, not retention: nothing flags an expiring record, archives or deletes one.
- Pull records from a source system. It takes `content` in the body and does not store it.
- Search for responsive records or verify who asked. You send the records. No route moves a request through `identity_verified`, `records_searched` or `redactions_proposed`.
- Release anything. Approving the response-package proposal makes it a record in `foia_responses`. The agent does not send it to the requester and does not set the request to `released` or `denied`.
- Require several officers. No route checks an officer quorum and the agent stores no officer acknowledgement.
- Read past 2000 characters of a record when it redacts. Longer text is accepted up to 20000 characters. Spans the model returns are redacted wherever they repeat verbatim; text the model did not see is otherwise left as it is.
- Check that a redaction is right. A span the model returns that is not in the record is reported in `anomalies` and nothing is redacted for it.
- Apply a statute. `jurisdiction` and `state_code` appear in the model's prompt and in the cover letter only.
- Fail on an unreadable model answer when classifying. It proposes `Confidential` with a 7-year (`P7Y`) period and says so in `rationale`.
- Approve anything on its own, or try to emit any audit event except one on a `request_id` conflict, one for each scheduled deadline check and, when `audit_inference_execution_enabled` is on, one for each model call ([section 6](#6-what-it-stores-and-where-it-sends-data)).
- Erase pending proposals. Reject them in the Approvals queue.

## 3. Requirements

| Need | Detail |
|---|---|
| Extension version | `1.6.0` |
| Permissions it asks for | `documents` `propose`, `read` and `delete` on `_ext_government_records_agent.records` and `_ext_government_records_agent.foia_responses`; `tables` `read` and `write` on its own tables (`_self`); `ai` `generate` (the gateway allows only `phi-3-mini` and `mistral-7b`, the two models the extension declares) |
| Model | `phi-3-mini` must be available to the project. The agent requests the model named by the install setting `default_inference_model` (`phi-3-mini` until an admin changes it); `mistral-7b` is the only other one it can request. |
| Roles | An operator token. `PROJECT_EDITOR` to classify, take in a request and propose redactions; `PROJECT_VIEWER` to list records and read stage transitions; `PROJECT_EDITOR` to read a FOIA request; `PROJECT_ADMIN` to erase. |
| Approval | An admin approves each proposal in the platform approval queue. |
| Vault secrets | None. |
| To run the snippets | `curl`. |

## 4. Install and configure

Install the extension from the catalogue into the project and accept the permissions in [section 3](#3-requirements). Install creates its four tables from two migrations. It declares six install settings, all protected (a change needs a fresh step-up) and all read fresh on each call: `scheduled_sla_check_enabled` (boolean, default off; with it off the extension does nothing on a schedule), `enabled_jurisdictions` (default `federal` only), `enabled_exemption_codes` (default all six), `inference_models_allowlist` (default `phi-3-mini`), `default_inference_model` (default `phi-3-mini`) and `audit_inference_execution_enabled` (default off). They are listed in [the API reference](api-reference.md#6-install-settings). If a setting cannot be read, or holds a value that is not valid, classification and redaction answer 503 and send nothing to the model. A fresh install accepts redaction requests for `federal` only; add `state` or `local` to `enabled_jurisdictions` to accept those.

## 5. Troubleshooting

| You see | Cause | Fix |
|---|---|---|
| 400 `K9O_VALIDATION_ERROR` | A field is missing or out of range. The message names the field, never the value. | Fix that field. |
| 403 from the gateway | The token's role is below the route's role. | Use a token with the role in [section 3](#3-requirements). |
| 404 `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_FOUND` | The request was not taken in, or was erased. | Call `POST /foia` first. |
| 412 `..._FOIA_REQUEST_NOT_OPEN` | The request already has a response package. | Read it with `GET /foia/:request_id`; the redaction runs once per request. |
| 412 `..._REQUEST_REF_CONFLICT` | `request_id` exists for a different requester or text. | Use a new `request_id`. |
| 503 `..._SETTINGS_UNAVAILABLE` | The install settings could not be read, or one holds a value that is not valid. Nothing was sent to the model. | Correct the setting in the Console, or retry. |
| 409 `..._SETTING_REFUSES_REQUEST` | The default model is not on the allowed models, the jurisdiction is not enabled, or no exemption is enabled. Nothing was sent to the model. | Change the install setting the message names. |
| 502 `..._CLASSIFICATION_FAILED`, `..._REDACTION_FAILED`, `..._INTAKE_FAILED` | The model call, a table write or the proposal failed. | Retry. Check that the default model is available to the project. |
| 502 `..._READ_FAILED` | A table or collection read failed. | Retry; check the `read` permissions. |
| An approved record is not in `GET /records` | The list shows approved records only, in the gateway's order. | Approve the proposal; page with `cursor`. |
| `anomalies` is not empty | A legal-hold record was withheld, a span was not found, or a prior classification was kept. | Read the text of each entry. |
| 409 `..._ERASE_QUEUED` | A project approval policy queued a delete. Nothing more was deleted. | Approve the queued deletion or lift the policy, then call again. |

Every code is in the [API reference](api-reference.md#5-errors).

## 6. What it stores and where it sends data

**Tables** (the agent's own, created by migration `001`; `002` added `foia_approver_acks` and `003` dropped it, as no code wrote it)

| Table | Holds | Written by |
|---|---|---|
| `record_dispositions` | `record_id`, `classification`, `retention_until`, `legal_hold`, `disposition_status` (always `active`), `cryptographic_signature` (always `null`), `metadata` (`retentionPeriod`, `classificationRationale`, `sourceSystem`, `submittedBy`, `proposedAt`, `anomalies`), `updated_at` | `POST /records`, one row per `record_id` |
| `foia_requests` | `request_ref`, `requester_id`, `request_text`, `status`, `filed_at`, `responded_at`, `response_package_id`, `anomalies` | `POST /foia`; `POST /foia/:request_id/redactions` |
| `redaction_proposals` | per span: `record_id`, `redaction_kind`, `span_start`, `span_end`, `exemption`, `context` | `POST /foia/:request_id/redactions` |

**Collections** (written by approved proposal only)

| Collection | Fields |
|---|---|
| `_ext_government_records_agent.records` | `recordId`, `classification`, `retentionPeriod`, `retentionExpiresAt` (a date, or `permanent`), `legalHold`, `classificationRationale`, `proposedAt`, `anomalies` |
| `_ext_government_records_agent.foia_responses` | `requestId`, `requesterId`, `requesterName`, `jurisdiction`, `redactionProposals` (per record: `recordId`, `redactedText`, `spans`), `coverLetter`, `draftedAt`, `anomalies`; or, for a response deadline breach, `requestId`, `alertKind` (`sla_breach`) and `deadline` |

**Not stored.** The record `content` and `title`. The original text of a FOIA record, the text a redaction removed and any hash of it. Only offsets, codes and the redacted text are kept. `requester_name` is not stored by `POST /foia`; it is stored in the response package and its cover letter. `request_text` and `requester_id` can be personal data: treat the tables accordingly.

**Retention.** The agent sets none. Rows and documents stay until you erase the request (`DELETE /foia/:request_id/responses`) or delete them in the project. The erase removes the request row, and its `redaction_proposals` rows go with it. `record_dispositions` and the `records` collection hold no requester data and are not touched.

**Erasure by subject.** `requester_id` is the id the caller sends when it takes a request in, not a platform user id, so the platform declares `foia_requests` and the `_ext_government_records_agent.foia_responses` collection `external` and calls the agent's erasure hook when a subject is erased. The hook erases every request whose requester id equals the subject's platform id, with its response packages, and answers `deleted` with the count it removed, or `not_found: 1` when nothing matched the subject. The `_ext_government_records_agent.records` collection holds no personal data. Other requests are erased one at a time with the erase route.

**Audit events.** When `audit_inference_execution_enabled` is on, each model call tries to emit `extension.government-records-agent.inference_executed` with the model, the purpose (`classification` or `redaction`), the outcome and the tokens used, and no record content. The platform does not accept extension audit events yet, so no event is written until it does, and the answer then carries `audit: "failed"`. Each scheduled deadline check tries to emit `extension.government-records-agent.sla_check` with the schedule name, `skipped` or `ran` and counts, and no request id or content. The platform does not accept extension audit events yet, so the response carries `audit: "failed"` and no event is written until it does. When a `request_id` is reused with a different requester or text, the agent emits `extension.government-records-agent.foia.request_ref_conflict` carrying no request id and no other field.

**What goes to the model.** Classification: the record title, source and the first 1000 characters of `content`. Redaction, per record not under legal hold: the requester name, the request text, the jurisdiction and the first 2000 characters of the record text. Both go through the gateway to the model the install setting `default_inference_model` names (`phi-3-mini` by default); the answer is capped at 512 tokens (classification) or 1024 (redaction).

**Hosts.** The agent opens no connection to any other host. There is nothing to allow-list.

## 7. Limits

| Limit | Value |
|---|---|
| `record_id`, redaction `record_id` | 1 to 128 characters |
| `content` | 1 to 50000 characters (1000 reach the model) |
| `title` / `source` | 1 to 200 / 1 to 64 characters |
| `request_id`, `requester_id` | 1 to 128 characters from `A-Z a-z 0-9 . _ : -` |
| `requester_name` | 1 to 200 characters |
| `request_text` | 1 to 10000 characters |
| Records per redaction call | 1 to 10, one after another |
| Record `text` | 1 to 20000 characters (2000 reach the model) |
| `GET /records` `limit` | 1 to 500, default 50; `cursor` up to 2048 characters |
| Retention period | whole years (`P7Y`) or `permanent`; any other period gives a `null` expiry |
| Scheduled deadline check | 200 requests per page, 5 pages and 20 seconds per run, once a day |
| Erase | up to 5000 documents per call (pages of 100, 50 rounds); call again to continue |
| Rate limit, timeout | The agent sets none. |

## 8. Placeholders

| Placeholder | Meaning |
|---|---|
| `<gateway-url>` | The base address of your project's gateway. |
| `<project-slug>` | Your project's slug. |
| `<operator-token>` | An operator access token for the role in [Requirements](#3-requirements). Read it from the environment, never write it into a file. It is the access token from a Console sign-in or from CLI device login. A personal access token is refused. |

The snippets read these environment variables:

| Variable | Value |
|---|---|
| `K9O_GATEWAY_URL` | `<gateway-url>` |
| `K9O_PROJECT_SLUG` | `<project-slug>` |
| `K9O_OPERATOR_TOKEN` | The operator token. |

## 9. Where to go next

- [Usage guide](usage-guide.md): classify a record, take in a FOIA request, propose redactions, approve, read back, erase.
- [API reference](api-reference.md): every route, table, collection, event and error.
