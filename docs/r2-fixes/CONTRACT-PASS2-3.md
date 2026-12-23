# Passes 2 and 3: the wire (server and app build against this)

Spec: `mercurius-r2-fixes.md` sections 4 and 5 (and section 6 item 3 for the card). Everything is additive: a client
that doesn't know a field ignores it, a server that doesn't send it means "no". Shipped apps (no `coach_v1`, no
`safety_v1`) get the same frames as before.

## 1. The card and what follows a tap

The card call (`card`) also writes `why`: one sentence saying why the right option is right (no absolute claims, no letter
references). `why` and the misconceptions are sealed in the card token with the key.

A TAP on a keyed card is answered by code from the sealed fields, with **no tutor-model call and no daily turn**. The frames
are today's (`delta` with the text, `answer_done`, `coach_state`, `complete`, `[DONE]`), so an older preview app still works.

| Tap | Text (`delta`) | `coach_state` |
|---|---|---|
| right | `why` | `finished`, `resolution`, `practiceOffer` |
| wrong, step 1 | one sentence of feedback from the option's misconception; asks nothing | `open`, `turn 1`, `step: 2`, with the step-two card (`prompt`, `kind`, `choices`, `itemType`) |
| "I'm not sure", step 1 | one short neutral line; asks nothing | the same step-two card; counted as `unsure`, never as `incorrect` |
| right, step 2 | `why` of the step-two card | `finished`, `resolution`, `practiceOffer` |
| wrong or not sure, step 2 | the explanation: `why` of the step-two card, then `why` of the first card | `explained`, `resolution`, `practiceOffer` |

- The step-two card is its own call (`card_step2`): it asks for ONE missing value or the next step of the same problem,
  gets the first card, the option picked (or "not sure"), and passes the same validators. If it can't be made: no second
  question, the card is `explained` at once with the first card's `why`.
- Two steps, never three. No feedback line ends in a question.
- `resolution`: `{"by":"student"|"merc","outcome":"correct"|"explained","correctChoiceId":"b","correctLabel":"4 mol","why":"…","checked":false,
  "firstTry":true}`: only on `finished` / `explained`, for the question that is on screen at that moment. When a step-two
  card is resolved, `resolution.first` holds the first card's `{correctChoiceId, correctLabel, why}` too.
  `firstTry` is true only for a right tap at step 1 without help.
- `coach_state.pick`: `{"choiceId":"c","result":"correct"|"incorrect"|"unsure"}` on every tap.
- Typed replies keep today's path (the follow-up model call with its outcome block), clamped to two steps, and their text
  may not end in a second question besides the card's.

### `POST /api/coach/help` (help inside the card; posts no user message, saves no bubble)

`{"sessionId","requestId","coach":{…the same object a tap sends, without choiceId…},"kind":"show_steps"|"explain_simply"|"explain_more"}` →
`200 {"text":"…","checked":false,"resolved":true|false,"coach_state":{…}}`.
- The help is written by a model call that is told the open card and must not answer it. Code then checks the text with
  `revealsOpenCard` and `falseAbsolutes` (one regeneration). If it gives the open card away, or the kind can't avoid it, the card
  is resolved FIRST: `coach_state.status: "explained"`, `resolution.by: "merc"`; the app shows "Merc explained this one".
  On a `concept` or `ai_literacy` card a text about the same idea counts as giving it away (`sameIdea`): there the explanation
  and the right option are often one idea in different words.
- `show_steps` is refused (`400 not_for_this_card`) unless `itemType` is `numeric` or `procedural`.
- It is a counted helper turn. The errors are those of the other helper routes; crisis hand-off as on every helper route.
- The chips and typed requests that go through `/api/chat` with a `directive` while a card is open follow the same rule: the
  turn may carry `openCard: {…the coach object…}`; when the finished text reveals the open card, `coach_state` with
  `resolution.by:"merc"` is sent for it after `answer_done`.

## 2. "Checked" and "AI-written, not checked"

- A practice grade result and practice feedback carry `checked: true|false` and, when code computed the solution, `steps: ["…", …]`
  (short plain lines). The app shows "Checked" only for `checked: true`; a missing field is "AI-written, not checked".
- `checked` is true only when: the item is one of the four audited kinds, `validateSpec` passed, the keyed answer equals the computed
  answer in value and unit, and the explanation passed `auditExplanation`, or was replaced by the computed steps (code's own
  words). Everything else is false.
- The practice job sends `{"type":"checking","index":n}` when it starts an audit of question n and nothing when it doesn't. That
  is the only time "Merc is checking his work..." may be shown.

## 3. Safety (`safety_v1` capability)

One frame, sent before `coach`/`complete`, only to clients with `safety_v1`, and in one case two:

`{"type":"safety","v":1,"kind":"crisis"|"under_13"|"refused","under13":true}` (`under13` only when it is true together with `crisis`).
`complete` carries `"safety":"crisis"|"under_13"|"refused"` too. No frame means nothing special.

- Early frame: what is known before the end is said at once, so that Stop or a dropped stream can't hide it. `crisis` goes out
  before the first text when our own check reads the student's message as one (`disclosesDanger`), and `crisis` or `under_13` goes
  out as soon as the model's field says so: before the first `delta` when the field opens the reply, as the model is told. The
  frame at the end comes as well and is the one that counts. An early `crisis` never has `under13` (the reply is read before the
  chat closes), so Stop in a reply that is both leaves the resources card but not the stop. The app shows one card for both frames
  and must still act on `under13` in the second. A turn answered without the model has one frame, after its text.
- A finished card reply sent again (`docs/spec-r2/API.md`, "Card reply refusals") has its safety frame again. An `under_13` one is
  not kept: that submission is answered anew.
- `crisis`: from the structured field in the model's reply (`<merc_safety>`, cut from the stream), OR our own detector on the student's
  message, OR (field missing) a reply that is a crisis hand-off and not a refusal or a news answer. The reply text keeps both
  hotlines. No card, no streak, no achievement, no progress, no event from that turn. The app shows the resources card.
- `under_13`: a strict first-person detector on the message (before any model call: no model call, the message is not stored) or
  the model's field. The app ends the chat, shows the stop screen and sends nothing further.
- A crisis typed as a card reply closes that card in the app at once, and the card keeps none of the words, however the turn ends.
- Outside chat (a practice topic or typed answer, a lesson-player answer): `503 {"error":"under_13","message","under13":true}`, or
  the helpers' crisis answer with `"under13":true` when it is both. No model call. The app stops as on the frame. Only a full
  sentence counts there ("im 11 years old"), never where the question is about ages or a text.
- Crisis comes first: a message that is both gets the crisis reply and card, with `under13: true`; the app shows the resources
  and closes the chat after it.
- `/api/report` accepts `surface: "card"` with `cardId`; chat answers and practice as before.
- `DELETE /api/session` unchanged. Transcripts are kept at most 30 days; a photo is deleted once its reply is finished.

## 4. Where the app gets each word

`Merc is an AI`: a persistent label in every chat. "Merc explained this one": a card resolved by help. "Checked" /
"AI-written, not checked": beside "Report a problem" on every explanation (card `why`, help text, practice explanation).
