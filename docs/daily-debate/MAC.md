# Daily Debate: the Mac app (PR E)

Plan decision 12: the Mac gets the game too, accepting that an iPhone and a Mac are two device identities (two attempts, two streaks a day). Stacked on the iOS client (PR C), and reusing everything in `DailyDebateFeature`.

## Where the code is

| Piece | File |
|---|---|
| Today's card, in Night (same states as the iPhone's Home card) | `DailyDebateFeature/Sources/Mac/DailyDebateTodayCard.swift` (`DailyDebateTodayCard`, the pure `DailyDebateTodayCardModel`) |
| The Mac's keys, as pure rules | `DailyDebateFeature/Sources/Mac/DailyDebateMacKeys.swift` |
| The game | `DailyDebateView` (shared; `#if os(macOS)` for Done, the composer's Return and the side picker's keys) |
| Opening and closing it | `MacShellModel.activeDebate`, `openDailyDebate(_:)`, `closeActivity()` |
| Wiring | `MacTodayView` (the card under the hero), `MacShellView` (the debate in the detail column), `MacCommands` (View ▸ Daily Debate, ⌘5), `AppEnvironment` (hands the center to the shell) |
| Tests | `DailyDebateFeatureTests/DailyDebateMacTests`, `AppFeatureTests/MacDailyDebateTests` |

## How it behaves

- **Hidden while off.** The card draws nothing unless the server has said `enabled: true` (the same `DailyDebateCard` the iPhone uses), and View ▸ Daily Debate is not in the menu at all then. No request before consent: activation is `AppEntryView`'s, shared with iOS.
- **Today.** The card sits under the Up next hero. The hero keeps Return and the one prominent button; the card's actions are secondary capsules (Play, Resume, Finish #N with Play #M beside it). Played: the whole card opens the result, with the countdown.
- **The game** fills the detail column under Today's row, like a lesson under its unit. The screens are the iPhone's; on the Mac the shared Brand tokens are Night's, and the tiles keep their fixed colours (`DebateTilePalette`).
- **Keys.** Return sends a round (Option-Return breaks the line, the field's own). Escape leaves, like a lesson's Done, except while a round or a start is on its way (a lesson keeps Escape while a reply comes in); Done in the toolbar always works. Picking a side: ↑/← and ↓/→ move between For and Against, Return takes it; no side is taken on a single key, since a side starts the day's one attempt. Finish #N, See your score and Try again take Return. ⌘5 opens what the card's first action opens.
- **Leaving loses nothing.** The draft is on the device per (puzzle, round); the attempt is on the server. A round sent just before leaving lands in the card.
- **Share.** `ShareLink` (the share sheet's picture and text, `NSSharingServicePicker` on the Mac) and Copy (`NSPasteboard`), from the result screen, unchanged from PR C.
- **Delete my data.** The Settings window's sheet already passes `env.dailyDebate` to the shared `extraReset` (`dailyDebate?.reset()`), and the shell now also closes an open debate before and after the erase, and when the gate comes back. The Settings window can open over a debate on the Mac, so before the server delete the shell also calls `DailyDebateCenter.stopGames()`: the round or start on its way is cancelled, and a game made before the stop never resends, resyncs, or writes its attempt to the card or the store. A send keeps the session id it started with (never one minted by the erase). `reset()` and a consent withdrawal (`deactivate()`) stop the games too.

## Driving it on the mock server (no model spend)

Start the mock server as in `IOS.md` (a free port in 4100-4199), then launch the Debug Mac app with `-UseLocalServer YES -LocalServerPort <port> -DailyDebateDemo YES`. Today shows the card once `/today` answers.

## Not checked here

Real share targets on the Mac, VoiceOver on the Mac game, and the finish flow against the real model (the mock only).
