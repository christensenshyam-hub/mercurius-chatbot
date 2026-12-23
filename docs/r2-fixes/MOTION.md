# Merc motion

One state machine (`MercMotion`), one view that draws it (`MercView`, or `.mercStage` for a whole screen), and small companion views for the card, panel, seal, laurel, wreath and knot. All of it is in `ios/Packages/DesignSystem/Sources/MercMotion/`. The iPhone chat and practice send the events (pass 5); pass 6 adds the rest of the table below.

| File | What it holds |
|---|---|
| `MercMove.swift` | `MercEvent` (what the app can say), `MercMove` (every move, its timings), `MercPhase.allowed` (the transition table), `MercSpot` (places) |
| `MercMotionState.swift` | The reducer: a value, no clock, no drawing |
| `MercMotion.swift` | `@MainActor @Observable` wrapper: clock, session, laurel store, haptics, one timer |
| `MercChoreography.swift` | Every move as a function of time, giving a `MercFrame` |
| `MercRig.swift` | Which existing layers move, and how far. `Merc.swift` takes one; without it the art is unchanged |
| `MercEffects.swift` | The comet trail in a `Canvas` behind him; sparks, feathers, lens and knot in one in front (at most 24 particles) |
| `MercView.swift` | `MercView`, `.mercStage`, `.mercSpot`, `.mercSkipsOnTouch`, pausing |
| `MercCompanions.swift` | `.mercCardDelivery`, `.mercOption`, `.mercHeadroom`, `MercPeek`, `.mercFrostedCommit`, `CheckedSeal`, `LaurelBadge`, `WeekWreath`, `KnotView` |
| `MercGallery.swift` | DEBUG gallery |

## Rules the code keeps

- `send` returns at once. Text, cards and input never wait for a move. A card starts at 35 percent opacity, not 0, because SwiftUI gives no touches to an invisible view.
- `phase` comes from the pipeline. Text arriving ends a reaction there and then. At most one reaction waits, for at most 4 seconds.
- Three celebrations, each tied to one event: Wing flare (`firstTryCorrect`), Laurel flight (`keptIt`), Week wreath (`studyDayEarned`). Any touch ends one. There is no event for a missed day or for leaving.
- No random numbers. Blinks come 4 to 7 s apart from a fixed sequence.
- First time in a session: full. After that: short. The session is shared by every `MercMotion` (`MercSession.shared`).
- Nothing runs at rest under Reduce Motion, in the background or scrolled away, and no timer is left once a move ends.

## Hosting it

```swift
@State private var motion = MercMotion()

VStack {
    ScrollView { … }          // current exchange: Color.clear.frame(width: 39, height: 44).mercSpot(.home)
    composer.mercSpot(.composer)
}
.mercStage(motion, size: 44)   // draws him over everything, takes no touches
.mercSkipsOnTouch(motion)
```

`.mercStage` draws Merc at the marked places. Mark `.home` on the current exchange only (`.mercSpot(.home, when: isCurrent)`), and `.retry`, `.numbers`, `.besideCard` where they exist. Unmarked places fall back to home. The card, panel, pill and skill mark themselves. Remove the old mascot from any bubble that marks `.home`, or there will be two.

### Room on a card's edge

Where a card fills the width, Merc stands on its top edge at 0.8 of his size: 36 pt on a 44 pt stage. `.mercCardDelivery` keeps that room above the card, so he never covers the end of the answer. Tell it what the layout already leaves there (`spaceAbove: 10` for a stack with 10 pt spacing), or `.infinity` when the card has a `.besideCard` slot of its own. The room stays when the card is no longer the newest, so old text doesn't move. Anything else marked `.perch` needs `.mercHeadroom()`. Count the room when you check that a card fits the screen.

### Order of things

- Change the page and send its event in the same update: `isKept = true` with `keptIt`, `isCovered = false` with `committed`. A laurel whose flight has to wait stays hidden until it flies, or fades in if the wait runs out; that only works if the event is already in.
- In a list, pass `isCurrent: false` to every card, panel and seal but the newest.
- A panel, card or retry row may leave the page at once. `MercPlaceMemory` remembers where he stood, so he still sets off from there.

A sheet over the chat doesn't make SwiftUI report that the chat went away: call `motion.setCovered(true)` while one is up. `ChatView` does it for its own sheets, and for the shell's History and Progress through `isCovered`.

## Who sends what

`ChatFeature/Sources/MercPipeline.swift` compares two readings of the same state and returns the events. It is pure and unit-tested (`MercPipelineTests`); the views only pass them on.

| Event | Sent by | When |
|---|---|---|
| `messageSent` | `MercChatSnapshot.events`, sent by `ChatView` | A reply's place is made after a send, a photo or Explain more. Not for a tapped option (it is answered on the card) and not for Retry |
| `firstTokenWait` | same | The same moment, with no word yet; also after a tap and after Retry |
| `streaming(tick:)` | same | The reply's text grew |
| `streamEnded` | same | `answer_done`, Stop, or a failure with nothing to retry |
| `errorShown` | same | The Try again row appears, unless the student pressed Stop. Text arriving clears it (`errorCleared` is not needed) |
| `cardReady(onScreen:)` | `MercChatSnapshot.cardEvents`, sent by `MessageListView` | A card opens. Sent in the update that shows it; `onScreen` is what `AskScrollPolicy` will decide, asked with the place its outline had, and corrected once it is laid out |
| `cardSeen` | `MessageListView` | The "Merc asked a question" pill leaves: scrolled to, tapped, or the peek tapped |
| `firstTryCorrect` | `cardEvents`; `MercPracticeEvents`, sent by `PracticeItemPanel` | The server says `firstTry` (card) or `eligible` (practice) |
| `wrongAnswer`, `notSure` | same; `notSure` only on cards | A graded miss; "I'm not sure" and its second question |
| `auditStarted`, `auditEnded` | `MercPracticeEvents` | The practice job's `checking` and `checking_done`. The end says nothing about the result |
| `auditPassed` | `MercPracticeEvents` | An explanation with "Checked" comes on the page |
| `composerFocused`, `longPressed` | `ChatView`, `EmptyChatView` | Focus changes; a long press on him in the empty chat |
| `commitPromptShown`, `committed`, `yourTurnOpened`, `yourTurnSubmitted` | Pass 6, in `MercPipeline.swift` | The prompt or "Your turn" opens and ends. Send the result after it, and it will wait its turn |
| `keptIt(skill:)`, `studyDayEarned(count:)` | Pass 6 Progress | The label changes to "Kept it" (send the skill's **id**); a study day is earned, with the wreath on screen |
| `auditFailed`, `onboardingShown` | nobody yet | A check that says it failed; the onboarding screen still uses `MercMascot` |

**A safety turn has no motion.** Once a thread has a help card, or is closed for age, nothing is sent in it any more: he is the small still face.

In the chat he has a place in the head of the card (`MercSlot`), so the card needs no room above it and its height doesn't change. Older replies, older cards, lessons and the Mac keep the still face or `MercMascot`.

`MercLaurelDefaults().erase()` runs in `LocalDataEraser` with the other erases.

The line shown after six seconds is the host's: in the chat it is `ReplyWait` ("Still thinking…"), which runs on the same six seconds.

## The moves

Seconds are full / short. Ambient moves mirror a real state, so they have no short version.

| Group | Move | Full | Short | Reduce Motion | Seconds |
|---|---|---|---|---|---|
| 1 | Hover | 3 pt float on a 3 s cycle, shadow with it, blinks, a wing twitch every third blink | – | Still | 3 cycle |
| 1 | The Dash | 80 ms crouch at the composer, shallow arc, landing; a glowing gold trail and a few sparks from behind him, gone 300 ms after he passes | Quicker, 4 sparks for 7 | Fades in at the new place | 0.45 / 0.32 |
| 1 | Thinking | Fast wings, three sparks round the helmet; after 6 s slow wings, faint sparks and `isLongWait` | – | Slow opacity pulse | 1.6 cycle |
| 1 | Writing | Sway up to 2.4 degrees that each token feeds; dies away in a stall, stops with the stream | – | Still | – |
| 1 | Special delivery | He swoops to the card in 0.18 s, while it unfolds (0.96 to 1, 12 pt rise), options 60 ms apart; his arm hands it over | Same, quicker | He crossfades; card fades in | 0.55 / 0.4 |
| 1 | …below the fold | He fades where he was; `MercPeek` comes up once over the bottom edge beside the pill | Quicker | Fades out, fades in | 0.3 / 0.2 |
| 1 | Wing flare | 8 pt hop, wings out, 8 feathers | 5 pt, 6 feathers | Still happy pose, 0.6 s | 0.65 / 0.4 |
| 1 | Head tilt | 6 degrees and a 3 pt bounce, then arm and eyes toward the next step | No gesture | Still | 0.6 / 0.4 |
| 1 | Tangled scroll | An overhand knot above him, puzzled tilt, held; pulls straight when it works | Quicker | Static knot, then it fades | 0.3 / 0.2, pull 0.35 / 0.25 |
| 2 | Hands behind his back | In front of the frosted answer, arms at rest, rocking on his heels; steps aside and it sharpens in 200 ms | Quicker | Crossfades; panel fades | 0.3 / 0.2, aside 0.25 / 0.2 |
| 2 | Checking | Gold lens sweeps `.numbers`; his eyes follow | – | Label only | 1.6 cycle |
| 2 | The Seal | 1.15 to 1 with a slight squash | Quicker | Label only | 0.25 / 0.2 |
| 2 | The Perch | Up to the card's top edge, looks away, stays; hops down on submit | Quicker | Still, at the top edge | 0.4 / 0.3, down 0.35 / 0.25 |
| 2 | Laurel flight | Up beside the name, a loop over it (under it when there is no room), and back; never across it. 12 feathers become the laurel | Quicker, shorter trail | Laurel fades in | 1.2 / 0.8 |
| 2 | Week wreath | The new leaf opens | Quicker | Leaf appears | 0.3 / 0.2 |
| 2 | Side by side | Up and over, then straight down onto the card, which slides out 18 pt from him | Quicker | Card fades in | 0.45 / 0.35 |
| 3 | Fly-in | Arcs in with a trail (0.6 s), lands, waves | No wave | Still | 1.1 / 0.6 |
| 3 | Lean in | 5 degrees toward the field, wings up | – | None | 0.2 |
| 3 | Loop | One loop, at most every 10 s | Quicker | None | 0.6 / 0.5 |

Low Power Mode drops every particle; the rest is unchanged.

Haptics: sent, first-try correct, Kept it. There is no public way to read the System Haptics setting, so `MercHaptics.live` uses UIKit's feedback generators, which follow it. No sound.

The system compiles a shader the first time each effect is drawn after an install, which froze the first dash for 0.3 s in the simulator. Both canvases draw an invisible speck of each effect while there is nothing to show, so that is done before he moves.

## Looking at it (DEBUG)

| Argument | Does |
|---|---|
| `-MercGallery YES` | The gallery instead of the app: every move with a replay button, and Short, Reduce Motion and Low Power switches |
| `-MercGalleryAutoplay YES` | Plays all 18 once with their names, about 77 s |
| `-MercGalleryPlay delivery` | Opens playing one (the names are `MercDemo`'s cases) |
| `-MercReduceMotion YES` | As if Reduce Motion were on, anywhere in the app |
| `-MercMotionOff YES` | No Merc motion at all, for the timing comparison |
| `-MercMotionProbe YES` | Hidden elements for UI tests: `merc.motion.log` (`dash:full,thinking:full,…`) and `merc.motion.now` |
| `-MercTimeScale 0.1` | His clock, ten times slower, anywhere |
| `-MeasureSends 20` | The chat asks the same question 20 times by itself, for `ios/scripts/measure-merc-motion.py` |

Each move also logs `move=… variant=…` (OSLog, category `mercMotion`). Neither log ever holds a skill or any text. `ChatTurnTiming` logs `first_token_ms` and `card_ms` (category `turnTiming`, DEBUG, numbers only).
