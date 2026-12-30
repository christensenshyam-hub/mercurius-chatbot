# Five-screen capture checklist (synthetic study content only)

The spec sequence: **Snap a problem → Get the answer → Merc asks how it works → Try one on your own →
Build a practice test**. Captions are in `store-copy.md` §8. Nothing here has been captured.

## Ground rules

- **Synthetic content only.** The §5.6 chemistry example (written by us), never a real student's
  worksheet, name, school, teacher or handwriting. No real chat history on the device.
- **Real replies for anything published.** Rehearse layouts with the mock server; take the final
  shots against a local server with the real model, and keep a shot only if the reply on screen is
  correct (4 mol H₂O, oxygen limiting; the practice item's hidden answer 6 mol H₂O). A scripted mock
  reply is a staging prop, not what the app says: never publish it as the product.
- **The build and the switch.** A Debug build of this branch with `-Coach YES`, or a release build
  against a server with `COACH_ENABLED=1`. On iPhone and iPad the app is white only
  (`docs/white-ui/PLAN.md`); the Mac app is dark only.
- **Sizes.** iPhone 6.9" (1320 × 2868) and iPad 13" (2064 × 2752), the sizes App Store Connect
  takes today (`APP_STORE_LISTING.md` §5). Also check one shot at the largest accessibility text size
  for the "answer above the fold on a small phone" promise (iPhone SE size) before publishing.
- **Clean status bar:** `xcrun simctl status_bar booted override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3`.
- After capturing: Settings → "Delete my data & start over" on the capture device; stop the local
  server and delete `/tmp/merc-capture.db*`.

## Setup (founder's Mac; one local server)

1. Rehearsal (mock, free): from the repo root,
   `env -i PATH="$PATH" HOME="$HOME" ANTHROPIC_MOCK=1 NODE_ENV=development PORT=3000 SQLITE_PATH=/tmp/merc-capture.db SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 COACH_ENABLED=1 USE_UNIFIED_PROMPT=1 SESSION_PER_MIN=60 node server.js`
   (the app's `-UseLocalServer` points at `http://localhost:3000`).
   To stage the exact §5.6 card during rehearsal, send the question with the fixture's scripted text
   (`tests/fixtures/spec-r2/followup-chemistry.json` → `card`, base64 in `MOCK_SAY_B64:`); that tag is
   visible in the user bubble, so rehearsal shots are never usable as final art.
2. Final (real model): `DATABASE_URL= DISCORD_WEBHOOK_URL= NODE_ENV=development PORT=3000 SQLITE_PATH=/tmp/merc-capture.db SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 COACH_ENABLED=1 USE_UNIFIED_PROMPT=1 SESSION_PER_MIN=60 node server.js`
   with the key from your own `.env` or shell (never pasted into a shared command or file); the empty
   `DATABASE_URL` / `DISCORD_WEBHOOK_URL` keep a production value in `.env` from being used.
   Each screen below costs one or two model calls.
3. Launch the app: `xcrun simctl launch booted com.mayoailiteracy.mercurius.native -UseLocalServer YES -EphemeralSession YES -hasSeenOnboarding YES -consentVersion 1 -Coach YES`
   (bundle id `com.mayoailiteracy.mercurius.native`, from `ios/project.yml`; `-EphemeralSession` gives a fresh anonymous id each launch).
   For screen 5 you need saved topics across a relaunch: drop `-EphemeralSession` for that run and
   delete the data afterwards.

## The five screens

| # | Caption | What must be on screen | How to get there | Check before keeping |
|---|---|---|---|---|
| 1 | Snap a problem | Ask with the composer, the **camera** and photo buttons, and the first-run copy "What are you working on? / Type a question or snap a photo…" (or the camera view framing the problem) | Fresh launch → Ask. For the camera view, use a device (the simulator has no camera): a DEBUG build of this branch launched from Xcode with `-Coach YES` shows Ask and the camera without any server (a phone cannot reach the Mac's local server: `-UseLocalServer` is `http://localhost:3000`, the phone itself), so frame the shot and do not send; or, after launch, the release build against production with `COACH_ENABLED=1`. Photograph a hand-written synthetic problem: "5 mol H₂ react with 2 mol O₂. How much water forms?". Screens 2–5 come from the simulator (add the same synthetic photo with `xcrun simctl addmedia booted <file>` and pick it from the library) | No other app content, no notifications, nothing personal in the camera frame |
| 2 | Get the answer | The answer ("**4 mol H₂O**" and the short reason, oxygen runs out first; since 2026-12-28 a problem with several steps of working shows the working first and this bold result last), the photo or typed question above it | Send the photo (or type the same question) | Units present, answer readable without scrolling, no card yet OR the card just starting below (never covering the answer) |
| 3 | Merc asks how it works | The "Merc asks" card under the answer: the prompt (e.g. "If you added another 3 mol of hydrogen without adding oxygen, what would happen to the amount of water?"), 2–4 choices, "I'm not sure", the secondary chips, and the composer still visible | Wait for the card; do not tap | The question is about reasoning (not "does that make sense?"), the composer is visible, nothing modal |
| 4 | Try one on your own | A fresh practice item ("6 mol H₂ and 5 mol O₂…") with the answer field / unit, no solution visible | On the card: pick "Increase" (wrong) → the smaller question → "Oxygen" → "Try one on your own" (or "Practice this" at any time) | The solution (6 mol H₂O) is NOT visible anywhere, including the accessibility label (VoiceOver rotor) |
| 5 | Build a practice test | Study → "Build a test" with Chemistry selected, 5 questions, Practice/Test choice — or a Quick review result ("You got 4 of 5 right…") | Enable "Save topics", ask 2–3 synthetic questions on different skills (chemistry, a derivative, a biology question), then Study | Real counts only (never a staged score), singular/plural wording right, no "AP" claim of official content |

iPad: the same five on the 13" simulator/device; the R2 tab bar on iPad uses the same `TabView` (no
sidebar this release, Pass 3 I-P3-11), so check that the card and the answer are not stretched
unreadably wide.

## Do not

- Do not capture on production with a student's device or account-free session that has real chats.
- Do not show "AP Chemistry" as if it were official content; a starter topic's label is ours.
- Do not show a streak, XP or badge next to a "Merc asks" reply (they never move for one).
