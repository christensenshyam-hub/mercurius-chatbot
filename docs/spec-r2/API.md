# Spec R2 wire contract: answer first + "Merc asks" (Pass 1)

Server: `server.js` + `lib/coach/*`. Design: `docs/spec-r2/DESIGN.md` §1–§4. This file is the
contract a client builds against; where it differs from DESIGN.md it says so ("Differs from
DESIGN.md"). Everything here is additive: a client that does not declare `coach_v1` sends and
receives exactly what it did on 398206b (pinned by `tests/specR2PromptGolden.test.js`).

## Rollout

| | |
|---|---|
| Server switch | `COACH_ENABLED` (`1`/`true` on; any other value off; unset = on unless `NODE_ENV=production`) |
| Probe | `GET /api/coach/config` → `200 {"enabled":true,"version":1,"practice":{"maxItems":10}}`, `Cache-Control: no-store`, no session |
| Capability | the client adds `"coach_v1"` to `ChatRequest.capabilities` only when it renders the card |
| Off | `coach_v1` is ignored (today's Socratic prompt, frames and fields); `POST /api/coach/retry` → `503 {"error":"coach_disabled"}` |
| Token key | `COACH_SECRET` (≥ 16 chars), else a key generated once and kept in the `settings` table (`coach_secret`) |

If the answer-first prompt variants fail to build at boot (a Socratic-prompt edit broke one of
the swaps in `lib/coach/prompt.js`), the server logs an error and behaves as if
`COACH_ENABLED=0`; `GET /api/coach/config` then reports `enabled:false`.

## `POST /api/chat` request (new optional fields)

```jsonc
{
  "sessionId": "…", "messages": [ … ], "responseMode": "concise", "imageId": "…",
  "capabilities": ["blocks_v1", "platform_ios", "coach_v1"],
  "requestId": "6F1C0B7E-…",          // client-minted, ^[A-Za-z0-9-]{8,64}$; echoed on every frame
  "tutoring": "answer_first",         // or "guide_first"; absent = a legacy thread = guide_first
  "directive": "show_steps",          // or "explain_simply" | "just_answer" (the card's chips) | "explain_more" (the app's "Explain more": depth, no card)
  "coach": {                          // only on a reply to an open card
    "messageId": "…", "cardId": "…", "turn": 0,
    "submissionId": "…",              // client-minted per submission; reuse it on a network retry
    "token": "…",                     // from the latest coach / coach_state frame for this card
    "choiceId": "a"                   // 'a'–'d' or 'unsure'; OR "text": "…" (≤ 500 chars), exactly one
  }
}
```

`requestId`, `tutoring` and `directive` with a value this server doesn't know are treated as
absent (never a 400). A malformed `coach` object is `400 {"error":"invalid_request"}`. The last
`messages` entry is still the visible user turn (the typed reply, or e.g. "I picked A) Increase").

## Routing (spec §5.1; `lib/coach/routing.js`)

| Request | Policy | Frames |
|---|---|---|
| no `coach_v1`, `COACH_ENABLED` off, widget (`club_v1`), a lesson (Deep dive or Basics), Debate, Discussion | `legacy` | today's |
| `coach_v1`, `tutoring` ≠ `answer_first` (incl. absent) | `guide_first` (today's Socratic path, guard + hold-back) | today's |
| `answer_first` + "help me solve it without the answer", "let me figure it out", "don't tell me the answer" (until a later direct request; a new photo, or a typed new problem such as "Differentiate sin(x²)", starts fresh) | `guide_first` | today's |
| `answer_first` + `directive`, or typed "just the answer" / "show the steps" / "explain that directly/simply" | `direct` (no card, no preference change) | answer-first, `coach.status:"none"` |
| `answer_first` + a greeting/thanks or an app question | `answer_first`, no card | answer-first, `coach.status:"none"` |
| `answer_first` (or a card reply) + crisis or safety text | `answer_first`, no card (the safety core governs) | answer-first, `coach.status:"none"` |
| valid `coach` | `coach_followup` (never a second card) | answer-first, `coach_state` |
| `coach` on a turn this server can't take as a card reply (`COACH_ENABLED` off, the session in Debate/Discussion, no `coach_v1`) | refused `coach_closed` (never answered as a new question, never the streak); a crisis or safety message typed into the card is still answered, without the streak | error frame / 409 |
| any other `answer_first` turn, typed or photo | `answer_first` + card | answer-first, `coach` |

On every answer-first policy: no answer guard, no hold-back (no `status:"checking"` frame), the
answer streams as written; thinking on problem turns is unchanged (`HOMEWORK_THINKING`).

## SSE frames on an answer-first turn

```
: connected
data: {"type":"delta","text":"**4 mol H₂O**\n\nThe equation …"}            (0..n)
data: {"type":"answer_done","requestId":"…","messageId":"…"}             (exactly one)
data: {"type":"coach", …} | {"type":"coach_state", …}                    (exactly one)
data: {"type":"complete","reply":"…","sessionId":"…","mode":"socratic","streak":3,"lessonComplete":false,"requestId":"…","messageId":"…"}
data: [DONE]
```

- `answer_done` is sent the moment the model opens its card block (so the card's generation
  never holds the composer), or just before the coaching frame when there is no block.
  Every `delta` precedes it. `messageId` is server-minted (16 random bytes, base64url, 22 chars).
- No tag, no JSON and no partial tag ever reaches a `delta`, `complete.reply` or the saved
  message: the cut stage (`lib/coach/cutStage.js`) holds a possible tag's first bytes across
  chunk boundaries. `complete.reply` is the answer alone (trailing blank line trimmed).
- Errors before `answer_done` are today's (`error` frame). After `answer_done` the answer is
  never taken back: a watchdog timeout or upstream error while the card streams ends the turn
  with `coach.status:"unavailable","reason":"missing"` and a normal `complete`; a client that
  leaves (Stop, backgrounded) gets nothing more, but the answer is still saved.

### `coach`

```jsonc
// a card
{"type":"coach","v":1,"requestId":"…","messageId":"…","status":"open",
 "card":{"cardId":"…","turn":0,"kind":"single_choice","prompt":"…",
         "choices":[{"id":"a","label":"Increase"},{"id":"b","label":"Stay the same"},{"id":"c","label":"Decrease"}]},
 "skill":{"version":1,"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"…"} | null,
 "bankEligible":true,
 "token":"…"}
// no card on purpose (clarification, greeting, app question, safety, refusal, direct request)
{"type":"coach","v":1,"requestId":"…","messageId":"…","status":"none"}
// a card was expected but could not be used — the answer is untouched
{"type":"coach","v":1,"requestId":"…","messageId":"…","status":"unavailable",
 "reason":"missing"|"malformed"|"unsafe","retryToken":"…"}
```

- `kind`: `single_choice` (2–4 choices), `two_interpretations` (exactly 2; invite a reason),
  `short_text` (no choices; typed reply). Choice ids are `a`…`d` in order. "I'm not sure" is
  never a choice: the client adds it and sends `choiceId:"unsure"`. No answer key is ever sent.
- `bankEligible` is true only on an `answer_first` card turn with a valid `skill`.
- Validation (`lib/coach/card.js`): strict JSON (unknown fields → `malformed`), prompt 8–240
  chars, labels ≤ 80 and distinct, no markup/links/block markers (`unsafe`), a prompt that
  repeats the answer's first line (`unsafe`). A bad `skill` is dropped (`skill:null`) without
  failing the card. Never repaired, never replaced by a generic card.

### `coach_state` (after a card reply)

```jsonc
{"type":"coach_state","v":1,"requestId":"…",
 "messageId":"…",          // the card's SOURCE answer
 "replyMessageId":"…",     // this follow-up answer (same as this turn's answer_done.messageId)
 "cardId":"…","turn":1,"status":"open"|"explained"|"finished","practiceOffer":null,"token":"…"}
```

- A refused reply (`MOCK_REFUSAL` / stop_reason refusal) or a crisis hand-off (988 / 741741 /
  a call to 988 or 911) answering a card reply closes the card: `status:"finished"`, `turn + 1`,
  on the stream and the JSON path. A later reply with that token is `coach_closed`.

- The SAME card moves on (`turn + 1`); a client never opens a second card from it.
- Pass 1 limits, in code: the 3rd reply to a card is answered with a short worked explanation
  and `status:"explained"` (closed). A typed reply (`coach.text`) that asks for direct help
  ("just show me the steps", "explain it simply", "just the answer": `lib/coach/intent.js`
  `directRequest`) is answered directly and also closes the card `explained` (spec §9: respect
  a request for a direct explanation immediately). The iOS composer reads the same patterns
  (`ChatFeature/Sources/Coach/CoachIntent.swift`, kept equal by a contract test), so such a
  message typed under an open card goes as a new turn (`direct` policy), not as the card's answer. Pass 2 adds the follow-up's assessment (`misses`, two misses
  → `explained`), `status:"finished"`, a smaller `prompt`/`choices` on `continue`, and
  `practiceOffer`. Clients should already accept `finished`, `prompt` and `choices`.
- The card reply is a counted chat turn (quota unchanged) and never touches the streak:
  `complete.streak` is read, not advanced. It earns no XP and no achievement (client rule).

### Card reply refusals (no model call, no state change)

Streaming clients get one SSE frame `{"type":"error","code":…,"error":"<copy>","retryable":false}`
then `[DONE]`; JSON clients get `409` with the same `error`.

| code | when |
|---|---|
| `coach_invalid` | bad signature, another session's token, ids don't match the token, a `choiceId` not on the card |
| `stale_token` | the token is older than 7 days |
| `stale_turn` | `turn` ≠ the token's turn, or that (card, turn) already took a reply (server memory 10 min) |
| `coach_closed` | the token's card is no longer open (`explained`/`finished`) |
| `duplicate_submission` | the same `submissionId` again (double tap, network retry of a taken reply) |

A reply that never completed (refused at admission, failed, or cut off by a Stop or a dropped
connection before its `coach_state` went out) is forgotten by the dedupe memory, so the app's
Retry with the same `submissionId` is answered. A reply whose `coach_state` went out is taken:
the same submission again is `duplicate_submission`.

## `POST /api/coach/retry` ("Retry question")

```jsonc
// the only body (differs from DESIGN.md: the signed retryToken from the "unavailable" frame)
{"sessionId":"…","messageId":"…","retryToken":"…","requestId":"…"}
```

- `200` → the same object as the stream's `coach` frame with `status:"open"` and the same
  `messageId`. `409 coach_invalid|stale_token` (token not for this session/message, or an
  unknown session), `422 {"error":"no_question","reason":…}` (still no usable card),
  `429 {"error":"retry_limit"}` after 2 retries for one answer (or a quota), `503`
  (`coach_disabled` or a rail), `504 timeout` (20 s), `400` (no `retryToken`, or extra keys such
  as the old `question`/`answer`). A try refused before the call (a quota, a rail) does not count
  toward the 2. A crisis or safety question (or a crisis hand-off answer) is `422` without a call.
- One follow-up model call: billed against the dollar rails, uses no chat turn (works on the
  day's last turn). The answer is never touched; "Retry" for the answer stays the chat retry.
- Differs from DESIGN.md: `retryToken` replaces the `{question, answer}` body, so the question
  and answer come from the server's own record and the per-answer cap is bound to a message the
  server issued (a client can no longer invent message ids for unlimited follow-up calls). An
  `unavailable` frame on a sensitive turn is sent as `status:"none"` instead (no Retry).

## Model output grammar (server-internal)

Only the answer-first prompt asks for it (`lib/coach/prompt.js` `COACH_CARD_APPENDIX`):

```
<answer text>
<merc_asks>{"v":1,"kind":"single_choice","prompt":"…","choices":[…],"skill":{…}}</merc_asks>
```

`{"v":1,"kind":"none"}` = no card. `<merc_outcome>` is reserved for Pass 2 follow-ups and cut the
same way. Clients never see either.

## Not changed

The JSON (non-SSE) path keeps its fields; a `coach_v1` request on it also gets
`requestId`, `messageId` and `coach` (the same object as the frame). The widget, `/app`,
lessons, Basics, unit tests, the lesson player, Quiz me, certificates and `DELETE /api/session`
are unchanged (the delete also forgets the session's card-reply memory).

## Recorded transcript (both sides test it)

`tests/fixtures/spec-r2/wire/pass1-transcript.json` is a full student walk recorded from this
server (mock model, synthetic §5.6 fixtures): every request in the exact shape the iOS client
encodes and every frame/body the server sent back, server-minted ids and tokens normalized to
placeholders. `tests/specR2WireContract.test.js` fails when the server's frames drift from it
(re-record: `SPEC_R2_WIRE_RECORD=1 node --test tests/specR2WireContract.test.js`);
`NetworkingKit/Tests/CoachWireTranscriptTests.swift` decodes every frame and rebuilds every
request byte-for-byte in shape; `ChatFeature/Tests/CoachWireReplayTests.swift` drives a
`ChatViewModel` through it and checks it sends back exactly the ids, turns and tokens the server
minted. The Swift suites also pin `ChatRequest.tutoring`/`directive` values, the `CoachReply` keys
and text cap, the refusal codes (`COACH_REFUSAL_COPY`) and `COACH_RETRY_MAX` to the server source.

The iOS client stops offering "Retry question" after the server answered two tries for an answer
(`COACH_RETRY_MAX`); a try that never reached the server (offline) does not count.

## Request estimate (from the code, mock-measured only)

| Case | Model calls |
|---|---|
| Ordinary question with its card | 1 streamed call (answer + card; card block ≤ 220 extra output tokens) |
| Card ignored / "Move on" | 0 more |
| Two-reply coaching exchange | +2 counted chat calls |
| "Show steps" / "Explain simply" | 1 counted chat call |
| "Retry question" | 1 follow-up call (no turn) |

Time to first visible answer and card readiness have not been measured against a real model
(founder handoff).
