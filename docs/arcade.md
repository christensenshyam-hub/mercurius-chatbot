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
  the page reports. DesignSystem only (ArchitectureTests).
- `PracticeGameButton` (DesignSystem): the button.
- `AppShellView`: matches a lesson to its game and presents the Arcade over it,
  so Done returns to exactly where the student was.

The web view may read its own page and nothing else. It has no network, keeps no
data and opens no other page. The app keeps only the two sound choices
(`arcade.muted`, `arcade.musicOff`).

## The page and the app

The page opens at the game in its address (`#token-rush`), or at the menu. The app
calls `window.MercuriusArcade.pause()` when it goes inactive and on the way out;
the run then waits for the student's Resume. The page dispatches
`mercurius-arcade` events, which reach `ArcadeSession`:

    {type: 'open' | 'pause' | 'resume', game}
    {type: 'complete', game, run, score, max, title}   // Catch Merc adds mode, firstTry
    {type: 'sound', muted, music}                      // our hook

## Adding a game

1. Write it as `source/g9.js` and add it to `library`, `slugs` and the menu, and
   its track to `music/`. Rebuild the page.
2. Add a case to `ArcadeGame`: its title, lesson and line, and the scores its rules
   allow.
3. The page is built for eight. Raise the count in `build.cjs` (games and tracks),
   `controller.js` (`k>8`, `Array(9)`, the number keys), `browser.js` (the number
   keys), `hub.js` (its loop; a fifth row needs room), `test.cjs` and `ArcadeTests`.
4. A changed page is no longer the supplied one: replace `SUPPLIED` in
   `tests/arcade.test.js`, on purpose.
5. Play it in `ArcadeUITests`.

## XP

The Arcade's XP lasts for one visit and stays in the Arcade. Account XP is switched
off (`GamificationFlag.clientEnabled`), and only the server grants it, for the moves
it lists (`lib/gamification/`); a game is not one. `ArcadeScreen(onFinish:)` gives one
checked `ArcadeResult` per finished run, with an id that is never reused, for the day
there is a reward to give. A game never completes a lesson.
