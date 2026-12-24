# Spec R2 wire contract: answer first + "Merc asks" (Pass 1), practice (Pass 2), study (Pass 3), launch (Pass 4)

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
    "submissionId": "…",              // client-minted per submission; reuse it on a network retry (a finished reply is sent again)
    "token": "…",                     // from the latest coach / coach_state frame for this card
    "choiceId": "a"                   // 'a'–'d' or 'unsure'; OR "text": "…" (≤ 500 chars), exactly one
  },
  "openCard": { "messageId": "…", "cardId": "…", "turn": 0, "token": "…" }  // R2 fixes: the card that is open while a chip or a new question is sent (never with "coach")
}
```

`requestId`, `tutoring` and `directive` with a value this server doesn't know are treated as
absent (never a 400), and so is a malformed or closed `openCard`. A malformed `coach` object is `400 {"error":"invalid_request"}`. The last
`messages` entry is still the visible user turn (the typed reply, or e.g. "I picked A) Increase").

## Routing (spec §5.1; `lib/coach/routing.js`)

| Request | Policy | Frames |
|---|---|---|
| no `coach_v1`, `COACH_ENABLED` off, widget (`club_v1`), a lesson (Deep dive or Basics), Debate, Discussion | `legacy` | today's |
| `coach_v1`, `tutoring` ≠ `answer_first` (incl. absent) | `guide_first` (today's Socratic path, guard + hold-back) | today's |
| `answer_first` + "help me solve it without the answer", "let me figure it out", "don't tell me the answer" (until a later direct request; a new photo, or a typed new problem such as "Differentiate sin(x²)", starts fresh) | `guide_first` | today's |
| `answer_first` + `directive`, or typed "just the answer" / "show the steps" / "explain that directly/simply" | `direct` (no card, no preference change) | answer-first, `coach.status:"none"` |
| `answer_first` + `openCard`, asking for the answer to the card's question ("what was the answer to your question?") | `direct` (no card): Merc answers it and the card closes | answer-first, `coach.status:"none"`, then `coach_state` for that card |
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
data: {"type":"coach_state", …}                                          (only after "coach", when this answer gave the `openCard` away)
data: {"type":"complete","reply":"…","sessionId":"…","mode":"socratic","streak":3,"lessonComplete":false,"requestId":"…","messageId":"…"}
data: [DONE]
```

- `answer_done` is sent the moment the answer ends, before it is saved and before the card is
  asked for (R2 fixes), so neither holds the composer. `: ping` lines keep the stream open while
  the card is written. Every `delta` precedes it. `messageId` is server-minted (16 random bytes, base64url, 22 chars).
- No tag, no JSON and no partial tag ever reaches a `delta`, `complete.reply` or the saved
  message: the cut stage (`lib/coach/cutStage.js`) holds a possible tag's first bytes across
  chunk boundaries. `complete.reply` is the answer alone (trailing blank line trimmed).
- Errors before `answer_done` are today's (`error` frame). After `answer_done` the answer is
  never taken back: whatever happens to the card call (cut off, refused, invalid twice, out of
  time, over a quota), the turn ends with `coach.status:"none","reason":"dropped"` and a normal
  `complete`; a client that leaves (Stop, backgrounded) stops the card call and gets nothing
  more, but the answer is saved.
- An answer has 20 s to its first sign of life (text, or thinking that streams) and 45 s in all
  (`lib/callConfig.js`). Past either with no text yet, the stream ends with the `timeout` error
  frame. With text on screen, that text is the answer: `answer_done`, `coach.status:"none"` (no
  card call), `complete`, and it is saved.

### `coach`

```jsonc
// a card
{"type":"coach","v":1,"requestId":"…","messageId":"…","status":"open",
 "card":{"cardId":"…","turn":0,"kind":"single_choice","prompt":"…",
         "choices":[{"id":"a","label":"Increase"},{"id":"b","label":"Stay the same"},{"id":"c","label":"Decrease"}],
         "itemType":"concept"},
 "skill":{"version":1,"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"…"} | null,
 "bankEligible":true,
 "token":"…"}
// no card on purpose (clarification, greeting, app question, safety, refusal, direct request, cut-off answer);
// a refusal or a comforting reply in ordinary prose counts (lib/coach/quiet.js)
{"type":"coach","v":1,"requestId":"…","messageId":"…","status":"none"}
// a card was asked for and none could be used: the answer is untouched, the client says nothing
{"type":"coach","v":1,"requestId":"…","messageId":"…","status":"none","reason":"dropped"}
```

- `status:"unavailable"` with a `retryToken` is no longer sent (R2 fixes); a client keeps
  decoding it for older servers.
- `kind`: a new card is always `single_choice` with 3 choices, in an order the server shuffles.
  Clients still read `two_interpretations` and `short_text` (no choices; typed reply). Choice ids are `a`…`d` in order. "I'm not sure" is
  never a choice: the client adds it and sends `choiceId:"unsure"`. No answer key is ever sent.
- `bankEligible` is true only on an `answer_first` card turn with a valid `skill`.
- The card is its own call after the answer (`lib/coach/cardCall.js`: `callConfig('card')`, a JSON
  schema, two tries). `lib/coach/cardValidators.js` checks it: question ≤ 160 characters, 3 or 4
  options ≤ 70 and about the same length, no false equation or comparison, numbers that follow from the
  question and the answer, an `answer_expression` whose value is the right option, and more (`RULES`);
  its `why` may not name another option as the answer or a ratio the balanced equation contradicts.
  The prompt asks for about 90 and 60, which fits a 393 pt phone. Formulas are plain Unicode
  (`lib/notation.js`). The card call also writes `why`, one sentence, sealed with the key. A `skill` that fails the privacy rules is dropped (`skill:null`) without
  failing the card; its `subject` is always one of the server's names (`lib/coach/subjects.js`).

### `coach_state` (after a card reply)

```jsonc
{"type":"coach_state","v":1,"requestId":"…",
 "messageId":"…",          // the card's SOURCE answer
 "replyMessageId":"…",     // this follow-up answer (same as this turn's answer_done.messageId); absent on help and on an openCard's close
 "cardId":"…","turn":1,"status":"open"|"explained"|"finished",
 "step":2,                                                    // on the frame that opens the second question
 "prompt":"…","kind":"single_choice"|"short_text","choices":[…],"itemType":"concept",   // the question now open, when it changed
 "pick":{"choiceId":"c","result":"correct"|"incorrect"|"unsure"},                       // every tap answered by code
 "resolution":{"by":"student"|"merc","outcome":"correct"|"explained","correctChoiceId":"b","correctLabel":"4 mol","why":"…",
               "checked":false,"firstTry":true,
               "first":{"correctChoiceId":"c","correctLabel":"…","why":"…"}},           // "first" only when step two was on screen
 "practiceOffer":null,"token":"…"}
```

- The SAME card moves on (`turn + 1`); a client never opens a second card from it. At most two
  questions, in code (`frames.MAX_STEPS`).
- `resolution` is only on `finished` / `explained`, for the question on screen then. It is absent when
  that question has no sealed right option and reason (an older card, a follow-up question without
  them, Merc was wrong, a refusal or a crisis hand-off). `by:"merc"`: help or an answer gave it away,
  or the student typed a request for the answer. `outcome` is `correct` only when the student's own
  reply was. `firstTry` is true only for a right tap at step 1 without help, on a card made since the
  server last started: what became of a card is only in memory, so after a restart a right tap still
  finishes the card, with `firstTry:false`.
- A refused reply or a crisis hand-off (988 / 741741 / a call to 988 or 911) answering a card reply
  closes the card: `status:"finished"`, `turn + 1`, on the stream and the JSON path.
- A card reply never touches the streak: `complete.streak` is read, not advanced. It earns no XP and
  no achievement (client rule).

### A tap (R2 fixes; `lib/coach/tap.js`, contract `docs/r2-fixes/CONTRACT-PASS2-3.md` section 1)

Answered by code from the sealed fields: no tutor-model call, no counted turn, no streak. It works
with the day's turns used up, over a budget and under the kill switch; only a restart refuses it. The
frames are a card reply's (`delta`, `answer_done`, `coach_state`, `complete`, `[DONE]`).

| Tap | Text | `coach_state` |
|---|---|---|
| right | the question's `why` | `finished`, `resolution`, `practiceOffer` |
| wrong at step 1 | one line from that option's sealed misconception ("Not quite: …") | `open`, `step:2` and the smaller question |
| "I'm not sure" at step 1 | one neutral line | the same; `pick.result` `unsure`, never a miss |
| wrong or not sure at step 2 | both questions' `why` | `explained`, `resolution`, `practiceOffer` |

- No text asks anything: the card holds the question.
- The smaller question is its own call (`card_step2`, dollars but no turn), made only after a miss at
  step 1. `answer_done` goes out before it, so the student can type meanwhile. When it can't be made
  (a failed check twice, a limit, the kill switch) the card is `explained` at once, and
  `complete.reply` is the feedback line plus the card's `why`: longer than the `delta` before it, so a
  client shows `complete.reply`.
- A tap is taken as soon as its feedback goes out. A student whose connection drops before `coach_state`
  sends the same choice again (the app's Retry, same or new `submissionId`) and gets the same reply: one
  `card_step2` call and one saved pair, however often. Another choice for that turn is `stale_turn`.
- A card sealed before `why` existed, and an open question without choices, keep the model path below.

### `POST /api/coach/help` (R2 fixes; `lib/coach/help.js`)

"Show steps", "Explain simply" and "Explain more" inside an open card. No user message, no saved bubble.

```jsonc
{"sessionId":"…","requestId":"…","coach":{"messageId":"…","cardId":"…","turn":0,"token":"…"},"kind":"show_steps"|"explain_simply"|"explain_more"}
→ 200 {"text":"…","checked":false,"resolved":true|false,"coach_state":{…}}
```

- One counted helper turn, one call (`card_help`, two tries). Code checks the text: plain notation, no
  false equation, no question at the end, no absolute claim, and whether it gives the open question
  away (`revealsOpenCard`; when in doubt it does).
- `resolved:true`: the card is closed (`explained`, `resolution.by:"merc"`) before the text goes out.
  Always for `show_steps`; for an explanation only when both tries gave it away. Else `coach_state` is
  the same open question at the same `turn` with a new token; a right tap after it has `firstTry:false`.
- Steps have to end at the right option (`endsAtKey`); after two tries that don't, the text is the
  card's `why`. A substance counts by its name and its formula ("O₂", "oxygen"), and on a "which one runs
  out first" card so does saying that the other one is left over.
- `show_steps` needs `itemType` `numeric` or `procedural` (and a sealed key and `why`), else
  `400 {"error":"not_for_this_card"}`.
- Errors `{error, message}`: `409 coach_invalid|stale_token|stale_turn|coach_closed`,
  `422 invalid_result` (nothing usable after two tries; the card stays open), `502 api_error`,
  `504 timeout`, `503` (`coach_disabled`, the crisis hand-off or a rail), `429`.
- The same `requestId` again within 10 minutes gets the same body, with no second call, also while the
  first is still running or after its connection dropped. A failed one is asked again.
- `openCard` on `POST /api/chat`, also for a card the student folded away and moved past: on a direct
  request the model is told the open question and not to answer it. A finished
  answer that gives it away closes it: `coach_state` (`explained`, `by:"merc"`) after `coach`; on the
  JSON path it is the field `openCard`.
- A typed request for the answer to that very question (`lib/coach/intent.js` `asksCardAnswer`) is
  answered: the model gets the question, its sealed right answer and `why`, and the finished answer
  always closes the card as above. "Your question", "that quiz" always count (unless Merc's last reply
  ended in another question); a bare "what's the answer?" only while the card's answer, or a reply to the
  card, is the last thing Merc said. Not on a chip, in a "Guide me first" thread or on a safety turn.

### Card reply refusals (no model call, no state change)

Streaming clients get one SSE frame `{"type":"error","code":…,"error":"<copy>","retryable":false}`
then `[DONE]`; JSON clients get `409` with the same `error`.

| code | when |
|---|---|
| `coach_invalid` | bad signature, another session's token, ids don't match the token, a `choiceId` not on the card |
| `stale_token` | the token is older than 7 days (a `retryToken`: older than 10 minutes, the life of its per-answer retry count; final review F4) |
| `stale_turn` | `turn` ≠ the token's turn, or that (card, turn) already took a reply (server memory, 7 days, gone at a restart) |
| `coach_closed` | the token's card is no longer open (`explained`/`finished`) |
| `duplicate_submission` | the same `submissionId` again while the first is still being answered (double tap), or when its finished reply is no longer kept |

A reply that never completed (refused at admission, failed, or cut off by a Stop or a dropped
connection before its `coach_state` went out) is forgotten by the dedupe memory, so the app's
Retry with the same `submissionId` is answered. A reply whose `coach_state` went out is finished, and
the server can't tell whether the phone got it. The same `submissionId` with the same choice or text
then gets it again for 10 minutes: the reply as one `delta`, then the same `answer_done`, `coach_state`
and `complete` with the new request's `requestId`. No model call, no turn, no saved message, and no limit
but the per-minute one stops it. Another choice under that id is `stale_turn`. The replies are only in memory
(`lib/coach/dedupe.js`, the newest 1,000), go with `DELETE /api/session` and are gone at a restart
(the token is then answered as new, without `firstTry`). A tap is taken earlier ("A tap" above). Text the
student read before a typed reply was cut off counts as help: no `firstTry` after it.

## Pass 2: where a typed reply goes (spec §5.4; `lib/coach/frames.js` `decideFollowup`)

A tap on a keyed card never gets here ("A tap" above). Decided in code; the model's follow-up ends with a `<merc_outcome>` block (cut like `<merc_asks>`,
never sent) that is read only where the server can't know the answer itself, and clamped.

| Reply | Server reading | `coach_state` |
|---|---|---|
| a tap on a card without a sealed key and `why` (older cards), "I'm not sure" on a typed question | in code when the key is there, else the follow-up's own | as below |
| a typed reply that is only "I don't know" / "idk" / "not sure" | `unsure` (a miss) | first reply: `open`, a clue and a smaller question; second: `explained` |
| any other typed reply | the follow-up's own assessment: `correct` / `partial` / `incorrect` / `unsure` / `unclear` | `correct` → `finished` + offer; the others → `open` on the first reply |
| the 2nd reply, whatever it is | – | closed: `explained` when the text explains (the note asks for it when the server saw the miss before the call), else `finished`; both with `practiceOffer` |
| typed "just show me the steps" / "explain simply" / "just the answer" | – | `explained` + `practiceOffer` |
| the student shows Merc's answer was wrong (follow-up assessment `merc_wrong`) | no miss | `finished`, `invalidated: true`, `practiceOffer: null` |
| a refusal or crisis hand-off | – | `finished`, `practiceOffer: null` (unchanged from Pass 1) |
| malformed outcome block | – | `finished`, `practiceOffer: null` (text kept) |
| to go on, but no usable question in the block and none at the end of the text | – | `explained` + `practiceOffer`, `resolution` from the sealed `why`, which also ends `complete.reply` (after the `delta`s when `answer_done` is already out) |
| no outcome block | – | `open`, `turn+1`, no new prompt (Pass 1 behavior) |

The frame is the one above, plus `"invalidated":true` when Merc was wrong. `practiceOffer` is only on
`finished` / `explained`, and only when the card had a skill.

- The text may not end in a question of its own while the card has the next one or is over: a closing
  question is held back while it streams (`lib/coach/closingQuestion.js`) and left out. It is kept in a
  safety reply and when it is the only next question.
- A typed reply is a counted chat turn.
- Still the SAME card; never a second card. A `<merc_asks>` block written on a follow-up is dropped.
- `open` without `prompt`: the same question continues as a typed reply (choices are no longer valid;
  `choiceId:"unsure"` always is). With `prompt`/`choices`: the next turn's question; a `choiceId` must be
  one of the NEW ids.
- `invalidated: true`: the client drops the card and anything derived from that answer: every practice
  item whose source is that message is invalidated on the device, attempted ones included, so a result
  earned by following Merc's faulty method drops out of every score (Pass 3 finisher). Nothing is counted
  against the student.
- Coaching never scores: no assessment is sent to the client, no attempt is recorded (spec §8).
- The card's keyed choice, its `why` and the misconception behind each wrong one are sealed (AES-256-GCM)
  inside the card token (`ks`), never in the frame of an open card. A card whose key isn't one of its choices is not used.
- Cost: a typed reply is one counted chat turn (+280 output tokens for the outcome block).

## Pass 2: practice

Every route: `503 {"error":"coach_disabled"}` while `COACH_ENABLED` is off (cancelling a job always
works); JSON bodies, `.strict()` (an unknown key is `400`). `items`, `jobs` (create), `grade` and
`feedback` count against the per-minute session limit (`429 rate_limited`).

Questions come from `POST /api/practice/jobs`, one ("Practice this", "Try one on your own") or a whole
set. `/api/practice/items` stays for older apps, replacements and an app that meets an older server; it
writes questions the same way.

### `POST /api/practice/jobs` (R2 fixes; `lib/practice/jobs.js`)

A set as a job that goes on without the student's connection. The session is in the `X-Session-Id`
header on all four routes (`400 invalid_session` without one); a job of another session, an unknown id
and an erased job are all `404 {"error":"job_not_found"}`.

The body is the `/api/practice/items` body (either form, below) without `sessionId`, with a required
`requestId`, and up to 10 questions instead of 5. "Practice this" on a card sends the frame's own
`skill`, and "Try one on your own" the `practiceOffer`'s:

```jsonc
{"requestId":"…","skill":{…coach.skill or practiceOffer.skill…},"count":1,"mode":"practice",
 "source":{"q":"the student's problem"},"basis":"source"}
```

```jsonc
202 {"jobId":"…","requested":1,"status":"running"}     // before any model call
```

- The same `requestId` in the same session is the same job (with the status it has now), whatever the
  limits say by then. Refusals before a job exists are the ones of `/api/practice/items`: a crisis typed
  as a topic, "im 11 years old" as one (`503 under_13`, `docs/r2-fixes/CONTRACT-PASS2-3.md` section 3), the daily limit, the kill switch, the spend cap. The in-flight caps don't refuse a job; its
  calls wait for room.
- One job is one counted helper turn, taken by the first call that answers.

`GET /api/practice/jobs/:id`:

```jsonc
200 {"jobId":"…","status":"running"|"done"|"failed"|"cancelled","requested":5,
     "items":[{…the item below…,"index":0,"planIndex":0}, …],   // in order; planIndex with a plan only
     "short":false,                                              // true once ended with fewer than asked
     "error":null|{"code":"…","message":"…"},                    // failed only
     "crisis":true}                                              // only when the model handed off: show the crisis resources
```

`error.code`: `invalid_result`, `cannot_generate`, `timeout`, `api_error`, `crisis`, `daily_limit`,
`coach_disabled`, `service_disabled`, `spend_cap` (its message names the day or the month, as the `503` does).

`GET /api/practice/jobs/:id/events` (SSE):

```
data: {"type":"snapshot", …the GET body…}              (first, on every connection)
data: {"type":"item","index":1,"item":{…}}             (as each is ready, in any order)
data: {"type":"checking","index":1}                    (an audit of question 1 started; always after that question)
data: {"type":"checking_done","index":1}               (it is over)
data: {"type":"heartbeat"}                             (every 10 s while it runs)
data: {"type":"done", …the GET body…}                  (last)
data: [DONE]
```

`checking` is the only time "Merc is checking his work..." may be shown: a model call that writes the
question's explanation from the computed values is running and code will audit it. It is never sent for
a question code can't check. An app that connects while one runs gets it after the snapshot. A stream that
ends without `checking_done` ends it too, as `done` does.

A stream that ends without `done` (a deploy, a lost connection, an erase) says nothing about the job:
read it again, and connect again while it is `running`. Closing the stream never stops the job.

`POST /api/practice/jobs/:id/cancel` → `{"status":"cancelled"}`: the calls in flight are aborted, and
questions already made stay readable. A job that had already ended answers with the status it ended in.

- A question never waits for its explanation. A checked one (below) is sent with the computed steps sealed
  in its token; the audited explanation is written behind it, kept in the job's row and used by `grade` and
  `feedback` as soon as it is there. So a job can stay `running` for up to 12 s after its last question:
  every item in `items` can be answered already.
- Question 1 is written alone and sent; then the rest, two at a time (three in a set of more than five).
  A question that fails twice is left out (`short: true`, still `done`); `failed` means there is none.
- The job ends at the latest 120 s after its creation, with what it has. A restart or a deploy does not
  end it: the next process picks it up.
- Kept on the server (`practice_jobs`): sealed item tokens and sealed explanations, for 24 h; the request (it can hold the
  student's own problem) only while the job runs. `DELETE /api/session` stops the job and removes the row.
- Reads, streams and cancels have their own limit per address (`PRACTICE_JOBS_IP_PER_MIN`, default 300).

### `POST /api/practice/items` (one fresh item from a skill)

```jsonc
{"sessionId":"…",
 "skill":{"version":1,"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"…"}, // subject 1–120; topic, skill ≤ 120 (may be ""); objective ≤ 300
 "mode":"practice"|"test",          // default practice; decides the sealed origin
 "count":1,                         // 1–5 (a 10-question test = two calls)
 "avoid":["earlier stem", …],       // optional, ≤ 5 × 300 chars: never repeated
 "source":{"q":"the student's problem"}, // optional, ≤ 600 ("Practice this"): never reused
 "level":"intro"|"standard"|"challenge", // optional
 "requestId":"…"}                   // optional
```

```jsonc
200 {"items":[{"itemToken":"s1.…","itemId":"…","origin":"practice"|"test","responseType":"single_choice"|"numeric",
               "question":"…","choices":[{"id":"a","label":"…"}, …],   // single_choice: 3–4, shuffled server-side, ids a.. in order
               "unit":"mol H₂O",                                       // numeric with a unit: shown beside the answer field
               "skill":{…},"genVersion":1}],
     "short":false, "requested":1, "repaired":false}
```

- No chat history is read: works on a brand-new session (the session row is created like any model
  route's), no "chat too short" path, no minimum transcript.
- The grading key, the explanation and the hint are sealed in `itemToken` (AES-256-GCM, HKDF from the
  coach secret, purpose `practice-item`, bound to the session, valid 30 days). Nothing in the response
  shows the answer.
- Validation in code (`lib/practice/item.js`): strict shape; 3–4 distinct choices with exactly one key, no
  positional options; numeric `value` a JSON number (never an expression), a readable unit, tolerance
  capped at 5 %; the explanation states the keyed answer; the stem doesn't state its own answer; not the
  source problem or an `avoid` stem (not even reordered words), nor another question of the set.
- **Checked questions** (R2 fixes; `lib/practice/checked.js`, `lib/practice/audit`): when the question is one of
  four kinds (limiting reactant, mole conversion, linear equation, percent), the model also writes the
  problem in a form code reads. Code ties it to the question, computes the answer, and refuses the item when
  its key differs in value or unit, or another option is right too (`audit_key`: asked for again; the second
  try goes out only if code computed it, else `audit_unproven`). A fair rounding of the computed value stays
  the key, a price is graded to the cent. When code can't tell (`unaudited_unit`, `_rounding`, `_option`, or
  the question asks for something else than the spec, `_target`; `_none` when the spec is missing), the item
  goes out as "not checked". Then a second small call
  (`practice_explain`, 12 s for both tries, no turn) writes the explanation from the computed values, and code
  checks what each number is used for. Refused twice or late, the computed steps are the explanation. On
  this route that happens before the reply, inside the 45 s; as a job, behind the question.
- Every text a student reads is in the notation of `lib/notation.js` (`H₂O`, `x²`, `→`).
- Every question is its own call (`lib/practice/author.js`, `practice_item` in `lib/callConfig.js`: a small
  model, a JSON schema, 30 s for both tries), all started together, each with its own brief written by
  code (`lib/practice/briefs.js`). A question that fails gets ONE silent second try that is told why.
  Then the valid subset (`short: true`) or `422 {"error":"invalid_result","retryable":true}`. The model
  may answer `cannot_generate` → `422 {"error":"cannot_generate"}`. Never a made-up item.
- The item's `skill.subject` is the name on the subject list ("Calculus" → "Math"); the model is given
  the subject as the student named it.
- Cost: one call per question, one counted helper turn for the request (`gate kind helper`); the other
  calls and the second tries are follow-ups (dollar rails, no turn). Crisis text in the skill or
  source → the helpers' `503 {"error":"crisis"}`. `504 timeout`, `502 api_error`, quota refusals as
  every helper route.
- Deadline: `ITEMS_TOTAL_MS` (45 s) for the request. A slow or failed question never takes the others
  away. `504 timeout` only when nothing valid came back and a call ran out of time; a bug is a `502`.
  A student who leaves (the response closes) stops every call at once. The app waits 55 s for this
  route on its own URLSession (`APIEnvironment.longRequestTimeout`, idle and whole-request limits
  55 s / 110 s) and shows the 504's own copy.

### `POST /api/practice/grade` (deterministic, no model call)

```jsonc
{"sessionId":"…","submissions":[{"itemToken":"…","submissionId":"<uuid>","response":{"choiceId":"b"}|{"text":"6 mol"},
                                  "hintsSeen":false,"revealed":false}]}   // 1–10 submissions; text ≤ 40
```

The body may be 170 KB here (ten item tokens of up to 16,000 characters); every other JSON route takes 32 KB.

```jsonc
200 {"results":[
  {"submissionId":"…","itemId":"…","origin":"practice","status":"graded","correct":true|false,
   "reason":"wrong_choice"|"wrong_unit"|"sign"|"power_of_ten"|"close"|"off",      // misses only: a factual comparison
   "solution":{"choiceId":"a","label":"…","text":"…"} | {"value":6,"unit":"mol H₂O","text":"6 mol H₂O"},
   "explanation":"…", "checked":true|false, "steps":["…", …]?,                     // steps with checked:true only
   "eligible":true|false, "firstAttempt":true|false, "duplicate":true?},
  {"submissionId":"…","itemId":"…","origin":"…","status":"unclear","reason":"unparseable"|"expression"|"ambiguous"|"empty"|"bad_choice"|"wrong_kind"|"unit_unclear"|"formula_unclear"|"percent_form",
   "message":"…","eligible":false},                                              // not graded, not a miss, nothing about the key
  {"submissionId":"…","status":"invalid","error":"item_invalid"|"item_stale","message":"…","eligible":false}
]}
```

- `checked: true` means that code computed the answer, and that the explanation passed its audit or is the
  computed steps themselves. `steps` are those steps, plain lines. Everything else, and a missing field, is
  "AI-written, not checked". The explanation is the one the job wrote when it can be read (at most 1.5 s of
  waiting), else the token's computed steps: any instance can grade, after a restart and without the job.
- Single choice by id. Numbers (`lib/practice/numeric.js`): integers, decimals, `1,000`, fractions `3/4`,
  `1 1/2`, `1.2e-3`, `1.2×10^-3`, `1.2×10⁻³`, a leading `x =`; units with SI-prefix conversion within a
  dimension (g/kg/mg, L/mL, m/cm/km, s/min/h, mol/mmol, …), compounds read by composition (`g/mol`,
  `kJ/mol`, `meters/second`, `N/kg` = m/s²) and temperatures with their offsets (373.15 K = 100 °C); a
  bare number is read in the item's unit (shown beside the field). Only a unit read in a different KNOWN
  dimension, or a different chemical formula ("6 mol O2" for mol H₂O), is `wrong_unit` (a miss).
  Everything grading can't validate is `unclear` (not graded, not counted, decided before the value is
  looked at so it tells nothing about the key): a unit it can't read or compare ("6 people" for
  students, "100 degrees" for °C, a formula with no amount unit "6 H2O") → `unit_unclear`; a formula one
  look-alike away ("H20", "HO" for H₂O) or a substance it can't map ("mol oxygen") → `formula_unclear`;
  a bare fraction for a percent key ("0.25" for 25 %) → `percent_form`; a second number or a hedge
  ("4 or 5", "6 maybe", "-6 sin(3x^2)") → `ambiguous`; `2+3`, `sqrt(4)` → `expression` (never
  evaluated). A unitless key accepts a percent ("25%" = 0.25) and nothing else after the number.
- **Independent eligibility is decided here**: `eligible = origin ∈ {practice, test}` (the SEALED origin)
  `&& !hintsSeen && !revealed &&` first graded submission for the item `&&` no feedback was given on it
  before its grade. A "Merc asks" reply never reaches this route (it is a chat turn): it can't be
  counted. A retry of a graded item is `firstAttempt:false, eligible:false` (assisted practice).
- The same `submissionId` again returns the first result with `duplicate: true` (never counted twice).
  Server memory is 24 h in process (`lib/practice/memory.js`); the device's first-graded-submission
  rule (Pass 3) is the source of truth across restarts.

### `POST /api/practice/feedback` (after a graded miss)

```jsonc
// opening (automatic after a miss): no token
{"sessionId":"…","itemToken":"…","response":{"text":"60"},"turn":0}
// a reply to its question
{"sessionId":"…","itemToken":"…","response":{"text":"60"},"turn":0,"token":"…","choiceId":"a"|"unsure" | "text":"…"}
// "See the worked explanation" (any time after the miss; no model call)
{"sessionId":"…","itemToken":"…","response":{"text":"60"},"turn":0,"explain":true}
```

```jsonc
200 {"status":"open","verdict":"…","question":"…","kind":"single_choice"|"short_text","choices":[…],
     "workedExplanation":null,"checked":false,"turn":0,"token":"…"}
200 {"status":"finished"|"explained","verdict":"…"|null,"question":null,"choices":[],
     "workedExplanation":"…"|null,"checked":true|false,"steps":["…", …]?,"turn":1,"token":null,"invalidated":true?}
```

- After grading only. A `test` item needs its grade in server memory: until then every request is
  `409 not_submitted`, whatever the response (checked before anything else, so right and wrong answers
  can't be told apart). A `practice` item without a remembered grade is marked assisted on ANY feedback
  request, before the response is checked (it can no longer be an independent result, so a 422-vs-200
  probe gains nothing). Then the `response` must be a graded miss (`422 not_graded`,
  `422 nothing_to_coach`).
- One Socratic question about the first supported error (the grade's `reason` is passed in: a unit,
  sign or power-of-ten slip is called a slip). The verdict and question are checked not to state the
  solution; if they do, or the JSON is unusable, the route answers `explained` with the sealed worked
  explanation instead (never an invented grade).
- `checked` and `steps` are about `workedExplanation` and mean what they mean on a grade; without one
  `checked` is false. The verdict and the question are always AI-written.
- On a checked item a verdict is replaced by a fixed line when it uses a number for something it isn't, names a
  false limiting reactant, says "too large" of an answer that isn't, or says anything about the method (add,
  always, ratio, equation, …), which code can't check. What passes has no such claim; it is still AI-written,
  not proven. A body with `checked: true` never carries the model's verdict (`verdict: null`). A question with a
  false number or claim gives the worked explanation instead. A reply in plain words is only refused for an amount that is wrong. `merc_wrong` can't
  overrule a computed key: the exchange closes with the worked explanation, not `invalidated`.
- Same limits as a card: 3 replies, 2 misses in a row, or a typed "show me the steps" → `explained` with
  the sealed worked explanation (no call). Keyed choice taps are assessed in code; `merc_wrong` →
  `finished` + `invalidated: true` (exclude the item from scores, offer a replacement, spec §7).
- One reply per turn: the same reply again returns the same body; a different one is `409 stale_turn`;
  the same reply while the first is still being answered is `409 in_flight` (never a second counted turn
  or model call). Openings are counted before any await, so concurrent openings can't pass the cap.
- A typed reply that is a crisis → the helpers' `503 {"error":"crisis"}`; any other safety matter the
  chat's own reading catches (`homeworkGuard.safetyTurn`: a disclosure, personal details, an age under 13,
  a safety topic) → `200 {"status":"finished","verdict":"<a plain line pointing to Ask or a trusted adult>"}`
  with no grade, no coaching and no model call. A model reply in plain words (not JSON) is shown as the
  `verdict` of a `finished` close; broken JSON gets `explained` with the sealed worked explanation.
- A keyed tap that is right on the 3rd reply is confirmed (`finished`), not forced into the explanation;
  a limit first reached in the model's own assessment closes `explained` with the sealed explanation.
  `409 coach_invalid` (foreign/garbled token, a choice not on the question), `409 coach_closed`.
- Cost: the opening is a follow-up call (dollar rails, no turn), at most 2 per item (`429 feedback_limit`);
  each student reply is a counted helper turn; `explain` costs nothing.

### `POST /api/report` (practice, card)

`context.surface` accepts `"practice"` and `context.itemId` (≤ 64, the server-minted id). The device
excludes a reported item from scores and offers a replacement.

R2 fixes Pass 3: `context.surface` also accepts `"card"`, with `context.cardId` (8 to 64, the id on the `coach` frame).
`content` is the card's text as the student saw it.

## Pass 3: study (Quick review, Build a test, Choose a topic)

Everything here is additive: a Pass 2 request gets the Pass 2 response.

### `POST /api/practice/items` with a `plan` (several skills, one request)

```jsonc
{"sessionId":"…",
 "plan":[                                     // instead of "skill" (exactly one of the two)
   {"skill":{"version":1,"subject":"Chemistry",…},"count":3,"avoid":["earlier stem", …],"level":"standard"},
   {"skill":{…},"count":1},
   {"skill":{…},"count":1}],                  // 1–5 entries; counts 1–5 each, ≤ 5 in total; no skill twice
 "mode":"practice"|"test",
 "basis":"saved",                             // optional, see below
 "requestId":"…"}
```

```jsonc
200 {"items":[{…the Pass 2 item…, "planIndex":0}, …],   // grouped in plan order; each item's "skill" is its entry's
     "short":false, "requested":5, "repaired":false,
     "plan":[{"requested":3,"returned":3},{"requested":1,"returned":1},{"requested":1,"returned":1}],
     "basis":"saved"}                                      // only when the request had one
```

- One call per question, one counted helper turn for the plan. Every item is validated exactly as in
  Pass 2 and is never a near copy of another item in the response; a question that fails is asked for
  once more, alone. A skill that still has nothing is reported honestly (`short: true`, its
  `returned: 0`); a plan with nothing valid is `422 invalid_result` / `cannot_generate` as in Pass 2.
  Never a made-up item.
- With `plan`, the top-level `count`, `avoid`, `level` and `source` are refused (`400`): they live in
  the entries; "Practice this" (`source`) stays a one-skill request.
- A 10-question test is one job, or two plan requests of 5 here (the second's entries carry the first's stems in
  `avoid`); a 20-question test is not offered (four counted turns out of a 60-turn day; spec §7 "Offer 20 only if … comfortably support it").
- Grading, eligibility, feedback and reports are unchanged: a plan item is an ordinary sealed item.

### `basis` (both forms; optional)

`saved` (the study bank's own evidence) | `topic` (typed in "Choose a topic") | `starter` (the starter
list) | `source` ("Practice this" on an answer). Echoed as `basis` so the app can label a topic-only set
"Topic practice". For `topic` and `starter` the practice author is told nothing is known about the
student (no targeting of weaknesses it has no evidence for, spec §7). It never changes grading or
eligibility.

### No official-exam claims

A course name in the skill ("AP Chemistry") only sets the level. The author policy forbids
claiming official, released or past exam content, naming an exam board, "this will be on the test"
and predicted scores, and the validator drops any item that does (`lib/practice/item.js`
`examClaim`, reason `claim`, then the second try). Every rule needs exam context (an exam's name, an exam
board, or "official / released / retired"), so ordinary content passes: a regression's "predicted score",
an expected value's "expected score", a die's "you will get a 3", "a previous test of the battery" (Pass 3
finisher). Starter topics: `docs/spec-r2/starter-topics.json`
mirrors the app's `StarterTopics.swift` (a test keeps them equal) and every one of them produces a
gradeable item on a session with no history (mock).

### The `skill` on a `coach` frame (what the device may save)

`lib/coach/card.js` `parseSkill` now also (spec §6):
- drops the skill (`skill: null`, `bankEligible: false`; the card itself still opens) when any field
  holds personal or school details: an email, a phone number, a teacher named in a class context
  ("homework for Mr. Rivera", "Ms. Okafor's quiz", "our teacher, Ms. Lane"), "my / our school",
  "class period 3", "homeroom", "my teacher / class / worksheet / homework", or a named school outside a
  history / civics / literature skill ("Chemistry at Lincoln High School"). Content keeps its people and
  places: "Dr. Jekyll and Mr. Hyde", "feelings for Mr. Darcy", "the Little Rock Nine at Central High
  School" (Pass 3 finisher);
- removes a LEADING unit / topic / module / lesson / chapter label, a trailing "Unit 4", or one in
  parentheses ("Unit 4: Stoichiometry" → "Stoichiometry", "Stoichiometry (AP Topic 4.5)" →
  "Stoichiometry"; the repository has no validated course mapping, so none is kept or invented). Numbers
  inside the content stay ("Section 8 of Article I", "the green light in Chapter 9"). A field left empty
  drops the skill;
- replaces an objective that copies a run of six or more words of the student's question with the
  skill's own name (a reusable objective, not a worksheet line).

An ordinary skill is byte-for-byte what Pass 1/2 sent. The same cleaned skill is what the card token
carries, so `coach_state.practiceOffer.skill` is cleaned too.

### Deletion (spec §6, §9)

The server keeps no study record: the bank, attempts and sessions live on the device. Its practice
state is the in-process memory (graded items, submission results, feedback turns; 24 h) and the
`practice_jobs` rows (sealed questions; 24 h), which an erase stops and removes.
`DELETE /api/session` forgets it, and a grade or feedback request already in flight when the delete
ran can no longer write any of it back (`lib/practice/memory.js` `guard`: writes from a request that
started before the delete are dropped; the student still gets that request's answer). Item, card and
feedback tokens stay stateless and bound to the session id. The delete also removes the session's chat
messages, photos and usage rows; only a cost total per day, with no id, stays. Without a delete they are
kept 30 days, until the reply is finished (at most 1 hour), and 400 days.

### Client reading of Pass 3 (iOS; integrator)

- Quick review, Build a test, Choose a topic and starter topics use the `plan` form: the session's
  slots are grouped by skill in order of first appearance (one entry per skill, its slot count), at
  most five per call; a 10-question test is two calls. Each entry's `avoid` is the study bank's five
  newest cached stems on that skill (`StudyBankData.recentStems`, newest first). `basis` is `saved`
  for reviews and tests, `topic` for a typed topic, `starter` for a starter. "Practice this" and the
  one-skill practice sheet keep the Pass 2 body exactly. A `400` before anything loaded (an older
  server) falls back to one Pass 2 request per skill.
- Items are filed by `planIndex` into the session's slots in plan order; an item with no usable
  `planIndex` is dropped (a one-entry plan takes untagged items, as the server does), and so is an
  item whose question this session already showed OR that is already cached on that skill in the
  bank: `avoid` carries only five stems, so an older question (maybe coached or explained) can come
  back from the model, and spec §8 counts only a meaningfully different new problem. A dropped item
  makes the session shorter, said honestly; nothing is invented.
- A `coach` frame's `skill` or `bankEligible` of the wrong type loses only the save (no skill, not
  eligible), never the card; a mistyped `short` reads as absent, never as a lost item set.
  The device saves an answer's skill only when `bankEligible` is `true` AND the skill decodes with a
  non-empty subject (`skill: null` from the privacy rules above saves nothing).

**Pass 3 transcript.** `tests/fixtures/spec-r2/wire/pass3-transcript.json` (recorded by
`tests/specR2Pass3WireContract.test.js`, same placeholders as Pass 2) walks: chemistry and calculus
answers whose cards carry a savable skill; an answer whose model-written skill names a teacher
(`skill: null`, the card opens); a Quick review over the two saved skills in ONE plan call (3 · 2);
a correct first answer, a miss and its automatic targeted question; "Retry missed skills" (a new
question, earlier stems in `avoid`); a 10-question test as two plan calls, answers graded in one request
on submission (a blank question not sent), a missed question opened in review; "Choose a topic"
typed with no history; a starter topic. Each plan step's `client.order` is the app's slot order of
the questions it shows. `NetworkingKit/Tests/PracticePlanWireTranscriptTests.swift` decodes every
body and frame and rebuilds every plan, grade and feedback request with the client's encoders;
`StudyFeature/Tests/StudyWireReplayTests.swift` drives a `ChatViewModel` saving into a SwiftData
bank on disk, a relaunch, then `StudyLauncher` / `StudySessionModel` over the real `APIClient`
answered from the recording, and fails on any request or slot order that differs.
`tests/fixtures/spec-r2/wire/pass3-decoding-cases.json` (`NetworkingKit/Tests/
PracticePlanDecodingFixtureTests.swift`) holds the client decoding cases: plan responses (new, old
Pass 2 format for one and several entries, malformed `planIndex`, bad items among good ones,
duplicates, leaked keys, unknown fields) and the `coach` frame's study-bank payload.

## `POST /api/coach/retry` ("Retry question")

Kept for preview builds that still hold a `retryToken` from an `unavailable` frame; no frame carries
one now. It makes the same card call as a chat answer.

```jsonc
// the only body (differs from DESIGN.md: the signed retryToken from the "unavailable" frame)
{"sessionId":"…","messageId":"…","retryToken":"…","requestId":"…"}
```

- `200` → the same object as the stream's `coach` frame with `status:"open"` and the same
  `messageId`. `409 coach_invalid|stale_token` (token not for this session/message, or an
  unknown session), `422 {"error":"no_question","reason":"none"|"dropped"}` (still no usable card),
  `429 {"error":"retry_limit"}` after 2 retries for one answer (or a quota), `503`
  (`coach_disabled` or a rail), `504 timeout` (15 s for both tries), `400` (no `retryToken`, or extra keys such
  as the old `question`/`answer`). A try refused before the call (a quota, a rail) does not count
  toward the 2. A crisis or safety question (or a crisis hand-off answer) is `422` without a call.
- One card call (at most two tries): billed against the dollar rails, uses no chat turn (works on the
  day's last turn). The answer is never touched; "Retry" for the answer stays the chat retry.
- Differs from DESIGN.md: `retryToken` replaces the `{question, answer}` body, so the question
  and answer come from the server's own record and the per-answer cap is bound to a message the
  server issued (a client can no longer invent message ids for unlimited follow-up calls).

## Answers with no card call (R2 fixes; `lib/coach/frames.js` `noCardReason`)

`status:"none"` without a call: a turn that wants no card (`not_asked`), a safety turn or a refusal
(`safety`), an answer cut off at max_tokens (`cut_off`), and an answer whose last line is a question
(`model`: a second question would be one too many). The reason is a metric label, not on the frame.

## Safety turns (R2 fixes Pass 3; `lib/safetyField.js`, `lib/underThirteen.js`)

For a client with `safety_v1`, one frame before `coach` and `complete`, on every kind of chat turn:
`{"type":"safety","v":1,"kind":"crisis"|"under_13"|"refused"}`, with `"under13":true` beside a crisis when both apply.
`complete` (and the JSON reply) repeats the kind as `"safety"`. No frame: nothing special. When `crisisSignal` reads the
student's message as a crisis, the same `crisis` frame also comes first, before any text (Stop then leaves the resources card);
the one at the end counts.

- The model opens each reply with `<merc_safety>{"v":1,"kind":"none"}</merc_safety>`; only `safety_v1` clients' prompts ask
  for it, and it is cut from every client's stream, reply and saved message.
- `crisis`: `crisisSignal` on the message, or the field, or (no field) a reply with both hotlines that is neither a refusal nor
  a news answer, or a refusal by the API on a self-harm topic. A hotline missing from the reply is added.
- A safety turn has no card, no streak day, no lesson event and no progress; `lessonComplete` is false.
- `under_13` by `saysUnder13`, for every client and before anything else but the rate limit: a fixed reply, no model call, no
  session row, message, usage row or streak; an attached photo is deleted. An earlier such message in the thread keeps the
  thread closed. By the model's field: that turn's two messages are not kept, but the call was made.

## Model output grammar (server-internal)

An answer is text only: no prompt asks for a `<merc_asks>` block any more, and one that appears anyway
is cut and ignored. A card reply's follow-up ends with (Pass 2, the note in the dynamic block asks for it):

```
<merc_outcome>{"v":1,"assessment":"correct|partial|incorrect|unsure|unclear|merc_wrong","outcome":"continue|finish|explain","prompt":"…","choices":[…],"key":"a","why":"…","answer_expression":"4 / 2","answer_unit":"mol"}</merc_outcome>
```

Choices are sent only when the whole question passes the card rules: a key among them, a usable `why`, and
arithmetic for a number. Otherwise the question goes out alone (`short_text`) if it makes sense that way,
or not at all. Clients never see the key, the `why` or the arithmetic.

## Not changed

The JSON (non-SSE) path keeps its fields; a `coach_v1` request on it also gets
`requestId`, `messageId` and `coach` (the same object as the frame), and `openCard` (above). The widget, `/app`,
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

**Pass 2 transcript.** `tests/fixtures/spec-r2/wire/pass2-transcript.json` (recorded by
`tests/specR2Pass2WireContract.test.js`, same placeholders plus `{{itok:N}}` item tokens and
`{{iid:N}}` item ids) walks a wrong tap → smaller question → right tap → "Try one on your own" →
unclear / correct / network-retry duplicate grades → "Try another" (`avoid`) → a power-of-ten miss →
the targeted question, a reply, a stale reply (409), "I'm not sure" at the miss limit (explained, no
call) → a practice report → calculus "Practice this" → "Merc was wrong" → `cannot_generate` and
`invalid_result`. `NetworkingKit/Tests/PracticeWireTranscriptTests.swift` decodes every body and
frame and rebuilds every request with the client's own encoders;
`ChatFeature/Tests/PracticeWireReplayTests.swift` drives a `ChatViewModel` and a
`PracticeSessionModel` over the real `APIClient` (HTTP answered from the recording) and fails on any
request that differs from the recorded one. `tests/fixtures/spec-r2/wire/pass2-decoding-cases.json`
holds the client decoding cases (old and new formats, unknown fields, malformed metadata;
`NetworkingKit/Tests/PracticeDecodingFixtureTests.swift`).

Client reading of Pass 2 (iOS): a `coach_state` whose `kind`, `practiceOffer` or `invalidated` has
the wrong type loses only that field; one malformed practice item or grade result is dropped on its
own; a result whose `status` is neither `graded` nor absent is never read as a grade. The items
route's 422 body is read: `cannot_generate` shows the server's copy without Retry,
`invalid_result` offers Retry. Every other practice refusal keeps the shared status mapping.

The iOS client stops offering "Retry question" after the server answered two tries for an answer
(`COACH_RETRY_MAX`); a try that never reached the server (offline) does not count.

**Cards transcript (R2 fixes).** `tests/fixtures/spec-r2/wire/cards-transcript.json` (recorded by
`tests/specR2CardWireContract.test.js`): right at step 1; wrong, then right; not sure, then wrong; help
that leaves the card open, and help that resolves it; a directive that gives an open card away.
`ChatFeature/Tests/CardsWireReplayTests.swift` drives a `ChatViewModel` over the real `APIClient`
through every step and fails on any request that differs from the recorded one, except that this app
sends no `submissionId` with help or `openCard` (optional in `lib/schemas.js`). It also sends one tap
again after the stream ends before `coach_state`: the same submission, the same frames.

## `GET /api/health` (R2 fixes)

Outside production it also says which database it is on: `"store":"sqlite"|"postgres"`. A deployed
server (`NODE_ENV=production`, or any Railway environment) sends the body it always did.

## Request estimate (from the code; pinned by `tests/specR2RequestCount.test.js`, mock only)

Counted on the real server with `ANTHROPIC_MOCK=1`: a model call is one line in the mock's capture
file; a counted turn is a usage row with `answered = 1` (one of the session's 60 daily chat turns,
which helper routes share). A follow-up call spends dollars (the session's $0.75 day, the network's
and the global budget) but no turn. These are request counts, not dollars and not latency.

| Case | Model calls | Counted turns | Pinned by the test |
|---|---|---|---|
| Ordinary question (typed or photo) with its card | 1 streamed call (the answer) + 1 card call, or 2 when the first card is rejected | 1 | yes (typed) |
| Card ignored, "Move on", or left open while idle | 0 more (nothing is generated while a card waits) | 0 | yes |
| A new question while a card is open | 2 (its answer and its own card) | 1 | yes |
| Two taps (wrong → smaller question → right) | +1 (the smaller question; ≤ 1 second try) | 0 | yes |
| A right first tap, or any tap at step two | 0 | 0 | yes; `tests/coachTapHelp.test.js` |
| A typed reply to the card | +1 | +1 | from the code |
| Help inside a card | 1 helper call + ≤ 1 second try | 1 | `tests/coachTapHelp.test.js` |
| "Show steps" / "Explain simply" / typed "just the answer" | 1 | 1 | yes ("Show steps") |
| "Retry question" (older preview builds) | 1 card call (≤ 2 tries), at most 2 taps per answer | 0 | yes |
| "Practice this" / "Try one on your own" (one fresh item, by job or `/items`) | 1 helper call + ≤ 1 second try (follow-up); a question code can check: + 1 call for its explanation, ≤ 1 second try | 1 | yes; as a job, second try included, in `tests/cardToPracticeJob.test.js` |
| Grading any number of items | 0 | 0 | yes (1 and 5) |
| A practice miss: its automatic targeted question | 1 follow-up call (≤ 2 openings per item) | 0 | yes |
| A student reply to that question | 1 helper call | 1 | yes |
| "See the worked explanation" (practice) | 0 | 0 | yes |
| Five-question Quick review (Pass 3 `plan`, or a job) | 5 helper calls (one per question) + ≤ 5 second tries, and 1 more (≤ 2) for each question code can check | 1 | yes (3/1/1); a job in `tests/practiceJobsServer.test.js` |
| The same review against an older server (Pass 2 form, one request per skill) | up to 5 + ≤ 5 second tries | up to 5 | from the code |
| 10-question test, one job | 10 helper calls + ≤ 10 second tries (+ explanations, as above) | 1 | from the code |
| 10-question test, two `plan` requests to `/items` | 10 helper calls + ≤ 10 second tries (+ explanations, as above) | 2 | `tests/practicePlanServer.test.js` |
| Replacement for a reported question (Pass 2 single-skill form) | 1 helper call + ≤ 1 second try | 1 | from the code (= "Practice this") |

**The 30-second chemistry demo** (spec §1: photo → answer + card → a wrong tap → the hint → the right
tap → "Try one on your own" → one graded attempt): 5 model calls, 2 counted turns (1 chat, 1 helper; the card,
the smaller question and the checked explanation use none), plus the photo upload (1 photo of the day's allowance, no model
call). **Ignoring the card** and asking the next question: 2 calls and 1 turn per question. Both
paths are pinned end to end by `tests/specR2Pass4WireContract.test.js` (`counts` in
`tests/fixtures/spec-r2/wire/pass4-transcript.json`; see "Pass 4 transcript" below). Guide me first, Debate, Discussion, lessons, Basics: unchanged (1 call per
turn; a held-back homework turn on Guide me first may add today's answer-guard rewrite call).

Not counted here: the photo upload (`POST /api/images`, no model call) and the prompt cache's
effect on cost. No dollar figure is claimed: pricing for the configured model is not verified in
this repository.

## Pass 4: launch (measurement, config, copy)

### `GET /api/coach/config` — unchanged

Still `{"enabled":…,"version":1,"practice":{"maxItems":10}}`. Onboarding and first-run copy live in
the app (spec §4 copy is static and must work offline and before the config fetch); the server
sends no UI copy. Adding keys would re-record the Pass 1 transcript for no client benefit (Pass 3
P3S4).

### Metrics (`GET /metrics`, admin only; no text, no ids, no subjects)

| Series | Labels | Meaning |
|---|---|---|
| `coach_card_total` | `status` open \| none; `reason` (open: `none`; none: `not_asked` \| `safety` \| `cut_off` \| `model` \| `dropped`) | one per answer-first answer's own `coach` frame (stream and JSON paths) |
| `coach_reply_total` | `status` open \| finished \| explained \| invalidated | one per card reply answered (`coach_state`) |
| `coach_tap_total` | `step` 1 \| 2; `result` correct \| incorrect \| unsure | one per tap answered by code ("I'm not sure" apart from a wrong pick) |
| `coach_step_two_total` | `status` shown \| dropped | after a miss at step 1: the smaller question, or none could be made |
| `coach_resolved_total` | `by` student \| merc; `outcome` correct \| explained | one per `resolution` sent |
| `coach_help_total` | `kind`; `status` open \| resolved \| failed | one per help request that reached the model |
| `coach_retry_total` | `status` open \| none \| dropped | one per "Retry question" that reached the model |
| `coach_card_ready_seconds` (histogram) | `status` as `coach_card_total` | server time from receiving the turn to writing its `coach` frame |
| `practice_total` | `route` items \| jobs \| grade \| feedback, `status` (listed in `lib/metrics.js`) | practice outcomes; for `route="jobs"` one per job when it ends: `ok` \| `short` \| `cancelled` \| `crisis`, or why it has no question; for `route="grade"` the status is `graded` \| `unclear` \| `invalid`, never right or wrong (spec §10, final review) |

**Differs from Passes 1–3:** `coach_card_total` used to count every coaching frame, so a card
reply's `coach_state{open}` and a successful "Retry question" were counted as cards that opened
(`reason:"retry"`), and a `none` had no reason. Card coverage (spec §10) is now
`open / (open + none{reason="dropped" | "model" | "cut_off"})`: `not_asked` is a turn that wanted no card
(direct request, greeting, app question, safety turn) and `safety` a refusal or crisis hand-off.
The time to the first visible answer is the usage ledger's existing `first_token_ms` (admin stats
`ttft`; an answer-first turn has `held_back = 0`). Both are server-side times (no device network).
Prometheus counters reset on each deploy (one replica): read them as rates over a window.

### Latency measurement (founder, real key; not run on this branch)

`scripts/measure-coach-latency.mjs` sends the same synthetic questions as answer-first and Guide-me-
first turns to a LOCAL server, alternating the order per run, each on a fresh session, and reports
p50/p90 of: time to the first visible answer text, `answer_done`, the `coach` frame (card ready), the
gap between answer and card, and `complete`, plus card statuses. It refuses a non-local base and sends
nothing without `--yes`. Exact commands are in its header and in `docs/spec-r2/launch/measurement.md`.
`tests/measureCoachLatency.test.js` runs it against the mock only (those timings are not measurements).

### Pass 4 transcript and config cases (integrator; both sides test them)

`tests/specR2Pass4WireContract.test.js` records `tests/fixtures/spec-r2/wire/pass4-transcript.json`
(re-record with `SPEC_R2_WIRE_RECORD=1`): the config probe with coaching on and off (two servers),
then the spec §13 demo in the app's exact request shapes (`POST /api/images` without `fileName`, as
the chat attaches photos; the photo turn's `/api/chat` with `imageId`; a wrong tap; the right tap;
"Try one on your own"; one grade) and the ignore path (a card never touched; 400 ms idle with no
model call; the next question with the history and no `coach` field, answered with its own card).
It also records `counts` (model calls, counted turns and photo uploads per path: demo 4 / 2 / 1,
ignore 4 / 2 / 0) and `metrics` (the `/metrics` deltas over both paths: `coach_card_total{open}` 3,
`coach_reply_total{open}` 1 and `{finished}` 1, nothing else).
`ios/Packages/ChatFeature/Tests/DemoWireReplayTests.swift` replays it through the REAL `APIClient`
(upload, SSE chat and parser, practice), a `ChatViewModel`, a `PracticeSessionModel` and the local
pilot recorder, failing on any request that differs from the recorded one, and checks the device's
counts against `metrics`: `card_displayed` = `coach_card_total{open}` + `coach_retry_total{open}`
(a card fetched by "Retry question" is recorded with `retried=yes` and counted by the server only in
`coach_retry_total`; none on this walk), `eligible_answer` =
open + `none{reason="dropped"}` + `none{reason="model"}` (here 0; only `dropped` is on the wire, so the
device cannot count the other, see `launch/pilot-plan.md` §3), `exchange_finished` =
`coach_reply_total{finished|explained|invalidated}` (a "Merc was wrong" close is
`coach_state{finished, invalidated:true}` on the wire, filed by the server under `invalidated` and
recorded on the device with `invalidated=yes`; none on this walk). Device-only cases (a retry, a
"Merc was wrong" close) are pinned by `ChatFeature/Tests/CoachTelemetryTests.swift`.

`tests/fixtures/spec-r2/wire/pass4-config-cases.json`: 17 `GET /api/coach/config` bodies (the real
on/off bodies, an old body without `version`, unknown fields, a future version, a malformed
`version`/`practice`/`enabled`, a missing `enabled`, a non-object, a captive-portal page, 404, 429,
500, a bare 503) and what the app does with each (`decodes`, then `refresh`: on, off, or keep the last
known value). `ios/Packages/AppFeature/Tests/CoachConfigFixtureTests.swift` serves each through the
real `APIClient` into `CoachFlag.refresh` from a fresh install and from a cached on/off, then into
the first run's landing (`OnboardingFlow.exit`: Ask only when on). **Client change (integrator):**
`CoachConfig` now drops a mistyped `version` on its own instead of failing the whole body, so a
rollback (`enabled:false`) can't be lost to a bad extra field; only a missing or mistyped `enabled`
keeps the last known value, and only a 404 (no route) turns coaching off without a body.
