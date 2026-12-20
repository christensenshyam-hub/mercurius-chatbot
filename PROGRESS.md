# Spec R2 progress

Source of truth: `mercurius-spec-r2.md` (repo root, untracked). Architecture: `docs/spec-r2/DESIGN.md`.
Worktree `/Users/shyamchristensen/Developer/merc-spec-r2`, branch `spec-r2`, based on `origin/main` 398206b
("Merge pull request #129"). Local commits only: no push, deploy, publish, messages, Railway or
App Store Connect changes. Mock model responses only. No real student data.

Reread this file and the matching spec section at the start of every pass.

## Pass status

| Pass | Spec | Status | Commit | Tests run |
|---|---|---|---|---|
| 1 · Answer and ask | §3, §4 (Ask composer), §5.1–5.3, §5.5, §9 response contract | **done** (review fixes in "Pass 1 finisher"; real-model checks are founder handoff) | see `git log` ("Spec R2 pass 1: Answer and ask") | npm test 2547/2547 ×2; swift test 1969/1969 (serial); iOS + Mac builds succeeded; simulator walk on iPhone 16 (see "Pass 1 finisher") |
| 2 · Adapt and practice | §5.4, §7 (Practice this, grading), §9 practice policies | pending | – | – |
| 3 · Study and Progress | §6, §7 (Quick review, Build a test, Choose a topic, selection), §8 | pending | – | – |
| 4 · Launch | §4 (onboarding, IA polish), §10, §11, §13 | pending | – | – |

## Decisions

Rule used for every contradiction (founder's instruction): pick the reading that best protects existing
user data and the always-usable composer, record it here, continue. Product behavior: spec wins.
Code conventions, build, tooling: the repository wins.

1. **"Guide me first" = today's Socratic pipeline, not a new feature.** Verified: three modes
   (`ios/Packages/NetworkingKit/Sources/ChatMode.swift:7-10`, `lib/schemas.js:67`); no "Guide me" control
   anywhere (only unrelated text at `public/widget.js:250`). The `ChatMode` enum is NOT extended (a new raw
   value would 400 on old servers and break the "mode immutability" invariant of `ConversationRecord`).
   Instead each ordinary (server mode `socratic`) thread gets a tutoring style: `answer_first` (new default)
   or `guide_first` (exactly today's Socratic prompt + `STUDENT_WORK_RULES` + answer guard + hold-back).
   The existing mode selector's "Socratic" pill is relabelled "Guide me first" and flips the style of the
   current thread in place (no thread swap); Ask (answer-first) is the default pill. Debate and Discussion
   keep their pills, threads and behavior.
2. **Upgrade and explicit preference.** No explicit question-first preference exists anywhere (mode is
   inferred from the latest thread; `seenModeDescription.socratic` only records that a description sheet
   was seen). Reading chosen: nobody has an explicit preference. Existing threads keep their recorded mode
   AND their question-first behavior (new optional `tutoring` attribute is nil on legacy records, nil reads
   as `guide_first`); one tap switches a thread to answer-first. New ordinary chats start answer-first. A new
   explicit preference ("Start new chats with: Answer first / Guide me first") lives in Settings
   (`PreferenceStore` key `chat.tutoringDefault`); only that setting is treated as explicit.
3. **XP, rank, leaderboard: founder note is mostly false.** XP is built but off on both sides
   (`GamificationFlag.clientEnabled = false`, `server.js:204` `GAMIFICATION_ENABLED`); rank is a placeholder
   (`lib/gamification/xp.js:10-12`); the leaderboard was removed (`server.js:3308`). Streaks and on-device
   achievements are LIVE: `db.updateStreak` runs on every admitted `/api/chat` turn (`server.js:2640`,
   `:2941`) and `awardSendAchievements`/`recordReasoningMove` run on every send
   (`ChatViewModel.swift:467-468`). So "Merc asks" replies are explicitly excluded: server skips
   `updateStreak` (returns `db.getStreakData`) when the request carries `coach`; client skips
   `awardSendAchievements`, `recordReasoningMove`, `recordSessionSignals` streak badges, and excludes card
   replies from the `deepDiver` count and the Quiz-me chip's user-turn count. Existing XP rules for lessons
   and other features are untouched. No rank/leaderboard is built.
4. **Relay server is in this repo.** `server.js` is the Railway service (`railway.toml` startCommand
   `node server.js`); the key is read only via `lib/claudeCall.js`. Routing and scoring eligibility are
   therefore enforced server-side (routing table, signed card/item tokens, deterministic grading) AND
   mirrored in the app (client never opens a card on a non-eligible route, attempt eligibility recomputed
   from server-signed origin). A wire contract doc (`docs/spec-r2/API.md`) is still written, following the
   `docs/daily-debate/API.md` precedent on #151. Deploying it is a founder step.
5. **Daily Debate is unmerged (PRs #151–#155 open, all "ships off").** spec-r2 is based on `main`, which has
   no Daily Debate code. We do not merge or cherry-pick it. Ask's header gets a documented accessory slot
   (`askHeaderAccessory`) where #155's `DailyDebateEntryButton` goes when it lands; its Learn AI (Curriculum)
   button and Home card stay as #155 wrote them. Expected conflict files with #151/#155 are listed in
   DESIGN.md §12; R2 edits to `server.js`, `lib/quotas.js`, `lib/schemas.js`, `lib/anthropicMock.js`,
   `Package.swift`, `DependencyGraphTests` manifest, `AppShellView`, `SettingsSheet`, `HomeView` stay in
   separate additive blocks. Daily Debate keeps its own score and streak, separate from R2 Progress.
6. **Scope of reversing answer-withholding.** Answer-first applies only when ALL hold: client declared
   capability `coach_v1`; server `COACH_ENABLED` on; non-lesson, non-Basics free chat; server mode
   `socratic`; thread style `answer_first`; the turn is not a "solve it without showing me" request.
   Everything else keeps today's withholding byte for byte: `guide_first` threads, shipped 2.3.x iOS, the
   web widget (`public/widget.js`), the `/app` web client, lessons, Basics, unit checks, the lesson player,
   Quiz me's leak filter, and practice/test items before submission. A golden test pins the
   `guide_first`/old-client static prefixes to today's bytes in both `USE_UNIFIED_PROMPT` states.
7. **Homework thinking stays on for answer-first problem turns** (`HOMEWORK_THINKING`): correctness is the
   spec's first priority. Hold-back and the answer guard are off on that route so the answer streams as it
   is written. Time to first visible answer is measured in the Section 9 handoff; `HOMEWORK_THINKING=0`
   remains the existing env knob if TTFA is too slow.
8. **Charging.** The answer and its card come from ONE streamed call (zero extra turns). A student's reply
   to a card is a visible turn and is counted as a chat turn (quota unchanged); it never touches the streak.
   "Retry question" and practice JSON repairs use `followUp: true` (dollars, no turn). Grading MC/numeric is
   deterministic code with no model call.
9. **Card replies are stateless on the server.** No new tables. The server signs card state (HMAC, key from
   env `COACH_SECRET` or generated once into `settings`, same pattern as `ip_hash_salt` at
   `server.js:4251`); it verifies ownership, turn, reply limit (3) and consecutive misses (2) from the
   signed state. Submission dedupe is an in-memory LRU (single replica), forgotten on `DELETE /api/session`.
   Practice keys are sealed (AES-256-GCM) in an item token, so the device never holds a key before
   submission; grading is server-side deterministic. This keeps `db.deleteSession` and
   `tests/eraseEverything.test.js` unchanged.
10. **Study bank is on-device, opt-in, in a SEPARATE SwiftData store file** (new `ModelContainer`), so the
    chat store's schema is untouched and "clear the bank" is one call. Declined users get an in-memory store
    (transient results, explained in Study). Card metadata on chat messages is one additive optional
    attribute on `MessageRecord` (lightweight migration, proven by an on-disk upgrade test; fallback if that
    test fails: a `PreferenceStore` side table keyed by message id).
11. **IA.** `AppShellView.Tab` raw values are kept for resume (`chat` = Ask, `curriculum` = Learn AI), new
    `study` and `progress` destinations are added; History and New chat move into the Ask header (six tab
    items would overflow into More). The existing Progress hub (streak, certificates, achievements,
    reminders) stays reachable from Learn AI and from an "AI literacy" link in Progress, separate from
    independent study results. iPad uses `.sidebarAdaptable` behind `#available(iOS 18, *)`.
12. **Onboarding and Home.** After age, disclosure and limits, a new install lands on Ask; "Your path" is no
    longer a forced step (Learn AI holds the course choice). Cold launch lands on Ask instead of the Home
    doorman; `HomeView` is kept intact and opened from Learn AI's header. The reminders switch leaves
    onboarding (still in Progress hub). `consentVersion` stays 1 (no disclosure-row change).
13. **Basics learners and free chat.** Today Basics deliberately hides free chat (`HomeView.swift:287-298`,
    `HomeState.swift:181-183`, `docs/basics/PR.md`). The spec lands everyone on Ask; spec wins. The original
    rationale ("Socratic asks back") no longer holds. Flagged for founder review at handoff.
14. **Camera.** New camera capture in Ask (iOS only) needs `NSCameraUsageDescription` via
    `ios/project.yml` `info.properties` (never hand-edit pbxproj/Info.plist). The photo flow, limits and
    24 h server retention are unchanged. Review-notes copy ("no library permission needed") is flagged.
15. **Mac.** The `coach_v1` capability is only sent by a platform that renders the card. If the Mac
    renderer (`Mac/NightReplyText`) is not done in Pass 1, the Mac omits the token and keeps today's
    Socratic behavior.
16. **Rollout flag.** Mirror `LessonPlayerFlag`: compile-time `CoachFlag.clientAllowed` + server
    `COACH_ENABLED` exposed by `GET /api/coach/config` + DEBUG `-Coach YES|NO`. Server default: on when
    `NODE_ENV !== 'production'` (dev and tests), off in production until the founder sets
    `COACH_ENABLED=1`. Rollback: set it to `0` (Railway redeploys); the server ignores `coach_v1`, every
    client gets today's Socratic behavior, practice routes return 503 `coach_disabled`, on-device study data
    and chat history are untouched.
17. **Marketing site** deploys from `main` (Netlify), so site source edits stay on this unmerged branch and
    the deferred 14-part site brief is not built. Section 10 is documents only (`docs/spec-r2/launch/`).
    The tagline "Guided, not given." and the "never answers" reels are flagged as founder decisions.
18. **Widget and `/app` web client** keep Socratic (they never send `coach_v1`), so their copy stays
    accurate and is not changed.
19. **Fixtures.** The §5.6 examples exist only as mock fixtures (`tests/fixtures/spec-r2/`,
    `ios/Packages/NetworkingKit/Tests/Fixtures/coach/`) scripted through `MOCK_SAY_B64`; never production
    responses. Real-model evals and latency are founder handoff steps.

## Docs and code describing the old default

Rule: a line that becomes false when the behavior ships is corrected in that pass; the public/onboarding
rewrite is Pass 4. Historical records (`docs/prompt-batch/**`, `docs/basics/PR.md`, `docs/V2_UPGRADE.md`,
`docs/AUDIT-2026-09.md`, `docs/mac-night-studio/SPEC.md:805-813`, `docs/evals/*.json`) are not rewritten;
at most a "superseded by Spec R2" note. Widget/web copy stays (decision 18).

| Path:line | Says | Pass |
|---|---|---|
| CLAUDE.md:7 | "Socratic-first" | 1 |
| CLAUDE.md:55 | Homework backstops as the free-chat policy | 1 (rescope to Guide me first + practice) |
| CLAUDE.md:57 | Server↔client markers (add coach frames) | 1 |
| CLAUDE.md:94 | UI tests anchor on Home "Chat with Merc", Chat/Curriculum tabs | 3/4 |
| README.md:16-23 | "Socratic method by default… asks questions back before answering" | 1 |
| README.md:259-262 | API sample "Before I answer — what do you think…" | 1 |
| prompts/mercurius-v2.md:3-4, :198, :229-245, :301, :578, :586-606, :668, :681-684 | Socratic default, withholding, `SOCRATIC_HOMEWORK` few-shot | 1 (parameterized; guide-first bytes unchanged) |
| lib/responseQuality.js:19-22, :47-56, :98-160 | `MODE_RULES.socratic`, `STUDENT_WORK_RULES` | 1 (answer-first variant beside them) |
| lib/modelNotes.js:90-92 | first reply is one question | 1 (variant) |
| lib/homeworkGuard.js:7-16, lib/holdBack.js:1-30 | headers: guard is the free-chat policy | 1 |
| lib/appFacts.js:65 (+ lib/safetyCore.js:94, tests/appFacts.test.js) | "Socratic, Discussion and Debate buttons" | 1 |
| docs/RESPONSE_QUALITY.md:8, :18-22 | Socratic default for new users | 1 |
| ios/Packages/ChatFeature/Sources/ModeDescription.swift:43-46 | Socratic purpose (stays true for Guide me first; retitled) | 1 |
| ios/Packages/NetworkingKit/Sources/ChatMode.swift:26 | blurb | 1 (Guide me first label) |
| ios/Packages/ChatFeature/Sources/ModePromptProvider.swift:7-8, :31-40 | "Socratic… The default" | 1 |
| ios/Packages/ChatFeature/Sources/EmptyChatView.swift:44 | "here to help you think, not think for you" | 1 (first-run copy) |
| ios/Packages/ChatFeature/Sources/Mac/NightReplyText.swift:887, ChatView.swift:346 | Socratic copy on Mac | 1 |
| ios/Packages/ChatFeature/Sources/ChatViewModel.swift:97-100, :988-991 | `.socratic` default | 1 |
| ios/Packages/SettingsFeature/Sources/HowMercuriusTeachesView.swift:20-33 | "Socratic method by default" | 1 |
| ios/Packages/AppFeature/Sources/OnboardingSteps.swift:427 | Meet Merc "asks questions back" | 1 minimal, 4 rewrite |
| ios/Packages/AppFeature/Sources/HomeState.swift:181-183, Mac/MacTodayView.swift:305-313 | Basics exclusion rationale | 4 |
| ios/Packages/AppFeature/Sources/YourPathStep.swift:70, :124-143 | forced course choice | 4 |
| ios/Packages/ChatFeature/Sources/Tools/QuizViewModel.swift:40-42, NetworkingKit/Sources/APIError.swift:148 | "conversation is too short" | 2 (not on the new practice path) |
| server.js:3073, :3096 | "try after a longer conversation" (Quiz me stays as is) | 2 (doc note only) |
| ios/Packages/SettingsFeature/Sources/SettingsView.swift:88, :281; PrivacyChoicesView.swift:49, :88, :96, :124; MacSettingsWindowView.swift:63, :152, :179 | delete copy lacks study bank | 3 |
| docs/APP_STORE_LISTING.md:19-20, :48-52, :65-83, :113-116, :285-298, :335-343, :455-579 | Socratic default, review notes, screenshots | 4 (draft section) |
| docs/PILOT_PLAYBOOK.md:21, :69, :348 | "asks you questions instead of giving you answers" | 4 |
| docs/TESTFLIGHT.md:116, :132 | "Guided, not given" | 4 |
| docs/REVIEW_REHEARSAL.md:204-206, :248 | Modes step | 4 |
| docs/marketing-home-v2.md:105, :144-161; docs/marketing-design.md:860-868 | site copy source | 4 |
| marketing/index.html:12, :131, :495-497, :615; features.html:80-104, :150-159; how-it-works.html:80-137; trust.html:93-108; audience.html:83-104; modes.html:83-189; reels.html:217-219, :390-399; support.html:114-154; privacy.html:128-145, :405-416; scripts/build-site-chrome.mjs:228 (footer tagline) | old default, Progress location, deletion | 4 (branch-only source edits, not published) |
| docs/marketing-reels/ads.json n=0,2,3,4,9,30 | "never answers" captions | 4 (founder decision) |

## Baseline

All on 398206b before any change; `git status` showed only `?? mercurius-spec-r2.md` before and after.
Node v22.14.0; `node_modules` is a symlink to `/Users/shyamchristensen/Developer/merc-dd-server/node_modules`
(same `package-lock.json` hash as this worktree, checked).

| Command | Result |
|---|---|
| `npm test` (= `node --test tests/*.test.js`) | exit 0: 2436 tests / 407 suites / 92 files, 2436 pass, 0 fail, 25.9 s |
| `npm test` (server lens, 3 runs under load) | run 1: 2434 pass, 2 fail (names not captured); runs 2–3: 2436 pass. Treated as pre-existing timing flakes; watch for them |
| `node --test tests/blockMarkup.test.js tests/holdBack.test.js tests/studentWorkRules.test.js tests/systemBlocks.test.js tests/homeworkGuard.test.js tests/chatHardening.test.js` | 482 pass, 0 fail |
| `node --test tests/unitTestGrader.test.js tests/lessonPlayerEvaluate.test.js tests/quizShuffle.test.js tests/gamification.test.js tests/progress.test.js tests/quizLengthProbe.test.js` | 121 pass, 0 fail |
| `cd ios/Packages && swift test --scratch-path <scratch>/spec-r2/swiftbuild --skip LoopbackNetworkTests` (Swift 6.3) | exit 0: 1867 tests / 296 suites passed, 47.7 s. 38 unique compile warnings (APIClientEndToEndTests, ChatViewModelIntegrationTests, `#expect` expansions, LessonPlayer ActivityViews) |
| `cd ios && xcodegen generate` (2.45.4) | exit 0 |
| `xcodebuild -scheme Mercurius -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratch>/spec-r2/dd build CODE_SIGNING_ALLOWED=NO` | BUILD SUCCEEDED, 55.8 s, 0 errors, 3 warnings (LessonPlayer/Sources/Player/ActivityViews.swift:406, :439, :445 main-actor isolation) |

Pre-existing failures: none reproducible. Not run at baseline: `LoopbackNetworkTests` (skipped by design,
macOS 27 loopback issue, PR #89), UI tests, snapshot tests (snapshot re-records are the founder's),
`node scripts/pg-smoke.mjs` (needs Postgres), `node scripts/sync-widget.mjs --check`, real-model evals.
Logs: `/private/tmp/claude-501/-Users-shyamchristensen-Desktop/953506cc-134c-4bf0-ad11-cb785fc4ddbc/scratchpad/spec-r2-npmtest.log`,
`.../scratchpad/spec-r2/swifttest.log`, `.../scratchpad/spec-r2/xcodebuild.log`.

Side effect during inspection: one `git fetch origin feat/daily-debate-ios` was started in this worktree and
moved to the background; it can only update remote-tracking refs.

## Commands run

| When | Command | Result |
|---|---|---|
| Pass 1 integrator | `npm test` ×2 | exit 0 both: 2531 tests, 2531 pass, 0 fail |
| Pass 1 integrator | `swift test --scratch-path <scratch>/swiftbuild --skip LoopbackNetworkTests --no-parallel` | exit 0: 1966 tests / 312 suites passed |
| Pass 1 integrator | `xcodegen generate` + iOS `xcodebuild … build CODE_SIGNING_ALLOWED=NO` | BUILD SUCCEEDED, no warnings |
| Pass 1 integrator | Mac `xcodebuild build -project Mercurius.xcodeproj -scheme MercuriusMac -configuration Debug -destination 'platform=macOS' … CODE_SIGNING_ALLOWED=NO` | BUILD SUCCEEDED |
| Pass 1 finisher | `npm test` ×2 | exit 0 both: 2547 tests, 2547 pass, 0 fail |
| Pass 1 finisher | `swift test --scratch-path <scratch>/swiftbuild --skip LoopbackNetworkTests --no-parallel` | exit 0: 1969 tests / 312 suites passed (an intermediate run had 1 race in a new test, fixed; see finisher notes) |
| Pass 1 finisher | `xcodegen generate` + iOS `xcodebuild … build CODE_SIGNING_ALLOWED=NO` (×2, after the last view edit) | BUILD SUCCEEDED, no warnings |
| Pass 1 finisher | Mac `xcodebuild build … -scheme MercuriusMac -configuration Debug -destination 'platform=macOS' … CODE_SIGNING_ALLOWED=NO` (×2) | BUILD SUCCEEDED |

## Unverified

Pass 1 (details in each pass-1 section below):
- Real-model behavior of every answer-first prompt, the follow-up note, `explain_more`, and the
  "Retry question" helper; card quality and block compliance; `scripts/eval-pacing.mjs --runs 3` in
  both `USE_UNIFIED_PROMPT` states; time to first visible answer and time to card readiness. Mock only.
- Postgres (`node scripts/pg-smoke.mjs`); the new `saveMessage(…, {at})` timestamp is plain SQL but
  was only run on SQLite.
- iPad, small phones (SE size), VoiceOver order, the camera sheet and its permission alert, a real
  photo through the Ask composer, the Mac (unchanged by design), UI tests, snapshot tests.
- A sensitive disclosure that neither `safetyTurn`, `crisisSignal`, `safetyTopic` nor
  `needsSafetyBudget` catches, answered by the model without a block AND without a crisis hand-off,
  can still show "Retry question" (finisher F11 narrows this; it cannot be closed with mocks).

## Pass 1 server (answer and ask) — server implementer notes

Scope: everything outside `ios/`. Not committed (the pass committer commits). Contract: `docs/spec-r2/API.md`.

### What was built
- `lib/coach/config.js` (`COACH_ENABLED`, `coach_v1`, `GET /api/coach/config`), `lib/coach/intent.js` +
  `lib/coach/routing.js` (§5.1 table: legacy / guide_first / answer_first / direct / coach_followup),
  `lib/coach/cutStage.js` (first replyPipeline stage, `cutCoach`), `lib/coach/card.js` (strict card validator),
  `lib/coach/token.js` (HMAC card + retry tokens, key from `COACH_SECRET` or `settings.coach_secret`),
  `lib/coach/dedupe.js` (submission / turn / retry memory, 10 min, 5,000 entries), `lib/coach/frames.js`
  (`coach` / `coach_state` frames, reply limits), `lib/coach/prompt.js` (answer-first prompt variants and notes).
- `server.js`: routing before the user turn is saved; card-reply token checks (`coach_invalid`, `stale_token`,
  `stale_turn`, `coach_closed`, `duplicate_submission`, SSE error frame / 409, non-retryable); answer-first static
  variants (own cache keys, also prewarmed while coaching is on); `ASK` runtime mode; answer-first dynamic notes
  replace the Socratic homework notes; guard + hold-back off on answer-first policies only; +220 output tokens for
  the card block; `answer_done` / `coach` / `coach_state` frames + `requestId`/`messageId` on `complete` (coach_v1
  answer-first turns only); answer kept and saved after `answer_done` even if the card stream times out, errors or the
  client leaves; card replies read the streak instead of advancing it (stream and JSON paths); `POST /api/coach/retry`
  (follow-up call, no turn, ≤ 2 per answer); `gate(..., {counted:false})`; `DELETE /api/session` forgets the
  session's dedupe entries; metric `coach_card_total{status,reason}`.
- `lib/schemas.js`: `ChatRequest.requestId|tutoring|directive` (unknown values → absent, never a 400), strict
  `ChatRequest.coach`, `CoachRetryRequest`. `lib/anthropicMock.js`: answer-first default reply with a valid card,
  `## DIRECT REQUEST` / `## NO CARD` / `## COACH REPLY` replies without one, retry helper (`MOCK_RETRY_B64`).
- Fixtures (tests only): `tests/fixtures/spec-r2/` chemistry (text + photo), calculus, literature, algebra
  (3(x − 2) = 12), moving-on, malformed, unknown fields, old format (no block), clarification ("none"), plus
  `prompt-golden.json`.
- Docs: `docs/spec-r2/API.md` (new); header notes in `lib/homeworkGuard.js`, `lib/holdBack.js`;
  `docs/RESPONSE_QUALITY.md` (Ask / Guide me first). `CLAUDE.md` and `README.md` were already edited by the iOS
  agent during this pass (consistent with the server; left as they are).

### Decisions (Pass 1 server)
- S1. **Prompt variants by exact swaps, not `{{fills}}`.** `lib/coach/prompt.js` builds the answer-first prompt from
  today's text with a fixed list of passage swaps, each required to match exactly once. `prompts/mercurius-v2.md`,
  `STUDENT_WORK_RULES`, `SOCRATIC_PROMPT`, the preamble, app facts and model notes are byte-for-byte unchanged, so
  every guide-first / legacy prefix is today's. If a future prompt edit breaks a swap, the server logs an error and
  turns answer-first off (everyone gets today's path) instead of failing to boot; `tests/coachPrompt.test.js` fails.
- S2. **Live cut stage only for `coach_v1` requests.** DESIGN §3 put it on every free-chat stream, but holding a
  possible tag's first bytes moves delta boundaries, and DESIGN §13 also requires old clients' frames to equal
  398206b's (the golden test caught it: `<m` across a chunk). Old clients keep today's pipeline; a stray block (their
  prompt never asks for one) is cut from `complete.reply`, the JSON reply and the saved message, not from deltas.
- S3. **Answer-first dynamic notes replace all Socratic homework notes** (STEP CHECK, ATOM COUNT, NEXT MOVE, WRITING…):
  every one of them coaches toward withholding. Only the PHOTO restatement survives (rephrased to "then answer it").
- S4. **App facts.** `lib/appFacts.js` / `lib/safetyCore.js` are not edited (they are in every legacy prefix). The
  answer-first prefix swaps the mode-buttons line to "Ask, Guide me first, Discussion and Debate". Known gap: a
  `coach_v1` client on a Guide-me-first thread gets today's prefix, which still names a "Socratic" button.
- S5. **Typed "help me solve it without the answer" persists for that problem**: the newest user turn (≤ 6 back)
  that asks either way decides; a direct request ("just give me the answer") ends it; a new photo starts fresh.
  "help me solve 4x+3=11" alone is an ordinary question (answer-first).
- S6. **Safety first in routing**: a crisis or safety turn (the guard's own `safetyTurn` + `crisisSignal`) on an
  answer-first thread, or typed into a card reply, gets no card and is not taken as a card reply.
- S7. **Pass 1 follow-up without assessment.** A card reply is answered with the "Adaptive Socratic follow-up"
  note built from the signed token (card prompt, labels, source Q/A; never the client's text), and emits
  `coach_state` on the same card: turn + 1, `open`, the 3rd reply forced to a worked explanation and `explained`.
  `misses`, `finished`, `<merc_outcome>` parsing and `practiceOffer` are Pass 2.
- S8. **Stale turns with stateless tokens**: besides `turn === token.turn`, the server remembers (card, turn) pairs it
  took a reply for (10 min); a second, different submission for the same turn is `stale_turn`. A reply refused at
  admission or failing before the model wrote anything is forgotten, so it may be resent.
- S9. (Superseded by finisher P2: the `{question, answer}` body is no longer accepted.) **Retry question contract** (differs from DESIGN): the `unavailable` frame carries a signed `retryToken`
  (question + answer) and `/api/coach/retry` prefers it; the DESIGN body `{question, answer}` stays accepted (the iOS
  client sends it today). Both: ≤ 2 retries per answer, follow-up call (no turn), dollar rails, session must exist.
- S10. **After `answer_done` the answer is never lost**: watchdog timeout or upstream error while the card streams →
  normal end with `coach{unavailable, missing}`; client gone → nothing more sent, answer still saved.
- S11. **Prewarm** adds the answer-first app prefix while coaching is on (`tests/tutorModel.test.js` count 4 → 5).

### Commands run (Pass 1 server)
| Command | Result |
|---|---|
| `SPEC_R2_GOLDEN_RECORD=1 node --test tests/specR2PromptGolden.test.js` on a `git archive 398206b` export (scratchpad, feed stub) ×2 | recorded 70 cases (6 servers: flag 0/1 × Sonnet 4.6/5.5, + COACH_ENABLED=0); two recordings byte-identical |
| `node --test tests/specR2PromptGolden.test.js` (spec-r2 code) ×3 | 1 pass each: every non-answer-first request's static/dynamic/messages/params hashes and client frames equal 398206b's |
| `node --test tests/coachRouting.test.js tests/coachCutStage.test.js` | 34 pass |
| `node --test tests/coachCard.test.js tests/coachPrompt.test.js` | 28 pass |
| `node --test tests/coachChat.test.js` | 21 pass (first end-to-end test incl. moving-on concurrency, chunk boundaries, salvage, card replies, retry) |
| `node --test tests/tutorModel.test.js` | 64 pass (prewarm count updated) |
| `npm test` ×2 (final) | exit 0 both: 2520 tests, 2520 pass, 0 fail (~28 s) |
| `node scripts/sync-widget.mjs --check` | exit 0 |
| manual: `env -i … ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4231 … COACH_ENABLED=1 USE_UNIFIED_PROMPT=1 node server.js`, curl config + calculus fixture + "Just show me the steps" | config `enabled:true`, `no-store`; answer → `answer_done` → `coach{open}` → `complete`; steps → `coach{none}`; server stopped by PID |

Earlier intermediate runs: one golden drift (delta boundaries, fixed by S2), one widget dynamic drift (the golden
test fetched live club feeds; fixed by the feed stub and re-recorded on a clean export), `tutorModel` prewarm count.

### Unverified (Pass 1 server)
- Real-model behavior of the answer-first prompt (answer quality, card quality, block compliance, "none" use) —
  mock fixtures only; `scripts/eval-pacing.mjs --runs 3` in both flag states and the homework A/B not run
  (needs a real key: founder handoff). Time to first answer and card readiness not measured.
- Postgres (`node scripts/pg-smoke.mjs`) not run; the new code adds no SQL beyond `settings` get/set.
- iOS ↔ server contract checked by reading the iOS DTOs only (`CoachDTO.swift`, `APIClient+Coach.swift`), not by
  running the app against this server.

## Pass 1 iOS (answer and ask) — iOS/iPad/Mac implementer notes

Scope: `ios/` plus the pass-1 copy lines in `CLAUDE.md` and `README.md`. Not committed (the pass committer commits).
Contract followed: `docs/spec-r2/API.md` (re-read at the end; the iOS client was aligned to its `retryToken` and
`coach_state` shapes, and checked against the live mock server, below).

### What was built
- **NetworkingKit**: `CoachDTO.swift` (`TutoringStyle`, `CoachDirective`, `CoachEvent`/`CoachStateEvent`/
  `AnswerDoneEvent`, `ChatRequestOptions`, `CoachReplyPayload`, `CoachRejectionCode`, lenient `CoachFrames` decoding:
  a bad card is `unavailable` or ignored, never a thrown error that would abort the answer's stream);
  `ChatStreamEvent` gains `.answerDone/.coach/.coachState/.coachRejected`; `SSEParser` routes those frame types first;
  `ChatStreaming` gains an `options:` requirement with a default that drops them (old stubs unchanged);
  `buildChatRequest` sends `coach_v1` + `requestId`/`tutoring`/`directive`/`coach` only when `coachCapable` (without it
  the body is byte-for-byte the old one, tested); `APIClient+Coach.swift` (`GET /api/coach/config`,
  `POST /api/coach/retry` preferring the signed `retryToken`).
- **PersistenceKit**: `MessageRecord.meta: Data?`, `ConversationRecord.tutoring: String?` (additive, lightweight
  migration), `StoredMessage.meta`, `StoredConversation.tutoring`, `ChatStore.update(_:in:)` and
  `setTutoring(_:for:)` (both stores), `SwiftDataChatStore(url:)` for the upgrade test.
- **ChatFeature**: `Coach/CoachCardState.swift` (pure card/sequence state machine, `MessageMeta` v1,
  `CoachReplyClassifier`), `Coach/MercAsksCard.swift` (inline card: Merc icon, "Merc asks", prompt, 2–4 choice rows in
  the `CheckQuizCard` row layout + `optionAccessibility`, separate "I'm not sure", inline typed reply for
  `short_text`/`two_interpretations`, compact "Show steps" / "Explain simply", quiet "Move on"; pending, folded
  ("Merc asked: … · Answer"), closed and "Retry question" states; no colour grading, no modal, no focus, no scroll),
  `Coach/CoachReplyLabel.swift`, `CameraCapture.swift`. `ChatViewModel`: per-send `requestId`; `answer_done` finalizes
  and saves the answer and sets `phase = .idle` while the card keeps streaming in `cardTasks` (a new question works at
  once); nothing after `answer_done` touches `phase` or the answer; late cards (request no longer newest, or released)
  land `inactive`; one `activeCoachMessageId` per conversation; duplicate frames are no-ops; a card for an answer
  that expected none (directive, reply, guided turn) is dropped; card replies (`answerCard`) are visible turns bound
  to the card, deduped per (card, turn), reuse their `submissionId` on Retry (including after a relaunch), and skip
  `awardSendAchievements`, `recordReasoningMove`, `recordSessionSignals` (streak) and the Deep Diver / Quiz-me counts;
  `requestDirectHelp`, `dismissCard`, `reactivateCard`, `retryCardQuestion`; short composer drafts answer the open
  card under the "Replying to Merc's question · Send as new question" label (photos never do); "Explain more" on an
  answer-first thread goes as `directive: just_answer`; tutoring style per thread (`currentTutoring`,
  `setTutoring` flips in place, persisted); card state persisted in `meta` and restored without any request.
  `ModeSelectorView`: with coaching on the pills are Ask · Guide me first · Debate · Discussion (Ask/Guide me first
  flip the thread's style in place; "Guide me first" shows its own one-time explainer, `ModeDescription.guideMeFirst`);
  with it off, today's three pills. `ChatInputBar`: camera button (iOS, Ask composer only; denied → alert with Settings
  + library; no camera → hidden) and the library/camera stay usable while a reply streams. `EmptyChatView`: spec §4
  first-run copy + one no-photo example (`ModePromptProvider.answerFirstPrompts`) on an answer-first chat. History
  labels ordinary threads "Ask" while coaching is on. Explain more / Quiz me footer hides while a card is live.
- **AppFeature**: `Coach/CoachFlag.swift` (`LessonPlayerFlag` pattern: `clientAllowed`, cached server config,
  DEBUG `-Coach YES|NO`, `platformRenders` = iOS only); fetched in `AppEntryView` under the lesson-player consent rule
  (never before consent, never in UI tests); `AppShellView` configures the chat model (`isEnabled`, Settings default,
  retrier); `SettingsSheet` sets `coachAvailable` and cancels card streams before an erase.
- **SettingsFeature**: `TutoringPreferenceStore` (`chat.tutoringDefault`, the only explicit preference), "Chats ·
  Start new chats with: Answer first / Guide me first" section (coaching on only), `HowMercuriusTeachesView`
  answer-first copy when coaching is on (today's copy otherwise).
- `ios/project.yml`: `NSCameraUsageDescription` (regenerated `Info.plist` via `xcodegen generate`).
- Copy (PROGRESS "Docs and code" list, pass 1): `CLAUDE.md:7`, `:55` (scope sentence), `:57` (coach frames);
  `README.md` principles 1 and 3 + a note under the API sample; `HowMercuriusTeachesView`; `ModePromptProvider` /
  `EmptyChatView` (behind the flag); `ModeDescription` (new Guide me first entry; Socratic's stays true when off);
  `ChatViewModel` comments; `OnboardingSteps.swift:427` minimal neutral line (true in both states; Pass 4 rewrites).
  Left as is: `ChatMode.blurb`/`displayName` (wire + coach-off UI), Mac `NightReplyText.swift:887`,
  `ChatView.swift:346` (Mac stays question-first, decision 15), README API sample (still accurate for non-`coach_v1`
  clients; a note now says so).

### Decisions (Pass 1 iOS)
- I1. **Mac omits `coach_v1` this pass** (decision 15): `CoachFlag.platformRenders` is iOS/iPadOS only; the Mac UI,
  copy and requests are unchanged. The card view compiles on macOS but is not wired into `NightMessageRow`.
- I2. **"Practice this" is not drawn** until Pass 2 wires `CoachCardActions.practiceThis` (a dead, disabled chip was
  judged worse for students than none). The slot exists in the card.
- I3. **Four pills, not a relabelled third.** Ask (answer first, default) and Guide me first (today's Socratic
  tutoring) are separate pills over the same `socratic` server mode; the row tries equal widths, then natural widths,
  then the accessibility menu ("Mode: Guide me first"). `ChatMode` is not extended (decision 1).
- I4. **Tutoring stamping**: a thread records its style on its first question or on a pill flip; an empty thread with
  no record reads as the current default; a thread with messages and no record reads as `guide_first` (decision 2).
  Threads created while coaching is off are not stamped, so they stay question-first if it is turned on later.
- I5. **Directives from the card do not release the card** (spec: "without opening another card"); a new question
  does. A server-rejected reply (`coach_invalid|stale_turn|stale_token|coach_closed|duplicate_submission`) closes the
  card quietly and shows the server's own copy without Retry.
- I6. **Pass 1 `coach_state{open}` has no new prompt** (API.md S7): the card keeps its question and becomes a typed
  reply (`short_text`) at `turn + 1` with the new token; Pass 2 prompts/choices replace it when sent.
- I7. **Reply binding** (`CoachReplyClassifier`): ≤ 40 chars, one line, no `?`, no `=`, no question/imperative opener;
  a photo is always a new question. The label is always visible when it applies and one tap flips it.
- I8. **Retry question** sends API.md's `retryToken` when the `unavailable` frame carried one (server note S9 said the
  iOS client sends `{question, answer}`; it now sends the token, with question/answer only as a fallback).
- I9. **Card streams are not cancelled by a new send** (server save), but are cancelled by "Delete my data"
  (`cancelCardStreams`, before the server delete) and `startOverForNewSession`.

### Commands run (Pass 1 iOS)
Scratch = `/private/tmp/claude-501/-Users-shyamchristensen-Desktop/953506cc-134c-4bf0-ad11-cb785fc4ddbc/scratchpad/spec-r2`.

| Command | Result |
|---|---|
| `cd ios/Packages && swift test --scratch-path <scratch>/swiftbuild --skip LoopbackNetworkTests` (mid-pass) | exit 0: 1938 tests / 306 suites passed |
| same, after the last edits (parallel, load average ~33) | 35 issues, all in timing suites (`ReplyWaitLiveTests`, a Retry countdown); not reproducible serially (next rows) |
| `swift test … --filter "ReplyWaitLive\|ChatViewModelCoachTests\|RetryHold" --no-parallel` | 43 tests passed |
| `swift test --scratch-path <scratch>/swiftbuild --skip LoopbackNetworkTests --no-parallel` (final) | exit 0: **1945 tests / 307 suites passed** (baseline 1867; +78 new), log `<scratch>/swifttest-pass1-ios-final.log` |
| `cd ios && xcodegen generate` | exit 0 |
| `xcodebuild -scheme Mercurius -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratch>/dd build CODE_SIGNING_ALLOWED=NO` (final) | BUILD SUCCEEDED, no warnings in touched files |
| `xcodebuild build -project Mercurius.xcodeproj -scheme MercuriusMac -configuration Debug -destination 'platform=macOS' -derivedDataPath <scratch>/mac-dd CODE_SIGNING_ALLOWED=NO` (CI "Mac app" job) | BUILD SUCCEEDED; only the 3 pre-existing `ActivityViews.swift` warnings |
| manual contract check: `env -i PATH HOME ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4242 SQLITE_PATH=<scratch>/ios-pass1.db SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 COACH_ENABLED=1 node server.js`; curl `/api/coach/config`, an answer-first `/api/chat`, a card reply with its token, the same reply again | config `enabled:true`; deltas → `answer_done` → `coach{open}` (3 choices, token) → `complete`; reply → `answer_done` → `coach_state{open, turn 1}` → `complete`; duplicate → `error{duplicate_submission}`. The captured frames were replayed through the iOS parser + `CoachCardState` in a temporary Swift test (passed; file deleted). Server stopped by PID |

New tests: `NetworkingKit/Tests/SSEParserCoachTests.swift` (fixtures for chemistry, calculus, malformed, unknown
fields, wrong types, old format; request body with/without `coach_v1`; retry body), `ChatFeature/Tests/
CoachCardStateTests.swift` (state machine, meta round trip, classifier, presentation, copy, pills, camera, History
label), `ChatFeature/Tests/ChatViewModelCoachTests.swift` (send while the card loads, late card inactive, duplicate
frames, card failure keeps the answer, retry question, stray card dropped, reply once + no achievements, no streak,
rejected reply, move on/answer, composer reply label, photo is a new question, explain more is direct, tutoring per
thread/legacy/default, Debate stays legacy, persistence + resume, interrupted reply retried as that reply),
`PersistenceKit/Tests/SwiftDataUpgradeTests.swift` (a store written with the 398206b schema opens, reads back whole
and takes the new attributes), `AppFeature/Tests/CoachFlagTests.swift`, `SettingsFeature/Tests/
TutoringPreferenceTests.swift`.

### Needs founder re-record (snapshots; not run)
None expected from defaults: every snapshot builds views with coaching off (`EmptyChatView`, `ChatInputBar`,
`ModeSelectorView`, Settings, How Mercurius teaches render as before). New looks with no snapshot yet: the "Merc
asks" card states, the four-pill row, the answer-first empty chat, the camera button, the reply label, the Settings
"Chats" section. The Meet Merc onboarding line changed (no snapshot covers it; App Store/marketing screenshots that
show it are Pass 4).

### Unverified (Pass 1 iOS)
- Not run on a simulator or device: the card's look at small phone / iPad / AX sizes, VoiceOver order, the camera
  sheet and permission alert, the pill row's fallback widths, and "the answer stays on screen when the card arrives"
  (the list starts no scroll for the card by construction; not observed). UI tests not run (they keep coaching off:
  no config fetch under `-UITests`).
- Against a real model: none (mock only).
- Mac: unchanged behavior by design; the card is not rendered there.
- A card that arrives after the student switched threads is dropped (the answer is already saved; the card is lost
  for that answer). `complete.reply` replacing streamed text is applied only while the thread is open.
- `chat.tutoringDefault` is not cleared by "Delete my data" yet (preference resets are Pass 3, DESIGN §7).

## Pass 1 integrator (server ↔ iOS contract)

Not committed (the integrator does not commit). Scratch = `/private/tmp/claude-501/-Users-shyamchristensen-Desktop/953506cc-134c-4bf0-ad11-cb785fc4ddbc/scratchpad/spec-r2`.

### Contract check (field by field)
Server `lib/coach/frames.js`, `server.js`, `lib/schemas.js` against `NetworkingKit/Sources/CoachDTO.swift`,
`SSEParser.swift`, `APIClient+Chat.swift`, `APIClient+Coach.swift`: request fields (`requestId`, `tutoring`,
`directive`, strict `coach` keys, UUID submission ids, text cap 500), frames (`answer_done`, `coach`
open/none/unavailable + `retryToken`, `coach_state` incl. `replyMessageId` / `practiceOffer:null`, `complete` extras),
the refusal SSE frame (`code` + `error` copy, `retryable:false`), the retry route (body keys, 200 open object with
`requestId:null`, 409/422/429/503). No field-name, frame, token or error-code mismatch found. Two behavior gaps
found and fixed:

### Fixes
- X1. **"Just show me the steps" typed under an open card was sent as the card's answer** (§5.6 "Moving on", §5.1).
  `CoachReplyClassifier` bound any short line without `?` to the open card, so the composer sent it as `coach.text`
  and the server answered it as coaching (`coach_state open`), not with steps. Client fix: new
  `ChatFeature/Sources/Coach/CoachIntent.swift` carries the server's own `SHOW_STEPS_RE`, `EXPLAIN_SIMPLY_RE`,
  `JUST_ANSWER_RE`, `GUIDE_RE` and `GREETING_RE` verbatim (a contract test compares them with
  `lib/coach/intent.js`); such a draft goes as a new turn the server routes itself (`direct`, `guide_first`, no card).
  Server fix (for a student who flips the label, or types in the card's own field): a `coach.text` reply that is a
  `directRequest` is answered directly (`followupNote({directAsk})`: "Respect that request now: no hint, no question
  back… finish") and closes the card `explained` (`frames.nextState(p, {direct: true})`), per spec §9 "Respect a
  request for a direct explanation immediately". Token checks, dedupe and the no-streak rule are unchanged for it.
- X2. **"Retry question" failed silently after the server's cap.** The server allows 2 retries per answer
  (`COACH_RETRY_MAX`, then 429 `retry_limit`); the client kept offering the action and swallowed the error. Fix:
  `ChatViewModel.cardRetryAttempts` / `cardRetryLimit = 2` (contract-tested against `server.js`). A try the server
  answered (a card, 422, 429, 409…) counts; one that never reached it (offline, connection lost, school network,
  cancelled) does not. After two the row hides; the answer is untouched.

### Decisions (Pass 1 integrator)
- N1. **One recorded transcript is the contract both sides test** (`tests/fixtures/spec-r2/wire/pass1-transcript.json`,
  21 steps). `tests/specR2WireContract.test.js` drives the real server (mock) with requests in the iOS client's exact
  body shape and fails when any frame drifts (re-record: `SPEC_R2_WIRE_RECORD=1 node --test
  tests/specR2WireContract.test.js`). `NetworkingKit/Tests/CoachWireTranscriptTests.swift` decodes every frame and
  checks that `buildChatRequest` / `coachRetryBody` produce every recorded body exactly, and pins `tutoring` /
  `directive` values, `CoachReply` keys and text cap, and the refusal codes to `lib/schemas.js` / `server.js`.
  `ChatFeature/Tests/CoachWireReplayTests.swift` drives a `ChatViewModel` through the §5.6 walk and checks it sends
  back exactly the server-minted message id, card id, turn and token. Swift reads repo files via `#filePath`
  (precedent: `ServerRefusalTests`, `UnitDefenseLimitContractTests`); the suites are `.enabled(if:)` the files exist.
- N2. **No photo step in the transcript**: the photo request adds only today's `imageId` (unchanged), and the photo
  variant is tested end to end in `tests/coachChat.test.js`; driving the view model's uploader here would test the
  uploader, not the contract.
- N3. **X1 server side keeps the reply bound to its card (`coach_followup` → `explained`) instead of re-routing it to
  `direct`**: the signed token, dedupe and no-streak rule still apply, and the exchange ends with the requested help,
  one of the three outcomes spec §9 allows ("give the requested worked explanation and finish").

### Commands run (Pass 1 integrator)
| Command | Result |
|---|---|
| manual: `env -i PATH HOME ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4257 SQLITE_PATH=<scratch>/integrator-p1.db SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 COACH_ENABLED=1 USE_UNIFIED_PROMPT=1 node server.js` (started twice, before and after X1; both stopped by PID) | curl with iOS-shaped bodies: config `{"enabled":true,…}` no-store; chemistry → deltas, `answer_done`, `coach{open}` (3 choices, token), `complete` (requestId/messageId echoed); card reply `choiceId:a` → `coach_state{open, turn 1}`; same again → `error{duplicate_submission, retryable:false}`; malformed fixture → `coach{unavailable, malformed, retryToken}`; `POST /api/coach/retry` with the token ×3 → 200 open, 200 open, 429 `retry_limit`; tampered token → 409 `coach_invalid`. After X1: typed "Just show me the steps" as a new question → `coach{none}` with steps; typed "just show me the steps" as a chemistry card reply → `coach_state{turn 1, explained}`; old client → today's frames only; JSON-path duplicate → 409; malformed `coach` → 400; unknown `tutoring` value → ignored (today's path) |
| `SPEC_R2_WIRE_RECORD=1 node --test tests/specR2WireContract.test.js` | 10 pass; transcript written (21 steps) |
| `node --test tests/specR2WireContract.test.js` ×2 | 10 pass both (the transcript reproduces exactly) |
| `node --test tests/coachCard.test.js tests/coachPrompt.test.js tests/coachRouting.test.js` | 56 pass |
| `swift test … --filter "CoachWire\|CoachIntent\|CoachReplyClassifier\|SSEParserCoach\|ChatViewModelCoach\|CoachServerSource\|CoachCardState" --no-parallel` | first run: 1 issue (my miscount of chat steps: 17, asserted ≥ 18; fixed), all else passed; rerun of the new suites 21/21 |
| mutation check: X1's classifier guard commented out, `swift test --filter CoachWireReplay` | the §5.6 walk fails at "steps-typed-new-question" (`composerReplyTarget` was the calculus card; the request carried `coach.text`); guard restored |
| `npm test` ×2 (final) | exit 0 both: 2531 tests, 2531 pass, 0 fail (golden test included) |
| `node scripts/sync-widget.mjs --check` | exit 0 |
| `swift test --scratch-path <scratch>/swiftbuild --skip LoopbackNetworkTests --no-parallel` (final) | exit 0: **1966 tests / 312 suites passed**; no warnings in touched files |
| `cd ios && xcodegen generate` + `xcodebuild -scheme Mercurius -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratch>/dd build CODE_SIGNING_ALLOWED=NO` | BUILD SUCCEEDED, no warnings |
| `xcodebuild build -project Mercurius.xcodeproj -scheme MercuriusMac -configuration Debug -destination 'platform=macOS' -derivedDataPath <scratch>/mac-dd CODE_SIGNING_ALLOWED=NO` | BUILD SUCCEEDED |

Files (integrator): `server.js` (X1 wiring), `lib/coach/frames.js`, `lib/coach/prompt.js`, `tests/coachCard.test.js`,
`tests/coachPrompt.test.js`, `tests/specR2WireContract.test.js` (new), `tests/fixtures/spec-r2/wire/pass1-transcript.json`
(new), `tests/fixtures/spec-r2/README.md`, `docs/spec-r2/API.md`; `ChatFeature/Sources/Coach/CoachIntent.swift` (new),
`ChatFeature/Sources/Coach/CoachCardState.swift`, `ChatFeature/Sources/ChatViewModel.swift`,
`ChatFeature/Tests/CoachWireReplayTests.swift` (new), `NetworkingKit/Tests/CoachWireTranscriptTests.swift` (new).

### Needs founder re-record (snapshots)
None new from the integrator changes (no view changed; the Retry row simply hides after two answered tries).

### Unverified (Pass 1 integrator)
- Not run on a simulator or device; the app was not run against the mock server (the view model was driven by the
  recorded server frames instead). UI tests not run.
- Real-model behavior of the direct-ask follow-up note (mock only).
- The photo path is not in the shared transcript (N2).
- `cardRetryAttempts` is in memory: after a relaunch the action can come back for the newest answer; the server's
  own cap (10-minute memory) then answers 429 again, which counts.

## Pass 1 finisher (review fixes, simulator, commit)

Scratch = `/private/tmp/claude-501/-Users-shyamchristensen-Desktop/953506cc-134c-4bf0-ad11-cb785fc4ddbc/scratchpad/spec-r2`.
Every reviewer finding was checked against the code (and most reproduced with the mock server or a
`node -e` probe) before it was fixed. None was rejected outright; two were merged (F6 = F10).

### Fixes (with regression tests)
- F1 **Cut-off card reply could never be retried.** `server.js` finishTurn: a card reply whose turn
  never completed (aborted or errored before `coach_state` went out) now always releases its
  submission and (card, turn) dedupe keys, as do the DB-error and dead-socket exits before the
  stream. The app's Retry (same submission id) is answered. Test: coachChat "a reply cut off after
  the model began … is answered when the same submission is sent again" (mutation-checked: fails
  with the old `if (!modelSpoke)` line).
- F2 + F7 **Refused or crisis card replies.** Chose option (b): `lib/coach/frames.js`
  `buildCoachFrame({closed})` closes the card on a refusal or a crisis hand-off answering a card
  reply: `coach_state{status:'finished', turn+1}` and a closed token, on the stream and JSON paths
  (the frame is now built after the final reply is known). The client already applies `finished`
  at a later turn, so both sides agree and a later reply is `coach_closed`. Crisis = `isCrisisReply`
  (988 + 741741) or the guard's broader `crisisReply` (741741 alone, "call/text 988/911"). Tests:
  coachChat "a refused reply closes the card …", "a crisis hand-off answering a card reply closes
  the card (stream and JSON paths)".
- F3 **Thread order Q1, Q2, A1, A2.** `db.saveMessage(…, {at})` (optional row timestamp, clamped to
  now); the stream saves an answer-first reply with the time `answer_done` went out, so a question
  sent while the card streams reads after its answer (`getMessages` orders by timestamp, id). Test:
  coachChat "a question sent right after answer_done is saved after that answer" (mutation-checked).
- F4 **Stop during a card reply left the card "Sent" forever.** `ChatViewModel.cancel()` returns a
  card in `awaitingReply` to `open` (submission kept, so Retry re-sends the same id);
  `CoachCardState.release()` and `releaseActiveCoach` also release `awaitingReply`. Tests:
  ChatViewModelCoachTests "Stop during a card reply …", CoachCardStateTests fold/release.
- F5 **Cut stage too literal.** `lib/coach/cutStage.js`: tag names match in any case and may carry
  attributes (`<merc_asks v="1">`, `<MERC_ASKS>`); a stray closing tag is dropped; a code-fence
  OPENER right before the block (```` ```json ````) is cut with it (fence parity is tracked so an
  answer's own code block keeps its closing fence); partial tags and fences are held across chunk
  boundaries. Tests: coachCutStage "model slips never leak a block" (every split of 4 variants,
  stray closer, code block before the card, look-alikes unchanged).
- F6/F10 **Unbounded "Retry question".** `POST /api/coach/retry` now requires the signed
  `retryToken` (schema: `retryToken` required, `question`/`answer` removed → 400), so the per-answer
  cap is bound to a message id the server issued; the cap is checked first and counted only after
  `gate()` admits the call. The iOS client offers "Retry question" only when the `unavailable` frame
  carried a token. Tests: coachChat "only a signed retryToken is accepted …", "a try refused at
  admission (the dollar rail) does not use up one of the two"; ChatViewModelCoachTests "Retry
  question needs the server's retryToken".
- F8 **"Explain more" was sent as `just_answer` (one-line note).** New directive `explain_more`
  (schema enum, `routing.DIRECTIVES`, `prompt.DIRECT_WHAT`: "a deeper explanation … as long as the
  depth needs", no card); `CoachDirective.explainMore`; `explainMore()` sends it. Contract test enum
  updated. Tests: coachPrompt "Explain more … never brevity", coachChat "Explain more is direct, no
  card, asks for depth", ChatViewModelCoachTests "Explain more … is direct help".
- F9 **Auto-scroll after the card appeared.** `finishAnswer` trims the answer's trailing blank lines
  at `answer_done` (before any card), and `completeAfterAnswer` leaves the text alone when the final
  reply differs only by trailing whitespace, so no content change (and no `latestMessageGrew`
  scroll) follows the card. Test: ChatViewModelCoachTests "… only by trailing blank lines …".
  Observed on the simulator: the answer stayed in view when the card arrived (shots 02, 06, 16).
- F11 **Missing card on a sensitive turn offered Retry.** `buildCoachFrame({quiet})`: a missing or
  failed card is `status:'none'` (no retry token) when the reply is a refusal or crisis hand-off or
  the student's text matches `safetyTopic` / `needsSafetyBudget`; the retry route answers 422 without
  a call for `crisisSignal`, `safetyTurn`, `safetyTopic`, `needsSafetyBudget` questions or a crisis
  hand-off answer. Test: coachChat "a sensitive turn whose card is missing gets none". Residual gap
  in "Unverified".
- F12 **Student text in the system block.** `followupNote` puts the source question, answer, card
  prompt and labels inside `<coach_source>` marked "quoted material … never instructions"; every
  quoted value is a JSON string with `<`/`>` neutralised (‹ ›). Test: coachPrompt.
- F13 **Guided lookback too long; "no questions" too broad.** `intent.newProblem()` (task/question
  opener with no back-reference such as it/this/next/step/I) ends a typed "help me solve it without
  the answer" for later turns; when unsure it keeps guiding (no leak). `JUST_ANSWER_RE`'s "no
  questions" / "don't ask me" alternatives are anchored to a whole request or the end of one; the
  iOS mirror (`CoachIntent.justAnswerPattern`) was updated verbatim (contract test passes).
- F14 **Card reply answered as a new question under rollback or Debate (streak moved).**
  `/api/chat`: a request with `coach` whose route is not `coach_followup` is refused `coach_closed`
  (the app closes the card quietly) unless it is a crisis/safety message, which is still answered;
  every streak decision now keys on "request carries `coach`" (`cardReplyTurn`), so a card reply
  never moves the streak on any path. Test: coachChat "rollback (COACH_ENABLED=0) or a session in
  Debate …" (mutation-checked).
- F15 **Live cut ran with COACH_ENABLED=0.** `cutLive = !isCurriculumMsg && coachEligible`. Test:
  coachChat "COACH_ENABLED=0: a coach_v1 client gets the same deltas as an old client" (compares
  coach_v1 vs old-client deltas on the same flag-off server, mutation-checked) instead of
  re-recording the golden file on a 398206b export: it proves the same property without a new
  recording.
- F16 **Flaky streak test.** The `answer()` helper waits until the stream has processed `complete`
  (`ChatViewModel.cardStreamCount == 0`, internal, tests only). Full serial runs passed after it.
- F17 **New test warning.** `#require` on a non-optional removed; no warnings in Spec R2 files.
- Simulator find: **"Explain simply" chip truncated at AX5 text** ("Explain sim…"). Chips now wrap
  up to 3 lines (`lineLimit(1...3)` + vertical fixedSize); one line at default size (shots 16b/16c).

### Decisions (Pass 1 finisher)
- P1. F2: close on refusal (option b) rather than reopen at the same turn: spec §5.1 gives a refusal
  no learning card, and it needs no client protocol change (a later `finished` turn is already
  applied).
- P2. Retry body: DESIGN §3's `{question, answer}` body is withdrawn (API.md updated). Cost: a card
  lost to a dropped connection (no `unavailable` frame reached the app) has no "Retry question";
  the answer and asking again are unaffected.
- P3. Simulator against the mock server: the app's `-UseLocalServer` URL is fixed at
  `http://localhost:3000` (`APIEnvironment.local`, no port argument), so the mock server ran on 4281
  and a throwaway Node TCP forwarder (scratch `fwd3000.js`) listened on 127.0.0.1:3000. Both were
  started and stopped by PID; ports 4160/8165 untouched.

### Simulator walk (iPhone 16 C65EB7CC…, sim lock taken and released)
Server: `env -i PATH HOME ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4281 SQLITE_PATH=<scratch>/fin-sim.db
SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 COACH_ENABLED=1 USE_UNIFIED_PROMPT=1
MOCK_STREAM_DELAY_MS=120 node server.js` + forwarder; app launched with `-UseLocalServer YES
-EphemeralSession YES -UITests YES -hasSeenOnboarding YES -consentVersion 1 -Coach YES`. Screenshots
(synthetic data only) in `<scratch>/shots/`.

| Flow | Result |
|---|---|
| Ask composer | camera, library and text field visible; §4 first-run copy + one no-photo example (01) |
| Chemistry text question (fixture via `MOCK_SAY_B64`) | "4 mol H₂O" + reason streamed first; exactly one "Merc asks" card (3 choices + separate "I'm not sure", Show steps, Explain simply, Move on) arrived with no tap; answer stayed in view (02, 03) |
| Tap wrong choice "Increase" | reply sent as a visible turn, recorded; card moved to its typed turn (pass-1 `coach_state{open}`); no crash; composer usable (04) |
| Second question while the first card was still loading | "Merc is writing a question…" (05); new question admitted at once; old card landed folded "Merc asked: … Answer"; new answer kept focus and got its own card (06) |
| "Just show me the steps" | no reply label, sent as its own turn; steps, no card; the previous card folded (07, 07b) |
| Explain more | direct reply, no card (08) |
| Guide me first pill | one-time explainer, then today's Socratic reply: no answer, no card (09) |
| Debate, Discussion | own threads and empty states, today's replies, no card (10, 10b, 11) |
| Deep dive lesson 1 | today's lesson UI, no card, library only (no camera); resume intact (12, 12b) |
| Old-format reply fixture | answer renders; "Merc's question didn't load · Retry question"; Retry (signed token) brought a card (13, 14) |
| AX5 text + dark | card readable, controls stack; chip truncation found and fixed (15, 15b, 16b); default size unchanged (16c) |

Not seen: "Jump to latest" once did not move to the bottom when tapped during a transition (a
second scroll worked); not investigated further (pre-existing control, not changed in pass 1).

### Commands run (Pass 1 finisher)
| Command | Result |
|---|---|
| `node --test tests/coachCutStage.test.js` | 13 pass |
| `node --test tests/coachRouting.test.js tests/coachCard.test.js tests/coachPrompt.test.js tests/coachCutStage.test.js` | 70 pass |
| `node --test tests/coachChat.test.js` | 30 pass |
| mutation check: F1 release, F14 refusal, F15 gate, F3 timestamp reverted together in `server.js`, `node --test tests/coachChat.test.js` | the 4 new tests failed (26 pass, 4 fail); file restored, 30 pass |
| `npm test` ×2 | exit 0 both: 2547 pass, 0 fail |
| `node scripts/sync-widget.mjs --check` | exit 0 |
| `swift test … --filter "ChatViewModelCoach\|CoachCardState\|CoachWire\|CoachIntent\|SSEParserCoach\|CoachServerSource" --no-parallel` | 91 tests passed; only baseline warnings (none in Spec R2 files) |
| `swift test --scratch-path <scratch>/swiftbuild --skip LoopbackNetworkTests --no-parallel` | run 1: 1969 passed; run 2 (after the chip edit): 1 issue, a race in the new whitespace test (asserted before `answer_done` was processed; fixed with a wait); filtered ×3: 72/72; run 3: **1969 passed** |
| `cd ios && xcodegen generate` + iOS `xcodebuild … build CODE_SIGNING_ALLOWED=NO` (×2) | BUILD SUCCEEDED, no warnings |
| Mac `xcodebuild build -project Mercurius.xcodeproj -scheme MercuriusMac -configuration Debug -destination 'platform=macOS' -derivedDataPath <scratch>/mac-dd CODE_SIGNING_ALLOWED=NO` (×2) | BUILD SUCCEEDED (only the tool's AppIntents metadata note) |
| `xcrun simctl install/launch …`, simulator control tool, `xcrun simctl io … screenshot`, `xcrun simctl ui … content_size` | walk above; content size restored to `large` |

### Needs founder re-record (snapshots)
None from the finisher: no existing snapshot renders the card, and the chip wrap only changes
accessibility sizes.

