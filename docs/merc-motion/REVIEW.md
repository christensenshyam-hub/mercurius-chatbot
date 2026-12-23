# Merc: the review

What was checked, how big he is where, and what is still open. How he works is in [MOTION.md](../r2-fixes/MOTION.md); the opening is in [FIRST_LIGHT.md](FIRST_LIGHT.md).

## Sizes

Visible drawing, tip of the higher wing to the soles, in points. All of them come from `MercSpec.size`.

| Part | Size | Asked for | Where |
|---|---|---|---|
| Onboarding | 130 | 120–140 | Meet Merc, a lesson's opening |
| Ask landing | 126 | 120–132 | Over the empty chat |
| Thinking | 56 | 52–60 | A sent question, until the first word |
| Writing | 46 | 44–48 | Beside the answer, and after it |
| Asking, checking, waiting | 60 | 56–64 | Beside an open question; practice; a requested hint |
| Correct | 62 | 60–64 | A right answer. (78 is for a win marked as special; nothing in the app marks one) |
| Milestone | 120 | 110–130 | Lesson, unit and path finished; the kept skill |
| Earlier messages | 26 | 24–28 | The badge at a reply that is not the newest |

A change of size takes one spring of about 0.25 s about his soles. A new word in the answer never restarts it.

## Exceptions

Where there is less room he is as tall as the room (`MercSpec.visible(_:room:)`). No text was made smaller for him.

| Where | Size | Why |
|---|---|---|
| Meet Merc on a short screen | 96, then 72 | Heading, text and button fit without scrolling |
| Meet Merc's next screens at the accessibility text sizes | 120 | The low end of the range; the words need the rest |
| The head of the age screen | 114, 96, 80 or 64; none on an iPhone SE or at the accessibility text sizes | It has to share the screen with the number pad |
| A right answer where the card leaves no room | The size he waits at, 60 or less | Growing would cover the question |
| Scrolled close to the top bar | The space over his soles | His head is not cut off |
| Empty chat | 131, or 79 beside the greeting | A page of his own. The small one is for short screens and the keyboard |

Places that are not one of the seven parts kept the size they had: Home, the usual launch screen, the lesson's coach card, the current stop on the learning path, the Mac's lamps, the Live Activity, notifications and the share card.

## Poses, by outline alone

People who had not seen the work (AI viewers, a new set each round) were shown black outlines at chat size, choices in a different order for each.

| Round | Result |
|---|---|
| 1, four viewers | Writing and helping were mixed up |
| 2, five viewers | Both hands open was read as asking, not helping; a hand on the hip with a palm out as presenting |
| 3, five new viewers, after reassigning the poses | All six poses right for all five, as outlines and in color |

Weakest: his hands disappear at his hips when he is proud, and his arms mostly when he listens.

## Found in the films, and fixed

| Seen | Cause | Now |
|---|---|---|
| He slid over the empty chat's heading as the keyboard came up | The page changes its layout in one step; the system moved his old layer along with the keyboard | A new layer at that step (`MercFrame.cut`), at the new size at once |
| His feet crossed "How old are you?" at the end of First Light | The question came up while he was still on his way | It waits for the last 0.18 s, also on a large iPad |
| His layers showed through each other as he faded | Scaling between the grouping and the fade | Grouped right before the fade |
| Thinking to writing looked like a jump | Only in the films: a UI test that looks for an element stops the app | The film walks wait instead of looking |
| After a right answer the page went up and his head was under the bar for 0.3 s | He waited for the page to stand still, as he does for a finger | His size follows the app's own scrolls at once |
| With a card open, he was gone for 0.1 s as the keyboard came up | The stage and the list are shorter at once and the screen follows, so for a moment he counted as outside: he wasn't drawn, his frames stopped, and he was cut at the new edge | The stage reaches as far down as the page still shows |
| Cut flat at the lower edge while the page around him fades | The page's fade was not his | It is now |
| The first frames of the page were nearly black, with his layers showing through | The tabs were faded in over their own black: a `.transition(.opacity)` further in was used in place of the root's | The page is there at once, and plain navy fades off it |
| At the largest text he slid up through the title of the launch screen | The tip came after the first layout, and the hover's animation took the shift along | The tip is there from the start |
| Practice on an iPhone SE: the explanation and the next buttons came in below the screen | Nothing scrolled | After his half second the page goes up to them, and later to Merc's question when it arrives. Not if the student has moved the page |
| On the next practice problem he jumped into the answers and flew back to the card's edge | While the problem is checked his place was the row under the card | He stays on the card's edge |
| A link that opened the app was lost: it stayed on Ask | The new listener for First Light was in front of the one that follows links, and a link that starts the app is only heard once | One listener (`AppEntryView`), which also ends First Light |

## Tests run on the final code (2026-12-23, Xcode's iOS 26.4 simulators)

- Swift packages: 2,881 tests passed. `LoopbackNetworkTests` was left out: it hangs on this Mac's macOS 27, as it did before.
- UI tests on an iPhone 16: `MercChatMotion`, `MercGallery`, `FirstLight`, `CommitFirst`, `CardFits`, `Return`, `ToolbarAndHistory`. On an iPhone SE: `FirstLight`, `ExplanationLabel`, `LessonPlayer`, `MercChatMotion`. All passed. (`CardFits` and two others measure the iPhone 16's screen and don't pass on an SE; that is how they were written.)
- The Mac app builds. The older-Xcode lint finds nothing.
- `MercFilmUITests` walks on an iPhone 16 Pro Max and an iPhone SE: Ask, Meet Merc, a right answer, a missed practice problem, scrolling about with the keyboard, and the largest text with Reduce Motion. Watched at full and quarter speed, and frame by frame at each handoff.

## Not checked

- Any real device. Timing, heat and touch are only known from the simulator.
- Films on an iPad, and the Mac window beyond building it.
- iOS 17 and macOS 14. Before iOS 18 nothing says when a fling ends, so a drag stands in for it; on macOS 14 the practice page never scrolls by itself.
- The snapshot images. They have to be recorded again by hand; Merc's size and place changed in them.
- First Light cut short by a real phone call. Leaving the app and coming back was tested.

## Known

- While an answer that starts in bold comes in, its two asterisks show for about 0.1 s. That was there before.
- While Merc checks a practice problem, his lens passes over the question. The words stay readable through it.
- The website still has the old app icon.
