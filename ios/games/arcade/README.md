# Mercurius Arcade: source

The supplied source of all eight games, kept as delivered, apart from one line
the owner reworded: Catch Merc's results say "2 of 3 caught before the clue"
(it said "on the first try"). Everything else of ours is between `/*HOST+*/`
and `/*+HOST*/`: hooks for the app in `browser.js` (sound choices kept between
visits, sound back after a phone call, sharper drawing on iPad, fonts loaded
first, letter spacing where WebKit's canvas lacks it), and questions that follow
the curriculum (`sections.js`, with a few lines in `g2.js`, `g4.js`, `g8.js` and
`catch/game.js`) and long lines that take two (`lines` in `shared.js`). Text we made
larger, moved or dropped reads `/*WAS 16*/19/*NOW*/`: what was supplied, then ours.
Take all that and the rewording out and the build is the supplied file, byte for
byte (`tests/arcade.test.js`).

Nothing here ships. The app ships the one file this builds:

    node ios/games/arcade/source/build.cjs --out ios/Packages/Arcade/Sources/Page/Mercurius-Arcade.html
    node ios/games/arcade/source/test.cjs ios/Packages/Arcade/Sources/Page/Mercurius-Arcade.html
    node --test tests/arcade.test.js

`merc.js` draws Merc. `shared.js`, `hub.js`, `controller.js`, `browser.js`,
`score.js` and `template.html` are the menu, the controls and the sound.
`catch/` and `g2.js` to `g8.js` are the games. `music/0N.mp3` is game N's track.
`questions.json` holds the questions for each lesson; `docs/arcade.md` says how to
write one.
The fonts keep their licences (OFL) here and inside the built file.

The app's side: docs/arcade.md.
