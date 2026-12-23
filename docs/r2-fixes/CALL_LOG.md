# The call log

Every model call the server makes writes one row to the `usage` table and one `model call` log line, whether it worked, failed or was stopped. `lib/claudeCall.js` writes both; `lib/callLog.js` holds the lists and the small helpers.

## Columns

These are new. All are nullable, and null on older rows and on rows that are not model calls. The token, cost, status and timing columns that were already there are unchanged.

| Column | What it is |
|---|---|
| `call_type` | What the call was for, from `CALL_TYPES` in `lib/callLog.js`. An unknown label is stored as `other`. `card_retry` and `practice_items` are only on rows from before 2026-12-22. A lesson turn is `answer` with `kind = 'lesson'`. |
| `prompt_version` | First 8 hex of the sha256 of the system prompt's static part. It changes when the prompt does. The per-turn block is not in it. A call from `lib/callConfig.js` has its prompt's name in front: `card-1.0123abcd`. |
| `effort`, `thinking`, `max_tokens` | Read from the request itself. `thinking = 'default'` and a null `effort` mean none was sent, so the model's own default applied. |
| `request_id` | Anthropic's id for the request; the last try's when the SDK retried. |
| `ttft_ms` | Streamed calls: from sending the request to the API's first text. The SDK's retries and their waits are in it, and in `duration_ms`. |
| `first_event_ms` | Streamed calls: from sending the request to the first event of any kind. |
| `thinking_tokens` | How many of `output_tokens` were thinking, when the API says. |
| `stop_reason` | As the API gave it. Null when the call ended before one arrived. |
| `validation` | What the server made of the reply (below). |
| `retry_count` | Which of our own tries this was: 0 first, 1 the next (`lib/structured.js`, `lib/secondTry.js`). |
| `sdk_retries` | How many times the SDK sent this call again by itself (overloaded, rate limited, a 5xx, a dropped connection): 0 when the first try went through. Null when nothing was sent, or with the mock. `maxRetries: 0` turns them off for a call. |
| `device_hash` | HMAC-SHA256 of the session id with `IP_HASH_SALT`, 16 hex. Stored only beside a session id. |

`first_token_ms` keeps its meaning: the route's own number. For chat it runs from receiving the turn to the first text written to the student, so it includes our work before the call.

### `validation`

`ok`, `ok_code` and `ok_expression` (a card whose key code worked out, and one whose number only the model's own arithmetic supports), `none` (no card was due, or the model chose none), `no_misconception` (a practice question that was used, though a wrong option came without its misconception: count these to see how often), or a short code for what failed. Null means the route checks nothing or never reported.

- Chat answers: null. The card is its own call with its own row.
- Cards (`card`, on `/api/chat` and on `/api/coach/retry`, one row per try): the codes of a structured call below, and the card's own rules (`lib/coach/cardCall.js`): `question`, `options`, `length`, `key`, `expression`, `unsafe`. A card the model chose not to write (`fit: "skip"`) is `none`. A quota refusal makes no call and writes no row.
- Replies to a card: `reply_open`, `reply_finished`, `reply_explained`, `reply_invalidated` when the check passed; `outcome_missing` or `outcome_malformed` when the model's outcome block was missing or didn't parse, whatever state the card ended in; `outcome_no_question` when the reply was to go on and neither the block nor the text had a usable question (the card ended with its reason). A typed request for direct help, a refusal and a crisis hand-off don't need the block, so they are always `reply_*`.
- Practice questions (`practice_item`, one row per question and try): `ok`, `cannot_generate`, `crisis`, `unsafe` (the question itself reads as a crisis signal; it is dropped), or the first failed rule (`unit`, `value`, `explanation`, `leak`, `claim`, `draft`, `source` for a near copy, …), besides the codes of every structured call below. For the four kinds code can compute (`lib/practice/checked.js`) also `audit_key` (the keyed answer is not the computed one, or two options are right) and `audit_problem` (the problem itself is wrong), which are failures, and `unaudited_<rule>`: the question went out, but code could not check it, for that rule of `validateSpec` or `answer`/`unit` when the key can't be compared. That one passed. Rows from before 2026-12-22 have the type `practice_items` (a whole set in one call) and also `short`, `cut_off` and `empty`.
- Explanations of checked questions (`practice_explain`, one row per try, never a turn): `ok`; `audit_<rule>`, the rule of `auditExplanation` it broke (`audit_wrong_role`: a number used for something it isn't; `audit_number_not_in_trace`, …); `explanation` when it doesn't state the answer; `draft`, `choices`, `claim`, `shape`, `crisis`. After two failures the student gets the computed steps.
- Structured calls (`lib/structured.js`: `card`, `card_step2`, `card_help`, `practice_item`, `practice_explain`): `ok`; `max_tokens`, `refusal` or `stop_<reason>` when the reply did not end normally and was not read; `malformed` (not JSON); `shape` (not the schema); else the call type's own rule. A try that failed upstream or ran out of time has a null `validation` and its `error_kind`.
- Fact-check, analyze, briefing: `ok` or `malformed`.
- Practice feedback, graders, quiz, report card, concept map: `ok`, `malformed`, `shape`, `question` or `verdict`. Practice feedback also `audit_verdict`: its line contradicted a computed solution and a fixed one was shown.
- `crisis`: the reply handed off to the crisis copy.

## The SDK's retries

One row covers all the tries of one call. Each failed try that the SDK sent again also gets a `model call retry` log line: `trace_id`, `route`, `call_type`, `sdk_retry` (1 is the first retry), and the failed try's `http_status` and `request_id`, or its `error_kind` when no answer came back.

## How a route uses it

```js
const message = await claudeCall.createMessage({ callType: 'quiz', attempt: 0, validates: true, params, … });
message.reportValidation('ok');
```

With `validates: true` the row waits for `reportValidation`, at most 10 seconds, then is written without it. The first report counts. A streamed chat turn's row already waits for `releaseLedger()`, so it only has to report before that. An upstream error is written at once. A waiting row is lost if the process crashes; a normal shutdown waits for it.

## Never logged

- Message text, replies, prompts, photos, names.
- The session id, address hash or device hash in a log line. A log line can't be erased, so it carries none of them; `trace_id` finds the row while the row exists.

"Delete my data" removes the session's rows, device hash included. A call that settles after an erasure, or that never had a session, is stored with neither id. Rows go with the rest of the ledger after `USAGE_RETENTION_DAYS`.

## The stats script

```sh
npm run calls:stats                          # SQLITE_PATH, else mercurius.db, last 7 days
npm run calls:stats -- --since 24h --json    # 30m, 24h, 7d, 2026-12-22, all
DATABASE_URL=… npm run calls:stats -- --postgres
```

It only reads. `DATABASE_URL` is ignored without `--postgres`. For each call type it prints calls, failures, p50 and p95 of total time and `ttft_ms`, output and thinking tokens, our retries and the SDK's, cost, stop reasons and validation codes; then cost per session and the totals. What counts as a failure is defined at the top of `scripts/call-stats.mjs`.
