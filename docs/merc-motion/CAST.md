# The cast

Merc is the face of Mercurius. Mina, Mars and Sol each step in for one kind of task, in his place and one at a time. Outside First Light there is never more than one performing.

## Who performs

`CastMember.performing(_ task:showsHint:isQuiet:)` is the only place that decides, in this order:

1. A quiet screen (help lines, a chat closed for age): Merc, still.
2. A hint the student asked for, while it is the newest thing on the page: Sol.
3. The task: evidence is Mina's, debate is Mars's, everything else Merc's.

The input is state the app already has. No message is read to find a role, and no chat turn is added.

| Character | Where | What says so | Size |
|---|---|---|---|
| Mars | Debate: the sheet that explains it, the empty chat, every reply | `ChatViewModel.castTask` (the mode); beside a reply, the speaker stored with it (`ChatCast.performer`) | 60, 126, then 56 waiting and 46 beside the words |
| Mars | Daily Debate (iPhone and iPad): the side picker, the opener and each rebuttal, and the wait | `latestLine`, `pendingArgument` | 60 beside the newest line, 56 waiting, still 34 badge beside older ones |
| Mina | The lesson player's evidence steps | `PlayerCast.owner`: a step with evidence on it, or one named in `evidenceSteps` | 60; on a screen under 700 points tall (iPhone SE) one line with the still 26 badge, so the answers stay in view |
| Mina | Three chat lessons that are one evidence task: `u6_l5`, `u7_l2`, `b5_l1` | `LessonCast.evidenceLessons` | 60, in the coach card |
| Sol | "I'm not sure" on a Merc asks card, and on the question after a practice miss | `RequestedClue` (the stored pick, not the words) | 60 |
| Sol | "Show a hint" in the lesson player | the tap | 60 |

Mina goes by what the app has decided. Waiting for a grade she reads; partly right or not graded, she is neutral; only a verdict on the page makes her pleased or kind. Account and age checks have nothing to do with her.

The lesson player's places (Mina's steps, Sol on "Show a hint") are only seen where the server has `LESSON_PLAYER_ENABLED` on; it is off by default. The chat form of `u1_l3` stays Merc's.

Mars never reacts to a score.

A reply in Debate stores who said it (`MessageMeta.helper`). A reply without it, or with a name this build doesn't know, is Merc's; so is every reply beside a help card. It never leaves the device.

## How they move

`CastActing` has every pose as a pure function of the time in the cue. A cue is held until the next real event; only the gesture (`act`, 3.2 s) runs by itself, once. From one cue to another they go on from the pose and size last drawn (`CastActor`, 0.24 s, the eyes first).

On Merc's stage (`CastStage`) his places, sizes and events decide where they stand. They don't fly: one goes in 0.12 s, the other comes in 0.16 s. `CastView`, for a page with no stage, fades in and leaves with its row.

With Reduce Motion each cue is one picture, and they change places at once. Nothing is drawn offscreen, in the background, or once a resting picture has settled. They take no touch and VoiceOver doesn't stop on them; the label beside them ("Mars · Debate") says who it is.

## Hello again

0.48 s, at the size he has: `MercMove.glance`. `MercReturn`, at the root, decides when: once for a cold open and once each time the app comes back from the background. Inactive is not away, so a permission dialog or Control Center does nothing. It is dropped, never kept, when First Light played, a link or a reminder opened the app, something covers the page, the keyboard is up, work is going on, a helper has the page, or VoiceOver or Reduce Motion is on. It plays where Merc has a stage, Ask and Progress, also beside a card that is closed. Home and Learn AI have his older drawing, so nothing happens there.

## Not done, and why

- **The gold underline.** No hint comes with the exact words it is about, so none is drawn. Sol looks to the hint itself.
- **The other side in Discussion.** Nothing in a reply marks a counterargument, so Discussion stays with Merc.
- **Typed requests for a hint**, "Explain simply" and "Show steps" stay with Merc: the first has no state of its own, and the others are explanations.
- **78 points for a special win.** Nothing in the app marks a right answer as one.
- **The Mac** keeps Merc everywhere.

## To see it

`-MercGallery YES`, "The six reference clips" (or `-MercGalleryPlay clipReturn`, `clipMerc`, `clipMina`, `clipMars`, `clipSol`; `-MercTimeScale 0.25` for quarter speed). `CastUITests` walks through each one in the app. A launch with `-UITests` has no hello again unless it says `-MercReturn YES`.
