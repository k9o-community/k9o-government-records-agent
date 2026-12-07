# Government Records Agent: API reference

For operators and integrators. This reference describes version 1.5.0.

## Contents

1. [Functions](#1-functions)
2. [Routes](#2-routes)
3. [Tables](#3-tables)
4. [Events the extension writes](#4-events-the-extension-writes)
5. [Errors](#5-errors)
6. [Install settings](#6-install-settings)

Base path for every route: `<gateway-url>/@<project-slug>/extensions/government-records-agent/api`. Every route takes `Authorization: Bearer <operator-token>` and answers JSON. A caller below the route's role is refused by the gateway with 403 before the route runs. The extension has one schedule (`sla-check`), six install settings and no webhook routes, so there is no webhook heading. The model is the install setting `default_inference_model` (`phi-3-mini` unless an admin changes it to `mistral-7b`); no request chooses it. The settings are read on every call, a request body never changes one, and a setting that cannot be read, or holds a value that is not valid, refuses classification and redaction before any model call ([section 6](#6-install-settings)).

## 1. Functions

### `bff`

The one sandbox function (Bun) that serves the seven routes in [section 2](#2-routes). The gateway dispatches each operator request to it with a token for that request; you do not call it directly.

| | |
|---|---|
| Called by | the gateway, for an operator request to a route below |
| Needs | the route's role, in the project the request names |
| Idempotent | see each route |
| Limits | none set by the extension |

## 2. Routes

### `POST /records`

Classifies one inbound record: asks `phi-3-mini` for a level and a retention period, upserts the record's `record_dispositions` row, and queues the decision as a proposal to the `records` collection.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_EDITOR`, in the project in the URL |
| Idempotent | no. Each call asks the model and queues a new proposal. The disposition row is upserted by `record_id`. |
| Limits | `content` 50000 characters |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `record_id` | string | yes | | 1 to 128 characters |
| `content` | string | yes | | 1 to 50000 characters. The first 1000 reach the model. Not stored. |
| `source` | string | no | `unspecified` | 1 to 64 characters. The source system. |
| `created_at` | ISO 8601 timestamp | no | now | Receipt time; the retention expiry counts from it |
| `title` | string | no | `record_id` | 1 to 200 characters. Shown to the model; not stored. |
| `legal_hold` | boolean | no | `false` | Stored with the decision |
| `prior_classification` | string | no | none | `Public`, `Internal`, `Confidential`, `Secret` or `Top Secret`. The answer is never lower. |

A `model` field, or any install setting, in the body is ignored.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | Echo of the input |
| `classification` | string | `Public`, `Internal`, `Confidential`, `Secret` or `Top Secret`. `Confidential` when the model's answer cannot be read. |
| `retention_expiry` | ISO 8601 timestamp or null | `created_at` plus the period; `null` for `permanent` or any period that is not whole years |
| `rationale` | string | The model's reason, as written |
| `status` | string | Always `pending`. Nothing is in effect until an admin approves it in the platform approval queue. |
| `pending_change_id` | string | The Maker-Checker pending change id |
| `anomalies` | array of string | A kept prior classification is reported here |
| `audit` | string | `failed`, present when `audit_inference_execution_enabled` is on and the audit event could not be recorded. Until the platform accepts extension audit events, every call with the switch on carries it. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field is missing or out of range; the message names the field | Fix the field |
| `GOVERNMENT_RECORDS_AGENT_SETTINGS_UNAVAILABLE` | 503 | An install setting could not be read or is not valid. Nothing was sent to the model. | Correct the setting, or retry |
| `GOVERNMENT_RECORDS_AGENT_SETTING_REFUSES_REQUEST` | 409 | The default model is not on the allowed models. Nothing was sent to the model. | Change `default_inference_model` or `inference_models_allowlist` |
| `GOVERNMENT_RECORDS_AGENT_CLASSIFICATION_FAILED` | 502 | The model call, the table write or the proposal failed | Retry |

**Example**: `snippets/illustrative/classify-a-record.sh`, `snippets/illustrative/classify-a-record.sh`

### `GET /records`

Lists approved classified records from the `records` collection.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_VIEWER` |
| Idempotent | yes, read only |
| Limits | `limit` 1 to 500, default 50; `cursor` up to 2048 characters |

**Input** (query string)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `limit` | integer | no | 50 | 1 to 500 |
| `cursor` | string | no | first page | The `next_cursor` of the previous page |
| `classification` | string | no | all levels | `Public`, `Internal`, `Confidential`, `Secret` or `Top Secret` |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `items` | array of object | In the gateway's order |
| `items[].record_id` | string | |
| `items[].classification` | string | |
| `items[].created_at` | ISO 8601 timestamp | When the decision was proposed, not when it was approved |
| `next_cursor` | string | Absent on the last page |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `limit` is not an integer from 1 to 500, `cursor` is empty or over 2048 characters, or `classification` is not one of the five levels | Fix the parameter |
| `GOVERNMENT_RECORDS_AGENT_READ_FAILED` | 502 | The read failed | Retry |

**Example**: `snippets/illustrative/list-records.sh`, `snippets/illustrative/list-records.sh`

### `POST /foia`

Records a FOIA request at stage `received` in the `foia_requests` table.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_EDITOR`, in the project in the URL |
| Idempotent | yes (key: `request_id`). The same `request_id` with the same requester and text changes nothing and answers `created: false`. |
| Limits | `request_text` 10000 characters |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `request_id` | string | yes | | 1 to 128 characters from `A-Z a-z 0-9 . _ : -`. Your own opaque reference; not a name or an email. |
| `requester_name` | string | yes | | 1 to 200 characters. Checked, not stored by this call. |
| `request_text` | string | yes | | 1 to 10000 characters |
| `requester_id` | string | no | stored as `unspecified` | Same characters and length as `request_id`. An opaque reference. |
| `created_at` | ISO 8601 timestamp | no | now | The filing time |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `request_id` | string | Echo of the input |
| `stage` | string | `received` for a request at `received`; absent for `under_review` and `denied` |
| `status` | string | `received`, `under_review`, `redacted`, `released` or `denied` |
| `created` | boolean | `false` when the request already existed with the same requester and text |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field is missing or out of range | Fix the field |
| `GOVERNMENT_RECORDS_AGENT_REQUEST_REF_CONFLICT` | 412 | `request_id` exists for a different requester or text | Use a new `request_id` |
| `GOVERNMENT_RECORDS_AGENT_INTAKE_FAILED` | 502 | The row could not be written | Retry; it is safe to repeat |

**Example**: `snippets/illustrative/intake-a-foia-request.sh`, `snippets/illustrative/intake-a-foia-request.sh`

### `GET /foia/:request_id`

Reads the stored state of one FOIA request.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_EDITOR` (the response carries the requester's id and words; a viewer token is refused with 403) |
| Idempotent | yes, read only |
| Limits | `request_id` 1 to 128 characters from `A-Z a-z 0-9 . _ : -` |

**Input**: path parameter `request_id`.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `request_id` | string | |
| `requester_id` | string | |
| `request_text` | string | |
| `status` | string | `received`, `under_review`, `redacted`, `released` or `denied`. The agent sets `received`, then `redacted`. |
| `current_stage` | string | `received` for `received`, `response_package_drafted` for `redacted`, `released` for `released`. Absent for `under_review` and `denied`. |
| `created_at` | ISO 8601 timestamp | The filing time |
| `responded_at` | ISO 8601 timestamp | Present only when set |
| `pending_change_id` | string | The response package's proposal id; present once redactions are proposed |
| `anomalies` | array of string | Legal-hold records withheld and spans not found |

`requester_name` is not stored in the request row and is not returned.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `request_id` is not 1 to 128 characters from the allowed set | Fix the id |
| `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_FOUND` | 404 | No request has this id | Call `POST /foia` first |
| `GOVERNMENT_RECORDS_AGENT_READ_FAILED` | 502 | The read failed | Retry |

**Example**: `snippets/illustrative/read-a-foia-request.sh`, `snippets/illustrative/read-a-foia-request.sh`

### `POST /foia/:request_id/redactions`

Runs the redaction pipeline over the records you send and queues the response package as a proposal to the `foia_responses` collection.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_EDITOR`, in the project in the URL |
| Idempotent | no. Each call asks the model and queues a new package, and it is allowed only while the request is `received` or `under_review`; after one succeeds the next answers 412. Span rows are upserted on request, record and offsets, so a retry after a failure does not duplicate them. |
| Limits | 10 records; 20000 characters of text each |

**Input** (JSON body; path parameter `request_id`)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `requester_name` | string | yes | | 1 to 200 characters. Shown to the model; stored in the package and its cover letter. |
| `jurisdiction` | string | no | `federal` | `federal`, `state` or `local`, and it must be on the install setting `enabled_jurisdictions` (only `federal` until an admin adds more) |
| `state_code` | string | no | none | Two uppercase letters. Used with `state`. |
| `records` | array of object | yes | | 1 to 10 entries, processed one after another |
| `records[].record_id` | string | yes | | 1 to 128 characters |
| `records[].text` | string | yes | | 1 to 20000 characters. The first 2000 reach the model. |
| `records[].legal_hold` | boolean | no | `false` | A record under legal hold is withheld in full, not sent to the model, and reported in `anomalies` |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `request_id` | string | Echo of the path |
| `status` | string | Always `pending` |
| `pending_change_id` | string | The response package's proposal id |
| `proposals` | array of object | One per redacted span |
| `proposals[].record_id` | string | |
| `proposals[].redaction_kind` | string | `pii` (the model gave `personal_privacy`), `classified` (`national_security`) or `exempt` (any other code) |
| `proposals[].exemption` | string | `law_enforcement_active`, `national_security`, `personal_privacy`, `deliberative_process`, `trade_secret` or `attorney_client_privilege`. Present when the model gave a code, and always for `pii` and `classified`. |
| `proposals[].span` | object | `start` and `end` offsets in the record text, UTF-16 code units, `end` exclusive |
| `proposals[].rationale` | string | A fixed sentence from the rule that fired. For `exempt` it is `Default: no PII, no classified flag, no exemption code — span released.` |
| `anomalies` | array of string | Legal-hold records withheld; spans not found in the record; spans whose exemption is not on `enabled_exemption_codes` and so were not redacted |
| `audit` | string | `failed`, present when `audit_inference_execution_enabled` is on and the audit event could not be recorded. |

The text a redaction removed is in neither the response nor the stored package. The redacted text is in the proposed package, with each span replaced by `[REDACTED:<exemption or kind>]`.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `request_id` or a body field is invalid; the message names the field | Fix the field |
| `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_FOUND` | 404 | No request has this id | Call `POST /foia` first |
| `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_OPEN` | 412 | The request is past `received` and `under_review` | Read it; erase it to start again |
| `GOVERNMENT_RECORDS_AGENT_SETTINGS_UNAVAILABLE` | 503 | An install setting could not be read or is not valid. Nothing was sent to the model. | Correct the setting, or retry |
| `GOVERNMENT_RECORDS_AGENT_SETTING_REFUSES_REQUEST` | 409 | The default model is not on the allowed models, the jurisdiction is not on `enabled_jurisdictions`, or `enabled_exemption_codes` is empty. Nothing was sent to the model. | Change the install setting named in the message |
| `GOVERNMENT_RECORDS_AGENT_READ_FAILED` | 502 | The request could not be read | Retry |
| `GOVERNMENT_RECORDS_AGENT_REDACTION_FAILED` | 502 | A model call, a table write or the proposal failed | Retry |

**Example**: `snippets/illustrative/propose-redactions.sh`, `snippets/illustrative/propose-redactions.sh`

### `GET /stages/:stage/transitions`

Reports the next FOIA stage after a stage. The stage order is fixed: `received`, `identity_verified`, `records_searched`, `redactions_proposed`, `response_package_drafted`, `released`.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_VIEWER` |
| Idempotent | yes, read only; reads no stored data |
| Limits | none |

**Input**: path parameter `stage`, one of the six names.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `from` | string | Echo of the path |
| `next_stages` | array of string | The one next stage, or an empty array after `released` |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `stage` is not one of the six names; the message lists them | Fix the stage |

**Example**: `snippets/illustrative/read-stage-transitions.sh`, `snippets/illustrative/read-stage-transitions.sh`

### `DELETE /foia/:request_id/responses`

Deletes every approved response package of one request, then the request's `foia_requests` row. Its `redaction_proposals` rows go with it.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_ADMIN`, in the project in the URL |
| Idempotent | yes. A second call finds nothing and answers `deleted: 0`. |
| Limits | up to 5000 documents per call (pages of 100, at most 50 rounds) |

**Input**: path parameter `request_id`.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `request_id` | string | Echo of the input |
| `deleted` | integer | Approved response packages deleted by this call |
| `request_row_removed` | boolean | Whether the request row existed and was removed |

Pending proposals are not reachable from this route. The `records` collection holds no requester data and is not touched.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `request_id` is not 1 to 128 characters from the allowed set | Fix the id |
| `GOVERNMENT_RECORDS_AGENT_ERASE_QUEUED` | 409 | A project approval policy queued a delete. It was not applied; the erasure is not complete and the request row was kept. | Approve the queued change or lift the policy, then call again |
| `GOVERNMENT_RECORDS_AGENT_SETTINGS_UNAVAILABLE` | 503 | An install setting could not be read or is not valid; nothing was sent to the model | Correct the setting, or retry |
| `GOVERNMENT_RECORDS_AGENT_SETTING_REFUSES_REQUEST` | 409 | An install setting refuses the request: the default model is not on the allowed models, the jurisdiction is not enabled, or no exemption is enabled | Change the setting named in the message |
| `COLLECTION_MISSING` | 409 | The `_ext_government_records_agent.foia_responses` collection does not exist in the project | An operator creates it, then call again |
| `GOVERNMENT_RECORDS_AGENT_ERASE_FAILED` | 502 | The removal stopped part-way, or more than 5000 documents matched | Call again to continue |

**Example**: `snippets/illustrative/erase-a-foia-request.sh`, `snippets/illustrative/erase-a-foia-request.sh`

### `POST /schedules/sla-check`

The scheduled SLA-deadline check. The platform scheduler calls it once a day for the schedule `sla-check` (`@daily`, UTC); an operator cannot call it, and it has no operator role. The body is never read, and the scheduler sends none. A caller that is not the scheduler for `sla-check` is refused with 403 before anything is read.

| | |
|---|---|
| Called by | the platform scheduler, for the schedule `sla-check` |
| Needs | no operator role |
| Enabled by | the install setting `scheduled_sla_check_enabled`, off by default ([section 6](#6-install-settings)) |
| Idempotent | yes. A request that already has an approved breach record for its deadline is skipped. |
| Limits | 200 requests per page, 5 pages and 20 seconds per call |

**What it does.** The first thing every call does is read `scheduled_sla_check_enabled`. While it is off the call answers `{ "skipped": "disabled" }`, and while it cannot be read, `{ "skipped": "settings_unavailable" }`. Neither reads a request or proposes anything, and an unreadable setting is never treated as on. When it is on, the call reads the open requests (`received`, `under_review`, `redacted`) filed between 62 and 28 days ago, oldest first, and for each one past its response deadline it proposes one record into `_ext_government_records_agent.foia_responses` through Maker-Checker: `request_id`, `alertKind` (`sla_breach`) and `deadline` (a date). The deadline is 20 business days after filing; business days are weekdays in UTC and public holidays are not modelled. The whole deadline day is still in time. An admin approves the proposal in the platform approval queue; nothing is written until then. The call writes no record and approves nothing, calls no model, sends no message and opens no outbound connection. A request whose approved breach record for that deadline already exists is skipped. A proposal that is still waiting for approval is not visible to the check, so until an admin decides it, the next call proposes that request's record again.

When a call reaches 5 pages or 20 seconds it stops and answers `truncated: true`; the next daily call starts again from the oldest request still in the window.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `skipped` | string | `disabled` or `settings_unavailable`. Present instead of the fields below. |
| `ran` | boolean | `true` when the check ran. |
| `records_read` | integer | Requests read this call. |
| `proposals` | integer | Breach records proposed this call. |
| `alerts` | integer | Equal to `proposals`: an alert is a proposed record, never a message. |
| `truncated` | boolean | The call stopped at its page or time bound. |
| `audit` | string | `failed`, present when the audit event could not be recorded. Until the platform accepts extension audit events, every call carries it. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `GOVERNMENT_RECORDS_AGENT_SCHEDULE_CALLER_REQUIRED` | 403 | The caller is not the scheduler for `sla-check`. Nothing was read. | Nothing; only the platform scheduler calls this route. |
| `COLLECTION_MISSING` | 409 | `_ext_government_records_agent.foia_responses` does not exist in the project. | An operator creates it; the next scheduled call continues. |
| `GOVERNMENT_RECORDS_AGENT_SLA_CHECK_FAILED` | 502 | A read or a proposal failed. | The next scheduled call continues. |

### `POST /erasure`

The subject-erasure hook. The platform calls it when a subject is erased; an operator cannot call it, and it has no operator role. The manifest declares it as the extension's `erasure_hook`, and the `foia_requests` entry in `personal_data` is `external`: `requester_id` holds the id the caller sent when it took the request in, which is not a platform user id, so the platform cannot match it to a subject on its own.

| | |
|---|---|
| Called by | the platform's erasure process |
| Needs | no operator role |
| Idempotent | yes. A second call erases nothing and answers `not_found: 1`. |
| Limits | 20 pages of 1000 requests erased per call; 100 documents per page, 50 rounds per request |

**Input** (JSON body)

| Field | Type | Required | Notes |
|---|---|---|---|
| `deliveryId` | string | yes | 1 to 128 characters. Stable across retries of one call. |
| `erasureId` | string | yes | 1 to 128 characters. |
| `subjectId` | string | yes | 1 to 128 characters. The platform's opaque id for the subject. |

**What it does.** It erases every request whose `requester_id` equals `subjectId`: the approved response packages with that `request_id`, then the request row (its redaction proposals go with it). Requests of other requester ids are not touched; `not_found: 1` means nothing matched. Erase those one request at a time with `DELETE /foia/{request_id}/responses`.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `status` | string | `done` when no request matches the subject any more, or `retry` when a project approval policy queued a delete or when matching requests remain after 20 pages. |
| `outcome.deleted` | integer | Requests and response packages erased. |
| `outcome.not_found` | integer | `1` only when nothing matched the subject. |
| `retry_after` | integer | With `retry`: 3600 seconds. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field is missing or out of range. | The platform sends a valid body; check the call. |
| `GOVERNMENT_RECORDS_AGENT_ERASE_FAILED` | 502 | A read or delete failed. | The platform calls again. |

## 3. Tables

The agent owns three tables, created by migration `001_initial`, and writes two collections by proposal. Migration `002_multi_officer_foia_approvals` created a fourth, `foia_approver_acks`, which no code wrote; migration `003_drop_unwritten_tables` drops it.

### `record_dispositions`

One row per classified record. Written by `POST /records` (upsert on `record_id`). No route reads it. Retention: none set.

| Column | Type | Nullable | Meaning |
|---|---|---|---|
| `id` | bigint | no | Generated primary key |
| `record_id` | text | no | Your `record_id`. Unique. |
| `classification` | text | no | `Public`, `Internal`, `Confidential`, `Secret` or `Top Secret` |
| `retention_until` | date | yes | The retention expiry; `null` for `permanent` or a period that is not whole years |
| `legal_hold` | boolean | no | Default `false` |
| `disposition_status` | text | no | `active`, `scheduled`, `archived` or `destroyed`. The agent writes `active`. |
| `cryptographic_signature` | text | yes | The agent writes `null` |
| `metadata` | jsonb | no | `retentionPeriod`, `classificationRationale`, `sourceSystem`, `submittedBy`, `proposedAt`, and `anomalies` when there are any |
| `updated_at` | timestamp with time zone | no | |

Indexes: `classification`; `retention_until` where not null; `legal_hold` where true.

### `foia_requests`

One row per FOIA request. Written by `POST /foia` and `POST /foia/:request_id/redactions`; read by `GET /foia/:request_id` and the redactions route; deleted by the erase route. Retention: none set.

| Column | Type | Nullable | Meaning |
|---|---|---|---|
| `id` | bigint | no | Generated primary key |
| `request_ref` | text | no | Your `request_id`; 1 to 128 characters from `A-Z a-z 0-9 . _ : -`. Unique. |
| `requester_id` | text | no | Your `requester_id`, or `unspecified` |
| `request_text` | text | no | The request text |
| `status` | text | no | `received` (default), `under_review`, `redacted`, `released` or `denied`. The agent writes `received`, then `redacted`. A row moves forward only. |
| `filed_at` | timestamp with time zone | no | Default now |
| `responded_at` | timestamp with time zone | yes | The agent does not set it |
| `response_package_id` | text | yes | The package proposal's pending change id |
| `anomalies` | jsonb | no | Array of text; default empty |

Indexes: `status`; `filed_at` descending; `requester_id`.

### `redaction_proposals`

One row per redacted span. Written by the redactions route; deleted with the request row (cascade). Retention: none set.

| Column | Type | Nullable | Meaning |
|---|---|---|---|
| `id` | bigint | no | Generated primary key |
| `foia_request_id` | bigint | no | The `foia_requests.id` it belongs to |
| `record_id` | text | no | The record the span is in |
| `redaction_kind` | text | no | `pii`, `classified` or `exempt` |
| `span_start` | integer | no | 0 or more; UTF-16 offset |
| `span_end` | integer | no | Greater than `span_start`; exclusive |
| `exemption` | text | yes | The exemption code the model gave |
| `context` | jsonb | no | `record_id`, `rationale` (the fixed rule sentence) and `matchedPriority` |
| `approved_by` | text | yes | The agent does not set it |
| `approved_at` | timestamp with time zone | yes | The agent does not set it |

Unique on `foia_request_id`, `record_id`, `span_start`, `span_end`. Indexes: `foia_request_id`; `approved_by` where not null; `redaction_kind`. The removed text and any hash of it are not stored.

### `_ext_government_records_agent.records`

A collection. One document per approved classification, written only by an approved proposal. Read by `GET /records` (eq filter on `classification`); deleted by nothing in this agent.

| Field | Type | Meaning |
|---|---|---|
| `recordId` | string | |
| `classification` | string | |
| `retentionPeriod` | string | The model's period, such as `P7Y` or `permanent` |
| `retentionExpiresAt` | string | ISO 8601 timestamp, or `permanent` |
| `legalHold` | boolean | |
| `classificationRationale` | string | |
| `proposedAt` | ISO 8601 timestamp | |
| `anomalies` | array of string | Only when there are any |

### `_ext_government_records_agent.foia_responses`

A collection. One document per approved response package. Read and deleted by the erase route (match on `requestId`).

| Field | Type | Meaning |
|---|---|---|
| `requestId` | string | |
| `requesterId` | string | |
| `requesterName` | string | |
| `jurisdiction` | string | `federal`, `local`, or for a state request with a `state_code`, `<state_code> state` |
| `redactionProposals` | array of object | Per record: `recordId`, `redactedText`, `spans` (each `start`, `end`, `redactionKind`, optional `exemption`) |
| `coverLetter` | string | Request id, requester, jurisdiction, subject and counts |
| `draftedAt` | ISO 8601 timestamp | |
| `anomalies` | array of string | |
| `alertKind` | string | Only on a record the scheduled SLA check proposes: `sla_breach`. Such a record carries `requestId`, `alertKind` and `deadline` and nothing else. |
| `deadline` | date (`YYYY-MM-DD`) | Only on an SLA breach record: the request's response deadline. |

## 4. Events the extension writes

### `extension.government-records-agent.inference_executed`

When `audit_inference_execution_enabled` is on, each model call (classification, or one per record in a redaction) tries to emit this event once. Fields: `model`, `purpose` (`classification` or `redaction`), `outcome` (`ok` or `inference_failed`) and `tokens_used` (only when the gateway reports it). It carries no record, request id, prompt or answer. The platform does not accept extension audit events yet, so no event is written until it does; a refused emit never changes the result, and the answer carries `audit: "failed"`.

### `extension.government-records-agent.foia.request_ref_conflict`

Emitted (tried) when `POST /foia` receives a `request_id` that exists with a different requester or text. It carries no fields, so no request id, name or request text reaches the event. The platform does not accept extension audit events yet, so no event is written until it does. The route answers 412 `GOVERNMENT_RECORDS_AGENT_REQUEST_REF_CONFLICT`.

### `extension.government-records-agent.sla_check`

Each scheduled call, whether it skipped or ran, tries to emit this event once. The platform does not accept extension audit events yet, so the response carries `audit: "failed"` and no event is written until it does. Fields: `schedule` (`sla-check`), `outcome` (`skipped` or `ran`), `reason` (`disabled` or `settings_unavailable`, only when skipped), `recordsRead`, `proposals`, `alerts` (integers) and `truncated` (boolean). It carries no request id, no date and no content.

## 5. Errors

Every route answers a failure as `{ "ok": false, "error": "<text>", "code": "<code>" }`. Branch on `code`. A role below the route's minimum is answered 403 by the gateway before the route runs.

A failure also carries `message` (the same text as `error`) and `context` (the other fields of the failure).

| Code | Status | Reasons | Retry can succeed |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | The `error` text names the field that failed, never its value | After you fix the input |
| `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_FOUND` | 404 | No request has the id (not taken in, or erased) | After `POST /foia` |
| `GOVERNMENT_RECORDS_AGENT_FOIA_REQUEST_NOT_OPEN` | 412 | The request is past `received` and `under_review`; the redactions route runs once | No; erase and take the request in again |
| `GOVERNMENT_RECORDS_AGENT_REQUEST_REF_CONFLICT` | 412 | `request_id` exists for a different requester or text | With a new `request_id` |
| `GOVERNMENT_RECORDS_AGENT_CLASSIFICATION_FAILED` | 502 | The model call, the `record_dispositions` write or the proposal failed, including a proposal not answered as pending | Yes |
| `GOVERNMENT_RECORDS_AGENT_REDACTION_FAILED` | 502 | A model call, a table write or the proposal failed | Yes |
| `GOVERNMENT_RECORDS_AGENT_INTAKE_FAILED` | 502 | The `foia_requests` row could not be written or read back | Yes |
| `GOVERNMENT_RECORDS_AGENT_READ_FAILED` | 502 | A read of a collection or of `foia_requests` failed | Yes |
| `GOVERNMENT_RECORDS_AGENT_ERASE_FAILED` | 502 | The removal stopped part-way, or more than 5000 documents matched | Yes, and it continues |
| `GOVERNMENT_RECORDS_AGENT_ERASE_QUEUED` | 409 | A project approval policy queued a delete; the erasure is not complete and the request row was kept | After the queued change is approved or the policy is lifted |
| `GOVERNMENT_RECORDS_AGENT_SCHEDULE_CALLER_REQUIRED` | 403 | `POST /schedules/sla-check` was called by anything but the platform scheduler for `sla-check` | No |
| `GOVERNMENT_RECORDS_AGENT_SLA_CHECK_FAILED` | 502 | A read or a proposal of the scheduled check failed | Yes, on the next scheduled call |
| `COLLECTION_MISSING` | 409 | A collection the route reads or proposes to does not exist in the project. The body adds `collection` with its name, and `error` reads: The collection "<name>" does not exist in this project. An operator creates it in the Console (Data > Collections) before this route can be used. `POST /records` and `GET /records` name `_ext_government_records_agent.records`; `POST /foia/:request_id/redactions` and the erase route name `_ext_government_records_agent.foia_responses` | After an operator creates the collection |

## 6. Install settings

All six are protected: a change needs a fresh step-up. The agent reads them with its own token on every call, never writes them and never caches them; a request body cannot set one. A value that is not of the declared shape, or a read that fails, is never replaced by the default: the model-calling routes answer 503 and nothing is sent to the model (the scheduled check does nothing).

| Key | Type | Default | Bounds | Meaning |
|---|---|---|---|---|
| `scheduled_sla_check_enabled` | boolean | `false` | | Switches the scheduled SLA check on. While it is off, or while it cannot be read, `POST /schedules/sla-check` does nothing. |
| `enabled_jurisdictions` | list | `["federal"]` | any of `federal`, `state`, `local`; no repeats | The jurisdictions a redaction request may name. A request that names none counts as federal. Any other jurisdiction, or an empty list, is refused 409 before the model is called. Classification is not affected. |
| `enabled_exemption_codes` | list | all six | any of `law_enforcement_active`, `national_security`, `personal_privacy`, `deliberative_process`, `trade_secret`, `attorney_client_privilege`; no repeats | The categories the redaction prompt names. A span the model gives a category that is off is not redacted and is counted in `anomalies`. An empty list is refused 409 before the model is called. |
| `inference_models_allowlist` | list | `["phi-3-mini"]` | any of `phi-3-mini`, `mistral-7b`; no repeats | The models this install may call. |
| `default_inference_model` | enum | `phi-3-mini` | `phi-3-mini` or `mistral-7b` | The model every classification and redaction uses. If it is not on the allowed models, the call is refused 409 before the model is called. |
| `audit_inference_execution_enabled` | boolean | `false` | | When on, each model call tries to emit one audit event ([section 4](#4-events-the-extension-writes)); no event is written until the platform accepts them. |

