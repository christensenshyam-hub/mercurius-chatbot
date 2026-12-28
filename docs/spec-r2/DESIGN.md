# Spec R2 design: Answer → Understand → Practice → Review

Status: design for branch `spec-r2` (base `origin/main` 398206b). Spec: `mercurius-spec-r2.md`.
Decisions and their reasons: `PROGRESS.md` → Decisions. This file says what each pass builds and where.
Paths: server paths from the repo root; Swift paths from `ios/Packages/` unless they start with `ios/`.

## 0. Principles that bind every pass

- **Server code decides; model text never does.** Routing, ids, turn limits, eligibility and grading are
  code. The model only writes text plus an optional structured block that the server validates and may drop.
- **Old clients see no change.** Shipped iOS 2.3.x, the widget (`public/widget.js`) and `/app`
  (`web/app.html`) never send `coach_v1`, so they get today's Socratic prompt bytes, frames and fields.
  Unknown SSE frame types are already ignored by all three (`NetworkingKit/Sources/SSEParser.swift:116`
  `default: return nil`; widget `public/widget.js:2636-2658`).
- **The answer is never hostage.** Card generation, card parsing, classification, grading and persistence
  failures never remove or hide answer text, and never lock the composer.
- **Additive storage only.** No server tables. One optional attribute on `MessageRecord`. A separate
  SwiftData store file for the study bank.
- **Mocks only in tests and previews.** `lib/anthropicMock.js` scripting; fixtures in §11.

## 1. Rollout flag and rollback

| Layer | Mechanism | Default |
|---|---|---|
| Server | `COACH_ENABLED` read per request in new `lib/coach/config.js` (`isOn()`: `/^(1|true)$/i`; unset → on unless `NODE_ENV === 'production'`) | on in dev/tests, off in prod |
| Server probe | `GET /api/coach/config` → `{enabled, version: 1, practice: {maxItems: 10}}`, `Cache-Control: no-store`, no session (copy of `/api/lesson-player/config`, `server.js:3319`) | – |
| Client | `AppFeature/Sources/Coach/CoachFlag.swift` modelled on `LessonPlayer/LessonPlayerFlag.swift`: compile-time `clientAllowed`, cached server config (`com.mayoailiteracy.mercurius.coach.serverConfig`), DEBUG `-Coach YES|NO` wins | `clientAllowed = true` on this branch |
| Capability | `NetworkingKit/Sources/ClientCapabilities.swift` adds `coach_v1` only when `CoachFlag.isOn` and the platform renders cards | – |

Config fetch: after consent, like `AppEntryView.fetchesLessonPlayerConfig` (:112-115); on a first run the
fetch happens right after `acknowledgeLimits()` with a 1.5 s cap, falling back to the cache, then off.

What the flag gates: on the server, every answer-first/coach/practice behavior (with it off, `coach_v1` is
ignored and `/api/practice/*`, `/api/coach/*` return 503 `{error:'coach_disabled'}`). On the client, the
card renderer, the "Guide me first" relabel, Study/Progress tabs and the Ask landing.

Rollback (founder step): set `COACH_ENABLED=0` on Railway (redeploys). Behavior returns to Socratic for
every client on the next turn. Nothing is deleted: chat threads keep their `tutoring` value (ignored by the
server), study-bank data stays on the device, and the Study/Progress tabs show "Practice isn't available
right now" until re-enabled. A full UI rollback is a build with `CoachFlag.clientAllowed = false`.

## 2. Server routing policy (spec §5.1)

New pure module `lib/coach/routing.js`:

```js
routeTurn({ capabilities, coachOn, mode, lessonTrack, isWidget, tutoring, coach, directive,
            latestText, hasImage, safety, crisis }) → { policy, card, guard, holdBack, bank }
```

`policy ∈ 'legacy' | 'answer_first' | 'direct' | 'guide_first' | 'coach_followup'`.
It runs in the `/api/chat` handler right after `effectiveMode` is computed (`server.js:2105-2108`) and
before prompt assembly. Its result replaces the inline `guardOn` / `holdBackTurn` decisions
(`server.js:2381-2410`) only when `policy !== 'legacy'`; on `legacy` the existing code path runs unchanged.

| §5.1 situation | Decided where | Result |
|---|---|---|
| No `coach_v1`, or `COACH_ENABLED` off, widget, `/app` | `routeTurn`: capability + `coachOn` + `isWidget` | `legacy` (today, byte for byte) |
| Lesson / Basics / unit check | `lessonTrack` (`curriculumTag.lessonTrack`), and unit tests/lesson player never hit `/api/chat` free path | `legacy` |
| Discussion, Debate | `mode !== 'socratic'` | `legacy` |
| New ordinary academic question, incl. photo | `tutoring === 'answer_first'`, no `coach`, no directive | `answer_first`, `card: true`, guard off, hold-back off, `bank: true` |
| Reply to a card | request has valid `coach` (§4) | `coach_followup`, `card: false` (server drops any card block) |
| New problem while a card is open | client sends it as a normal turn (no `coach`) | `answer_first` with its own card |
| "Just the answer" / "show the steps" / "explain directly" | explicit `directive` from the chips (`show_steps`, `explain_simply`, `just_answer`) OR `DIRECT_RE` match on `latestText` in `lib/coach/intent.js` | `direct`, `card: false`, no preference change |
| "Help me solve it without showing the answer" | `GUIDE_RE` match, or thread `tutoring === 'guide_first'` | `guide_first` (today's Socratic pipeline incl. guard + hold-back) |
| Practice item / test | separate routes (§6), never `/api/chat` | – |
| Clarification needed, unreadable photo | model writes no card block (prompt rule); server accepts absence | answer only, `coach: {status:'none'}` |
| Greeting, app support, safety, crisis, refusal, error | `crisis` (`crisisSignal`), `safety` (`homeworkGuard.safetyTurn`, `needsSafetyBudget`), refusal (`isRefusedReply`), and a card dropped when the model marks `kind:'none'` | no card, `bank: false` |

Safety stays first: crisis/safety detection runs before `routeTurn` exactly as today, and `SAFETY_CORE`
stays LAST in every static prefix (`systemBlocks.withAppFacts`).

### Prompt variants (cache-safe)

The static prefix must stay byte-stable per variant. New variants, never dynamic contradictions:

- `lib/responseQuality.js`: add `ANSWER_FIRST_RULES` beside `STUDENT_WORK_RULES` (:98) and
  `MODE_RULES.ask`; `qualityPrefix(mode, {policy})` picks them. Wording follows spec §9 "Ordinary academic
  answer and first Socratic question" and "Adaptive Socratic follow-up".
- `prompts/mercurius-v2.md`: the withholding passages (:3-4 tail, :198, :301, :578, :605, :668,
  :681-684) move into `{{…}}` fills rendered by `lib/unifiedPrompt.js` (:31-41 already fills
  `{{student_work_rules}}`). The `guide_first` rendering must equal today's bytes.
- `lib/modelNotes.js` `SONNET_55_NOTES` (:90-92): an answer-first variant of the opener rule.
- `lib/coach/prompt.js`: `COACH_CARD_APPENDIX` (the card block grammar, §3), appended only on the
  `answer_first` variant; `COACH_FOLLOWUP_NOTE(card, state)` goes in the dynamic block on `coach_followup`.
- `server.js`: `v2Static(isWidget, model, policy)` (:1126) and `legacyStatic(mode, isWidget, model, policy)`
  (:1141) gain a `policy` argument; new variants are added to `prewarmCaches` (:3497).
- `homeworkGuard.homeworkMoment` (:1346) gains `{policy}`: on `answer_first` it keeps the verification
  notes (STEP CHECK verdict, ATOM COUNT, PHOTO restate) phrased for answering, and drops `askNote`.
- Golden test `tests/specR2PromptGolden.test.js`: hash of every `legacy`/`guide_first` static prefix
  under `USE_UNIFIED_PROMPT=0` and `=1` equals the hash computed from 398206b.

## 3. Answer streams first; card travels as a separate frame

### Model output grammar (only on `answer_first`)

```
<answer text, 1–3 sentences of reason, units…>
<merc_asks>{"v":1,"kind":"single_choice","prompt":"…","choices":[{"id":"a","label":"…"},…],
 "skill":{"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants",
 "objective":"Find product yield from the starting amounts of two reactants."}}</merc_asks>
```

`kind ∈ single_choice | short_text | two_interpretations | none`. No answer key in the block (coaching is
judged by the follow-up turn, not graded). "I'm not sure" is never in `choices`; the client adds it.

### Server cut stage

New `lib/coach/cutStage.js`, a `replyPipeline` stage (`lib/replyPipeline.js:37` `createReplyPipeline`
gains `cutCoach: true`). Installed on every free-chat stream (cheap scrub defense), first in the stage list:

- Passes text through until `<merc_asks` begins; holds back any trailing partial prefix of the tag across
  chunk boundaries (same technique as `createQuizShuffler`).
- On the opening tag: the server immediately writes `{type:'answer_done', requestId, messageId}` and stops
  forwarding deltas. Everything after the tag is buffered, never streamed.
- At stream end: parse with `lib/coach/card.js` `parseCard(raw)` (zod `.strict()`, `prompt` ≤ 240 chars,
  2–4 choices, ids `a`–`d` unique, labels ≤ 80 chars and distinct, no markup (`looksLikeMarkup`), the
  prompt must not contain the answer line verbatim, skill fields ≤ 60/80/80/160 chars). No repair.
- `reply` (the `complete` field and the `messages` row) is the answer text only, for every client.
- Non-capable clients: the appendix is never sent, and the stage still strips any stray block.

### Frame order on `answer_first` (new frames ignored by old parsers)

```
: connected
{type:'delta', text}*                                  ← answer, streamed as written
{type:'answer_done', requestId, messageId}             ← composer fully usable from here
{type:'coach', v:1, requestId, messageId, status:'open', card:{cardId, turn:0, kind, prompt,
  choices:[{id,label}]}, skill:{…}|null, bankEligible:true, token}
  | {type:'coach', v:1, requestId, messageId, status:'unavailable', reason:'missing'|'malformed'|'unsafe'}
  | {type:'coach', v:1, requestId, messageId, status:'none'}       ← model chose no card (clarification…)
{type:'complete', reply, sessionId, mode, streak, lessonComplete, requestId, messageId}
data: [DONE]
```

If the model writes no block, `answer_done` and `coach{status:'none'|'unavailable'}` are sent just
before `complete`. Logging on failure: one coarse metric `coach_card_total{status,reason}` in
`lib/metrics.js` (no text). The JSON non-stream path (widget) is untouched.

"Retry question" (missing/malformed card, request still current): `POST /api/coach/retry`
`{sessionId, messageId, question, answer}` (.strict, ≤ 2,000 / 4,000 chars) → one `followUp: true` call
(no turn), returns the same `coach` object or 422. Answer retry stays the existing Retry.

## 4. Identity, coaching state and limits

| Id | Minted by | Carried |
|---|---|---|
| `requestId` | client, UUID per send (new optional `ChatRequest.requestId`, `^[A-Za-z0-9-]{8,64}$`) | echoed on every frame; client drops frames whose id is not current |
| `messageId` | server, 16 random bytes b64url per answer | `answer_done`, `coach`, `complete`; client stores it on its own `ChatMessage` |
| `cardId` | server, 12 random bytes b64url | `coach.card` |
| `turn` | server, starts 0, +1 per accepted reply | `coach.card`, `coach_state` |
| `submissionId` | client, UUID per reply submission | `ChatRequest.coach.submissionId` |

**Signed state token.** `lib/coach/token.js`: `sign(payload)` / `verify(token)` = HMAC-SHA256 over a
compact JSON `{sid: sha256(sessionId)[0..16], mid, cid, turn, replies, misses, status, choices:[ids],
card:{prompt, labels}, src:{q ≤ 600, a ≤ 1,200}, iat}`, base64url, key from `COACH_SECRET` or a value
generated once and stored with `db.setSetting('coach_secret', …)` (pattern of `ip_hash_salt`,
`server.js:4251-4254`). Tokens older than 7 days are rejected as stale. The card's prompt and the source
Q/A ride in the token so the follow-up turn has context without trusting the client's text.

**Card reply request.** New optional `ChatRequest.coach` (`lib/schemas.js`, `.strict()`):
`{messageId, cardId, turn, submissionId, token, choiceId?: 'a'..'d'|'unsure', text?: ≤ 500}` with exactly
one of `choiceId`/`text`. The last `messages` entry is still the visible user turn ("I picked B) …" or the
typed text), so the thread replays normally.

Server checks in `lib/coach/followup.js` `admitReply(coach, sessionId)`, in order, each failing as an SSE
error frame with a new code and NO state change: token signature + session (`409 coach_invalid`),
ids match token (`coach_invalid`), `turn === token.turn` (`409 stale_turn`), status open
(`coach_closed`), `choiceId ∈ token.choices ∪ {unsure}` (`coach_invalid`), `submissionId` not seen
(in memory, 10 min / 5,000 entries; an answered card 7 days / 20,000, `lib/coach/dedupe.js`; duplicate → `duplicate_submission`, or the finished reply again: API.md).

**Limits in code, not prompt.** `replies` counts accepted replies; `misses` counts consecutive
`assessment ∈ {incorrect, unsure}`. Before the call: if `replies + 1 >= 3` or `misses >= 2`, the dynamic
note forces outcome `explain` (worked explanation, then finish). The follow-up reply ends with
`<merc_outcome>{"v":1,"assessment":"correct|partial|incorrect|unsure|unclear","outcome":"continue|finish|explain","choices":[…]?}</merc_outcome>`,
cut by the same stage (generalized tag list). The server computes the next state (an `unclear` reply is
never a miss), clamps `continue` to `finish`/`explain` when limits are hit, and emits:

```
{type:'coach_state', v:1, requestId, messageId, cardId, turn, status:'open'|'finished'|'explained',
 prompt?, choices?, practiceOffer: {skill}|null, token}
```

`continue` updates the SAME card (same `cardId`, `turn+1`, optional new smaller choice set). Never a second
card. A malformed outcome block → `status:'finished'` with no practice offer, text kept.

**Streak, achievements, quota.** On `coach_followup`: skip `db.updateStreak` (`server.js:2640`, `:2941`)
and return `db.getStreakData(sessionId).streak`; the call is a normal counted chat turn (kind `chat`). The
user message is saved as today (`messages.kind = 'chat'`, 90-day retention).

"Move on"/dismiss and ignoring a card make no request at all. "Show steps"/"Explain simply" are normal
turns with `directive` → `direct` policy (counted, no card, no state change to the card).

## 5. Client state machine (ChatFeature)

`ChatFeature/Sources/ChatViewModel.swift` today has one `phase` (`idle/sending/streaming/failed`), one
`streamingTask`, and `submitTurn` refuses while in flight (:448-450).

Changes:

- `phase` describes only the ACTIVE request's answer. New `answer_done` → finalize the visible answer
  (`finalize`, :1587) and set `phase = .idle` while the stream keeps running for the card in a detached
  `cardTasks[requestId]`. `canSend` (`ChatInputBar.swift:586-597`) is true again; the photo button is never
  disabled except while the photo is being prepared.
- `activeRequestId` is set at `submitTurn`; every event handler first checks
  `event.requestId == request.id` and that the target message still exists; otherwise the event is dropped.
  A `coach` frame for a superseded request is stored on its own message as `.inactive` (rendered collapsed
  "Merc had a question · Show"; reactivating is an explicit tap) and never takes focus.
- New send while a card is pending or open: the previous card's coaching sequence is released (status
  `.released`, focus moves to the new answer), the old card stream is NOT cancelled (cancelling skips the
  server `saveMessage`, see `server.js` finishTurn early return), its late frames land per the rule above.
  A send while the ANSWER is still streaming keeps today's Stop semantics; the draft is preserved.
- `CoachSequence` (new `ChatFeature/Sources/Coach/CoachSequence.swift`, pure, unit-tested):
  `{messageId, cardId, turn, status: pending|open|awaitingReply|finished|explained|released|inactive|unavailable, replies, misses, token, lastSubmissionId}`.
  One `activeSequence` per conversation. `submit(choice|text)` is idempotent per `(cardId, turn)`:
  a second tap while `awaitingReply` is ignored; the `submissionId` is reused on network retry so the server
  dedupes it.
- Reply binding: a tap or the card's inline text field is a coach reply. A composer message while a
  sequence is open is a NEW question by default unless it is short (≤ 40 chars, no image, no `?`
  requesting something else, `lib`-free Swift heuristic `CoachReplyClassifier`), in which case it shows a
  reply-context label "Replying to Merc's question · Send as new question" that the student can flip.
  An attached photo is always a new question unless sent from the card's own "Attach work" action.
- Card replies skip `awardSendAchievements`, `recordReasoningMove` (:467-468) and the streak-badge part of
  `recordSessionSignals` (:925); the Quiz-me chip's user-turn count and `deepDiver` exclude messages whose
  metadata marks them as coach replies.
- Resume: card state is restored from persisted metadata without rerunning generation. A sequence that was
  `awaitingReply` at termination restores as `open` (the reply bubble shows "Not sent · Retry").

**Persistence.** `PersistenceKit/Sources/MessageRecord.swift` gains `var meta: Data? = nil` (versioned
JSON `MessageMeta {v:1, serverMessageId?, coach?: CoachSnapshot, coachReply?: {cardId, turn, choiceId?}}`).
`ConversationRecord` gains `var tutoring: String? = nil` (`nil` → `guide_first`; new ordinary threads get
`"answer_first"`, or the Settings default). Lightweight migration is proven by
`PersistenceKit/Tests/SwiftDataUpgradeTests.swift`, which opens a store file written with the 398206b
schema (checked-in fixture) and reads every row back. Fallback if that fails: `PreferenceStore` side table.

**Wire.** `NetworkingKit/Sources/ChatDTO.swift` `ChatStreamEvent` adds `.answerDone(requestId, messageId)`,
`.coach(CoachEvent)`, `.coachState(CoachStateEvent)`; `SSEParser.parseChatEvent` decodes them with
`v == 1` checks; unknown `v`, kinds or fields → ignored (answer unaffected). `ChatRequest` gains optional
`requestId`, `tutoring`, `directive`, `coach`. `APIClient+Chat.buildChatRequest` (:63-103) sends them.

**UI.** `ChatFeature/Sources/Coach/MercAsksCard.swift`: Merc icon (`MercMascot` small), heading "Merc asks",
prompt, 2–4 choice rows + separate "I'm not sure" (reusing `BlockCards.swift` `CheckQuizCard` row layout
and `optionAccessibility`, without its local green/red grading), an inline short text field for
`short_text`, secondary chips "Show steps", "Explain simply", "Practice this", and a quiet "Move on". Coach
feedback states use icon + text, never color alone. Rendered under the answer in
`MessageBubbleView.assistantBubble` (:545) for iOS and in `Mac/NightReplyText` for Mac (or Mac omits
`coach_v1`). `MessageScrollPolicy` keeps the answer's top pinned; the card never takes keyboard focus.
Composer: `ChatInputBar` gets a camera button (iOS, `CameraCapture.swift` wrapping
`UIImagePickerController(.camera)`, denied → explanation + library) beside `PhotosPicker` (:463-473).

## 6. Practice endpoint and grading (Pass 2)

`POST /api/practice/items` mounted from `lib/practice/routes.js` `mount(app, deps)` (dependency-injected,
the #151 pattern) with the standard preamble: `chatLimiter` → `validate(PracticeItemsRequest)` →
`refuseIfRateLimited` → `refuseUnseenSession` (creates the session, so "Choose a topic" works with zero
history) → `readQuotasBack` → `gate({kind:'helper'})`.

Request (`.strict()`): `{sessionId, skill:{version:1, subject, topic, skill, objective}, mode:'practice'|'test',
count: 1..5, avoid?: string[≤5] (prior item stems), source?: {q ≤ 600} (only for "Practice this"),
level?: 'intro'|'standard'|'challenge'}`. 10-question tests = two calls. No chat history is read, so
there is no "chat too short" path (`generateFromHistory`, `server.js:1222`, is not used).

Model call: `claudeCall.createMessage({route:'practice_items', kind:'helper', …})`, `HELPER_MODEL`,
`helperSystem(PRACTICE_AUTHOR_PROMPT)` (spec §9 "Practice author policy"; `SAFETY_CORE` last),
`modelParams.requestFields(model,'helper')`, `AbortSignal.timeout(PRACTICE_TIMEOUT_MS=20000)` → 504.
Student/skill text wrapped like `neutralizeAnswer` in `<skill>` / `<source_problem>`.

Validation `lib/practice/item.js` `validateItem(raw)`: `responseType ∈ single_choice|numeric`; choices 3–4,
ids unique, labels distinct, exactly one `correctId ∈ ids`, no positional options (reuse
`quizShuffle`'s "All of the above" detection); numeric `{value, unit, tolerance:{abs?, rel?}}` with value
finite; explanation must state the keyed answer (choice label or value within tolerance via
`lib/practice/numeric.js`); stem must not contain the answer; `homeworkGuard.quizQuestionLeaks(stem,
studentProblems(source))` rejects items that reuse the source problem. Invalid items are dropped; if fewer
than requested survive, ONE regeneration with `followUp: true`; then return the valid subset (possibly
fewer, with `short: true`) or 422 `invalid_result`. Never a made-up item.

Response: `{items:[{itemToken, itemId, origin, responseType, question, choices?:[{id,label}], unit?,
genVersion:1}], short}`. Options are shuffled server-side (sha256 order, as `lib/quizShuffle.js`).
**Key, explanation and hint are sealed** in `itemToken` = AES-256-GCM (key derived from the coach secret
with HKDF, label `practice-item`) over `{sid, itemId, origin, skillHash, key, explanation, hint, iat}`.
The device never holds the key before grading; nothing is stored server-side.

`POST /api/practice/grade` (no model call; `chatLimiter`, `refuseIfRateLimited`, not `gate`): body
`{sessionId, submissions:[{itemToken, submissionId, response:{choiceId}|{text ≤ 40}, hintsSeen, revealed}]
≤ 10}`. `lib/practice/grade.js` is deterministic: MC by id; numeric by `numeric.parse` (decimal, fraction,
scientific `e`/`×10^`, unicode minus via `homeworkGuard.normalizeMath`; no `eval`/`Function`) plus unit
match (normalized aliases; a wrong unit → `correct:false, reason:'wrong_unit'`; a missing unit when the key
has one → `status:'unclear'`, ask for the unit, not graded and not a miss) and tolerance. Returns
`{results:[{submissionId, itemId, origin, correct, reason?, solution, explanation, eligible}]}` where
`eligible = origin ∈ {practice,test} && !hintsSeen && !revealed` computed server-side from the sealed origin.
Unparseable numeric input → `{status:'unclear'}`, never graded.

`POST /api/practice/feedback` (after a practice miss, or a test item opened in review): `{sessionId,
itemToken, response, turn, token?, choiceId?|text?}` → one `helper` call with the sealed solution in the
prompt (spec §9 "Practice and test feedback"), returns `{verdict, question, choices?, workedExplanation,
token, status}` using the same `coach/token.js` limits (3 replies, 2 misses → explain). Test mode never
calls it before the test is submitted (client rule + server: the token's `origin === 'test'` requires
`afterSubmit: true`, set by `/grade`).

`POST /api/report` gains an optional `ReportContext.surface: 'practice'` and `itemId` (no text beyond what
the student types). A reported item is excluded from scores on the device and replaced.

Mock: `lib/anthropicMock.js` `jsonReply` (:739) gains a branch on the token `PRACTICE_ITEM_JSON` in the
system prompt, plus `MOCK_PRACTICE_B64:` scripting like `MOCK_QUIZ_B64`.

## 7. Study bank (Pass 3, on device, opt-in)

New SwiftData container `PersistenceKit/Sources/StudyBank/` in its own store file
(`StudyBank.store`, Application Support), `StudyBankStore` protocol with `SwiftDataStudyBankStore` and
`InMemoryStudyBankStore` (declined users, previews, tests):

| @Model | Fields |
|---|---|
| `StudySkillRecord` | `id: UUID`, `subject`, `topic`, `skill`, `objective`, `dedupeKey` (normalized subject+topic+skill), `createdAt`, `lastUsedAt`, `encounterCount`, `prioritized: Bool`, `assigned: Bool` |
| `StudySourceRecord` | `id`, `skillId`, `conversationId?`, `messageId?` (local ids), `createdAt`, `dedupeKey` (= messageId) |
| `PracticeItemRecord` | `id` (server itemId), `skillId`, `sourceMessageId?`, `question`, `responseType`, `choicesJSON`, `unit?`, `itemToken` (sealed), `origin`, `genVersion`, `invalidated: Bool`, `reported: Bool` |
| `AttemptRecord` | `id`, `itemId`, `skillId`, `submissionId` (unique), `at`, `outcome: correct|incorrect|ungraded`, `isFirst`, `hintsSeen`, `revealed`, `eligible`, `origin` |
| `StudySessionRecord` | `id`, `scope` (JSON), `kind: quickReview|test|practice`, `feedback: Bool`, `itemOrder: [String]`, `position`, `state: active|submitted|finished|discarded`, `createdAt` |

Preferences (`PreferenceStore`): `study.saveTopics` (`unset|on|off`), `study.invitationHandled`,
`chat.tutoringDefault`.

Rules (in `StudyFeature/Sources/StudyRules.swift`, pure + tested):
- Saving happens only when `study.saveTopics == on`, the `coach` frame had `bankEligible: true` and a valid
  `skill`. One encounter per source message (the answer and all its follow-ups). Skills merge on
  `dedupeKey` only, never on subject alone. Unclear classification → `assigned = false` ("Unassigned").
- Never imports history. "Save this for review" sets `prioritized` without touching attempts.
- Invitation "Save topics for practice?" appears once after the first finished/released exchange (below the
  card, never over the answer) or on first Study visit; "Save topics" / "Not now"; no re-prompt after
  decline; Settings and Study keep a toggle and "Clear saved topics" (distinct from turning saving off).

**Eligibility & scoring** (`StudyFeature/Sources/Scoring/Eligibility.swift`): an attempt counts as
independent iff the server grade said `eligible` (sealed origin practice/test, no hint, no reveal) AND it
is the first graded submission for that `itemId` AND the item is not invalidated/reported. A retry after a
miss is stored `eligible = false` (assisted). Coach replies never create attempts (no code path writes an
`AttemptRecord` from ChatFeature). `ungraded` never counts. Unique `submissionId` + "first per itemId"
make duplicate taps, retries and relaunch replays no-ops. Progress is derived on read: last five eligible
attempts per skill, counts "2 of last 4", `≤ 2` → "Limited evidence", none → "No independent attempts
yet".

**Selection policy** (`StudyFeature/Sources/Scoring/SelectionPolicy.swift`, deterministic with injected
clock + seed, defaults in `SelectionPolicy.Defaults`): filter to scope; buckets = recent misses (last 14
days), untested, due for review (oldest `lastPracticed` > 3 days); 5-question target 3/1/1, redistribute
empty slots in bucket order, never invent misses; rotate skills before repeating; one skill only → ask the
server for varied representations via `avoid`; too few valid items → shorter session with copy.

**Deletion.** `AppFeature/Sources/SettingsSheet.swift` `extraReset` (:61-111) adds `studyBank.deleteAll()`
and preference resets; `cancelInFlight` (:119-128) cancels practice/coach tasks; a `StudyBankStore.epoch`
incremented on reset makes any in-flight completion check-and-drop before writing. Deleting a chat
(`ChatStore.delete`) calls `studyBank.removeSources(messageIds:)`: associations go, cached unattempted items
from that source are invalidated, a skill with no remaining source and no attempts is deleted, attempts on
a surviving skill are kept. Server side nothing new to erase (tokens are stateless; the dedupe LRU is
cleared in `DELETE /api/session` next to `quotas.forgetSession`).

## 8. Information architecture (Pass 3 tabs, Pass 4 onboarding)

`AppFeature/Sources/AppShellView.swift` `Tab` (:133-142): `chat` (label "Ask"), `study`, `progress`,
`curriculum` (label "Learn AI"); `history`/`newChat` stay as legacy raw values only; `isDestination` covers
all four. History, New chat and the gear move to the Ask header; `askHeaderAccessory` slot reserved for
#155's `DailyDebateEntryButton`. iPad: `.tabViewStyle(.sidebarAdaptable)` behind `#available(iOS 18, *)`.
Mac: `MacShellModel.Destination` gains `.study`, `.progress`; `MacSidebar` rows; `MacCommands` View items.

New package `StudyFeature` (→ DesignSystem, NetworkingKit, PersistenceKit), registered in
`ArchitectureTests/Tests/DependencyGraphTests.swift` `featureModules` and the regenerated
`Fixtures/manifest.json`. ChatFeature never imports it: "Practice this" calls an injected
`onPracticeThis(skill, sourceMessageId)` that AppFeature routes to StudyFeature's practice sheet over Ask.

Study: "Practice this week's questions" (Quick review), saved subjects, recent skills, unfinished session,
"Choose a topic" (free text "AP Chemistry, limiting reactants" → parsed locally into a skill payload,
labelled "Topic practice") and a starter list (`StudyFeature/Sources/StarterTopics.swift`, original,
labelled, no official-exam claims). Progress: independent results by subject/skill, "worth revisiting"
with reason copy, next action, plus a link to the existing `ProgressHubView` ("AI literacy").

Onboarding (Pass 4): `OnboardingFlow` full mode ends after `limits` → `hasSeenOnboarding = true` → shell on
Ask; `initialStep` sends an install interrupted on Your path to Ask; reminders switch leaves onboarding.
Cold launch: `hasEnteredApp` starts true once the gate is clear (Ask); `LaunchResume` still reopens
`lastTab`; `HomeView` opens from Learn AI's header. Deep links unchanged (`mercurius://lesson/<id>` and
`mercurius://session` → Learn AI); gate still first. Empty Ask: spec first-run copy + one no-photo example
chip (`ModePromptProvider` answer-first list).

## 9. Analytics (no network telemetry)

Local only: `AppFeature/Sources/Coach/CoachTelemetry.swift` (OSLog sink, like `LessonPlayerTelemetry`,
no install id, ids/enums/counts only): first_question, answer_rendered, eligible_answer, card_displayed,
first_coach_reply, card_reply (every reply: `reply` choice/unsure/typed, `step` 1/2; never right or wrong),
exchange_finished (`by` student/merc), dismissed, new_question, practice_started, independent_submission,
quiz_completed, return_session. Server: existing `usage` rows (`route` labels `chat`, `coach_followup`,
`coach_retry`, `practice_items`, `practice_feedback`) and metric `coach_card_total`. Pilot counts from a
manual worksheet (Pass 4 docs).

## 10. Request estimate (from this design; mocks, not measured)

Ordinary question: 1 streamed call (card included), 0 extra for a skipped card. Two-turn coaching exchange:
+2 counted calls. Retry question: 1 followUp call. Show steps / Explain simply: 1 call. Practice this:
1 helper call (+≤1 followUp repair). Five-question review: 1 helper call (+≤1 repair); grading 0 calls.
Practice miss feedback: 1 call per student reply. TTFA (`usage.first_token_ms`) and card readiness
(new `timing.cardReadyMs` on the usage row and `coach_card_ready_ms` histogram) are measured by the
founder against a dev server with a real key (handoff).

## 11. Fixtures (never production responses)

`tests/fixtures/spec-r2/`: `calculus-sinx2.json`, `chemistry-limiting.json` (text + photo variants),
`literature-frankenstein.json`, `moving-on.json`, `algebra-distribution.json` (3(x − 2) = 12),
`malformed-card.json`, `unknown-fields.json`, `old-format.json` (no block), `followup-*.json` (correct,
partial, incorrect, unsure, second miss, Merc-was-wrong), `practice-chem-6h2-5o2.json`
(hidden key 6 mol H₂O). Each holds the scripted model text (fed via `MOCK_SAY_B64`) and the expected frames.
Swift: `NetworkingKit/Tests/Fixtures/coach/*.sse` replaying the same frames.

## 12. Merge-conflict surfaces (keep R2 edits additive and in separate blocks)

#151: `server.js` (CORS block, route mounts, boot), `db.js`, `lib/quotas.js`, `lib/schemas.js`,
`lib/claudeCall.js`, `lib/anthropicMock.js`, `lib/scheduler.js`, `lib/metrics.js`, `tests/eraseEverything`.
#155: `Package.swift`, `DependencyGraphTests` manifest, `AppShellView`, `HomeView`, `AppEntryView`,
`SettingsSheet`, `MacShellView`. Also #124 (`/api/quiz`), #126 (`ChatViewModel`), #131 (`ChatInputBar`),
#120/#145 (Progress hub), #123 (App Shortcuts: target `.chat`/`.study`).

## 13. Test plan per pass

**Pass 1.** `tests/coachRouting.test.js` (every §5.1 row), `tests/coachCutStage.test.js` (marker split at
every byte boundary, no tag/JSON ever in deltas, stray block scrubbed for old clients),
`tests/coachCard.test.js` (valid/malformed/unknown fields/answer-in-prompt), `tests/specR2PromptGolden.test.js`
(both flag states), `tests/coachChat.test.js` via `tests/support/spawnServer.js` + mock (frame order;
deltas before card; `answer_done` before `coach`; old client byte-identical frames and `reply`; lesson,
debate, discussion, crisis, refusal → no card; `COACH_ENABLED=0` → legacy; Retry question uses no turn).
Swift: `SSEParserCoachTests`, `CoachSequenceTests`, `ChatViewModelCoachTests` (send while card pending
works; late card stays inactive; duplicate frames ignored; card failure keeps answer), `ChatInputBar`
camera availability. Full `npm test`, `swift test --skip LoopbackNetworkTests`, `xcodegen generate` +
`xcodebuild` build.

**Pass 2.** `tests/coachFollowup.test.js` (correct/partial/incorrect/unsure branches from fixtures, two
misses → explained, three replies → closed, stale turn 409 without state change, duplicate submission,
never a second card, streak untouched), `tests/practiceItem.test.js`, `tests/practiceNumeric.test.js`,
`tests/practiceGrade.test.js` (origin enforcement, sealed key never in response before grade, eligibility),
`tests/practiceRoutes.test.js` (no history needed, one repair max, 422 path, 503 when disabled). Swift:
client "Practice this" flow, coach reply exclusions (achievements, Quiz-me count).

**Pass 3.** Swift: `StudyBankStoreTests` (persist across reopen, dedupe, source deletion with shared skills,
epoch race), `EligibilityTests` (zero observations, missed-then-guided = miss, revealed-first excluded,
interrupted, duplicate submissions, two guided + one independent correct = 1/1), `SelectionPolicyTests`,
`SettingsResetTests` additions, `SwiftDataUpgradeTests`, `DependencyGraphTests`, `LaunchResumeTests` for
new raw values. UI-test updates for tabs (run by the founder if the simulator budget is short).

**Pass 4.** Onboarding routing tests (`OnboardingFlowRoutingTests`), copy pin updates
(`tests/appFacts.test.js`, `marketingModeTabs`), `docs/spec-r2/launch/` docs, full regression:
`npm test`, `node scripts/sync-widget.mjs --check`, `swift test`, app build; manual clean-install and
upgrade walkthrough steps written for the founder (snapshot re-records stay with the founder).

**First end-to-end test (Pass 1 gate).** `tests/coachChat.test.js` "chemistry answer streams before its
card": spawn the server (`ANTHROPIC_MOCK=1`, `MOCK_STREAM_DELAY_MS=20`, coach on), POST `/api/chat` with
`capabilities:['blocks_v1','platform_ios','coach_v1']`, `tutoring:'answer_first'`, the chemistry fixture
scripted via `MOCK_SAY_B64`; assert `delta` text contains "4 mol H₂O" before any `answer_done`, no `<merc_asks`
in any delta or in `reply`, exactly one `coach{status:'open'}` with 3 choices and a token, then `complete`;
then, while a slow chemistry stream (`MOCK_STREAM_DELAY_MS=200`) is still inside its card block, POST the
calculus fixture with a new `requestId` and assert it is admitted, streams its answer, and carries its own
`messageId`/`cardId` while the first stream still completes and saves its answer.
Same request without `coach_v1` → frames identical to 398206b's.
