# The Arcade

Eight optional games, in one HTML file bundled with the app and played offline
in a web view. iPhone and iPad; the Mac app has none yet.

**Ways in.** The Arcade row at the top of the learning path opens the menu. Eight
lessons offer their own game: on the lesson's intro, as a slim row under its
header while it runs (not while the student types, and not in a thread with a
crisis line), and on the interactive player's last screen (not after an answer that
brought up the crisis sheet).

| Game | Lesson |
|---|---|
| Token Rush | `u1_l1` What happens when you type a prompt |
| Catch Merc | `u1_l3` Why AI sounds confident but can be wrong |
| Battle Merc | `u1_l4` Unit review and application |
| Bias Buster | `u2_l1` Where bias enters AI systems |
| Prompt Builder | `u4_l1` How framing changes everything |
| Ethics Adventure | `u6_l3` Deepfakes, scams, and consent |
| Fact Detective | `u7_l2` Research and fact-finding with AI |
| Privacy Patrol | `u7_l4` Your data and privacy |

## How it fits together

- `ios/games/arcade/`: the source, and how to build the page.
- `ios/Packages/Arcade`: the list of games, the web view and the checks on what
  the page reports. DesignSystem only (ArchitectureTests). `ArcadeScreen` picks one
  of two: `WhiteArcade`, below, or the whole page on navy with its own menu (the
  night look).
- `PracticeGameButton` (DesignSystem): the button.
- `AppShellView`: matches a lesson to its game, presents the Arcade over it with
  the student's section, so Done returns to exactly where the student was.

The web view may read its own page and nothing else. It has no network, keeps no
data and opens no other page. The app keeps only the two sound choices
(`arcade.muted`, `arcade.musicOff`).

## The menu, and one page for the visit

In the white look the menu is the app's (`ArcadeMenuView`), and a game plays in a
9:16 frame on its own colour (`ArcadeGameFrame`). The page isn't changed for it:

- **One web view for the visit** (`ArcadePageHost`), so a second Token Rush asks
  about other words. A game picked on the menu is opened with
  `MercuriusArcade.open(slug)` once its picture has landed: its clock must not run
  behind the picture. A lesson's game is in the page's address, as at night.
- **The page's own menu is never seen.** It says `open: arcade` before it draws
  that menu. Our start script hears it in the same step and hides the stage, and
  `ArcadeSession.place` goes to the app's menu. The web view is clear, so the
  game's picture behind it shows meanwhile.
- **Out of the window at the menu.** A page that is only hidden or see-through
  goes on drawing. Out of the window it counts as hidden and stops. Take it out
  only at its menu: a game would pause itself.
- **Sound.** The page turns its sound on at the first tap or key. A tap on our
  menu isn't one, so the app sends the page the key `a` just before it opens the
  game; at the page's menu that does nothing else. A lesson's game is silent until
  the first tap in it.
- **XP.** The best score of the visit is on the game's card, as on the page's own
  menu (`ArcadeSession.best`). It is never stored.
- **VoiceOver.** The start script also moves the page's spoken line (`#live`) up into
  the frame, or VoiceOver couldn't reach it. Never hide the frame from accessibility:
  the web view stays hidden after it, and the next game can't be read.
- Music and mute are on each game's Pause page. Keys 1 to 8 pick a game.
- If the page fails, or iOS takes its memory, it loads again at the game the
  student is on. At the menu it waits for the next pick.

DEBUG: `-OpenArcade menu` or `-OpenArcade <slug>` opens the Arcade, and
`-ArcadeState loading` or `failed` holds a game there (white only).

## Questions follow the curriculum

Catch Merc, Prompt Builder, Token Rush and Battle Merc ask about the lesson the
student is on. Bias Buster, Privacy Patrol, Fact Detective and Ethics Adventure
don't: their topic is how they play.

`ArcadeSections.current` (AppFeature) picks the lesson from the saved progress when
the Arcade opens: the lesson Home leads to, in the course last used (a lesson or a unit check). The page is told
before it runs, and a round keeps the questions it started with.

| | The four games ask about |
|---|---|
| New learner | the first lesson of the course the app starts them on |
| Too few questions for the lesson | the nearest earlier lesson with enough |
| Course finished | all of its lessons, mixed |
| Saved progress can't be read | as a new learner; the first save after it sets the old text aside (`.unreadable`) |
| No section told, or none the page knows | the game's own built-in questions |

The questions are in `ios/games/arcade/source/questions.json`, by lesson id:

    "u1_l1": {"about": topic, "lines": [[start, end, right, wrong, wrong 2, true detail, hint, why], ...],
              "quiz": [[question, right, wrong, why], ...]}
    "u1_l4": {"of": ["u1_l1", "u1_l2", "u1_l3"]}   // a review: its unit's lessons

A line is one true sentence with its last words missing, and serves all four games.
Quiz questions come from the unit checks and lesson checks, and only Battle Merc asks
them. A lesson needs four lines and one quiz question, taken strictly from what it
teaches. Within a lesson, no question repeats another's fact and no reason gives away a
later answer. Keep them short: a line that doesn't fit takes two, and what still doesn't
fit is drawn smaller. Then rebuild the page (`ios/games/arcade/README.md`).

## Text size

The page is drawn 432 wide and scaled to its stage, and doesn't follow the phone's
text size. Its text is 19 or more: in the white look's frame 16 pt on a 393-wide
iPhone, 14.5 on a 375x667 one and 25 on an upright iPad; at night 17, 15 and 26. Smaller where the art leaves no room: Fact Detective's file names
(16.5), its three verdicts and the menu's XP (18), and a long word on a tile.

## The page and the app

The page opens at the game in its address (`#token-rush`), or at its menu. The app
calls `window.MercuriusArcade.pause()` when it goes inactive and on the way out;
the run then waits for the student's Resume. The page dispatches
`mercurius-arcade` events, which reach `ArcadeSession`:

    {type: 'open' | 'pause' | 'resume', game}
    {type: 'complete', game, run, score, max, title}   // Catch Merc adds mode, firstTry
    {type: 'sound', muted, music}                      // our hook

## Adding a game

1. Write it as `source/g9.js` and add it to `library`, `slugs` and the menu, and
   its track to `music/`. Rebuild the page.
2. Add a case to `ArcadeGame`: its title, lesson and `line`, and the scores its rules
   allow. The white look also needs its picture (`Thumbs/<slug>.jpg`, 540 x 960), its
   colours, and where to crop the picture for the menu's card and the lesson's
   (`ArcadeLook.swift`; `ArcadeLookTests` checks the contrast).
3. The page is built for eight. Raise the count in `build.cjs` (games and tracks),
   `controller.js` (`k>8`, `Array(9)`, the number keys), `browser.js` (the number
   keys), `hub.js` (its loop; a fifth row needs room), `test.cjs` and `ArcadeTests`.
4. Changes to the supplied games are marked (`ios/games/arcade/README.md`), so the byte check
   still holds. A new game isn't in the supplied page: replace `SUPPLIED` in
   `tests/arcade.test.js`, on purpose.
5. Play it in `ArcadeUITests`.

## XP

The Arcade's XP lasts for one visit and stays in the Arcade. Account XP is switched
off (`GamificationFlag.clientEnabled`), and only the server grants it, for the moves
it lists (`lib/gamification/`); a game is not one. `ArcadeScreen(onFinish:)` gives one
checked `ArcadeResult` per finished run, with an id that is never reused, for the day
there is a reward to give. A game never completes a lesson.
