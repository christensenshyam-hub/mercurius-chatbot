# Pass 1 contract (server and app build against this)

Spec: `mercurius-r2-fixes.md` section 3. Names here are binding for both sides; anything not named is the builder's choice.

## 1. `lib/callConfig.js` (server): one entry per call type

`callConfig(type)` returns a frozen `{ callType, model, effort, thinking, maxTokens, promptVersion, schema, schemaName, timeouts: { firstTokenMs, totalMs }, maxRetries }`, and `callParams(type, { system, messages, maxTokens? })` builds the request body from it (merging `output_config.effort` and `output_config.format`). Model ids are pinned literals.

| type | model | effort | thinking | max_tokens | time limits |
|---|---|---|---|---|---|
| `answer` | claude-sonnet-5-5 | medium | between_tools | as the mode's cap, tokenizer-scaled | 20 s first token, 45 s total |
| `answer_problem` | claude-sonnet-5-5 | medium | adaptive, summarized | same + thinking headroom | 20 s first token, 45 s total |
| `card`, `card_step2` | claude-haiku-5-5 | low | adaptive | 1,500 | 15 s for both tries together |
| `practice_item` | claude-haiku-5-5 | low | disabled (measured, see PROGRESS.md) | 2,000 | 30 s per question, both tries together |
| `practice_feedback` | claude-haiku-5-5 | low | adaptive | 1,200 | 15 s |

- `answer*` applies to answer-first turns only (decision D3). Env overrides for a rollback without a deploy: `ANSWER_MODEL`, `ANSWER_EFFORT`, `HELPER55_EFFORT`; an invalid value logs a warning and keeps the pinned default. The prewarm of the answer-first prefix must use the same model, effort and thinking as the call it warms.
- Other helpers (quiz, report card, concept map, briefing) keep `HELPER_MODEL`.
- `maxRetries: 0` on every call with a deadline of ours: hidden SDK retries would eat it. A failure that passes by itself (429, 5xx, 529, a dropped connection) gets one second try of ours inside the same deadline: `lib/structured.js` for calls with a schema, `lib/secondTry.js` for an answer-first answer (only while no text has arrived) and practice feedback.
- Haiku 5.5 price: $0.10 in, $0.50 out, $0.125 cache write, $0.01 cache read per MTok for prompts up to 100K tokens; $0.50 / $2.50 / $0.625 / $0.05 above.

## 2. Structured outputs (server)

`lib/structured.js` `structuredCall({ type, system, messages, validate, signal, deadlineAt, regenerate })`:
1. calls the model with `output_config.format = { type: 'json_schema', schema }`;
2. `stop_reason` first: `end_turn` → parse; `max_tokens` → failure `max_tokens`; `refusal` → failure `refusal`; anything else → failure `stop_<reason>`. Text is never parsed unless `end_turn`;
3. JSON.parse, enum values folded to lower case, then the call type's `validate`, which returns `{ ok, value }` or `{ ok:false, rule }`;
4. one silent retry on any failure (same deadline; the retry names the failed rule in plain words). A refusal is retried once too, unless the safety checks closed the turn;
5. resolves `{ status:'ok', value, attempts }` or `{ status:'failed', rule, attempts }`. It never throws for a model, quota or timeout problem; a programming error is thrown.
Each attempt is a ledger row with `retry_count` and `validation` (the rule name).

Schemas: every object has `additionalProperties: false`; every field is required; a missing value is `null` through a type array; no `minItems`, `minimum`, `oneOf`. Length and count rules are ours, in `validate`.

### Card schema (`card`, `card_step2`)
`fit` ("ask" | "skip": skip when the exchange has nothing worth a question), `item_type` ("numeric" | "procedural" | "concept" | "ai_literacy"), `question`, `option_a`, `option_b`, `option_c`, `option_d` (string or null), `key` ("a".."d"), `misconception_a`..`misconception_d` (string or null; null for the key and for an absent option), `answer_expression` (string or null: for `numeric`, plain arithmetic whose value is the keyed answer, such as `4 * 3`), `answer_unit` (string or null), `subject` (enum, section 5), `topic`, `skill`, `objective`.

### Practice item schema (`practice_item`)
`fit` ("ok" | "cannot_generate"), `item_type` ("numeric" | "choice"), `question`, `option_a`..`option_d` (string or null), `key` ("a".."d" or null), `misconception_a`..`misconception_d`, `numeric_value` (number or null), `numeric_unit` (string or null), `tolerance_abs`, `tolerance_rel` (number or null), `hint`, `explanation`.

## 3. The card after the answer (server; the app already copes)

Order on the stream: `delta`* → `answer_done` → `coach` or `coach_state` → `complete` → `[DONE]`.
- `answer_done` goes out as soon as the answer text is final, before the save and before the card call.
- The card call gets the student's question and the FULL final answer. Keepalive pings go on while it runs. The student leaving aborts it.
- No card call: the turn has no card by routing; the answer did not end with `end_turn`; the answer ends in its own question; crisis, safety or refusal turns.
- Two failures: `{"type":"coach","status":"none","reason":"dropped"}`. The student sees the answer and no card, no message, no retry button. `unavailable` is never sent again; the app keeps decoding it.
- A card call never uses a daily turn (`followUp: true`) and a cap reached by it never touches the answer.
- `card.itemType` is added to the open card frame (additive). The key and the misconceptions stay sealed; never readable on the device.
- Retry route `/api/coach/retry` stays for older preview builds and runs on the same card call.

## 4. Practice job (server and app)

All job routes take the session in the `X-Session-Id` header (never the URL). A job of another session is 404.

- `POST /api/practice/jobs` body: exactly the `/api/practice/items` body, without `sessionId`, plus required `requestId`. Reply `202 {"jobId","requested","status":"running"}` before any model call. Same `requestId` and session: the same job (idempotent). Refusals (`coach_disabled`, quotas, crisis) answer here with the same bodies as `/api/practice/items`.
- `GET /api/practice/jobs/:id` → `{"jobId","status":"running|done|failed|cancelled","requested","items":[…],"short":bool,"error":null|{"code","message"},"crisis":absent|true}`. `items` in order, the same public item shape as today plus `index` (0-based position).
- `GET /api/practice/jobs/:id/events` (SSE): first `{"type":"snapshot", …same as GET}`; then `{"type":"item","index","item"}` as each is ready, in any order; `{"type":"heartbeat"}` every 10 s while running; last `{"type":"done", …same as GET}`; then `[DONE]` and close. Reconnecting starts with a fresh snapshot.
- `POST /api/practice/jobs/:id/cancel` → `{"status":"cancelled"}`; aborts the model calls in flight. Items already made stay readable.

Rules:
- Question 1 is generated alone, validated, stored, sent. Then the rest, two at a time (three when more than five), each call with its own brief written by code: sub-skill, difficulty, number ranges, representation, setting. Near-copies are caught when an item is committed.
- A later question that fails twice is dropped: `short: true`, status `done`. `failed` only when no question at all could be made.
- Closing the stream does not stop the job. Only cancel, an erase or the job's deadline (120 s) does. The app backgrounded: the job finishes; the app fetches on return.
- State lives in a `practice_jobs` table (both databases). After a restart a running job is picked up by a conditional lease claim and finishes. Rows hold items only sealed; the request body is cleared when the job ends; rows are purged after 24 h and go with an erase.
- One job = one counted turn. Calls beyond the in-flight caps wait in a queue; they are not refused.
- `POST /api/practice/items` stays, unchanged on the wire, for one-item practice on old builds, replacements and older apps, on the new item call.

App:
- `PracticeJobService` in NetworkingKit: `createJob`, `job(id)`, `events(id)` (`AsyncThrowingStream<PracticeJobEvent, Error>`), `cancelJob`. Its own `URLSession`: idle timeout 30 s, whole request 150 s.
- A set opens on question 1; later questions join as they arrive. A dropped stream or a return to the foreground: fetch the snapshot, then reconnect while `running`. Leaving the set or tapping Stop: cancel. 404 or 405 on create: fall back to `/api/practice/items`.
- One-item practice ("Practice this", "Try one on your own") uses the job route too.
- A job result that arrives after "Delete my data" or for a closed set is dropped.

## 5. Subjects

`lib/coach/subjects.js` and `ios/Packages/PersistenceKit/Sources/StudyBank/StudySubject.swift` hold the same list, checked by a contract test:
Math, Biology, Chemistry, Physics, Earth and environmental science, Computer science, AI literacy, English, History, Geography, Economics, Government and civics, Psychology, World languages, Art and music, Health, Other.
Anything saved goes through one function: known name → itself; alias ("Digital literacy", "AI", "AP Calculus", "US History", "Human Geography", …) → its subject; unknown → "Other". Rows saved earlier are read through the same function, and two rows that become the same skill are merged without losing an attempt.

## 6. When the app saves (section 3 item 5)

- Nothing is saved because a question was asked, a card arrived or practice questions arrived.
- A skill is saved when the student answers (a card choice, a graded practice answer) or taps save.
- A graded answer is ONE transaction keyed by its attempt id: subject and skill if new, the item, the attempt, the session. All or nothing; a repeat of the same attempt id changes nothing; a failed write is reported to the caller, not swallowed.
- An unanswered set may be resumed from a small pending-job record kept outside Progress; it is removed with "Delete my data".

## 7. Seen on the live API (2026-12-22, 8 probe calls)

- `output_config.format` works through SDK 0.39.0 and API version 2023-06-01 on `claude-haiku-5-5`; 8 of 8 replies parsed. Card 2.6 to 4.8 s, practice item 2.0 to 6.3 s; the first use of a schema adds about 2.5 s.
- Adaptive thinking at `low`: 0 thinking tokens on cards, 366 and 472 on items. `disabled` is accepted too.
- `key` came back as `"B"` when it was a free string: use an enum with null and fold case.
- `answer_expression` came back as prose ("2 × 2 mol O2 = 4 mol H2O (…)"): the prompt must say digits and `+ - * / ( )` only, with an example, and `validate` rejects anything else.
- The key was "b" in 6 of 8: code shuffles the options before they are sealed.
