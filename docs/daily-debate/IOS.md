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

## Rules the client keeps

- No request before consent (`AppEnvironment.dailyDebateMayLoad`); none under `-UITests` unless `-DailyDebateDemo`.
- Hidden unless the server said `enabled: true` at least once (a dark feature never shows an error card). An `enabled: false` answer also clears the device copy.
- The puzzle number, tiles, score and streak are the server's. The countdown is `nextInSec` counted on `ContinuousClock`, refetched at zero and on foreground.
- A round that times out, hits `in_flight` or `restarting` is resent by itself (twice), then Retry. The draft stays until the server scores the round.
- Crisis shows the app's `CrisisSupportView`; under-13, the privacy notice and the round limit show the server's fixed copy.
- Under 13 found mid-debate (founder decision D9, 2026-12-20): the game shows the server's under-13 `message` in place of the debate (the blocked screen, Close only; same copy), sets the app's 7-day age block (`AgeBlock`, the same `ageBlockedAt` marker the gate's "12 or younger" sets) and forgets the debate's drafts and transcript on the device (`DailyDebateStore.forgetTranscript`; the tiles stay, as on the server, which deletes that debate's messages: API.md §5.3 on #151). While the block holds, the card and the Curriculum entry are hidden, no Daily Debate request is sent, and a game opened anyway (a reminder, a link) shows the under-13 copy (`DailyDebateFailure.under13Fallback`). The gate's own under-13 block shuts Daily Debate the same way.
- Share text: `DailyDebateShare.text` takes only the number, tiles, score and streak.

## Driving it on the mock server (no model spend)

```bash
env -i PATH="$PATH" HOME="$HOME" ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4150 \
  SQLITE_PATH=/tmp/dd-ios.db SCHEDULER_ENABLED=0 IP_DAILY_NEW_SESSIONS=1000 \
  DAILY_DEBATE_ENABLED=1 DAILY_DEBATE_LAUNCH_DAY=2026-12-01 node server.js
```

Launch the Debug app with `-UseLocalServer YES -LocalServerPort 4150 -DailyDebateDemo YES` (add `-UITests YES -EphemeralSession YES` for a clean, Keychain-free run past a consented gate). The game opens over Home once the card loads. Mock tags in an argument (`MOCK_DEBATE_TILE:gray`, `MOCK_DEBATE_NOTICE:under13`, `MOCK_DEBATE_MALFORMED`) exercise each path.

## Edits outside the feature (overlap with #115 #117 #120 #122)

Kept to the minimum; each is a few lines:

- `HomeView.swift`: an optional `dailyDebateCard` slot under the brand row (under the CTAs on a short screen), and `mercSize(crowded:)` so Merc takes 150 pt when the card and a `HomeNotice` both show.
- `AppEntryView.swift`: activation after consent, foreground refresh, the Home card and its full-screen cover, the DEBUG `-DailyDebateDemo` auto-open.
- `AppShellView.swift`: `DailyDebateEntryButton` beside the Home button in the Curriculum header (plan decision 8), its cover, and the center passed to Settings.
- `AppEnvironment.swift`: the `dailyDebate` center, its UI-test defaults suite, `-LocalServerPort`, `dailyDebateMayLoad`.
- `SettingsSheet.swift` / `Mac/MacShellView.swift`: `dailyDebate?.reset()` in the Delete-my-data / reset path.
- `Package.swift`, `ArchitectureTests` (manifest fixture, `featureModules`).

Not in this PR: reminders, the `mercurius://daily-debate` deep link and `ReminderEnabler` (PR D), the Mac card in `MacTodayView` (PR E, `MAC.md`), the optional achievement.
