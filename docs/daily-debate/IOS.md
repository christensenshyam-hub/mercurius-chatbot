# Daily Debate: the iOS client (PR C)

Built against `docs/daily-debate/API.md`. The Mac (PR E) reuses everything in `DailyDebateFeature`.

## Where the code is

| Piece | File |
|---|---|
| Wire types, failures, requests (`X-Time-Zone`, `X-Client`, `X-Session-Id` on `/today` only) | `NetworkingKit/Sources/DailyDebateDTO.swift`, `DailyDebateFailure.swift`, `APIClient+DailyDebate.swift` (`DailyDebating` protocol) |
| Device copy: last `/today`, drafts per (puzzle, round) | `PersistenceKit/Sources/DailyDebateStore.swift` |
| Fixed tile colours, tile view, row | `DesignSystem/Sources/DebateTileTokens.swift` (+ `DebateTileContrastTests`) |
| Shared state, card states, countdown, game, screens, share | `DailyDebateFeature/Sources/*` |
| Wiring | `AppEnvironment.dailyDebate`, `AppEntryView` (activation after consent, Home card, cover), `HomeView` (`dailyDebateCard` slot), `AppShellView` (Curriculum header entry, cover), `SettingsSheet` / `MacShellView` (reset) |

## The screens

They are the website's face-off (its `marketing/debate.html`, `.css` and `.js`), state for state: Mars's half and the student's, the board with the tiles over them, then the rounds before.

- Colours are the website's, fixed (`FaceOff`), whoever has the app's theme. Sizes are the website's too, each growing with Dynamic Type; the system serif stands in for Fraunces.
- `DebatePick` (a tap on a half picks it, Start sends it), `DebateBoard`, `DebatePlay` (a round), `DebateTurn` (bubbles, verdicts, earlier rounds), `DebateNote` (resting, full, restarting, come back tomorrow, not loaded), `DailyDebateResultView`, `DailyDebateShareCard`.
- 900 points or wider the halves stand side by side; under that Mars's is on top. With the keyboard up only his head is there, on the board.
- `DailyDebateCopy` has the website's words. A failed start stays on the picker with the side kept; a failed round keeps the argument in the box.
- Left out on purpose: the website's "Get the app" buttons and its "Delete my data" link (the app has its own).

## Rules the client keeps

- No request before consent (`AppEnvironment.dailyDebateMayLoad`); none under `-UITests` unless `-DailyDebateDemo`.
- Hidden unless the server said `enabled: true` at least once (a dark feature never shows an error card). An `enabled: false` answer also clears the device copy.
- The puzzle number, tiles, score and streak are the server's. The countdown is `nextInSec` counted on `ContinuousClock`, refetched at zero and on foreground.
- A round that times out, hits `in_flight` or `restarting` is resent by itself (twice), then the reason shows over the box and Send is the retry. The draft stays until the server scores the round.
- Crisis shows the app's `CrisisSupportView`; under-13, the privacy notice and the round limit show the server's fixed copy.
- Under 13 found mid-debate (founder decision D9, 2026-12-20): the game shows the server's under-13 `message` in place of the debate (the blocked screen, Close only; same copy), raises the app's under-13 stop (`AgeLock`, handed in as `DailyDebateAgeBlock`; the same as when it is said in chat, with no time limit) and forgets the debate's drafts and transcript on the device (`DailyDebateStore.forgetTranscript`; the tiles stay, as on the server, which deletes that debate's messages: API.md §5.3 on #151). The stop screen covers the whole app. While it is up, the card and the Curriculum entry are hidden, no Daily Debate request is sent, and a game opened anyway (a reminder, a link) shows the under-13 copy (`DailyDebateFailure.under13Fallback`). An under-13 age at the gate shuts Daily Debate the same way.
- Everything Mars writes can be reported (App Store Guideline 1.2): long-press his opener, a rebuttal, a round's reason or a coaching line on the result, then "Report response" and a reason (`DailyDebateReport.swift`; the same reasons as VoiceOver actions). It is the chat's `POST /api/report`, with the argument the line answered, `surface: "chat"` and `mode: "daily_debate"`. The alert says "Reported" only once the server has answered.
- Share text: `DailyDebateShare.text` takes only the number, tiles, score and streak.

## Driving it on the mock server (no model spend)

```bash
env -i PATH="$PATH" HOME="$HOME" ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4150 \
  SQLITE_PATH=/tmp/dd-ios.db SCHEDULER_ENABLED=0 IP_DAILY_NEW_SESSIONS=1000 \
  DAILY_DEBATE_ENABLED=1 DAILY_DEBATE_LAUNCH_DAY=2026-12-01 node server.js
```

Launch the Debug app with `-UseLocalServer YES -LocalServerPort 4150 -DailyDebateDemo YES` (add `-UITests YES -EphemeralSession YES` for a clean, Keychain-free run past a consented gate). The game opens once the card loads, over Home or the tabs. Mock tags in an argument (`MOCK_DEBATE_TILE:gray`, `MOCK_DEBATE_NOTICE:under13`, `MOCK_DEBATE_MALFORMED`) exercise each path.

## Edits outside the feature (overlap with #115 #117 #120 #122)

Kept to the minimum; each is a few lines:

- `HomeView.swift`: an optional `dailyDebateCard` slot under the brand row (under the CTAs on a short screen), and `mercSize(crowded:)` so Merc takes 150 pt when the card and a `HomeNotice` both show.
- `AppEntryView.swift`: activation after consent, foreground refresh, the Home card and its full-screen cover, the DEBUG `-DailyDebateDemo` auto-open.
- `AppShellView.swift`: `DailyDebateEntryButton` beside the Home button in the Curriculum header (plan decision 8), its cover, and the center passed to Settings.
- `AppEnvironment.swift`: the `dailyDebate` center, its UI-test defaults suite, `-LocalServerPort`, `dailyDebateMayLoad`.
- `SettingsSheet.swift` / `Mac/MacShellView.swift`: `dailyDebate?.reset()` in the Delete-my-data / reset path.
- `Package.swift`, `ArchitectureTests` (manifest fixture, `featureModules`).

Not in this PR: the Mac card in `MacTodayView` (PR E, `MAC.md`), the optional achievement. Reminders and the deep link are PR D (below).

## Reminders and the deep link (PR D)

| Piece | File |
|---|---|
| Stored switch + its own time (default 5:00 PM); the ask's answer | `PersistenceKit/Sources/ReminderStore.swift` (`debateEnabled`, `debateHour`, `debateMinute`), `DailyDebateStore.reminderOfferAnswered` |
| The `mercurius.debate.<day>` family: one a day for 3 days, today's dropped once nothing is left to play; stale delivered ones removed | `EngagementFeature/Sources/ReminderPlanner+DailyDebate.swift`, `NotificationScheduler` (`dailyDebate` closure, `applyDailyDebate`, `cancel`) |
| `mercurius://daily-debate` (the reminder's tap target, also a URL) | `EngagementFeature/Sources/DailyDebateDeepLink.swift`, `NotificationRouter.onOpenDailyDebate`, `AppEntryView` / `AppShellView` (`DailyDebateLinkRoute`) |
| Switch + time in the Progress hub (only while the game is on) | `RemindersSection(showsDailyDebate:)`, `ProgressHubView(showsDailyDebate:)` |
| What today means for the reminder (`unknown` / `off` / `open` / `skipToday`) | `DailyDebateFeature/Sources/DailyDebateReminders.swift` (same inputs as the Home card) |
| The ask on a finished result (once, after the first finished debate) | `DailyDebateReminderAsk.swift`, `DailyDebateReminderCard.swift`, `DailyDebateResultView` |
| Wiring (hooks into `ReminderEnabler`, planner input, routing) | `AppFeature/Sources/DailyDebateReminderWiring.swift`, `AppEntryView.wireDailyDebateReminders()` |

Rules:

- Planned only while the game is on and today's debate is still open (not done, closed or resting). Re-planned when the game's day changes, on every launch/foreground, and on every reminder change. Until the game has answered in a launch (`unknown`: not activated yet, or no answer live or cached), the family is left exactly as it is, so a cold launch never clears today's reminder.
- The plan lives on the device, so switching the game off on the server (`DAILY_DEBATE_ENABLED=0`, a rollback) or a resting day stops reminders only once each device next opens the app and hears `/today`. Until then a device keeps the reminders it already holds: at most 3 days' worth (the horizon is short for this reason). Tapping one while the game is off lands on Home with nothing opened. Consent withdrawal and Delete my data cancel them at once.
- Today counts as played from the content of a live answer whose puzzle hasn't rolled over, even when the server's `day` differs from the device's (zone fallback, wrong clock); a cached answer counts only when its `day` is today. If today's reminder time falls after the server's rollover (`DailyDebateCenter.nextPuzzleDate`), it is for the next puzzle and stays.
- Under the app's under-13 stop (`AgeLock`: an under-13 age at the gate, or one said in chat or mid-debate, founder decision D9) the day is `off`: no reminder is planned and the ones already planned are cleared as soon as the stop is recorded (`reminderDay` reads the center's `isAgeBlocked`, so recording it is an observed change).
- Banners stay quiet (Notification Center list only) while the game is open over Home or the shell, as in a lesson or unit check.
- The ask shows only on a finished result, once (Remind me / Not now / iOS says no all count as an answer; a "no" already given in iOS Settings hides it without recording an answer), never while the reminder is on, never under `-UITests` unless `-DailyDebateReminderOffer`. An accepted ask tallies `notification_opted_in`, and so does turning the reminder on with the Progress hub's switch (which also marks the ask answered). Each turn-on counts once; turning it off and on again counts again. The answer is announced to VoiceOver; after "Not now" VoiceOver moves to Share. The card sits below Share and Stats.
- `ReminderEnabler.disableAll` (Delete my data, consent withdrawal) turns it off; Delete my data also forgets the ask's answer.
- A tapped reminder opens today's debate over Home, or over the shell once no lesson or unit check is open; it waits for the gate and the first load, and is dropped if the game is off.
- The Mac: the planner runs (and plans nothing, the switch can't be turned on there), the link is ignored until PR E adds the Mac screens.
- `FirstFinishReminderCard` (#117, open) is the model for the card; the two can share one view once #117 lands.
