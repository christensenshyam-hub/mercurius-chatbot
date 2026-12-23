# Merc motion

One state machine (`MercMotion`), one view that draws it (`MercView`, or `.mercStage` for a whole screen), and small companion views for the card, panel, seal, laurel, wreath and knot. All of it is in `ios/Packages/DesignSystem/Sources/MercMotion/`. The chat, practice, onboarding, the Study page and the finish pages all draw him with it. How it was checked: [docs/merc-motion/REVIEW.md](../merc-motion/REVIEW.md). The opening of a new install is a scene of its own: [docs/merc-motion/FIRST_LIGHT.md](../merc-motion/FIRST_LIGHT.md).

| File | What it holds |
|---|---|
| `MercMove.swift` | `MercEvent` (what the app can say), `MercMove` (every move, its timings), `MercPhase.allowed` (the transition table), `MercSpot` (places) |
| `MercMotionState.swift` | The reducer: a value, no clock, no drawing |
| `MercMotion.swift` | `@MainActor @Observable` wrapper: clock, session, laurel store, haptics, one timer |
| `MercSpec.swift` | **The one place for his sizes, timings and poses** |
| `MercChoreography.swift` | Every move as a function of time, giving a `MercFrame` |
| `MercRoute.swift` | Which way he goes (`MercRoute`), and what the next move starts from (`MercPerformer`) |
| `MercStageMap.swift` | The marked places, the room in each, and the figure in one frame |
| `MercRig.swift` | The joints: hips, waist, neck, shoulders, elbows, wrists, wing roots. `Merc.swift` takes a rig; without one the art is unchanged |
| `MercEffects.swift` | The comet trail in a `Canvas` behind him; sparks, feathers, lens and knot in one in front (at most 24 particles) |
| `MercView.swift` | `MercView`, `.mercStage`, `.mercSpot`, `.mercKeepsClear`, `.mercWindow`, `.mercSkipsOnTouch`, pausing |
| `MercFrames.swift` | Redraws on each frame of the screen while something moves, from a display link. Not a `TimelineView`: in the chat one stopped firing when nothing else on the page moved, and he froze in the middle of a gesture |
| `MercHero.swift` | Him on a page of his own: the greeting, or a finished lesson |
| `MercCompanions.swift` | `.mercCardDelivery`, `.mercOption`, `.mercHeadroom`, `MercPeek`, `.mercFrostedCommit`, `CheckedSeal`, `LaurelBadge`, `WeekWreath`, `KnotView` |
| `MercGallery.swift` | DEBUG gallery |

## Rules the code keeps

- `send` returns at once. Text, cards and input never wait for a move. A card starts at 35 percent opacity, not 0, because SwiftUI gives no touches to an invisible view.
- `phase` comes from the pipeline. Text arriving ends a reaction there and then. At most one reaction waits, for at most 4 seconds.
- Three celebrations, each tied to one event: Wing flare (`firstTryCorrect`), Laurel flight (`keptIt`), Week wreath (`studyDayEarned`). Any touch ends one. There is no event for a missed day or for leaving.
- No random numbers. Blinks come 4 to 7 s apart from a fixed sequence.
- A right answer holds the page still for half a second (`MercSpec.celebration`) before the list scrolls to what comes next, so his nod is seen; not when his place is off the screen. The result itself shows at once.
- His clock is time since the device started, not the time of day, which can be set back in the middle of a move.
- First time in a session: full. After that: short. The session is shared by every `MercMotion` (`MercSession.shared`).
- Nothing runs at rest under Reduce Motion, in the background or scrolled away, and no timer is left once a move ends.

## Hosting it

```swift
@State private var motion = MercMotion()

VStack {
    ScrollView { … }          // .mercWindow(); current exchange: Color.clear.frame(width: 36, height: 60).mercSpot(.home)
                              // text and bubbles near him: .mercKeepsClear()
    composer.mercSpot(.composer)
}
.mercStage(motion)            // draws him over everything, takes no touches
.mercSkipsOnTouch(motion)
```

`.mercStage` draws Merc at the marked places. Mark `.home` on the current exchange only (`.mercSpot(.home, when: isCurrent)`), and `.retry`, `.numbers`, `.besideCard` where they exist. Unmarked places fall back to home. The card, panel, pill and skill mark themselves. Remove the old mascot from any bubble that marks `.home`, or there will be two.

### How big he is

`MercSpec.size` gives the visible height, wing tip to soles, for each part: onboarding 130, thinking 56, writing 46, asking or waiting 60, the empty chat 126, correct 62, milestone 120, history 26. A mark is the **room** for him, not his size: he stands on its lower edge, as big as his part, or as tall as the mark where that is less. So a mark has to be as tall as the biggest part played there (`MercStageSize`). `fit: .fill` makes him exactly fill the mark; `fit: .waiting` rests him at the asking size. The size is worked out from his part and his place only; a flap, a nod or a crouch never changes it.

### The part of the page that scrolls

Put `.mercWindow(fade:hand:)` on the scroll view his places are in. He goes under its edges with them instead of being drawn over the bar or the composer. Near its top he is only as tall as the room left there (`MercPerformer.fit`), so a card scrolled right up to the bar has a small whole Merc and not a cut one. While the student moves the page he keeps his size, and it is settled when the page has stood still for 0.12 s. In a reaction, and in a scroll the app makes itself, it follows at once. `hand` says which it is (`MercScrollHand`, from iOS 18; without one every scroll counts as the student's). With less than 24 points left he stays as he was and goes under the edge.

`fade` is how much of its lower end the page fades out over; he fades with it. When the keyboard comes the list has its new size at once, and the screen follows. So where the page gets shorter his lower edge takes 0.25 s to get there too (`MercPerformer.bottom`, `MercStageMap.end`), with Reduce Motion as well, and he counts as seen until it has passed him. Where the page grows his edge is there at once.

### Which way he goes

Decided once, when a move begins (`MercRoute.plan`). If all of him, wings out, misses every `mercKeepsClear()` area, he flies. If not, he sinks into the badge he leaves and rises a few points out of the place he goes to (`.local`). In the iPhone's one-column chat an answer always lies between his places, so that is what the chat nearly always shows; the flight is for wide or empty pages. Laurel flight stays put when there is no clear sky, and the leaves draw themselves round the name.

A new event always starts from the pose, place and size on the screen (`MercPerformer`), and so does a change under a move, such as the wait beginning while he is still in the air.

### Room on a card's edge

Where a card fills the width, Merc stands on its top edge, and `.mercCardDelivery` keeps `MercSpec.headroom` above it, so he never covers the end of the answer. Tell it what the layout already leaves there (`spaceAbove: 10` for a stack with 10 pt spacing), or `.infinity` when the card has a `.besideCard` slot of its own. The room stays when the card is no longer the newest, so old text doesn't move. Anything else marked `.perch` needs `.mercHeadroom()`. Count the room when you check that a card fits the screen.

### Order of things

- Change the page and send its event in the same update: `isKept = true` with `keptIt`, `isCovered = false` with `committed`. A laurel whose flight has to wait stays hidden until it flies, or fades in if the wait runs out; that only works if the event is already in.
- In a list, pass `isCurrent: false` to every card, panel and seal but the newest.
- A panel, card or retry row may leave the page at once. `MercPerformer` remembers where he stood, so he still sets off from there.

A sheet over the chat doesn't make SwiftUI report that the chat went away: call `motion.setCovered(true)` while one is up. `ChatView` does it for its own sheets, and for the shell's History and Progress through `isCovered`.

## Who sends what

`ChatFeature/Sources/MercPipeline.swift` compares two readings of the same state and returns the events. It is pure and unit-tested (`MercPipelineTests`); the views only pass them on.

| Event | Sent by | When |
|---|---|---|
| `messageSent` | `MercChatSnapshot.events`, sent by `ChatView` | A reply's place is made after a send, a photo or Explain more. Not for a tapped option (it is answered on the card) and not for Retry |
| `firstTokenWait` | same | The same moment, with no word yet; also after a tap and after Retry |
| `streaming(tick:)` | same | The reply's text grew. Not after a tapped option: he thinks until the result is in |
| `streamEnded` | same | `answer_done`, Stop, or a failure with nothing to retry |
| `errorShown` | same | The Try again row appears, unless the student pressed Stop. Text arriving clears it |
| `errorCleared` | same | The first word after a tapped option is tried again: those words are the card's, so there is no `streaming` to untie the knot |
| `cardReady(onScreen:)` | `MercChatSnapshot.cardEvents`, sent by `MessageListView` | A card opens, or the newest one is taken up again with Answer. Sent in the update that shows it; `onScreen` is what `AskScrollPolicy` will decide, asked with the place its outline had, and corrected once it is laid out |
| `cardSeen` | `MessageListView` | The "Merc asked a question" pill leaves: scrolled to, tapped, or the peek tapped |
| `firstTryCorrect` | `cardEvents`; `MercPracticeEvents`, sent by `PracticeItemPanel` | The server says `firstTry` (card) or `eligible` (practice) |
| `laterCorrect` | same | Right, but not the first try, or not eligible: a nod, never a celebration |
| `cardClosed` | `cardEvents` | A card is over, whoever ended it. Sent before the result |
| `wrongAnswer`, `notSure` | same; `notSure` only on cards | A graded miss; "I'm not sure" and its second question |
| `auditStarted`, `auditEnded` | `MercPracticeEvents` | The practice job's `checking` and `checking_done`. The end says nothing about the result |
| `auditPassed` | `MercPracticeEvents` | An explanation with "Checked" comes on the page |
| `composerFocused`, `longPressed` | `ChatView`, `EmptyChatView` | Focus changes; a long press on him in the empty chat |
| `commitPromptShown`, `committed`, `yourTurnOpened`, `yourTurnSubmitted` | Pass 6, in `MercPipeline.swift` | The prompt or "Your turn" opens and ends. Send the result after it, and it will wait its turn |
| `keptIt(skill:)`, `studyDayEarned(count:)` | Pass 6 Progress | The label changes to "Kept it" (send the skill's **id**); a study day is earned, with the wreath on screen |
| `onboardingShown`, `milestoneReached` | `MercHero` | Once, when the page first appears. He is off the page until then (`isOffstage`), so its first frame is the first anyone sees |
| `auditFailed` | nobody yet | A check that says it failed |

**A safety turn has no motion.** Once a thread has a help card, or is closed for age, nothing is sent in it any more: he is the small still face.

In the chat he has a place in the head of the card (`MercSlot`). He is taller than the head, so every card that has one keeps the same room above it (`MercStageSize.overCard`), whether he is there or not; the card itself is no taller. A reply with no bubble of the student's above it keeps `overReply`. Older replies, older cards, lessons and the Mac keep the still face or `MercMascot`.

`MercLaurelDefaults().erase()` runs in `LocalDataEraser` with the other erases.

The line shown after six seconds is the host's: in the chat it is `ReplyWait` ("Still thinking…"), which runs on the same six seconds.

## The moves

Seconds are full / short. Ambient moves mirror a real state, so they have no short version.

| Group | Move | What he does | Reduce Motion | Seconds |
|---|---|---|---|---|
| 1 | Hover (listening) | Both arms down, eyes on the student; breathes over planted feet, blinks 4 to 7 s apart, looks about at uneven intervals. With an open card he holds the asking pose: upright, both hands open, one held out toward the question | The pose | – |
| 1 | The Dash | Up from the composer to his place, with the trail; where the reply is in the way he rises at his place, looking toward the new bubble | Fades in | 0.45 / 0.32 |
| 1 | Thinking | Head tipped 10 degrees and up toward the question, his chin on one hand and that elbow in the other, wings back; held. After 3 s he looks the other way now and then. No sparks | The pose | 0.26 to get there |
| 1 | Writing | One perk of the wings, then leaning over the reply, one hand on his hip and the other showing the words; only that hand follows the text | The pose | 0.22 to get there |
| 1 | Special delivery | 0–80 ms sights the card and dips; 80–270 off along a shallow arc, wings back, feet trailing; 270–350 wings open to brake; 350–460 feet fixed, knees give. His new size is reached in the air. Options 60 ms apart, tappable at once | Out in one place, in at the other | 0.55 / 0.55 |
| 1 | …below the fold | He fades where he was; `MercPeek` comes up once over the bottom edge beside the pill | Fades out, fades in | 0.3 / 0.2 |
| 1 | Wing flare | Up to 62 points, hands on his hips, a nod and one wing up, 8 or 6 feathers; back to his size. After a finished lesson: both arms up | The proud pose for 0.6 s | 0.62 / 0.5 |
| 1 | Nod | The same with no feathers, and a wink: they got there after a miss or a hint | The proud pose | 0.6 / 0.5 |
| 1 | Head tilt | Softer eyes, knees bent, down to their level, wings low and one hand held down to them. (Both hands open reads as Asking; see [the review](../merc-motion/REVIEW.md).) | The pose for 0.6 s | 0.64 / 0.5 |
| 1 | Tangled scroll | Looks up at the knot, a hand at the back of his head; it pulls straight when it works | Static knot, then it fades | 0.3 / 0.2, pull 0.35 / 0.25 |
| 2 | Hands behind his back | In front of the frosted answer, or beside the commit line; steps aside and the answer sharpens in 200 ms | Crossfades | 0.36 / 0.3, aside 0.32 / 0.26 |
| 2 | Checking | Bent to the work, gold lens over `.numbers`; his eyes follow it | The pose, no lens | 1.6 cycle |
| 2 | The Seal | 1.15 to 1 with a slight squash | Label only | 0.25 / 0.2 |
| 2 | The Perch | To the card's top edge, looks away, stays; hops down on submit | Still, at the top edge | 0.46 / 0.46, down 0.38 / 0.3 |
| 2 | Laurel flight | One smooth bank over the name and home above the way he came, 12 feathers falling into the laurel; or he stays, proud, and the leaves draw in | Laurel fades in | 1.2 / 0.8 |
| 2 | Week wreath | The new leaf opens and he is pleased for a moment | Leaf appears | 0.3 / 0.2 |
| 2 | Side by side | "I'm not sure": down to them first, then the next question | Card fades in | 0.5 / 0.42 |
| 3 | Fly-in | Sweeps in, brakes, lands by 0.52 s, meets their eyes, one wave from the wrist, arm down | Fades in | 0.98 / 0.9 |
| 3 | Lean in | Over the composer while the student types | The pose | 0.2 |
| 3 | Hello again | On a later open or a real return: a fleck of Sol's light skims one wing, he looks up, blinks, nods. Only when he is at rest; never kept for later | None | 0.48 |
| 3 | Loop | One loop, at most every 10 s | None | 0.6 / 0.5 |

Low Power Mode drops every particle; the rest is unchanged.

Haptics: sent, first-try correct, Kept it. There is no public way to read the System Haptics setting, so `MercHaptics.live` uses UIKit's feedback generators, which follow it. No sound.

The system compiles a shader the first time each effect is drawn after an install, which froze the first dash for 0.3 s in the simulator. Both canvases draw an invisible speck of each effect while there is nothing to show, so that is done before he moves.

## Looking at it (DEBUG)

| Argument | Does |
|---|---|
| `-MercGallery YES` | The gallery instead of the app: every move with a replay button; Short, Reduce Motion, Low Power, and Hide labels and effects |
| `-MercGalleryAutoplay YES` | Plays every one once with its name |
| `-MercGalleryPlay delivery` | Opens playing one (the names are `MercDemo`'s cases) |
| `-MercReduceMotion YES` | As if Reduce Motion were on, anywhere in the app |
| `-MercMotionOff YES` | No Merc motion at all, for the timing comparison |
| `-MercMotionProbe YES` | Hidden elements for UI tests: `merc.motion.log` (`dash:full,thinking:full,…`) and `merc.motion.now` |
| `-MercTimeScale 0.1` | His clock, ten times slower, anywhere |
| `-MeasureSends 20` | The chat asks the same question 20 times by itself, for `ios/scripts/measure-merc-motion.py` |

Each move also logs `move=… variant=…` (OSLog, category `mercMotion`). Neither log ever holds a skill or any text. `ChatTurnTiming` logs `first_token_ms` and `card_ms` (category `turnTiming`, DEBUG, numbers only).
