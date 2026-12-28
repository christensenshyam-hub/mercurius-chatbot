# Mercurius AI — marketing site

The promotional site for [Mercurius AI](https://trymercurius.com), deployed
by Netlify from the `marketing/` folder. Plain HTML, CSS, and a few lines of
vanilla JS — no framework, no build step, no dependencies. The one exception
is the homepage's scroll film, which runs on GSAP, self-hosted as two
first-party files (see "Homepage film" below).

These docs live here in `docs/`, not in `marketing/`, because Netlify
publishes every file in that folder (they used to be `marketing/README.md`,
which anyone could read at trymercurius.com/README.md).

## Structure

```
marketing/
├── index.html          # Home, a scroll "launch film" (docs/marketing-home-v2.md): hero
│                       #   (an HTML phone playing a real recorded lesson, Merc, one
│                       #   statement beat), 01 "Try it" interactive (#demo), 02 the three
│                       #   modes (#modes), 03 app screenshots (#app), what you get
│                       #   (#inside), 05 the cast (#cast), 06 proof band, the way in to
│                       #   Daily Debate (#debate), six reels (#reels), "Want more?" links,
│                       #   end card (#cta, with a QR on computers)
├── reels.html          # "Reels" (/reels; /ads and /ads.html 301 here): every reel, grouped
│                       #   by category, with captions
├── features.html, modes.html, how-it-works.html, audience.html, trust.html
├── privacy.html, terms.html, support.html   # linked from the app and App Store
├── 404.html            # Netlify serves it, with a 404 status, for any unknown path
├── _redirects          # /get, /beta, /feedback shortcuts + clean-URL rewrites
├── robots.txt, sitemap.xml
├── styles.css          # The site's stylesheet; design tokens at top
├── home.css            # Homepage only: the film's layout, the HTML phones, the motion
│                       #   layer (html.motion); every rule scoped to main.home
├── script.js           # Mode-pill tabs, phone menu niceties, dynamic year
├── tokenizer.js        # "Try it" interactive: the openings and the map (homepage only)
├── ads.js              # Reel players: poster first, one at a time, muted + sound toggle
├── gsap.js             # GSAP 3 core, vendored unmodified (scripts/vendor-gsap.mjs)
├── scrolltrigger.js    # GSAP's ScrollTrigger, vendored unmodified
├── lenis.js            # Lenis (smooth wheel scrolling, desktop story sizes), vendored
│                       #   with its MIT licence prepended (scripts/vendor-gsap.mjs)
├── motion.js           # Homepage only: every scroll timeline (gated by gsap.matchMedia)
├── cast.js             # Merc, Mina, Mars and Sol, drawn and moved on canvas: the homepage's
│                       #   #cast, Sol on the 404 page (docs/marketing-home-v2.md, 5b) and
│                       #   Mars on /debate ("Daily Debate" below)
├── intro.js            # Homepage only: Merc's opening shot (docs/merc-intro.md) and the
│                       #   rig API that poses him; the first deferred script, no GSAP.
│                       #   Its go/no-go is an inline head gate written by
│                       #   build-site-chrome.mjs; its curtain and overlay are in home.css
├── assets/
│   ├── brand/               # Brand kit: logo lockups (dark + on-light), mark, wordmark,
│   │                        #   Merc (merc.svg + the 7 layers in merc/, merc-avatar.svg;
│   │                        #   merc.svg is the source of the hero's rigged Merc, written
│   │                        #   into index.html by scripts/build-merc-rig.mjs),
│   │                        #   favicons, apple-touch-icon, og-card.png (1200×630);
│   │                        #   cast/*.svg, the cast's stills, written from cast.js by
│   │                        #   scripts/build-cast.mjs
│   ├── app/                 # App screenshots: v2/*.webp (720×1560, Dec 2026 captures,
│   │                        #   the homepage's #app), no names on screen;
│   │                        #   app-store-qr.svg (trymercurius.com/get). The Nov 2026
│   │                        #   app-*.jpg strip was removed in Dec 2026: nothing used it
│   ├── ads/                 # Only what the reel cards use: ad-NN.mp4 + ad-NN-poster.jpg,
│   │                        #   hero-4x5.mp4 + poster (Ad 1 without its XP/ranks segment)
│   ├── app-store-badge.svg  # Apple's official US badge, self-hosted
│   └── mercurius-logo.png/.webp, og-card.png, favicon-48.png, apple-touch-icon.png,
│       mercurius-icon.png   # Old brand: no page uses them; kept because links from outside
│                            #   the site may (old link previews, docs/certificate/README.md)
```

Everything in `marketing/` is published, so internal material lives
elsewhere: these docs, the design system (`docs/marketing-design.md`), the
Reels manifests (`docs/marketing-reels/`), and the scripts that write the
generated parts of the pages (`scripts/`, below). Keep notes, Markdown, data
files and scripts out of `marketing/`: `tests/marketingNotFound.test.js`
fails on any file there that isn't a page, a style, script, image or video,
`robots.txt`, `sitemap.xml` or `_redirects`. A `_redirects` rule can't hide
such a file instead, because Netlify finds files whatever the case of the
URL and rules match it exactly (on the live site `/rEaDmE.md` served the old
README, while `/bEta` was a 404 though `/beta` redirects).

Canonical URLs are the extensionless form (`https://trymercurius.com/privacy`).
Netlify rewrites the `.html` links in the pages to that form on deploy, and
`_redirects` maps each short path back to its file. The privacy page states
what the production server keeps and for how long — change it in the same
PR as any retention or data-flow change on the server.

## "Try it" interactive (homepage `#demo`)

Directly under the hero: the app's Unit 1, Lesson 1 interactive, "How a
model reads “bank”", rebuilt for the web. A visitor sees "I went to the
bank" become tokens, then numbers, then a place on a map of meaning, and
moves "bank" by picking how the sentence starts. Nothing is sent anywhere.
Spec: `docs/marketing-demo.md`.

- **Source: the app.** Every line, token, ID, number, opening and map
  position comes from
  `ios/Packages/ChatFeature/Sources/Tokenizer/TokenizerInteractive.swift`
  (`TokenizerCopy`, `TokenizerInteractive`, `TokenizerContext`,
  `MeaningMap`). The words and their sources are in
  `docs/mac-night-studio/tokenizer/CONTENT.md`. The look follows the
  iPhone card (`Tokenizer/LessonTokenizerCard.swift`) and the Night
  palette.
- **Generated, not hand-written:** the card between
  `<!-- TOKENIZER:START -->` and `<!-- TOKENIZER:END -->` in `index.html`,
  and the data block between `TOKENIZER-DATA:START` and `:END` in
  `tokenizer.js`, come from `scripts/build-tokenizer.mjs`. It reads the
  Swift source and refuses to run if a constant it reads stops being a
  plain string or a line it rebuilds (a VoiceOver line, the finished
  sentence) is built differently. It also checks the VoiceOver lines it
  rebuilds against CONTENT.md, and draws the no-JS map with
  `tokenizer.js`'s own map code. The section's heading and intro around
  the card are hand-written in `index.html`.

  ```bash
  node scripts/build-tokenizer.mjs           # regenerate the card and the data
  node scripts/build-tokenizer.mjs --check   # verify both match the app's source
  ```

- **Behaviour:** without JS the card reads in full, with the map drawn in
  its first state (both openings show; a `<noscript>` line says they need
  JavaScript). `tokenizer.js` redraws the map at the panel's width as an
  SVG and moves "bank" on a pick with one spring, like the app's
  `.smooth(duration: 0.7)`. With `prefers-reduced-motion` the old "bank"
  fades out where it was while the new one fades in. Every version of the
  finished sentence is laid out at once, so a pick never changes the
  card's height. "Try it" brings step 4 up and moves focus to its
  heading. Styles are the "Try it" block (section 12) in `styles.css`;
  the card brings its own night (the app's palette), with
  `prefers-contrast: more`, `prefers-reduced-transparency` and forced
  colours handled.
- **Screenshot hook:** `?tokenizer=money|river` opens with an opening
  already picked. Read-only, no network.
- **Check:** with the site served on 8160
  (`cd marketing && python3 -m http.server 8160`):

  ```bash
  node scripts/check-tokenizer.mjs   # or pass another URL; needs Google Chrome
  ```

  It drives headless Chrome over the DevTools protocol and fails (exit 1)
  if the card drifts from the app's source, the no-JS card is incomplete,
  the openings don't work by mouse or keyboard, the names and
  announcement aren't CONTENT.md's, "bank" doesn't land where the app
  puts it, step 4 changes height on a pick, Reduce Motion or Increase
  Contrast break, "Try it" doesn't land on step 4, a resize loses the pick,
  anything is requested over the network while it's used, the map or the
  numbers don't follow the app's size rules at 320 to 1440px, the page
  overflows, tokenizer.js adds layout shift, or card text falls under
  4.5:1. A full run (about 130 checks) takes about 30 seconds.
- **Screenshots for review:** shoot `index.html`, `index.html?tokenizer=money`
  and `index.html?tokenizer=river` at 360, 390, 768, 1280 and 1440px into
  `.shots/` at the repo root (gitignored), cropped to `#demo`. Compare with
  the app's shots in `docs/ios-tokenizer/key-shots/`.
- **Changing it:** change the app first (the words go through the app's
  content review: CONTENT.md). Once the app version with the new words is
  live on the App Store, re-run `build-tokenizer.mjs` and both checks, so
  the page never shows words students can't see yet. Nothing runs the
  generator's `--check` in CI: re-run it after each app release that
  touches `TokenizerInteractive.swift`. Don't reword the card on the page by hand. The section's intro is
  ordinary page copy.

## Homepage film (`home.css`, `motion.js`, `intro.js`, GSAP)

### Opening shot (`intro.js`, Dec 2026)

On a first homepage visit per browser session, before the film, Merc's
5-second opening shot plays over the page: a shooting star that turns out to
be Merc, a loop in the air, "Hey, I’m *Merc.*" / "Let’s figure out AI
together." while he blinks, tilts and waves, then a dip, a launch and a
glowing trail that draws the logo's question mark, and the hero coming up
with Merc landing in his own slot beside the phone. Spec, storyboards, the
rig and what was measured: `docs/merc-intro.md`.

- **One Merc.** The hero's own `svg.merc-svg` is the rig: jointed
  `g.mr-*` groups written into `index.html` by `scripts/build-merc-rig.mjs`
  from `assets/brand/merc.svg` (pixel-identical to the art at rest). The
  intro moves that element into its overlay and back; there is never a copy.
  Change Merc's art in `merc.svg`, then:

  ```bash
  node scripts/build-merc-rig.mjs           # rewrite the rigged Merc in index.html
  node scripts/build-merc-rig.mjs --check   # fail if index.html drifts from merc.svg
  ```

- **How it starts.** An inline gate in the head (written by
  `build-site-chrome.mjs`, `index.html` only) decides before the first paint
  and adds `html.intro`, and preloads `intro.js`; `home.css` then draws a
  curtain of the page's own night. `intro.js` is the first deferred script
  and takes over in the same frame, usually before the first paint. The
  curtain drops by itself, at once (no fade), 0.3 s after its first frame,
  and `intro.js` only takes over while it is still up: if it comes later,
  or never runs, the page is simply there (`html.intro-late` when it came
  late). So a slow load never hides the page more than 0.3 s longer than
  it would without the shot. The shot's clock starts once the page's other
  deferred scripts have run (at most 0.25 s of frame 0), on the frame after.
  It doesn't use GSAP, so it plays (and hands off) even if `gsap.js` fails.
- **Who never sees it:** a URL with a `#hash` (deep links such as `/#demo`,
  `/#cta`, `/#reels`) or `?tokenizer=`; `prefers-reduced-motion`, forced
  colours, Data Saver (`navigator.connection.saveData`) or
  `prefers-reduced-data`; a connection Chrome's Network Information rates
  slow (`effectiveType` 2g/3g, or `rtt` over 150 ms: Chrome's estimate for a
  line it hasn't measured yet reads 100 or 150, so 150 isn't evidence;
  not `downlink`, which a fresh Chrome profile reports as about 1.5 Mbit/s
  on any line; Safari exposes none of it, so there the 0.3 s curtain is the
  guard); a reload or Back/Forward; a second homepage view in
  the same session (`sessionStorage['mercurius-intro']`, set when it
  starts); windows under 320 × 480; a hidden tab; crawler and link-preview
  user agents; no JS. They all get the page exactly as before.
- **Ending it.** "Skip intro" (a real button, the first Tab stop), Escape or
  any other key except Tab and modifiers, a wheel, a scroll past 2 px, a tap
  or click (the tap's click is swallowed, so it never opens what's under
  it), a width change, focus moving on, or the tab going hidden: each
  renders the last frame and tears the overlay down in one task. Focus is
  never trapped; from Skip it moves to the h1. The page under the overlay is
  in the accessibility tree from the first paint, and the overlay is
  `aria-hidden`.
- **Replay.** When motion is allowed, the hero Merc is a button, "Replay
  Merc’s hello": activating it plays the shot again (from the top of the
  page, jumping there under the curtain if needed), and focus returns to
  him.
- **Hooks into the film.** None of the film's ScrollTriggers or Lenis change.
  `motion.js` holds the hero lesson on its first frame while the shot runs
  and fades the hero's foot (pause control, caption) in through
  `window.mercIntro.veil`. The bank card and its ancestors are never touched.
- **Debug and frame capture.** `/?introdebug` forces the shot on (it ignores
  the session flag, hash, reloads and user agent, but still honours reduced
  motion, forced colours and Data Saver) and exposes `window.__mercIntro`:
  `seek(t)` (pause and render exactly at `t`, 0–5 s), `play()`, `pause()`,
  `finish()`, `replay()`, `layout()` (the measured composition), `frames`
  (rAF timestamps while playing) and `clock` (the shot's time on each of
  those frames), `rig` (the pose API) and `last` (why it ended).
  `/?introdebug=hold` builds the overlay and holds at 0 s for stepped
  capture. To see it again as a visitor would, open the homepage
  in a new tab or window (or clear the session flag:
  `sessionStorage.removeItem('mercurius-intro')`, then navigate, not reload).
- **Checks.** With the site served on 8160
  (`cd marketing && python3 -m http.server 8160`):

  ```bash
  node scripts/check-intro.mjs   # or pass another URL; needs Google Chrome
  ```

  It drives headless Chrome over the DevTools protocol, a new tab per
  scenario, and fails (exit 1) unless: a first visit plays the shot and ends
  in the normal page (no overlay or curtain, one Merc, back in `.film-merc`,
  his markup exactly as generated) and a second visit in the session
  doesn't play it; there is one Merc in every frame; Skip (click and
  keyboard), Escape, a wheel, a scroll and a tap end it at once, the tap
  clicking nothing under it; the replay through Merc (click, tap, Enter)
  ends identically, with focus back on him; deep links, reduced motion,
  Save-Data, slow connections, no JS and a blocked `intro.js` give the
  normal page (the curtain gone within 0.5 s of the first paint), an
  `intro.js` that arrives after the curtain has dropped never covers the
  page, Chrome's fresh-profile estimates (100 and 150 ms) still play it, and
  a blocked `gsap.js` still plays and hands off; the clock starts at 0 and a
  150 ms stall in the opening moves it by at most a frame; nothing overflows at 320 to
  1920 px through the shot; the last frame equals a page skipped early
  (pixel diff); and nothing logs a console error (connections the local
  server drops are counted apart: `python3 -m http.server` has a 5-deep
  accept queue). `CHECK_INTRO_OUT=<dir>`
  keeps the screenshots it compares. `check-tokenizer.mjs` also runs its
  loads as a second page view (the shot already seen), then plays the shot
  at 1280 × 900 and 390 × 844, ends it with Escape and re-checks the card.

### The scroll film

The homepage plays like a product launch film as you scroll: the hero phone
plays a real lesson, the deck's line comes back as one statement beat, then
numbered chapters with one sticky phone whose screen changes. Spec, with the
storyboard and every rule: `docs/marketing-home-v2.md`.

- **Three layers.** (1) The static page: without JS, without GSAP, under
  `prefers-reduced-motion`, and on phones under 600px it is a plain page with
  every word visible, every image present, and no tall empty scroll areas.
  The hero phone shows the lesson's last frame. (2) `html.motion`: `motion.js`
  adds the class (600px up, motion allowed) as it runs, and `home.css` then
  sizes the tall sticky tracks: the hero (170vh, 1024px up and 640px tall),
  and the film across `#modes` and `#app` (900px up and 740px tall, where
  the phone's chat text is 12px or more). `motion.js` is deferred, so this
  happens after first paint, below the fold; it then puts a deep-linked
  target (`/#cta`, `/#demo`, `/#reels`) back under the header after each
  ScrollTrigger refresh, until the visitor scrolls or presses a key. (3) GSAP: every
  timeline is gated through `gsap.matchMedia()` (the global reduced-motion
  CSS can't stop inline GSAP styles) and undone by its cleanup, so crossing
  a breakpoint or turning on Reduce Motion lands back on the static page.
  From-states are set in JS, never hidden in CSS.
- **Pinning is CSS `position: sticky`** inside a tall section, with
  ScrollTrigger reading progress (`scrub`). No pin-spacers, no smooth-scroll
  library, no transformed page wrapper: they break the "bank" card's map
  width, "Try it"'s `scrollIntoView` and the sticky header. Never put a
  `transform`, `zoom`, `filter` or `will-change` on the card or anything
  around it; `motion.js` only touches things inside it (the words of step 1,
  the token chips and IDs, the bars, the "bank" dot) and dims the steps
  you're not on, to 88%, which keeps the card's text at 4.5:1 or more
  (`check-tokenizer.mjs` measures it with the dim applied).
- **Generated, not hand-written:** the hero phone's screen and its text
  transcript (`HOME-HERO` markers) and the modes chapter with the film
  phone's chat screen (`HOME-MODES` markers) come from
  `scripts/build-home.mjs`. The hero excerpt is read from the app's
  `LessonReplay.swift` (the recorded Unit 1, Lesson 1 session: reply 1's
  hook, KEY line and quick check, the student's tap, reply 2's first
  paragraph), checked against the recording it was copied from
  (`docs/evals/pacing-demo-capture-lesson1.json`). The modes chapter is
  `docs/marketing-home/modes.json` (Merc's real, unedited replies to one
  question in each mode, from the 2026-11-07 live demo, with provenance)
  plus the app's mode names, blurbs and explainer lines. The script fails if
  a source's shape changes.

  ```bash
  node scripts/build-home.mjs           # regenerate both blocks
  node scripts/build-home.mjs --check   # verify they match their sources
  ```

- **Truth on the phones.** Every word Merc says is a real model reply,
  unedited; every cut is marked `[…]` on screen and in the transcript, and
  the captions say "excerpt", when it was recorded and "recreated for the
  web". The phones are HTML recreations of the app (its Night palette, sizes
  in its points, the system font); each phone is `aria-hidden` as a whole
  and the same words are real text beside it (an `<ol>` with "Merc:" and
  "Student:" prefixes). Merc and the pause button stand clear of the
  screen's words. The modes chapter's large line is each mode's own
  explainer sentence, so the big claim matches the real reply beside it.
- **Motion rules.** Opacity and transform only. The hero lesson runs about
  11 seconds with a real pause/play/replay button (WCAG 2.2.2) and pauses
  while it's off screen. Everything scrubbed reverses on scroll up; the
  scrubbed fades are the only "exits" (`docs/marketing-design.md` 10.1).
  `ScrollTrigger.refresh()` runs after the fonts load. About 19
  ScrollTriggers at desktop sizes, at most 8 per chapter.
- **GSAP is first-party.** `gsap.js` and `scrolltrigger.js` are GSAP 3.15.1's
  minified dist files, byte for byte with their licence banners (GSAP's
  standard "no charge" licence), served from our own domain. It is not an npm
  dependency; `scripts/vendor-gsap.mjs` is the only way it gets in:

  ```bash
  node scripts/vendor-gsap.mjs           # fetch the pinned release, verify, write both files
  node scripts/vendor-gsap.mjs --check   # committed files = the pinned release's dist files
  ```

  `--check` compares the committed files with pinned sha256 values, then
  re-derives those from the release tarball (npm integrity checked), from a
  cache in `$GSAP_TARBALL` or the temp folder, else the registry; offline it
  says it skipped that half. To upgrade: set the version and integrity in
  the script, run it, update the pinned hashes it prints, and bump
  `GSAP_V`/`SCROLLTRIGGER_V` in `build-site-chrome.mjs`.
- **Lenis is first-party too.** `lenis.js` is Lenis 1.3.31's
  `dist/lenis.min.js` with the package's MIT licence prepended as a banner
  (the dist file has none) and its source-map comment dropped (no `.map`
  ships). The same script vendors and checks it (`$LENIS_TARBALL` for an
  offline copy); bump `LENIS_V` with it. `motion.js` creates it only at
  story sizes (1024 × 740 and up, no reduced motion, no Data Saver) on a
  fine pointer: the wheel glides (lerp 0.09) and drives ScrollTrigger from
  GSAP's ticker. Touch, the keyboard, find-in-page and `scrollIntoView`
  ("Try it") stay native, and Lenis follows them. In-page links glide to
  where the browser would put them (Lenis reads html's
  `scroll-padding-top`), then set the hash, so focus and history behave as
  before. At story sizes a width change over 60px reloads the page (unless
  the card has a pick, a reel is playing, a transcript is open or focus is
  in the page) and puts the visitor back at the same point.
- **Why GSAP, and why self-hosted.** The film needs scrubbed, reversible
  timelines tied to scroll position, staggered word reveals and
  breakpoint-aware cleanup. Hand-rolled scroll math would be more code and
  less tested. Self-hosting keeps the "no third-party scripts" rule in
  spirit: nothing loads from another origin, nothing tracks, and the files
  can't change under us.
- **Check:** `check-tokenizer.mjs` runs with the motion layer on (1280×900)
  and still holds the card to every assertion. Screenshots at scroll steps:
  any CDP script that scrolls `index.html` with and without
  `prefers-reduced-motion` (the redesign used 1440×900 and 390×844).

## Reels (homepage `#reels` and `/reels`)

The Instagram Reels ads. The cards between `<!-- REELS:START -->` and
`<!-- REELS:END -->` in `index.html` and between `<!-- ADS:START -->` and
`<!-- ADS:END -->` in `reels.html` are written by `scripts/build-reels.mjs` from
`docs/marketing-reels/ads.json` (one entry per ad, from the founder's Reels
calendar) and `docs/marketing-reels/hero.json` (Ad 1's XP-free cut). Edit the
manifests, not the cards, then:

```bash
node scripts/build-reels.mjs           # rewrite the cards
node scripts/build-reels.mjs --check   # fail if the cards or assets/ads/ drift
```

The manifests stay out of `marketing/` because they carry posting dates,
source file names and internal notes.

- **Which ads:** every ad with a rendered video, under its calendar
  category: ads 1–15, 18–27, 30 and "5-Second AI Test #1" (`n: 0`).
  - Ad 1 appears as its XP-free cut (`hero-4x5.mp4`), with the caption that
    has only its XP/ranks sentence deleted.
  - Ads 3 and 15 show XP in the video, which the app doesn't have
    (`unshipped` records where). Ad 15's caption drops the fragment "and the
    XP is real" (`siteCut`).
  - Ad 30 and the AI Test aren't in the Reels calendar, so their captions
    were drafted for the site from the video (`captionDraft`). Replace them
    with the posting captions when there are some.
  - Ads 16 "The Yes-Man", 17 "Ask It Twice", 28 "Settle It" and 29 "Game
    Day" have no rendered video yet (`video: null`; their boards are in the
    Mercurius Social Ad canvas). To add one: encode the 4:5 export into
    `assets/ads/ad-NN.mp4` with a poster, fill in `video`, `poster`,
    `width`, `height`, `posterWidth`, `posterHeight`, `duration`, a caption
    and the `transcript`, then rerun the script. It stops with the ad's
    number if any of them is missing.
- **Captions:** the Instagram caption as the text alternative, minus the
  hashtags, the "Search 'Mercurius AI' on the App Store" line, and any
  sentence listed in the ad's `siteDrop`: calls to comment, tag, save or
  share, "tell us", and seasonal lines ("New year, new streak.", "How are
  you spending winter break?"). The script checks that each dropped sentence
  appears in the caption exactly once; nothing else is reworded.
- **What's on screen:** every reel's `transcript` is its on-screen text,
  scene by scene (read from the video frames), shown under the caption in a
  "What's on screen" disclosure. The soundtracks are music with no speech,
  so the caption and transcript carry everything the reel says, and each
  card labels the reel "A video version of the text under “What's on
  screen.”" (the play button and the video point at that line with
  `aria-describedby`). That makes the reel a media alternative for text,
  which WCAG 1.2.1–1.2.5 exempt, so no audio description or captions track
  is needed. It holds only while the transcript is complete: keep it in step
  with any re-export, and if a reel ever gets a voice-over, it needs a
  captions track (and the label changes).
- **Behaviour:** each card is a poster, a play button and the caption.
  Nothing loads or plays until the visitor presses play; then `ads.js`
  makes a muted inline `<video controls>`, pauses any other reel, and shows
  "Turn sound on". Reels pause when they scroll out of view. Nothing
  autoplays. On phones and tablets each category is a swipeable strip;
  when keyboard focus enters a card, `ads.js` scrolls the whole card in.
- **Without JS:** each frame holds a native `<video controls preload="none"
  muted>` inside `<noscript>`; a `<noscript>` style in the head hides the
  poster and play button.
- **Loading:** homepage posters load with the page at `fetchpriority="low"`
  (not lazily), so no request fires while a visitor tries the interactive
  above (`check-tokenizer.mjs` fails on any). `/reels` posters are lazy.
- **Check:** `--check` also fails if `assets/ads/` holds a file no card uses,
  so a stray video can't be deployed by accident.

## Daily Debate (`/debate`, Dec 2026)

Daily Debate on the web: one topic a day, five rounds against Mars, a tile
and a one-sentence reason after each round, a score, a debate streak and a
spoiler-free share line. The game is the server's (`docs/daily-debate/API.md`
is the contract, built in PR A); this page only shows what the API says and
never computes the puzzle number, the score or the streak.

- **Files:** `debate.html` (the page; its head, header and footer come from
  `build-site-chrome.mjs` like every page), `debate.js` (everything inside
  `#dd-app`), `debate.css` (every rule scoped to `main.dd`; loaded only here,
  so no other page changes). `/debate` is a `_redirects` clean-URL rewrite. Bump
  `DEBATE_CSS_V` and `DEBATE_JS_V` in `build-site-chrome.mjs` together with the
  `?v=` numbers when either file changes.
- **A normal public page:** canonical `https://trymercurius.com/debate`, in the
  header nav, the phone menu, the footer (`NAV` and `FOOTER` in
  `build-site-chrome.mjs`) and `sitemap.xml`. `tests/marketingDebate.test.js`
  fails if any of them is lost, or if `noindex` comes back.
- **On the homepage:** `section#debate`, after the numbered chapters and before
  the reels: what it is, one button ("Play today's debate"), and a drawn card of
  tiles marked "Example", with Mars's still standing on it (the picture `#cast`
  has already loaded). Static HTML and CSS (`home.css`, `.db-*`): it fetches
  nothing and works without JS; at story sizes `motion.js` gives it the page's
  text grammar and the chapter indicator leaves as it comes up. It isn't right
  under `#demo` because the film's phone comes up from there into `#modes`. What each colour means
  follows the scoring rule in `prompts/daily-debate.md`; change them together.
  **The App Store version doesn't have Daily Debate yet**, so nothing on the site
  may say the app has it: not the homepage section, and not `/debate`'s "Full for
  today" cards, which say to come back tomorrow and hide "Get the app" (their copy
  is the server's: `WEB_FULL_COPY` in `lib/dailyDebate.js`, `web_debate_starts` in
  `lib/quotas.js`). Tests check both. Update them when it ships.
- **Off while the switches are off.** While `GET /api/daily-debate/today` answers
  `enabled: false` (either `DAILY_DEBATE_ENABLED` or
  `DAILY_DEBATE_WEB_ENABLED` off on Railway), or the API has no such route yet
  (404), the page shows "Daily Debate is coming soon" with the `/get` link and
  sends nothing else (no POST). If the API can't be reached it says it couldn't
  load, with Try again and the app link (offline: "You're offline").
- **The web app's gate.** Before any POST a visitor passes
  `web/app.html`'s first-run steps with its words and keys
  (`merc_consent_version`, `merc_age_blocked_at`, `merc_session_id`, the same
  anonymous id format): welcome, age, consent, limits. Under 13 stops at "Mercurius is for
  ages 13 and up" and blocks this browser for 7 days; the age itself is never
  stored or sent. A mid-debate `under13` answer from the API does the same
  (founder decision D9): the server has already deleted that debate's messages
  (API.md §5.3), and the page sets the 7-day block, drops the unsent draft
  (`merc_dd_draft`), empties the box and both threads, and forgets the rounds it
  held. The server also marks that debate: every later round or resend of it,
  from any browser state, gets the same `under13` answer (and the block again),
  so it can't be continued; `/today` shows its tiles with no rounds. The id
  stays, so Delete my data stays reachable.
  The page's own wording, approved by the founder for /debate (2026-12-20),
  replaces the web app's three disclosure lines that don't fit it (tools,
  chats saved in this browser, a sidebar) and its paused line:
  "Your arguments are sent through our server to Anthropic's Claude to score
  them and write Merc's replies. Our server keeps your debate messages for 90
  days, and your side, tiles and score for 400 days." / "There's no account.
  Mercurius uses an anonymous ID stored in this browser to keep your debates
  together. Your device's time zone is sent so a new debate starts at your
  midnight; it isn't stored." / "On a shared computer, choose Delete my data
  at the bottom of this page when you're done." Paused: "You can agree any
  time. Nothing you type is sent until you do." `CONSENT_VERSION` stays 1 on
  the page and the server: no one has agreed on this site before.
  `tests/marketingDebate.test.js` fails if any other gate line drifts from
  `web/app.html`, or the approved lines change. (localStorage is per site, so
  consent given on the Railway-hosted `/app` doesn't carry over to
  trymercurius.com.)
- **Privacy page:** `marketing/privacy.html` has a Daily Debate item under
  "What we collect" and two rows in "How long we keep it", in the founder's
  approved words; the same test checks them.
- **Flow:** topic and teaser, For or Against (locked once started), then five
  rounds: a 400-character box with a live count and "One or two sentences works
  best.", Mars's typing dots while he answers ("Still thinking. Your connection
  might be slow." after 8 s), then the tile (with a shape, not only a colour) and
  the reason; privacy notices and crisis copy are shown verbatim. The result: five
  tiles, the score, "You did well", "Try tomorrow", the debate streak, a countdown
  to the next one (a monotonic clock, then `/today` again), stats and the
  transcript. An earlier unfinished debate offers "Finish #N" first.
- **The look: a face-off.** Two planes and one slanted seam on every screen:
  Mars's dark red on the left or top (`--plane-mars`), the student's blue on the
  right or bottom (`--plane-you`). The red is wine, far from the crisis box's
  orange outline and from the tiles; small words on it are warmed (`--ink-2`,
  `--ink-3`, `--periwinkle` set again on `.dd-them`) and pass AA, over his glow too. They sit side by side from `56.25em` and stack
  below it (in em, so large text gets the stacked layout too; `WIDE` in
  `debate.js` must match). Picking a half fills it blue and Mars hops to the
  other one. In play the board (topic, both sides, five numbered slots) sticks to
  the top, only the current exchange is drawn under it, and older rounds wait as
  closed rows in "Earlier rounds". The sent argument takes the box's place while
  Mars thinks, then becomes that round's tile.
- **Mars is the opponent the page draws and names**, by name only, as in the app
  (founder, 2026-12-24). Merc is still the site's and the app's own character, and
  the server's: the approved consent line ("write Merc's replies"), the privacy
  page and some server strings (`RESTING_COPY`, `FALLBACK_REASON`, the coaching
  fallback, `in_flight`) still say Merc. Those need the founder's or the server's
  change, not this page's. That is why the page's own title over the resting
  message is "Daily Debate is resting".
- **How he is drawn.** One `<img id="dd-mars">` (`assets/brand/cast/mars.svg`) that
  `cast.js` moves on a canvas over it. `placeMars()` puts the pair in the visible
  view's `[data-mars-slot]`, so there is never a second one. Play has two slots and
  `debate.css` shows one: the floor's, beside his bubble, or the board's small head
  on a short phone, above an open keyboard (`is-typing`), at very large text and
  beside a crisis answer. `pose()` names a cue in `cast.js` (`act.mars`): `ready`;
  `cross`, two hops to the side you didn't pick; `speaking`, his opening;
  `listening`, from the first letter you type, his eyes along the line; `working`;
  then the last returned tile and nothing else: `green` (up he jumps, arm out,
  laughing), `yellow` (his shield comes up and he looks over it), `gray` (he leans
  in, hand open, never a frown). `finish` is one cheer for every score. A reaction
  plays once, as its tile lands; a reload or an error only puts him back in its
  pose. Don't tie him to anything else, or add numbers the server doesn't send
  (health, odds, who is ahead).
- **When he holds still.** Under reduced motion each cue is one picture of how it
  ends (`holds`, `Figure.hold()`). `calm`, beside a crisis answer and on the under-13
  and paused screens, is one picture with a quiet face for everyone (the tilt
  levels a mouth drawn at a slant, so he doesn't look doubtful). The still `<img>`
  has a grin, so without the canvas he isn't shown there at all.
- **The debate never depends on him.** `debate.js` loads before `cast.js`: he is the
  still until `marsIn()`, and joins in the pose the page has reached. `tellMars()`
  and `cast.js`'s own `paint()` and frame loop catch anything that fails, and the
  still takes over. `showPlay()` writes the alert first, so the support copy is up
  before Mars is touched. `check-cast.mjs` breaks him three ways to prove it.
- **In the board's small slot** only his head shows, so `headOnly()` drops the hop,
  lean, arm and shield, and gives yellow (looks away, flat mouth) and gray (looks
  down, soft smile) faces of their own.
- **A crisis answer is calm.** `S.calm` is set before the play view is redrawn:
  Mars is `calm`, `.is-calm` turns off every animation and transition, no slot is
  highlighted, his last point moves to a closed row, and the support copy sits
  right under the board, which is not pinned then, so it can't cover the copy. It
  lasts until the next argument is sent or the page is loaded again.
- **Motion** is laid over the finished state, never the way to it: the DOM is
  final first, then `startMotion()` adds `is-entering`, `is-landing` or
  `is-reveal` for a moment. A key or a tap ends it. It doesn't start under reduced
  motion or in a hidden tab, and all of `debate.css`'s animations and transitions
  are inside one `prefers-reduced-motion: no-preference` block. Mars keeps
  moving and the dots pulse only while he is answering; anything else he does is
  over within five seconds, the result's two cues together (`goesOn`). The score's real value is the heading's
  label from the start; the number that counts up is hidden from screen readers.
- **Phones:** while playing on a small screen the site header stops sticking
  (`body.is-playing`), so the board can. After a round, focus goes to the box's
  label on a touch screen, so the keyboard doesn't cover the answer. iOS scrolls a
  tapped box toward the middle and moves the visible part of the page under its
  keyboard, so `settleTurn()` puts the board, his point and the whole box back.
  `restTurn()` is the one place a turn comes to rest; don't add a second scroll.
  Measure in page coordinates there (`visualViewport.pageTop`): with the keyboard
  open, Safari's rects already include the offset. Check changes in a real iOS
  Safari, not only in Chrome's phone sizes.
- **Large text:** `fitRows()` measures the side names and stacks the picker's
  halves and the board (`is-stacked`) when a name outgrows its half. A phone can
  enlarge the words without any media query changing, so em queries aren't enough.
- **CSP:** no `style` attributes, in the page or from the script (custom
  properties go through `element.style.setProperty`).
- **Resume:** a reload picks up today's attempt from the server; the unsent
  argument is kept in `localStorage` (`merc_dd_draft`) per puzzle and round.
  Resends after a timeout, `in_flight`, `busy` or `restarting` are automatic
  and safe (the API returns a finished round as stored).
- **Share:** the exact line from API.md §10.9 (number, tiles, score, streak,
  `https://trymercurius.com/get`; never the topic, the side or anything typed).
  "Share result" uses the system share sheet where there is one, else copies;
  "Copy result" always copies; "Share image" draws a 1080×1350 PNG on a canvas
  (the night ground, a warm glow, Mars cheering, the tiles, the score, the streak,
  `trymercurius.com/get`) and shares it as a file or saves it. Each tap is one
  anonymous `shared` tally; a page load is at most one `viewed` tally, sent
  when the debate itself (picker, play or result) is shown, so only after the
  gate. Before consent the only request is the anonymous `GET /today`.
- **Delete my data:** shown whenever this browser holds an id. Two taps, then
  `DELETE /api/session` (the server admits trymercurius.com for that one call),
  then the id, consent and draft are cleared here, as `web/app.html` does.
- **Safety:** every server string is set with `textContent`; `debate.js` never
  writes HTML from a string (the test fails on `innerHTML` and friends). The
  page's own CSP meta tag allows only this site, Google Fonts and the production
  API (no loopback hosts). No
  cookies (`credentials: 'omit'`), no third-party scripts, no analytics.
- **Local testing (no model spend):** run the API with the mock model (the
  command in API.md §12, a free port, `DAILY_DEBATE_WEB_ENABLED=1`), serve the
  site with `node scripts/serve-debate-local.mjs 8160` (it adds
  `http://localhost:*` and `http://127.0.0.1:*` to the page's CSP on the copy it
  serves; a plain static server would serve the production CSP, which blocks a
  local API) and open
  `http://localhost:8160/debate.html?api=http://localhost:4100`. `?api=` is
  honoured only when the page itself is on `localhost` / `127.0.0.1` and only for a
  local `http://` origin on one of those two hosts; on trymercurius.com the page always talks to the
  production API. The mock's tags (`MOCK_DEBATE_TILE:gray`,
  `MOCK_DEBATE_NOTICE:privacy|under13`, `MOCK_DEBATE_MALFORMED`, a crisis
  sentence) drive every state.
- **To open it:** set `DAILY_DEBATE_ENABLED=1` and `DAILY_DEBATE_WEB_ENABLED=1`
  on Railway (founder only, after the launch checklist in API.md) **before** the
  nav links and the homepage section go live: until then they lead to "Daily
  Debate is coming soon". Nothing else on this site changes. Turning a switch off
  again brings that note back, and the links stay.

## Shared head, header and footer

The `<head>`, site header, footer and trailing `<script>` tags are the same
on every page and are written by `scripts/build-site-chrome.mjs` (each page
keeps its own title, description and canonical URL; overrides are in the
script). Change them there, bump `CSS_V`/`JS_V`/`ADS_V`/`TOKENIZER_V` (`/debate`: `DEBATE_CSS_V`/`DEBATE_JS_V`; the cast: `CAST_V`; and the
homepage's `HOME_CSS_V`/`MOTION_V`/`INTRO_V`/`GSAP_V`/`SCROLLTRIGGER_V`/`LENIS_V`) when a file changes,
then:

```bash
node scripts/build-site-chrome.mjs           # rewrite all twelve pages
node scripts/build-site-chrome.mjs --check   # fail if any page drifts
```

`404.html` is shown at whatever path was mistyped (`/a/b/c` included), so
it has no canonical URL or `og:url`, asks not to be indexed, and uses
root-relative links only.

## Local preview

Any static server works. Two one-liners:

```bash
# Python (built into macOS)
cd marketing && python3 -m http.server 8000

# Or with Node
npx http-server marketing -p 8000
```

Then open `http://localhost:8000`.

## Deploy options

The site is fully static — pick whichever host you already use.

- **Netlify / Vercel / Cloudflare Pages** — drop `marketing/` as the
  publish directory. No build command needed.
- **GitHub Pages** — point it at the `marketing/` folder (or copy
  contents into `docs/`).
- **Existing Express server** — add one line to `server.js`:
  ```js
  app.use('/site', express.static(require('path').join(__dirname, 'marketing')));
  ```
  Reachable at `/site` then. Keep the API path separate from the
  marketing path so a marketing redeploy never touches the chat
  surface.

## Brand tokens

The dark navy world of the Reels ads and the new logo.
`docs/marketing-design.md` is the source (with the board each value comes
from and a contrast table for every text pair); its token block sits at the
top of `styles.css`. The core:

| Token | Hex | Use |
| --- | --- | --- |
| `--night` | `#0A1130` | Page ground |
| `--night-deep` | `#070C22` | Alternate bands, footer |
| `--panel` / `--panel-2` | `#141C45` / `#18214D` | Cards, panels (2px `--line` edge, no shadow) |
| `--ink` / `--ink-body` | `#F5F7FF` / `#E7EBFA` | Headings / body text |
| `--ink-2` / `--ink-3` | `#AEB8E0` / `#8F9BC7` | Secondary text / labels |
| `--accent` | `#3B63F5` | Fills only: primary button, student bubble (white text 4.90:1) |
| `--periwinkle` | `#9DB2FF` | Italic headline accents, icons, focus ring |
| `--link` | `#8FA8FF` | Inline links |

Headlines end on one italic phrase in periwinkle (`<em>` inside an `h1`/`h2`,
or the old `.text-gradient` span). Never use `--accent` as text on navy.

## Typography

- **Display** — Fraunces (variable, optical-size axis) 500–700, roman + italic
- **Body / UI** — Inter 400–700

One Google Fonts request with `display=swap` (about 193 KB of woff2 for the
Latin subset). Keep page text inside that subset (Latin-1 plus general
punctuation): a character such as "ě" makes browsers fetch the latin-ext
files as well.

Until Fraunces arrives, headlines show in Iowan Old Style or Georgia, resized
by the "Fraunces Fallback" faces at the top of `styles.css` so they mostly
wrap on the same lines and the page doesn't jump when Fraunces swaps in. The
sizes were measured against this site's headings
(`docs/marketing-design.md` 3.1). Size headline boxes in `em`, not `ch`: a
`ch` changes width with the font. Body text does the same until Inter
arrives: it shows in Arial, resized by the "Inter Fallback" faces to Inter's
width, so paragraphs keep their line count when Inter swaps in.

## Accessibility

- Skip link at the very top.
- Semantic landmarks (`<header>`, `<main>`, `<footer>`, `<nav>`).
- Heading hierarchy: one `<h1>` (hero), `<h2>` per section, `<h3>`
  inside cards (the "Try it" card's four steps are `<h4>`).
- Mode tabs follow the WAI-ARIA tabs pattern (`script.js`): the
  selected tab is the tablist's only Tab stop (roving tabindex), Left/Right
  move between tabs and wrap, Home/End jump to the first/last, and the
  shown panel is the next Tab stop, its ring drawn on the card's edge.
- All decorative images have `alt=""` + `aria-hidden`. The brand
  mark has the meaningful label on the wrapping link.
- Focus: a 3px periwinkle ring on everything focusable, including inside
  the "Try it" card.
- Merc's opening shot (`docs/merc-intro.md`) is decorative and `aria-hidden`;
  the page under it is in the accessibility tree from the first paint. "Skip
  intro" is a real button and the first Tab stop while it plays; Escape, a
  second Tab, a scroll or a tap end it, and focus is never trapped. It never
  plays under reduced motion, forced colours or Data Saver. When motion is
  allowed, the hero Merc is also a real button, "Replay Merc’s hello".
- `prefers-reduced-motion` turns off Merc's idle motion, every GSAP
  timeline (the homepage film, gated by `gsap.matchMedia()`) and smooth
  scroll, shows the hero phone's last frame, and makes "bank" fade instead
  of travel in the "Try it" interactive. Without it, Merc's idle runs once
  and ends within 5 seconds (WCAG 2.2.2); the hero phone's lesson (about
  11 seconds) has a pause/play/replay button and pauses off screen.
- Homepage phones: each phone is `aria-hidden` as a whole; the same words
  are real text beside them (a transcript list, "Merc:" and "Student:"
  prefixes). The statement beat repeats the hero's deck, so it is
  `aria-hidden` too. Focus moving back into the faded hero copy, or onto
  the phone's pause button, scrolls the film back to its first beat, and a
  focused pause button is never faded. The "bank" card's step 1 sentence is
  split into words for its rise only in an `aria-hidden` copy; screen
  readers get it once, whole.
- The phone menu is a native `<details>` (works without JS); Escape, a click
  outside it, or Tabbing out of it closes it.
- Reels: muted by default, real play buttons named after the reel, the
  caption and a "What's on screen" transcript next to each one, each reel
  labelled as a video version of that text, nothing autoplays. In the
  phone strips, Tab brings the whole card into the strip and keeps the
  focused control clear of the sticky header.
- Decorative rings never cross text: below 1024px the large ring is left out
  and the small one is a corner arc; from 1024px both sit in the margins
  beside the container (page heroes: the top-right corner, clear of the
  headline and lede).
- "Try it" interactive: the openings are a radio group of real buttons
  named by the visible "Start the sentence:" (arrows move and pick, Space
  picks, one Tab stop, at least 44px tall), with the app's hint, marked
  disabled until the script runs; each step's picture is one labelled image (the app's VoiceOver
  lines, from CONTENT.md); the map's label says where "bank" is; a pick is
  announced in a polite live region; "Try it" moves focus to step 4's
  heading.

## Performance

- One HTML, one CSS, one JS file per page (the homepage adds `home.css`,
  `intro.js`, `tokenizer.js`, `ads.js`, `gsap.js`, `scrolltrigger.js`, `lenis.js` and `motion.js`,
  the ads page `ads.js`, all scripts `defer`). The homepage is about 850 KB
  on first load uncompressed (measured Dec 2026, 25 requests at 1280 × 900:
  `index.html` 100 KB, fonts about 193 KB, six reel posters about 222 KB,
  `styles.css` 72 KB + `home.css` 41 KB, GSAP core + ScrollTrigger 118 KB
  (about 46.5 KB gzipped), `tokenizer.js` 25 KB, `motion.js` 24 KB (8 KB
  gzipped), logo and badge SVGs about 48 KB) and loads no video until a
  play button is pressed. The hero phone is HTML and CSS, not an image; the
  six `#app` screenshots (WebP, 30 to 70 KB, 286 KB in all) and the QR load
  lazily, only on scroll.
- Merc's opening shot adds `intro.js` (58 KB, about 20 KB gzipped) and
  grows `index.html` by 5 KB (the rigged Merc and the head gate) and
  `home.css` by 4 KB: about 68 KB uncompressed on a first load, 22 KB
  gzipped. It fetches nothing else (no fonts, images or data), draws its
  stars on one canvas freed at the end, and doesn't use GSAP. When the shot
  will play, the gate preloads `intro.js`, so it shares the line with the
  first paint (+48 ms median on fast 4G, uncompressed); on a connection
  Chrome rates slow the shot is skipped and the page paints as on main, and
  wherever `intro.js` is late the curtain drops 0.3 s after its first frame.
  Measured numbers (LCP, CLS, blocking time, slow connections, smoothness)
  are in `docs/merc-intro.md`, "As built".
- Merc is inline SVG; logos are cacheable SVG files. Every `<img>`
  carries width and height so nothing shifts while it loads.
- No third-party scripts: GSAP and Lenis are vendored and served as first-party files
  (see "Homepage film"). No analytics by default — add a single `<script>`
  tag when you're ready.

## What's intentionally NOT here

These are common marketing-site bloat patterns we left out so the
brand stays premium. Add them only with real content:

- ❌ Fake testimonial blocks. The proof band uses only the App Store's own
  rating and a real App Store review: update both from the listing, never
  invent one.
- ❌ Logos of institutions (no partnerships yet)
- ❌ Pricing table (the app is free)
- ❌ "Trusted by N students" counter (don't fabricate stats)
- ❌ Animation libraries loaded from a CDN, smooth-scroll hijacking (Lenis,
  ScrollSmoother) or pinned page wrappers. The homepage film uses GSAP 3 +
  ScrollTrigger (about 46 KB gzipped, deferred, self-hosted) because
  scrubbed, reversible scroll timelines are its whole point; it was the
  "heavy animation library" this list used to rule out, and was let in on
  purpose (Dec 2026) under the rules in "Homepage film". Other pages stay
  library-free.
- ❌ Cookie banners (no third-party cookies set)

Each can be added cleanly when the content actually exists.

## Homepage proof and claims (Dec 2026)

- The "What you get" numbers are the App Store listing's: Basics 18 lessons in
  5 units, Deep dive 35 in 8, three modes, photo chat, certificates (print or
  PDF), free with no account. Change them with the app.
- No XP, levels or ranks anywhere: the shipped app has none
  (`GamificationFlag.clientEnabled = false`).
- The hero phone and the modes chapter show only real model replies,
  unedited: the recorded Unit 1, Lesson 1 session (excerpt, cuts marked) and
  one question asked in each mode in the 2026-11-07 live demo (Claude
  Sonnet 5.5). The student turns are the recording's own. Change them only by
  re-recording, through `build-home.mjs`'s sources.
- The `#app` screenshots are the shipped app's, with no names on screen; the
  Learning Path's "1" streak chip is the app's own UI, not a claim.
- The QR code encodes `https://trymercurius.com/get` (the `_redirects`
  shortcut), so it never needs regenerating when the store link changes. It
  shows only on wide screens with a mouse (`hover: hover`).
- The "No iPhone?" web-app link was held back (Dec 2026) until the web app is
  on (`WEB_APP_ENABLED=1` on Railway, `/app` returns 200). Add it back to the
  end card then, linking `https://mercurius-chatbot-production.up.railway.app/app`.
