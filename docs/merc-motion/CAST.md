# The cast

Merc is the face of Mercurius. Luna has the Discussion chat. Mina, Mars and Sol each step in for one kind of task, in his place and one at a time. There is never more than one performing, outside First Light and a handoff (`HANDOFFS.md`), where the one who leaves is seen out by the one who comes.

## Who performs

`CastMember.performing(_ task:showsHint:isQuiet:)` is the only place that decides, in this order:

1. A quiet screen (help lines, a chat closed for age): Merc, still.
2. A hint the student asked for, while it is the newest thing on the page: Sol.
3. The task: evidence is Mina's, debate is Mars's, a Discussion chat is Luna's, everything else Merc's. A lesson in either mode is still the lesson's.

The input is state the app already has. No message is read to find a role, and no chat turn is added.

| Character | Where | What says so | Size |
|---|---|---|---|
| Luna | Discussion: the sheet that explains it, the empty chat (at her lake, `LunaLake`; a short screen and the largest text leave the lake out), every reply | the same as Mars in Debate | Merc's: 60, 126 or 84, then 56 waiting and 46 beside the words |
| Mars | Debate: the sheet that explains it, the empty chat, every reply | `ChatViewModel.castTask` (the mode); beside a reply, the speaker stored with it (`ChatCast.performer`) | 60, 126, then 56 waiting and 46 beside the words |
| Mars | Daily Debate (iPhone, iPad and Mac), every screen: the side picker, his half of each round, the notes, the result, the share image, and the picture on a Daily Debate reminder. Not the crisis sheet and not the under-13 message | `DebateBeat`: the last thing that happened (`DebatePlay.beat`) | the website's: 100 to 200 wide, his head alone on the board while the keyboard is up |
| Mina | The lesson player's evidence steps | `PlayerCast.owner`: a step with evidence on it, or one named in `evidenceSteps` | 60; on a screen under 700 points tall (iPhone SE) one line with the still 26 badge, so the answers stay in view |
| Mina | Three chat lessons that are one evidence task: `u6_l5`, `u7_l2`, `b5_l1` | `LessonCast.evidenceLessons` | 60, in the coach card |
| Sol | "I'm not sure" on a Merc asks card, and on the question after a practice miss | `RequestedClue` (the stored pick, not the words) | 60 |
| Sol | "Show a hint" in the lesson player | the tap | 60 |

**Beside a reply on the white iPhone page** the sizes are `MercSpec.besideReply` (`MercFit.steady`): Mina, Mars and Luna 68, Merc and Sol 48, and the same whether they wait, speak or are done. The kit has Mars at 69 and Merc at 35; Merc is taller here because under 44 only his face shows. The place is `MercStageSize.home(_:isWhite:)`, and the room over the line, `overReply(_:isWhite:)`, goes by who said the reply, so an older turn keeps its height. In "Merc asks" he is 60 as before. The Mac and `-BrandLook night` keep the sizes in the table.

Mina goes by what the app has decided. Waiting for a grade she reads; partly right or not graded, she is neutral; only a verdict on the page makes her pleased or kind. Account and age checks have nothing to do with her.

The lesson player's places (Mina's steps, Sol on "Show a hint") are only seen where the server has `LESSON_PLAYER_ENABLED` on; it is off by default. The chat form of `u1_l3` stays Merc's.

In a chat Mars never reacts to a score. In Daily Debate he does what the website does: he reacts to each tile (green, yellow, gray), stands still when help lines come up, and cheers the same at the end for every score (`CastCue.debate`). Only Mars has these cues; anyone else given one just stands ready.

Luna never shows that an opinion is right or wrong: `kind` and `pleased` are the same quiet reflection. Her cues are LunaKit's poses: `act` welcome, `ready` listening, `working` thinking, `speaking` replying, `kind` and `pleased` reflection, still beside older replies history.
In Luna's chat and in Mars's the words change with them (`ChatCast.host`): "Luna is thinking…", "Mars is an AI", the message box, the greeting, "What Mars can't do", VoiceOver. The server is told with `luna_v1` or `mars_v1` (`lib/castName.js`), only for a reply that is shown as theirs, so the model answers to the name on the screen; older apps, the widget and /app send nothing and keep Merc. A chat from before them is Merc's until its next reply.

A reply in Debate or Discussion stores who said it (`MessageMeta.helper`). A reply without it, or with a name this build doesn't know, is Merc's; so is every reply beside a help card. It never leaves the device.

## How they move

`CastActing` has every pose as a pure function of the time in the cue. A cue is held until the next real event; only the gesture (`act`, 3.2 s) runs by itself, once. From one cue to another they go on from the pose and size last drawn (`CastActor`, 0.24 s, the eyes first).

On Merc's stage (`CastStage`) his places, sizes and events decide where they stand. They don't fly: one goes in 0.12 s, the other comes in 0.16 s. (In a handoff they do: that is a scene of its own over the page, not this stage.) `CastView`, for a page with no stage, fades in and leaves with its row.

With Reduce Motion each cue is one picture, and they change places at once. Nothing is drawn offscreen, in the background, or once a resting picture has settled. They take no touch and VoiceOver doesn't stop on them; the name beside them ("Mars") says who it is.

## Hello again

0.48 s, at the size he has: `MercMove.glance`. `MercReturn`, at the root, decides when: once for a cold open and once each time the app comes back from the background. Inactive is not away, so a permission dialog or Control Center does nothing. It is dropped, never kept, when First Light played, a link or a reminder opened the app, something covers the page, the keyboard is up, work is going on, a helper has the page, or VoiceOver or Reduce Motion is on. It plays where Merc has a stage, Ask and Progress, also beside a card that is closed. Home and Learn AI have his older drawing, so nothing happens there.

## Not done, and why

- **The gold underline.** No hint comes with the exact words it is about, so none is drawn. Sol looks to the hint itself.
- **The other side in Discussion.** Nothing in a reply marks a counterargument, so Mars doesn't step in there.
- **Typed requests for a hint**, "Explain simply" and "Show steps" stay with Merc: the first has no state of its own, and the others are explanations.
- **78 points for a special win.** Nothing in the app marks a right answer as one.
- **The Mac** shows Luna in Discussion, Mars in Debate and Daily Debate, and Merc everywhere else.

## To see it

`-MercGallery YES`, "The six reference clips" (or `-MercGalleryPlay clipReturn`, `clipMerc`, `clipMina`, `clipMars`, `clipSol`; `-MercTimeScale 0.25` for quarter speed). `CastUITests` walks through each one in the app. A launch with `-UITests` has no hello again unless it says `-MercReturn YES`.
