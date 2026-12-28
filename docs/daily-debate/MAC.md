# Daily Debate: the Mac app (PR E)

Plan decision 12: the Mac gets the game too, accepting that an iPhone and a Mac are two device identities (two attempts, two streaks a day). Stacked on the iOS client (PR C), and reusing everything in `DailyDebateFeature`.

## Where the code is

| Piece | File |
|---|---|
| Today's card, in Night (same states as the iPhone's Home card) | `DailyDebateFeature/Sources/Mac/DailyDebateTodayCard.swift` (`DailyDebateTodayCard`, the pure `DailyDebateTodayCardModel`) |
| The Mac's keys, as pure rules | `DailyDebateFeature/Sources/Mac/DailyDebateMacKeys.swift` |
| The game | `DailyDebateView` (shared; `#if os(macOS)` for Done, the composer's Return and the side picker's keys) |
| Opening and closing it | `MacShellModel.activeDebate`, `openDailyDebate(_:)`, `closeActivity()` |
| Wiring | `MacTodayView` (the card under the hero), `MacShellView` (the debate in the detail column), `MacCommands` (View ▸ Daily Debate, ⌘5), `MacHelpView` (the ⌘5 line in Help ▸ On a Mac, founder decision 13), `AppEnvironment` (hands the center, with the app's under-13 stop, `AgeLock`, to the shell) |
| Tests | `DailyDebateFeatureTests/DailyDebateMacTests`, `AppFeatureTests/MacDailyDebateTests` |

## How it behaves

- **Hidden while off.** The card draws nothing unless the server has said `enabled: true` (the same `DailyDebateCard` the iPhone uses), and View ▸ Daily Debate is not in the menu at all then. No request before consent: activation is `AppEntryView`'s, shared with iOS.
- **Today.** The card sits under the Up next hero. The hero keeps Return and the one prominent button; the card's actions are secondary capsules (Play, Resume, Finish #N with Play #M beside it). Played: the whole card opens the result, with the countdown.
- **The game** fills the detail column under Today's row, like a lesson under its unit. The screens are the iPhone's, the website's face-off (IOS.md): from 900 points wide the two halves stand side by side. The game paints the website's fixed colours (`FaceOff`), and the tiles theirs (`DebateTilePalette`).
- **Keys.** Return sends a round (Option-Return breaks the line, the field's own). Escape leaves, like a lesson's Done, except while a round or a start is on its way (a lesson keeps Escape while a reply comes in); Done in the toolbar always works. Picking a side: ↑/← and ↓/→ move between For and Against, Return takes it; no side is taken on a single key, since a side starts the day's one attempt. Finish #N, See your score and Try again take Return. ⌘5 opens what the card's first action opens.
- **Leaving loses nothing.** The draft is on the device per (puzzle, round); the attempt is on the server. A round sent just before leaving lands in the card.
- **Share.** `ShareLink` (the share sheet's picture and text, `NSSharingServicePicker` on the Mac) and Copy (`NSPasteboard`), from the result screen, unchanged from PR C.
- **Report.** Right-click a line of Mars's → Report response → a reason, the same menu as the iPhone's long-press (`IOS.md`).
- **Under 13 (D9).** The Mac shares `AppEnvironment.dailyDebate` with the app's under-13 stop (`AgeLock`, through `dailyDebateAgeBlock`), so the iOS rule holds here unchanged: a round that comes back `under13` shows the server's copy in place of the debate, raises the stop and forgets that debate's drafts and transcript; while the stop is up, the Today card and View ▸ Daily Debate are gone (⌘5 does nothing), nothing is sent, and a game opened anyway shows the under-13 copy.
- **Help.** Help ▸ On a Mac lists ⌘5 (View ▸ Daily Debate) with the other shortcuts (founder decision 13: the Mac keys stay as built).
- **Delete my data.** The Settings window's sheet already passes `env.dailyDebate` to the shared `extraReset` (`dailyDebate?.reset()`), and the shell now also closes an open debate before and after the erase, and when the gate comes back. The Settings window can open over a debate on the Mac, so before the server delete the shell also calls `DailyDebateCenter.stopGames()`: the round or start on its way is cancelled, and a game made before the stop never resends, resyncs, or writes its attempt to the card or the store. A send keeps the session id it started with (never one minted by the erase). `reset()` and a consent withdrawal (`deactivate()`) stop the games too.

## Driving it on the mock server (no model spend)

Start the mock server as in `IOS.md` (a free port in 4100-4199), then launch the Debug Mac app with `-UseLocalServer YES -LocalServerPort <port> -DailyDebateDemo YES`. Today shows the card once `/today` answers.

### The device check, by keyboard, without touching the Mac's Keychain

The screenshot harness runs a script of steps (`-MacSnapshotScript <file>`; the steps are listed on `MacSnapshotStep`), and `-EphemeralSessionId <id>` gives the launch an in-memory session at that id, so a second launch with the same id is the same student (relaunch → resume) and nothing is written to the login keychain. Every launch:

```sh
ios/build/mac-dd/Build/Products/Debug/Mercurius.app/Contents/MacOS/Mercurius \
  -UseLocalServer YES -LocalServerPort <port> -DailyDebateDemo YES -UITests YES \
  -EphemeralSessionId macCheck0001aaaaaaaaaaaaaaaaaaaaaa -ApplePersistenceIgnoreState YES \
  -consentVersion 1 -hasSeenOnboarding YES -EnterShell YES \
  -MacSnapshot <shots dir> -MacSnapshotScript <steps.txt> -MacSnapshotDelay 6
```

A game by keyboard, for example:

```text
shot today-card
menu View
key cmd+5
wait 2.5
key down
key down
shot against-keyed
key return
wait 3
type Being paid turns chores into a job, and family members help each other.
key return
wait 5
# … four more rounds …
key return
wait 3
shot result
click 760 613
pasteboard
```

`click 760 613` is Copy on a 1280×800 window (points from the top-left); `pasteboard` prints the share text once the app has changed the pasteboard, and the Mac's own pasteboard is put back when the script ends. Under `-UITests` the local store (drafts) is emptied at each launch, so a relaunch resumes from the server's attempt, not the draft.

Checked this way on 2026-12-20 (macOS 27.2, Debug, unsigned, mock server): the card and View ▸ Daily Debate (⌘5) show while on and are gone while off (⌘5 then does nothing); a side picked by ↓ ↓ Return; five rounds sent by Return; Return on the result; Copy's share text; Escape back to Today with the unsent draft still there when ⌘5 reopens the game; a relaunch mid-game shows Resume and opens round 3; a relaunch after finishing shows the score and opens the result, with no way to play again (`/start` for the same number comes back `resumed: true`, side unchanged).

Found and fixed then: the side picker's focus request didn't take when the game opened, so the arrow keys worked but no ring showed which side Return would take. Focus is now asked for again after a beat, and the keyed side's ring no longer waits for SwiftUI focus (it still needs the keys to have reached the picker).

## Not checked here

Real share targets on the Mac (the share sheet itself), VoiceOver on the Mac game, Escape while a round is on its way (it should not leave), a draft kept across a relaunch (the check runs under `-UITests`), and the finish flow against the real model (the mock only).
