# Spec R2 handoff (Answer → Understand → Practice → Review)

For the founders. Branch `spec-r2` in `/Users/shyamchristensen/Developer/merc-spec-r2`, five local
commits on top of `main` 398206b (nothing pushed, deployed or published):

| Commit subject | What |
|---|---|
| Spec R2 pass 1: Answer and ask | answer first + one automatic "Merc asks" card, Ask tab, camera |
| Spec R2 pass 2: Adapt and practice | the card reacts to the reply; "Practice this" / "Try one on your own"; server grading |
| Spec R2 pass 3: Study and Progress | opt-in saved topics on the device, Quick review, Build a test, Choose a topic, Progress |
| Spec R2 pass 4: Launch | onboarding lands on Ask, pilot recorder, metrics, launch kit, this handoff |
| Spec R2: final review fixes | whole-branch review: 2 major + 22 minor fixes (card focus after reload, exact whole-number grading, cards readable with coaching off, late cards saved to their thread, units, token/memory limits); see `PROGRESS.md` "Final review (whole branch)" |

Use `git log --stat 398206b..spec-r2` for the exact file list of each pass. The running log with every
decision, command and result is `PROGRESS.md` (repo root); the design is `docs/spec-r2/DESIGN.md`; the
wire contract is `docs/spec-r2/API.md`.

Everything below that involves the AI was checked with **mock model replies only**. Nothing here is
evidence of real-model accuracy, card quality or speed.

---

## 1. What changed

### A first-time student (coaching on)

1. The same required screens as today: Meet Merc (new sentence: "Your study tutor with an AI literacy
   mission…"), age (under-13 block unchanged), the data disclosure, "What Merc can't do".
2. "Got it" opens **Ask** ("What are you working on? Type a question or snap a photo. I'll give you the
   answer, then ask one quick question about how it works.") with one tappable example. No course choice,
   no reminders prompt. The tab bar is **Ask · Study · Progress · Learn AI**.
3. A question (typed or photographed) gets the **answer first** (a problem with several steps of working
   shows the working and ends on the bold result, since 2026-12-28), then one "Merc asks" card under it:
   a short reasoning question with 2–4 choices, "I'm not sure", "Show steps", "Explain simply",
   "Practice this" and "Move on". Nothing has to be tapped: the composer is always free, and the next
   question just works. Ignoring a card costs nothing and is never counted as a failure.
4. A wrong pick gets a smaller question; two misses get the worked explanation; three replies close it.
   After a close: "Try one on your own" (a fresh problem on the same skill, graded by fixed rules on the
   server) and "Save for review".
5. Saving topics is opt-in ("Save topics" / "Not now"). Saved skills stay on the phone and feed Study
   ("Practice this week's questions", "Build a test", "Choose a topic") and Progress (only first answers on
   fresh practice/test questions count; help from Merc and skipped cards never count).
6. "Guide me first" (today's question-first tutor) is one tap away in the mode menu, next to Debate and
   Discussion. Learn AI keeps Basics, Deep dive, lesson checks and certificates.

With coaching **off** (production until you set `COACH_ENABLED=1`) a new install sees today's app: Your
path, the Home doorman, Chat · History · New Chat · Curriculum. Two differences for everyone: the new
Meet Merc sentence, and on a first run "Got it" waits up to 1.5 s for the coaching switch before Your
path.

### An existing user (upgrade)

- No gate again; consent version unchanged. Chats, modes, lesson progress, certificates, streak,
  achievements, reminders, Settings and Delete my data all survive (walked on a simulator from a 398206b
  build: `PROGRESS.md` "Pass 4 finisher", flow 1).
- **Old chats stay question-first** ("Mode: Guide me first"); **new ordinary chats start answer-first**.
  Nobody had an explicit question-first setting before (there was none), so the new default applies; the
  new Settings row "Start new chats with: Answer first / Guide me first" is the explicit choice and is
  respected from then on.
- Launches open on Ask (a recently used tab still wins, so a lesson in progress reopens where it was).
  Home is still there from the Home button in Ask's and Learn AI's headers.
- Replies to a "Merc asks" card earn no XP and never touch streaks, achievements or rank.
- The Mac keeps today's question-first chat (it does not render the card yet). The web widget and `/app`
  are unchanged. Shipped 2.3.x apps keep today's tutor even after `COACH_ENABLED=1` (they never declare
  the capability).

---

## 2. Files changed and important architecture decisions

Server (`server.js` is the Railway service; the key is used only through `lib/claudeCall.js`):
- `lib/coach/` — `config.js` (switch + `GET /api/coach/config`), `routing.js` + `intent.js` (which turns
  get a card), `prompt.js` (answer-first prompt built from today's prompt by exact swaps; the cached
  prompts of Guide me first and old clients are byte-identical to 398206b, pinned by
  `tests/specR2PromptGolden.test.js`; Guide me first also gets `lib/fitNote.js` after them),
  `cutStage.js` (cuts the card block out of the stream), `card.js` (strict validator), `token.js` (signed
  card state, no new tables), `frames.js` (follow-up decisions, metric labels), `outcome.js`, `dedupe.js`.
- `lib/practice/` — item writing (keys sealed in a token), `grade.js` + `numeric.js` (deterministic
  grading, units), `memory.js` (24 h duplicate memory), `routes.js`.
- `lib/metrics.js` — `coach_card_total`, `coach_reply_total`, `coach_retry_total`,
  `coach_card_ready_seconds`. `lib/schemas.js`, `lib/anthropicMock.js` (mock replies for tests).
- `scripts/measure-coach-latency.mjs` — the founder's latency tool (local server only).

iOS (`ios/Packages/…`):
- `ChatFeature/Sources/Coach/` — the card's state machine (`CoachCardState`), views, the local pilot
  recorder `CoachTelemetry.swift`; `ChatViewModel.swift` (answer first, card frames, replies, Move on,
  practice hand-off); `Practice/` (practice sheet).
- `StudyFeature/` (new package) — on-device study bank in its own SwiftData store, Study and Progress,
  scoring eligibility (`Sources/Scoring/`).
- `AppFeature/Sources/` — `AppShellView.swift` (four tabs), `OnboardingFlow.swift` / `OnboardingSteps.swift`
  (Ask landing, Meet Merc), `AppEntryView.swift` (`landsOnAsk`, `resolveAskLanding`), `SettingsSheet.swift`.
- `NetworkingKit/Sources/APIClient+Coach.swift` and `CoachDTO.swift` (wire types).
- `ios/project.yml` — camera usage string (xcodegen; no pbxproj edits). Bundle id, deployment target,
  signing and dependencies unchanged.

Key decisions (numbers refer to `PROGRESS.md` "Decisions"):
- **No new chat mode on the wire** (1): "Ask" and "Guide me first" are two tutoring styles of the existing
  ordinary (`socratic`) thread, so old servers and old threads keep working.
- **One streamed call per answer** (8): the card rides in the same model call; a card reply is a normal
  counted turn; grading is code, not a model call.
- **Stateless card replies** (9): the server signs the card state; no new tables, no migration;
  `Delete my data` stays as it was.
- **Study data never leaves the phone** (10): separate store, opt-in, cleared by Delete my data.
- **Rollout flag** (16): compile-time `CoachFlag.clientAllowed` + server `COACH_ENABLED` (read by the app
  from `GET /api/coach/config`) + DEBUG `-Coach YES|NO`. Server default: on in development/tests, **off in
  production**.
- **Ask landing follows the switch only** (Pass 4 finisher I-P4-F1): roll back and everyone opens on Home
  again; saved Study data keeps its tabs so nothing becomes unreachable.
- **No marketing-site edits on this branch** (Pass 4 P4S1): Netlify deploys `main`; the site copy is
  standalone in `launch/website-copy.md`, to apply after the release is live.

---

## 3. The demo paths and how to reproduce them

### The 30-second chemistry demo (automatic question, one adaptive recovery, one independent attempt)

1. Snap (or type) "If 5 mol H₂ react with 2 mol O₂, how much water forms?"
2. The answer appears first: **4 mol H₂O**, oxygen runs out first. The "Merc asks" card appears under it
   by itself ("If you added another 3 mol of hydrogen without adding oxygen, what would happen to the
   amount of water?").
3. Tap "Increase" (wrong). Merc explains what that would mean ("the extra hydrogen would need oxygen to
   react with") and asks a smaller question on the same card ("After the original reaction finishes,
   which reactant is missing?"). Tap "Oxygen": "Exactly… the yield stays at 4 mol." The card closes.
4. Tap "Try one on your own": "6 mol H₂ and 5 mol O₂…" with the answer hidden. Type "6 mol". Graded
   correct by fixed rules; it counts as one independent result in Progress (the two card taps do not).

### The "ignore it" path

Same first question; do nothing with the card; type the next question at once. It is answered with its
own card. No nag, no extra model call while idle, no streak or score change, nothing recorded as a
failure.

### Reproduce (mock only; no key, no cost)

Exact, end to end, both paths, as the app sends them:

```bash
cd /Users/shyamchristensen/Developer/merc-spec-r2
node --test tests/specR2Pass4WireContract.test.js          # real server + mock model, records counts
cd ios/Packages && swift test --skip LoopbackNetworkTests --filter DemoWireReplay   # the app's real APIClient + view models
```

On the simulator (shows the screens; the mock writes generic text unless scripted):

```bash
# terminal 1 — the app's -UseLocalServer address is http://localhost:3000
env -i PATH="$PATH" HOME="$HOME" ANTHROPIC_MOCK=1 NODE_ENV=development PORT=3000 \
  SQLITE_PATH=/tmp/merc-demo.db SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 \
  SESSION_PER_MIN=60 COACH_ENABLED=1 USE_UNIFIED_PROMPT=1 DATABASE_URL= DISCORD_WEBHOOK_URL= node server.js
# terminal 2 — build (as in PROGRESS.md), then:
xcrun simctl install booted <derivedData>/Build/Products/Debug-iphonesimulator/Mercurius.app
xcrun simctl launch booted com.mayoailiteracy.mercurius.native -UseLocalServer YES -EphemeralSession YES
#   add -hasSeenOnboarding YES -consentVersion 1 to skip onboarding; -Coach YES forces the card on in DEBUG
# the exact §5.6 chemistry card: type the question followed by the scripted tag printed by
node -e 'const f=require("./tests/fixtures/spec-r2/followup-chemistry.json");console.log(f.question+" MOCK_SAY_B64:"+Buffer.from(f.card).toString("base64"))'
```

The `MOCK_SAY_B64:` tag shows in the student's bubble, so mock screens are rehearsal only, never art.
Stop the server with Ctrl-C and delete `/tmp/merc-demo.db*`. For real screenshots and the screen
recording use a local server with your own key (`launch/capture-checklist.md`).

---

## 4. Tests and builds

Latest runs (final review finisher; exact commands and logs in `PROGRESS.md` "Final review (whole branch)"):

| Check | Result |
|---|---|
| `npm test` (node --test) | 2796 / 2796 pass (run alone, twice); one run during a parallel `swift build` had a timing flake in `homeworkGuardRedos` (890 ms > 500 ms; untouched file; passes alone) |
| `cd ios/Packages && swift test --skip LoopbackNetworkTests --no-parallel` | 2178 tests / 343 suites passed (after the Retry fix below) |
| iOS build (`xcodebuild -scheme Mercurius … CODE_SIGNING_ALLOWED=NO`) | succeeded; 3 warnings in `LessonPlayer/ActivityViews.swift` (untouched; visible on a clean derived-data compile) |
| Mac build (`-scheme MercuriusMac`) | succeeded (the same 3 LessonPlayer warnings + the AppIntents metadata note) |
| Simulator smoke check on the final-review build (6 flows: card, choice, new question, relaunch + History, Study, coaching off) | all passed; found one bug (a refused card reply came back after relaunch with a Retry that re-sent the choice as a new question), fixed with a regression test |
| Simulator walk, iPhone 16, mock server (Pass 4 finisher) | clean install on/off, interrupted first run, 398206b → spec-r2 upgrade, coach → Move on → next question, Study → Quick review → Progress, legacy features reachable, largest text size + dark: all passed |

Fixed in the final whole-branch review: a still-open card that came back dead after a relaunch,
whole-number practice answers graded with a 1 % allowance (1776 accepted for 1787), saved cards hidden
when coaching is rolled back, a late card lost when the student opened another chat, product and
millimolar units, temperature changes, feedback and retry limits that reset, a grade counter that logged
right/wrong, long non-Latin cards that could not be answered, an old client's reply cut when it merely
mentioned the card tag. Deferred items and two founder decisions are listed there.

Failures fixed in Pass 4's review: device pilot counts that disagreed with the server ("Merc was wrong"
and "Retry question"), a first reply counted twice across a relaunch, answers to "Show steps" counted as
answers to questions, a rollback that kept some students on Ask, an over-broad privacy filter in the
recorder, a store line that overstated grading, a pilot plan that assumed a phone could reach a Mac's
local server, and missing VoiceOver text during the first run's short wait. Earlier passes' fixes are in
each "finisher" section of `PROGRESS.md`.

Pre-existing / not ours: `LoopbackNetworkTests` are skipped by design (macOS 27 loopback issue, PR #89).
Two timing tests flaked once under load at baseline (passed on rerun). The 398206b build cannot start on
an unsigned simulator without `-EphemeralSession` (Keychain), same as before R2.

**Not verified** (do these before release): every real-model behavior (accuracy, card quality, the
§5.6 examples, latency, card coverage, repairs); `scripts/eval-pacing.mjs --runs 3` in both
`USE_UNIFIED_PROMPT` states; Postgres (`node scripts/pg-smoke.mjs`); iPad; iPhone SE size; VoiceOver;
keyboard navigation; reduce motion; the camera on a device; UI tests; snapshot tests (re-records listed in
`PROGRESS.md` "Needs founder re-record"); the pilot recorder in Console.app; App Store Connect's own
character counter.

---

## 5. Server, configuration, compatibility, data, cost, rollout

- **Config**: `COACH_ENABLED` (Railway; unset = off in production). Optional `COACH_SECRET` (≥ 16 chars;
  otherwise a key is generated once into the `settings` table). Existing knobs unchanged:
  `HOMEWORK_THINKING`, `SESSION_PER_MIN` (default 10/min, shared by chat and practice: a fast student can
  meet a 429 inside a minute), `COACH_RETRY_MAX`. No new tables, no migration.
- **Compatibility**: shipped 2.3.x apps, the web widget, `/app`, lessons, Basics, Debate, Discussion,
  Quiz me, certificates: unchanged (old clients' cached prompts and frames are byte-identical to 398206b;
  since 2026-12-28 their free chats get fewer of the per-turn writing reminders, `lib/homeworkGuard.js`).
- **Data**: card replies are chat messages (90 days, already declared). Practice requests send skill
  labels, a typed topic and, for "Practice this", the student's question to the server and Anthropic; the
  server keeps no practice text (24 h in-memory duplicate guard, erased by Delete my data). Saved topics
  and results never leave the phone. The pilot recorder is local only (device log, fixed allowlist of
  enum fields, no ids, no text). `/metrics` carries no text or ids.
- **Model requests per case** (mock-counted, `API.md` "Request estimate"): an ordinary question = 1
  streamed call with its card; an ignored card = 0 more; each card reply = +1; "Show steps" = 1; "Retry
  question" = 1 follow-up call (≤ 2 per answer, no turn); "Practice this" = 1 (+ ≤ 1 repair); grading =
  0; a five-question review = 1 (+ ≤ 1 repair); the demo above = 4 calls, 4 counted turns, 1 photo
  upload. No dollar figure is claimed.
- **Rollout**: merge → Railway deploys with coaching off (nobody changes) → set `COACH_ENABLED=1` →
  submit the iOS build → phased release.
- **Rollback**: set `COACH_ENABLED=0` (Railway redeploys). Every app falls back to the question-first tutor
  and opens on Home; practice routes answer 503 `coach_disabled`; chats, lessons, certificates and saved
  study data are kept (Study/Progress tabs stay for students who saved topics). Nothing is deleted.

---

## 6. Where things are

- Launch kit index: `docs/spec-r2/launch/README.md`
- Store copy (name/subtitle candidates, promo text, keywords, description, What's New, App Privacy
  reading, review notes, captions): `docs/spec-r2/launch/store-copy.md`
- Five-screen capture checklist: `launch/capture-checklist.md`; two 15-second video scripts:
  `launch/video-scripts.md`; website copy (not applied to the site): `launch/website-copy.md`
- One-page launch checklist: `launch/launch-checklist.md`
- Weekly tracker (886 more downloads from 2026-12-18, about 21 a week): `launch/weekly-tracker.csv` + `.md`;
  campaign link labels: `launch/campaign-links.md`
- Pilot plan, metrics, what cannot be measured, the A/B comparison design: `launch/pilot-plan.md`;
  worksheet: `launch/pilot-worksheet.csv`
- Measurement plan (latency, request counts, server aggregates): `launch/measurement.md`
- Deferred follow-ups: `docs/spec-r2/FOLLOW-UPS.md`

---

## 7. Largest remaining risk and the next experiment

**Risk: real-model quality of the automatic card.** Every card, follow-up and practice item in these
passes came from scripted mock replies. If the real model writes vague cards ("does that make sense?"),
wrong keys, or a slow card after the answer, students learn to skip it, and wrong keys would grade
students wrongly (the "Report a problem" exit exists, but trust would suffer). Second risk: the shared
per-minute limit producing 429s for fast students.

**Next experiment** (before the pilot): with a local server and your key, run the §5.6 examples and 20–30
synthetic homework questions across subjects through `scripts/measure-coach-latency.mjs` and a manual
read: card coverage (`coach_card_total`), share of cards that ask about reasoning, key correctness on
"Try one on your own" items, and time from answer to card. Then the moderated pilot in
`launch/pilot-plan.md`, asking "What did you think you had to do before asking your next question?"

---

## Founder steps for production (exact)

None of these has been done. Secrets stay in your own shell or Railway; never paste them into files.

1. **Real-model checks locally** (`launch/measurement.md` §1):
   ```bash
   cd <repo on spec-r2>
   DATABASE_URL= DISCORD_WEBHOOK_URL= COACH_ENABLED=1 NODE_ENV=development PORT=4250 \
   SQLITE_PATH=/tmp/merc-latency.db SCHEDULER_ENABLED=0 IP_DAILY_NEW_SESSIONS=1000 SESSION_PER_MIN=60 \
   DAILY_BUDGET_USD=3 USE_UNIFIED_PROMPT=1 TUTOR_MODEL=<production's value> node server.js
   # second terminal: prints the plan, sends nothing
   node scripts/measure-coach-latency.mjs --base http://localhost:4250 --runs 5
   # for real (40 model calls; --photo adds 10):
   node scripts/measure-coach-latency.mjs --base http://localhost:4250 --runs 5 --photo --yes --out /tmp/merc-latency.json
   ```
   Then `node scripts/eval-pacing.mjs --runs 3` with `USE_UNIFIED_PROMPT=1` and `=0`. Delete
   `/tmp/merc-latency.db*` and `/tmp/merc-latency.json` afterwards.
2. **Device walk**: a real iPhone and iPad, clean install and upgrade from the App Store 2.3.2 build
   (`PROGRESS.md` "Pass 4 iOS" → "Founder walkthrough" and "Pass 4 finisher"); VoiceOver through
   onboarding and one card; iPhone SE size.
3. **Snapshot re-records** listed in `PROGRESS.md` ("Needs founder re-record").
4. **Decisions**: app name/subtitle, the "Guided, not given." tagline and the "never answers" reels, the
   AP trademark line on starter topics, Basics learners landing on Ask (decision 13), the Settings footer
   line.
5. **Merge** `spec-r2` → `main` (PR, CI). Railway redeploys the server with coaching off.
6. **Railway variables**: set `COACH_ENABLED=1` (and optionally `COACH_SECRET`, ≥ 16 random chars)
   **before** submitting the build. Confirm with `curl -s https://<server>/api/coach/config` →
   `{"enabled":true,…}`.
7. **App Store Connect**: App Privacy — no new data type (saved topics stay on the device; practice
   requests are "Other User Content", already declared); confirm against `PrivacyInfo.xcprivacy`; update
   the privacy page wording (`launch/website-copy.md`). Paste What's New and the review notes from
   `launch/store-copy.md`. Submit with phased release.
8. **After release**: apply the site copy in a site PR; create campaign links; start the weekly tracker;
   read `/metrics` (`launch/measurement.md` §3) weekly:
   ```bash
   read -rs ADMIN_PASSWORD && export ADMIN_PASSWORD
   curl -s -H "x-admin-password: $ADMIN_PASSWORD" https://<server>/metrics | grep -E '^(coach_|practice_total)'
   curl -s -H "x-admin-password: $ADMIN_PASSWORD" "https://<server>/api/admin/stats?days=7"
   unset ADMIN_PASSWORD
   ```
9. **Rollback if needed**: Railway `COACH_ENABLED=0`. Nothing else.
