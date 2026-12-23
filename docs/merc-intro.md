# Merc's opening cinematic ("Hey, I'm Merc.")

Production design for the homepage's opening shot. A 5.0-second, full-viewport scene: a shooting star in a layered starfield turns out to be Merc flying at the camera. He loops once in the air, brakes, settles, blinks, tilts his head and waves while "Hey, I’m Merc." and "Let’s figure out AI together." appear. Then he notices the right side of the frame, dips and launches. His trail draws the Mercurius question mark and holds it for a moment. The intro type dissolves, the hero copy comes up, the phone rises, and Merc lands in the spot he already has beside the phone. It is **one continuous shot**: no cut, no flash, and only one Merc.

Status: **built** (2026-12-17) on branch `site/merc-intro`, based on main `a235990`; not deployed. The founder approved the look as built (§9 records the decisions); an engineering pass followed the same day ("As built", "Engineering pass"), with every stepped frame unchanged. Sections 0–10 are the design (revision 2, after a design review); **"As built" just below records where the build differs, how to run and debug it, and what was measured.** The rules in `docs/marketing-site.md` and `docs/marketing-home-v2.md` (both "Rules that do not bend" and "v3 motion") still apply. Where this document seems to conflict with them, they win.

Source note: revision 1 was written from the task's summary because the founder's full brief wasn't at its path yet. Revision 2 is checked against the full brief (scratchpad `merc-intro-brief.md`, 2026-12-17); §0 now follows it.

**What revision 2 changed** (each item is the review's finding, fixed in place below):

| Review item | Fixed in |
|---|---|
| intro.js loaded too late; 1.4 s cutoff from navigation start; hard snap | §4.1 (first deferred script), §5.2 (clock from the gate, 0.3 s fade, 1.2 s failsafe) |
| Sparkle clone measured before motion.js moves `svg.stars`; duplicate id | §2.6, §5.3 (re-read at 3.00 s and 3.70 s; ids renamed) |
| LCP could move if from-states are written before the first paint | §5.6 (no from-state before FCP and 3.70 s) |
| A skipping tap could also click what is under it | §5.4 (one-shot click swallow) |
| Arrival was a scale pop | §2.3 B1/B1″ (log-size curve with matched slope, ≤ 1.2× per frame) |
| Line 2 readable for 0.45 s | §2.3 B5/B7 (END 5.0 s; line 2 dissolves last) |
| The ? never shown whole; drawn over the phone and the copy | §2.2, §2.3 B7′–B8 (Merc 0.25 S0, full ? held ≥ 0.3 s, phone and copy only after) |
| Mobile loop clipped the wings | §2.4 (swept-radius clamp) |
| iPad Pro portrait got the mobile staging | §2.1 (composition chosen from the live layout), §8.1 (iPad sizes) |
| `.is-greeted { animation: none }` broke the hover re-bob | §5.4 |
| Tab ended the intro before Skip could take focus | §5.6 |
| Missing star burst, breathing, feet, torso | §2.3, §2.5, §3 |
| 360° flat spin | §2.3 B2 (a loop in the flight path, orientation lagging the tangent) |
| One-stroke "glow", 140 px warp streaks | §2.2 (stacked strokes, hot head), §2.6 (≤ 36 px streaks) |
| `will-change` on `.mi-merc` | §7.2 (none) |
| Scroll/resize could end the intro on their own | §5.4 (scrollY > 2; width or > 150 px height change) |
| Raw hex for "Merc."; straight apostrophes | §2.7 |
| Two Mercs/two ?s via the header logo | §2.3 B8 (header band stays under its own ground until the trail is gone) |
| GSAP deviation not stated; 16 KB budget unrealistic | §1, §4.1, §9 |

---

## As built (2026-12-17)

### What shipped on the branch

| File | What it is |
|---|---|
| `marketing/intro.js` (new) | The rig API (`MercRig`, §3.3) and the shot: gate re-check, overlay, `render(t)`, `finish()`, replay, debug hook. 58 KB raw, about 20 KB gzipped. No dependencies, no GSAP. |
| `scripts/build-merc-rig.mjs` (new, `--check`) | Writes the jointed Merc into `index.html` (`MERC-RIG` markers) from `assets/brand/merc.svg`. |
| `marketing/index.html` | Only through generators: the rigged Merc (build-merc-rig), the head gate (which also preloads `intro.js` when it covers) and `intro.js` as the first deferred script (build-site-chrome). |
| `marketing/home.css` | "Opening shot" section: curtain and failsafe, overlay layers, Skip and the Merc replay button, `.is-greeted`, print and forced-colours rules. |
| `marketing/motion.js` | The two hooks of §5.5 (lesson hold, foot veil) and the faded-Merc `visibility` rule. No new ScrollTrigger. |
| `scripts/build-site-chrome.mjs` | `INTRO_GATE`, `INTRO_V = '2'`, `HOME_CSS_V` → 5, `MOTION_V` → 4. |
| `scripts/check-tokenizer.mjs` | §8.2: every load runs as a second page view; a first-visit block plays the shot, ends it with Escape and re-checks the card. |
| `scripts/check-intro.mjs` (new) | §8.1, the shot's own check (62 assertions; what it covers and what it doesn't is under "Engineering pass"). |

### Where the build differs from §2–§8

- **Timing, desktop.** The ?'s full hold is 4.15–4.45 s and the trail fades 4.45–4.68 s (designed 4.48–4.72). The phone rises 4.40–4.98 s but only fades in 4.52–4.82 s, so its screen is never seen through a bright trail. Merc is home at 4.92 s; the header band's ground fades 4.72–4.98 s; "Skip intro" fades out 4.60–4.90 s. Mobile: trail fade 4.30–4.50 s, hero copy 4.42 s on (0.33 s each), Merc out of frame and home at 4.60 s, header band 4.50–4.80 s.
- **The launch wake.** The launch (3.48–3.75 s) draws a short tapered streak on the star canvas that leads into the ?'s trail, so the move from the greeting to the hook reads as one gesture.
- **The trail's glow** is six stacked strokes (widths 1, 1.45, 2, 2.7, 3.6, 4.6 × w; opacities 0.95 down to 0.03) plus the hot head, instead of four, so there are no visible bands.
- **Greeting layout.** The greeting block (Merc at S0, a gap, the two lines) is centred at 0.49 H (mobile 0.47 H), and S0 is also capped so the block fits with a `max(24 px, 0.06 H)` margin. The mobile display line is `min(0.93 × h1 size, 0.105 W)`.
- **The greeting is unpainted** (`visibility: hidden` on `.mi-type`) whenever no word shows, so a font swap under the curtain adds no layout shift (it added about 0.006 CLS at 1440 × 900 before this).
- **The ? lookup table** is built before the clock starts (it was built during the hover, from 2.0 s, until the engineering pass), not in the late reads.
- **`scripts/check-intro.mjs` (§8.1)** was built in the engineering pass; it covers most of §8.1, not all of it (below).
- **The curtain and the go/no-go** changed in the engineering pass (§5.2 has a note): the gate also skips slow connections and preloads `intro.js`, the curtain drops at once 0.3 s after its first frame, and `intro.js` takes over only while it is up.
- **Budget.** `intro.js` is 58 KB raw / 20 KB gzipped against §4.1's ≤ 32 KB / ≤ 11 KB.

### Running, replaying, debugging

- **As a visitor:** open `/`. It plays on every visit, reloads and Back included (changed 2026-12-20; it used to play once per tab session). Nothing on the page sets `sessionStorage['mercurius-intro']` any more; the gate still honours it so the check scripts can turn the shot off. Skip with the button, Escape, a scroll, a tap or Tab-Tab. Replay by clicking (or Enter/Space on) the hero Merc, "Replay Merc’s hello".
- **`/?introdebug`** forces it on, ignoring the session flag, hash and user agent (reduced motion, forced colours and Data Saver still win). It exposes `window.__mercIntro`: `duration`, `beats`, `seek(t)`, `play()`, `pause()`, `finish()`, `replay()`, `layout()`, `frames` (rAF timestamps while playing, reset per play) and `clock` (the shot's time on each of those frames), `rig`, `running`, `last` (why it ended); and `window.__mercRig` (the rig constructor).
- **`/?introdebug=hold`** builds the overlay and holds at 0 s: step `seek(t)` and screenshot for exact frames (this is how the previews below were made).

### Checks (the build's final pass, 2026-12-17; the engineering pass's are below)

| Check | Result |
|---|---|
| `build-site-chrome`, `build-home`, `build-tokenizer`, `build-reels`, `build-merc-rig` `--check` | all up to date (exit 0) |
| `vendor-gsap.mjs --check` | gsap.js, scrolltrigger.js, lenis.js match their pins (npm integrity verified) |
| `npm test` | 2098 tests, 2098 pass (one earlier run of four had 1 failure that didn't reproduce) |
| `check-tokenizer.mjs` (local server) | 157 passed, 0 failed (twice: before and after the greeting fix). One run in between had 156/1: "the announcement is cleared once read" (the card's live region, on a load where the shot doesn't play) found the text not yet cleared; it passed on the next run. |

### Measured (the build, before the engineering pass; headless Chrome, cold cache, local static server, no compression)

Desktop is 1440 × 900 @2x with no throttling (5 runs, medians). Mobile is 390 × 844 @3x with touch, an iPhone user agent and 4× CPU throttling, on two networks: "fast 4G" (60 ms RTT, 9 Mbps) and Lighthouse's "slow 4G" (150 ms RTT, 1.6 Mbps), 3 runs each. LCP and CLS are the browser's own entries (CLS without recent input); TBT is the sum of long-task time over 50 ms from FCP to 10 s (desktop) or 20 s (mobile); bytes are every response's transfer size in that window.

| | main `a235990` | branch, shot plays | branch, shot already seen | branch, Escape at ≈1.3 s |
|---|---|---|---|---|
| **Desktop** LCP (element) | 228 ms (`p.hs-line`) | 240 ms (`p.hs-line`) | 220 ms | 216 ms |
| Desktop CLS (median; range) | 0.0119 (0.0119–0.0207) | 0.0117 (0.0080–0.0205) | 0.0089 (0.0080–0.0207) | 0.0117 (0.0001–0.0117) |
| Desktop TBT | 0 ms | 0 ms | 0 ms | 0 ms |
| Desktop bytes | 955,883 | 1,022,477 (+66,594) | 1,022,477 | 1,022,477 |
| **Mobile, fast 4G** LCP | 512 ms (`#hero-headline`) | 512 ms (`#hero-headline`) | 524 ms | 512 ms |
| Mobile fast 4G CLS / TBT | 0 / 0 ms | 0 / 0 ms | 0 / 0 ms | 0 / 0 ms |
| **Mobile, slow 4G** LCP | 1,844 ms | 1,828 ms, **but the shot never plays** (below) | 1,784 ms | — (the key came before FCP, so no LCP entry) |
| Mobile slow 4G CLS / TBT | 0 / 0 ms | 0 / 0 ms | 0 / 0 ms | 0 / 0 ms |

- The desktop CLS is the page's own (statement lines and the hero device moving as STORY sets up and fonts swap, the same sources on main); its run-to-run range is wider than any difference between the columns. Desktop LCP is the statement line, as on main.
- On fast 4G with 4× CPU, `intro.js` took over 0.60–0.79 s after the gate in 11 of 12 runs (shot and Escape runs, before and after the last fix); in one it ran 0.90 s after the gate, just past the window, and the curtain faded with no shot (`html.intro-late`). So the margin is thin: any slower connection loses the shot. Three of the six earlier runs showed one long task (TBT 6, 15 and 16 ms); the six final runs show none.
- **Slow 4G is a real cost.** `intro.js` can only run once the whole 105 KB `index.html` has arrived and parsed, which on slow 4G is about 4.7 s after navigation, far past the 0.9 s window, so the shot never plays (6 of 6 runs). Meanwhile the curtain hides the already-painted page until the CSS failsafe: it starts fading at 2.95–3.00 s and is gone at 3.25–3.30 s, against the h1 visible at about 1.8 s on main. LCP doesn't show this (it ignores occlusion). See open question 9; fixed in the engineering pass.
- Bytes added on a first load: `intro.js` 55.9 KB, `index.html` +5.1 KB, `home.css` +4.4 KB, `motion.js` +0.9 KB (uncompressed). Gzipped (`gzip -9`) the four files grow by about 21 KB.
- No console errors in any run.
- **Smoothness** (real-time `Page.startScreencast`, frame times from `__mercIntro.frames`, `?introdebug` playing). 1440 × 900 @2x, 4 runs: median frame 16.7 ms, p95 16.8 ms; every frame over 34 ms fell in the first 0.2 s of the clock (the black opening, while the page's other scripts and fonts load), from 67 ms up to one 850 ms stall in one run, which ate into the shooting star's start. 390 × 844 @3x: unthrottled p95 16.8 ms, max 50 ms; at a 4× CPU throttle (3 runs) p95 16.8 ms, but one run had a 383 ms and a 150 ms stall at 3.15–3.68 s (the notice, dip and launch). Neither stall showed as a long task, and its cause wasn't found then (see "Engineering pass").
- **End frame and one Merc** in the final captures: after `finish()` there is exactly one `svg.merc-svg`, back in `.film-merc`, no overlay, and no horizontal overflow (scroll width = client width at 1440, 1280 and 390).

### Engineering pass (2026-12-17, evening)

The founder approved the look as built, so this pass changed engineering only: no choreography, timing, pose, size, colour, type or composition. Commits `28695cb`…`28bfcb4` on `site/merc-intro`, plus this documentation.

**What changed**

1. **Slow loads never hold the page behind the curtain.** The gate skips the shot on a connection Chrome's Network Information rates slower than a good 4G (`effectiveType` 2g/3g, or `rtt` over 150 ms; the "fast 4G" profile below reads 50). Not 150 itself: before Chrome has measured a line it reports its default estimate, with noise, rounded to 50 ms, which reads 100 or 150 (16, 3 and 1 of 20 fresh desktop profiles read 100, 150 and 50 against a zero-latency local server). The pass first cut at 120 ms; the review found that dropped the shot for those visitors (desktop, no throttling: 1 of 4 runs played, against 4 of 4 at `4966c9b`), so it moved to 150. Lighthouse's slow 4G (150) therefore plays, as on Safari. It doesn't use `downlink`: a fresh Chrome profile reports about 1.5 Mbit/s whatever the line, which skipped the shot on every first visit until check-tokenizer caught it. When the gate covers, it also preloads `intro.js`, so `intro.js` is there when the document finishes parsing instead of queueing behind the page's images; on fast 4G the shot now starts with the first paint. The curtain drops by itself, at once (no fade), 0.3 s after its first frame (it was a 1.2 s failsafe plus a 0.3 s fade), `html.intro-late` has no curtain, and `intro.js` takes over only while the curtain is still up (it reads `body::after`'s computed style) instead of within 0.9 s of the gate. Safari exposes no connection hints, so there the 0.3 s curtain is the only guard.
2. **No start-up stalls in the clock.** Traced with CDP (`devtools.timeline`, `gpu`, `viz` and more): at 4× CPU, `intro.js`'s own evaluation takes 50–150 ms (mostly the page's first forced style and layout, which the page pays anyway), the first frame 45–105 ms, then `motion.js` and the libraries about 100 ms, all landing in the clock's first frames; and the first rAF timestamp predates `intro.js`'s set-up, so the clock started with a jump. In the build's traces the ? lookup table cost a 42–47 ms frame at 2.0 s (161 `getPointAtLength` calls). Now, before the clock starts: the lookup table is built; `render()` runs once per beat to compile its paths, then frame 0 is rendered again in the same task, so none of it is painted (the burst's hidden transforms are taken off too); frame 0 holds until `DOMContentLoaded` (at most 250 ms); and the clock starts on the frame after. A later stall in the dark opening (clock under 0.3 s, before the shooting star) moves the clock by at most one frame. The 383 ms + 150 ms stall at 3.15–3.68 s on a throttled phone didn't reproduce in more than 20 throttled runs (with and without a screencast and network throttling); traces after the change show no main-thread task over 40 ms after the clock's first 0.4 s. One trace in five on fast 4G had a 137 ms GPU-process raster flush (Dawn) near the start: headless Chrome's GPU stack, not the page.
3. **`scripts/check-intro.mjs`** (below).
4. **Versions:** `INTRO_V` 1 → 2 and `HOME_CSS_V` 4 → 5 in `build-site-chrome.mjs` (the gate's preload URL follows `INTRO_V`).
5. **Size:** the only dead code was the hover-time lookup-table build (now done before the clock), removed. `intro.js` is 58,383 bytes, 19,900 gzipped (`gzip -9`), up from 55,999 / 18,971 at `4966c9b`, for the new start-up logic and its comments. There were no duplicated tables; `POSES` keeps two poses the shot doesn't use (`blink`, `waveOut`) because the documented rig API exposes them.

**Frames.** Stepped frames (`?introdebug=hold`, `seek(t)` every 0.1 s from 0 to 5.0, then `finish()`), 52 per size, at 1440 × 900 @2x, 1280 × 800 @2x and 390 × 844 @3x (touch, iPhone user agent), before (`4966c9b`, captured from a clean worktree; two captures were identical) and after: **every frame is pixel-identical** at all three sizes (max channel delta 0, mean 0). One intermediate version (the `render()` warm-up without taking the burst's transforms off) changed 7 frames between 0.3 and 0.9 s by up to 74 levels on a few dozen pixels; it was fixed before it was committed.

**Slow connections** (390 × 844 @3x, touch, iPhone UA, 4× CPU, cold cache, uncompressed local server; "headline visible" is the first frame in which `#hero-headline` is unoccluded and opaque; times from navigation, medians):

| | main `a235990` | `4966c9b` | this pass |
|---|---|---|---|
| Fast 4G (60 ms, 9 Mbit/s): the shot plays | — | 11 of 12 (the build's runs) | **8 of 8** (and 4 of 4 with no connection hints, as in Safari) |
| Fast 4G: first paint | 500 ms | about 520 ms | 548 ms (the preloaded `intro.js` shares the line) |
| Fast 4G: take-over after the curtain's first frame | — | 160–490 ms (limit: 0.9 s from the gate) | 0–180 ms (limit: 300 ms) |
| Slow 4G (150 ms, 1.6 Mbit/s): headline visible | 1,674 ms (FCP 1,780) | 3,240 ms: no shot, curtain until the failsafe | the shot plays: first paint 2,168 ms, headline after the shot at 7.43 s (with the 120 ms cutoff: 1,650 ms, no shot; see 1.) |
| Slow 4G with no connection hints (as in Safari) | — | 3,240 ms (as above) | the shot plays: first paint 2,124 ms (+344 ms on main), headline after the shot at 7.39 s |

- When `intro.js` comes late anyway (measured with the preload taken out, slow 4G, no hints), the headline shows about 0.3 s after FCP (+297 to +313 ms), against +1.48 to +1.50 s at `4966c9b`. check-intro holds it under 0.5 s after the first paint with `intro.js` blocked.
- The preload fetches nothing new; it only moves `intro.js` earlier. Its cost is first paint, on visits where the shot will play: +48 ms median on fast 4G, +344 ms on slow 4G with no hints, both uncompressed (Netlify serves `intro.js` gzipped, about 20 KB instead of 58 KB, so the real cost should be about a third).

**Smoothness** (real time, `?introdebug`, cold cache, no tracing or screencast, 5 runs each; "clock step" is the largest jump of the shot's time between two painted frames, the skip a visitor would see):

| | `4966c9b`: worst gap / runs with a gap over 34 ms / clock step | this pass |
|---|---|---|
| 1440 × 900 @2x | 50 ms / 1 of 5 / 50 ms | 17 ms / 0 of 5 / 17 ms |
| 390 × 844 @3x, 4× CPU | 133 ms / 3 of 5 / 133 ms | 50 ms / 1 of 5 / **17 ms** (absorbed in the opening) |
| 390 × 844 @3x, 4× CPU, fast 4G | 67 ms / 1 of 5 / 67 ms | 33 ms / 0 of 5 / 33 ms |

p95 frame time is 16.7–16.8 ms everywhere. On fast 4G the clock now starts 0.84–0.87 s after navigation (0.76–0.87 s at `4966c9b`), so the hold doesn't start the shot later than before.

**`scripts/check-intro.mjs`** (62 assertions, about 85 s; `node scripts/check-intro.mjs [url]`, default `http://127.0.0.1:8160/index.html`; `CHECK_INTRO_OUT=<dir>` keeps the screenshots it compares). One headless Chrome, a new tab per scenario, so each is a first visit in a fresh session; `navigator.connection` is set per scenario so the gate is deterministic. It covers §8.1 items 2 (the end frame: played against skipped early, pixel diff, and the swap at `END`), 3 (one Merc, every 1/60 s), most of 4 (Skip by click and by keyboard, Escape, a wheel, a scroll, a tap with its click swallowed and a later tap not; a scroll event at 0 and a toolbar resize don't end it), a second visit and a reload playing it again, most of 5 (`#demo`, `#reels`, `#cta`, `?tokenizer=`, reduced motion also with `?introdebug`, forced colours, Save-Data, no JS, slow connections, and Chrome's fresh-profile estimates of 100 and 150 ms still playing), 6 (`intro.js` and `gsap.js` blocked, and `intro.js` 0.8 s late: it never covers the page once the curtain has dropped), the clock (it starts at 0, and a 150 ms stall injected in the opening moves it by at most a frame), 9 (no overflow at 320, 390, 768, 1024, 1280, 1440 and 1920 through the shot), the replay through Merc (click, tap, Enter; it ends identically, focus back on him), §3.4's markup at rest, and no console errors. Not covered yet (manual or throwaway scripts): Back/Forward, the resize and `visibilitychange` skips, Escape at several times, an exception injected into `render()`, §3.4's pixel diffs at DPR 2 and 4, CLS and LCP (item 8; check-tokenizer measures the shot's CLS), the AX tree (10), smoothness (11), the arrival curve (12), the sparkle handoff (13), mobile clipping (14), sharpness (16), and `prefers-reduced-data` (Chrome can't emulate it without a flag). "Equal" in its pixel comparisons allows 1–2 levels on at most 0.01% of the frame: the hero's pause control is its own composited layer, and after the shot has faded it in, its raster differs from a skipped page's by up to 2 levels on 46 pixels at 1440 × 900 (the same at `4966c9b`). Both pages wait 2 s after the end, for the web fonts and the film's re-measure, before they are compared.

**Checks (engineering pass, final):**

| Check | Result |
|---|---|
| `build-site-chrome`, `build-home`, `build-tokenizer`, `build-reels`, `build-merc-rig` `--check` | all up to date (exit 0) |
| `vendor-gsap.mjs --check` | gsap.js, scrolltrigger.js, lenis.js match their pins (npm integrity verified) |
| `npm test` | 2098 tests, 2098 pass |
| `check-tokenizer.mjs` | 157 passed, 0 failed (it caught the `downlink` rule first: 155/2, its first-visit block found no shot) |
| `check-intro.mjs` | 59 passed, 0 failed (the 56-assertion version passed 3 runs in a row); 62 of 62 after the review |

**Still open (engineering).** Safari on a slow line gets the shot, with a later first paint (the table's last row): it has no connection hints, so the gate can't tell a slow line from a fast one before the first paint. The `rtt` threshold (over 150 ms) sits just above the 100–150 ms Chrome reports for a line it hasn't measured (every fresh profile sampled read 150 or less); Chrome's estimate on real phones wasn't measured, and skipping Lighthouse's slow 4G would mean skipping some fresh-profile visitors on fast lines too. Everything above is headless Chrome on a Mac; no real iPhone or Android was used.

### Previews

Real-speed previews of the whole sequence (60 fps stepped frames from `seek(t)`, then the real `finish()` and 1.5 s of the live page from a screencast), with a contact sheet per size (0.0–5.0 s every 0.5 s, plus the live page): `~/Desktop/Merc Intro Preview/` (`merc-intro-1440x900.mp4`, `merc-intro-390x844.mp4`, `merc-intro-1280x800.mp4` and the matching `contact-*.png`). Made with a small Swift AVFoundation writer (no ffmpeg on this Mac).

---

## 0. The brief, as received

The founder's brief (2026-12-17), in short:

- **Length and shape.** A 4–5 s full-viewport opening shot, in four scenes: the arrival (0–0.8 s), meet Merc (0.8–2.0), the introduction (2.0–3.5), the transition (3.5–5.0). "Approximately": this design keeps the order and lands within ±0.3 s of each scene boundary.
- **Arrival.** The deep navy ground, a subtle field of stars in several depths. A small bright violet shooting star in the distance accelerates toward the viewer with a blue-and-purple trail; the stars respond subtly. Anticipation through scale, perspective and motion.
- **Meet Merc.** The star is Merc flying at the camera. He grows fast in apparent size; wings animate independently; arms, legs, head and body have secondary motion. A playful aerial turn, then he settles in the centre with momentum, anticipation, deceleration and follow-through. A subtle radial glow behind him, and a restrained burst of four-pointed stars when he arrives. **He is large: 40–50% of the viewport height.**
- **Introduction.** He floats, looks at the visitor, blinks, tilts his head and waves; the wings respond. "Hey, I'm Merc." in Fraunces with "Merc" in the signature italic lavender treatment, then "Let’s figure out AI together." in Inter, timed to his gestures.
- **Transition (the most important part).** He notices something to the right, dips (anticipation), launches on a graceful curve whose glowing trail briefly draws a question mark (the logo). The intro type dissolves, the homepage headline and download buttons emerge, the existing iPhone rises into place, and Merc decelerates and settles into his existing spot beside the phone. Stars and light become the normal homepage. One continuous shot: no cut, flash, abrupt repositioning, duplicate mascot or loading-screen feel.
- **Character.** Preserve Merc's exact design. Articulate him: eyes and blinks, head turn and tilt, each wing, upper arms and forearms, hands and the wave, legs and feet, torso rotation, breathing, clothing follow-through, hovering. Real joint pivots; anticipation, overlap, follow-through, easing, expressive poses. Not "translate, rotate and scale the whole mascot as one flat image".
- **Look.** Navy, blue, purple, lavender and white. Atmospheric light, depth, custom star particles, elegant trails. No generic particles, neon, lens flares, sounds, cheap bounces, spinners, clutter, stock assets or extra text.
- **Tech.** The existing GSAP infrastructure (MotionPathPlugin to consider), SVG articulation or canvas, 60 fps, mobile Safari, no needless dependencies, no layout shift, no artificial delay, the scroll film untouched. The last frame equals the homepage's first frame.
- **UX.** Originally once per browser session on the first homepage visit (since 2026-12-20: every visit); a discreet "Skip intro"; scroll, tap or Escape finish it; never trap; no replay on return; replay by interacting with Merc; skipped for deep links, reduced motion and data saving; muted; the site works if it fails.
- **Mobile.** A separately composed vertical version, Merc still large.
- **Testing.** Record it; inspect frames every 0.5 s from 0 to 5 s, desktop and mobile; iterate; provide recordings. Do not deploy without the founder's approval.

## 1. Principles

1. **The intro is a layer, not a page state.** It lives in one fixed overlay plus a few reversible inline styles. The page underneath is the normal page, laid out, painted and in the accessibility tree from the first paint. When the intro ends (normally or by skipping), the overlay is removed and every inline style it wrote is restored from a ledger. The result is the same DOM, at the same pixels, as a visit with no intro (§5.4).
2. **One Merc, really one.** The hero's own `svg.merc-svg` element (inside `.film-merc[data-hero-merc]`) is moved into the overlay at the start and back into its slot at the end. There is never a copy. While he is away the slot is empty. That SVG is the rig (§3): the joints are already in the page's markup, at rest, so nothing is built or torn down at runtime.
3. **Time-based and pure, like the v3 scenes.** The whole intro is one function, `render(t)`, of one clock `t ∈ [0, END]` (END = 5.00 s on desktop and mobile). Nothing depends on a previous frame. That makes the following trivial and exact:
   - skip = `render(END)` + teardown;
   - debug seek = `render(t)`;
   - a frame-perfect test = seek and screenshot.
   This mirrors `motion.js`'s scene kit (`beat()`, `smooth()`, the `put()` write cache), applied to a time clock instead of a scroll clock.
4. **Compositor-friendly by default.** Animate transform and opacity. A few things repaint each frame on purpose, and are budgeted in §7:
   - Merc's SVG joints;
   - the star canvas;
   - the trail's `stroke-dashoffset`.
   No `filter`, blur, `box-shadow`, `backdrop-filter` or `mix-blend-mode`.
5. **No new dependency, and a stated deviation from the brief.** The brief says to use the existing GSAP infrastructure. The intro deliberately doesn't: it must start before `gsap.js` (73 KB) and `scrolltrigger.js` (45 KB) have downloaded (§5.2), and it must still play and hand off if they fail. So it runs on `requestAnimationFrame` with its own clock, eases and springs, in the same pure-function style as `motion.js`'s scenes. The question-mark path is sampled by hand from the logo's SVG path (a lookup table built once with `getPointAtLength`). MotionPathPlugin is not needed, and `scripts/vendor-gsap.mjs` doesn't change. This is open question 1 (§9).

---

## 2. Storyboards

### 2.1 Shared conventions

- **Viewport.** `W × H` is the viewport size (`innerWidth × innerHeight`) when the intro starts. The overlay covers it all, including the sticky header (94 px). The header band has its own ground, which fades last (B8‴).
- **Merc's size.** `S0` is Merc's height at his introduction (the hover beat):
  - desktop composition: `S0 = min(0.45 H, 0.55 W)`;
  - mobile composition: `S0 = min(0.45 H, 1.0 W)`.
  - His width is `0.8 × height` (240 × 300 art).
  - His largest size, `SMAX = 1.17 S0`, comes for a moment on arrival (the overshoot), settling to `1.15 S0`.
- **Merc's box.** In the overlay, Merc sits in `div.mi-merc`, laid out at `0.8 SMAX × SMAX` CSS px. Every flight scale is ≤ 1, so the SVG is never upscaled (§7.2). Positions below are the centre of his root joint, art point (120, 170): the middle of the toga.
- **Apparent size is driven directly**, on a log scale (`ln s`), not through a perspective depth: perspective `1/z` growth explodes in its last frames. Wherever this document gives a size curve, the rule is: no two consecutive 60 fps frames differ in size by more than **1.2×**, and the rate of change is continuous (no stop dead at a peak).
- **Camera.** A virtual 2D camera with three star depths: far `d = 0.15`, mid `d = 0.45`, near `d = 1`.
  - A *dolly* scales each layer about the vanishing point `VP` by `1 + 0.35·d·k`.
  - A *pan* moves each layer by `−p·d`.
- **Measured geometry.** `P` (the phone) and `M` (the Merc slot) are the hero phone's and the Merc slot's rects **as the page lays them out at scroll 0**, read live (§5.3).

Reference values at scroll 0 (measured 2026-12-17 on main `a235990`):

| Viewport | Layout | Header | h1 (x, y, w, h) | Phone P | Merc slot M | Badge |
|---|---|---|---|---|---|---|
| 1440×900 | STORY | 94 | 152, 318, 620, 150 (72 px) | 946, 113, 327, 691 | 842, 646, 131, 164 | 152, 649 |
| 1280×800 | STORY | 94 | 72, 269, 620, 150 (72 px) | 890, 113, 280, 591 | 800, 569, 112, 140 | 72, 598 |
| 1920×1080 | STORY | 94 | 392, 406, 610, 150 | 1158, 157, 370, 781 | 1040, 761, 148, 185 | 392, 741 |
| 1024×768 | STORY | 94 | 32, 238, 474, 149 | 681, 113, 265, 559 | 597, 544, 106, 132 | 32, 597 |
| 1440×700 | v2 hero film | 94 | 152, 218, 620, 150 | 994, 114, 233, 491 | 919, 492, 93, 116 | 152, 549 |
| 768×1024 | motion (no film) | 94 | 24, 183, 620, 125 | 264, 608, 320, 676 | 161, 1128, 128, 160 (below fold) | 24, 475 |
| 390×844 @3x | static | 94 | 16, 183, 358, 90 (43 px) | 104, 698, 250, 527 | 17, 1093, 109, 136 (below fold) | 16, 480 |

**Which composition runs** is decided from the live layout at the start, not from orientation:
- **Desktop composition** when the hero is two-column (the phone's left edge is right of the copy's right edge: `P.left ≥ copy.right`) **and** the Merc slot is fully in the viewport at scroll 0 (`M.bottom ≤ H`). This covers every STORY and v2-film size, the 1024×1366 iPad Pro in portrait and the 1180×820 iPad Air in landscape.
- **Mobile composition** otherwise: phones, 768×1024 and 820×1180 tablets in portrait (one column, slot below the fold).
- **No intro at all:** `W < 320`, or `H < 480` (landscape phones).

### 2.2 The question mark: derived from the logo

The trail is the mark's own path, from `marketing/assets/brand/mercurius-mark.svg`:

```
M75.96 230.15 A132 132 0 1 1 293.34 278.34 C262.54 309.14 200 308 200 348
stroke-width 28, linecap round, gradient mmark-rg (#1FA2FF → #4E5CF6 → #B14CF2, from bottom-left to top-right)
dot: the 4-point sparkle at (200, 418), scale 1.7 (radius 34), gradient mmark-gs (#D9CCFF → #9B6BFF)
```

**The shape, worked out:**
- The bowl is a circle with centre `(200, 185)` and `r = 132`.
- It starts at 160° (the hook's tail, lower left) and runs **clockwise** through 245° to 45° (lower right) at `(293.34, 278.34)`.
- A cubic then curls the stem in to `(200, 348)`.
- The dot's centre is 233 units below the bowl's centre.

**Placing it on screen.** Map with `Q(p) = C + k·(p − (200, 185))`. The ? is drawn in **empty sky**: on desktop over the space the phone will occupy, while the phone is still hidden (it only rises as the trail fades); on mobile in the upper middle, while the hero copy is still hidden (it only emerges as the trail fades).

| | Desktop | Mobile |
|---|---|---|
| `r` | `0.5·P.w` (the bowl is as wide as the phone) | `0.30·W` |
| `k` | `r / 132` | `r / 132` |
| `C` | `(P.cx − 0.18·P.w, P.top + 0.36·P.h)` | `(0.5·W, 0.34·H)` |

| Point (mark units) | 1440×900 (k 1.239) | 1280×800 (k 1.061) | 390×844 (k 0.886) |
|---|---|---|---|
| Bowl centre C (200, 185) | 1050.6, 361.8 | 979.6, 325.8 | 195.0, 287.0 |
| Hook tail (75.96, 230.15): Merc enters here | 897.0, 417.7 | 848.0, 373.6 | 85.1, 327.0 |
| Top of bowl (200, 53) | 1050.6, 198.3 | 979.6, 185.8 | 195.0, 170.0 |
| Arc end (293.34, 278.34) | 1166.2, 477.4 | 1078.6, 424.8 | 277.7, 369.7 |
| Stem end (200, 348) | 1050.6, 563.7 | 979.6, 498.6 | 195.0, 431.4 |
| Dot (200, 418), radius 34k | 1050.6, 650.4 (r 42) | 979.6, 572.9 (r 36) | 195.0, 493.4 (r 30) |
| Merc's slot centre (landing) | 907.5, 728.0 | 856.0, 639.0 | 71.5, 1161 (below the fold) |

**Merc stays small while drawing it.** He flies the ? at `0.25 S0` (101 px tall at 1440×900, 95 px at 390×844) against a bowl 327 px (234 px) across, so his body never hides more than a short stretch of the line, and that stretch is behind him (already drawn) for only ~0.1 s.

**Stroke: a soft light trail, no filter.**
- Core width `w = 0.45 × 28k` (15.6 px at 1440). Four stacked copies of the same path, all with the logo's `rg` gradient (`gradientUnits="userSpaceOnUse"` over the bowl's box) and round caps:
  | Layer | Width | Opacity |
  |---|---|---|
  | core | 1.0 w | 0.95 |
  | inner glow | 1.8 w | 0.35 |
  | glow | 3.0 w | 0.14 |
  | halo | 4.5 w | 0.05 |
- **The hot head.** While he draws, a fifth path with a short dash (`0.10 L`, where `L` is the path length) rides the leading end in white → `--sparkle`, at 1.3 w. It fades over 0.15 s when he leaves the stem. The finished ? is then the uniform logo stroke: a taper on the tail is not used, because the whole point is to show the mark whole.
- All five reveal by `stroke-dashoffset`, with the leading end exactly at Merc's root, so it reads as his wake. The stacked strokes are drawn only while the trail is visible (3.60–4.72 s) and removed after.

**How it plays.**
- He completes the stem, passes through the dot point, and the dot (the logo's sparkle) blooms behind him.
- **The complete ?, dot included, is held at full opacity for at least 0.30 s after he leaves the stem** (desktop 4.15–4.48 s, mobile 4.00–4.30 s), then fades.
- The phone (desktop) or the hero copy (mobile) only starts to appear while the trail fades, so the glow is never behind text or the phone's screen at more than 40% opacity.

### 2.3 Master timeline: desktop (1440×900, 1280×800; END = 5.00 s)

Times are seconds on the intro clock. Eases:
- `out` = `cubic-bezier(.22,1,.36,1)`, the site's text-grammar ease;
- `io` = smoothstep;
- `back` = back-out(1.6);
- `spring` = a damped spring (ζ 0.55, settling within the window).

"Lag N ms" means a joint follows its driver's curve delayed by N ms (overlap and follow-through, §2.5).

| # | t (s) | Beat | Camera, stars, light | Merc (pose keys in §2.5) | Type and page |
|---|---|---|---|---|---|
| B0 | 0.00–0.40 | **Open.** The CSS curtain (§5.2) becomes the overlay's ground (same `--night`, so nothing changes visibly). | Stars fade in by depth: far 0–0.30, mid 0.10–0.35, near 0.15–0.40. Slow forward drift: dolly `k` 0 → 0.04. | Not visible. | The page is untouched: no from-state is written yet (§5.6). "Skip intro" at 0.7 opacity from t = 0. |
| B1 | 0.30–0.86 | **Shooting star: the approach.** A 3 px white core with a tapered streak (90 px at the start) appears at `O = (0.88W, 0.10H)` and curves (quadratic, control `(0.80W, 0.38H)`) to `G = (0.5W, 0.40H)`. | Dolly speeds up: `k` 0.04 → 0.45 (power2.in). Near stars only stretch into short radial streaks from `VP = G`: length `min(36, 0.25·speed·d)` px, alpha ≤ 0.5. | Size: `ln s` from `ln 0.02 S0` to `ln 0.40 S0`, power2.in (≈ 0.09 S0 at 0.70, 0.22 S0 at 0.80; per-frame ratio ≤ 1.2). Pose **P0 Star** → **P1 Incoming**. Opacity 0 until 0.66. | — |
| B1′ | 0.66–0.90 | **Resolve.** The star turns out to be Merc. | Merc's glow halo (`--glow-merc`, which follows him) comes up 0 → 0.9. | Core opacity 1 → 0 while Merc's 0 → 1, at the same point. At 0.70 he is about 36 px tall; by 0.80, 88 px, so his silhouette reads as it appears. The streak becomes his fading wake. | — |
| B1″ | 0.86–1.10 | **Arrival** at the camera. | Dolly holds, streaks shorten to 0 by 1.00. **Star burst** 1.00–1.40: 6 four-point sparkles (the hero's `hero-spark` shape, `--sparkle` fill, 6–14 px), staggered 20 ms, each scaling 0 → 1 → 0, turning 0 → 45° and drifting 30–60 px radially from his root. | Size: a cubic Hermite in `ln s` from 0.40 S0 (entry slope equal to B1's exit slope, ≈ 10.7/s) to **1.17 S0 at 1.02** (slope 0), then `spring` to 1.15 S0 by 1.10. Max per-frame ratio 1.19. Banked −14°. Wings beat fast (7 Hz ±22°), then flare to brake at 1.00. Arms out, legs splayed, feet pointed. **P1** | — |
| B2 | 1.10–1.62 | **Aerial turn: a loop.** | Dolly eases back 0.45 → 0.20. Glow 0.9 → 0.6. | His root travels one vertical loop (radius 0.05H, centre `G − (0, 0.05H)`), entering at the bottom heading right, `io` over the window. His body orientation follows the path's tangent **with a 60 ms lag** (so it rotates through 360° because the path does, never ahead of it). The head leads into the turn by 50 ms; wings sweep back (lag 70 ms); arms and legs trail (lag 40–60 ms); feet pointed; the drape trails. Size 1.15 → 0.86 S0 at the top of the loop → 1.0 S0 at its exit. At the loop's two sides, `sx` 0.9 (a hint of depth as he banks). **P2 Loop** | — |
| B2′ | 1.62–1.85 | **Brake and settle.** | — | Root bank → 0° on `spring` (overshoot +4° at 1.72). Size → 1.00 S0. Wings flare (+30°), then settle. Legs swing forward and back (hips `spring`, lag 60 ms); feet flex +8° → 0; torso lean lags the root by 60 ms; drape follows through −3° → 0 (lag 80 ms). **P3 Brake** → **P4 Hover**. | — |
| B3 | 1.85–2.05 | **Hover and blink.** | Stars at rest; dolly 0.20. | Bob ±0.006H at 1.6 Hz until 3.20 (legs and feet lag the bob by 80 ms, ±2°). Breathing from here to 3.36: torso `sy` 1 → 1.015 about the hips at 0.8 Hz. Idle flap ±6° at 2.4 Hz. **Blink** 1.88–2.04: close 1.88–1.94, hold to 1.97, open by 2.04. Eyes on the camera. **P4** | — |
| B4 | 2.05–2.35 | **Head tilt and line 1.** | — | Head 0° → −9° (`back`, 2.05–2.25); torso −3° (lag 60 ms). Mouth opens a little on "Hey" (2.06–2.22). **P5 Tilt** | "Hey," 2.08, "I’m" 2.15, "*Merc.*" 2.24 (lands on the tilt's peak). Each word rises 24 px and fades in over 0.45 s (`out`). |
| B5 | 2.25–3.15 | **Wave and line 2.** | Merc's sparkle twinkles, 2.40–2.80. | Anticipation: shoulder +8° (2.25–2.31). Upper arm → −140° (`back`, 2.31–2.48), elbow −30° ± 22° at 3 Hz (2.48–2.95, two waves), the right wing lifts +6° with the raise. Arm comes down −140° → 0° (2.95–3.15), elbow overshoots +6° and settles. Head −9° → −3°. **P6 Wave** | "Let’s figure out AI together." word by word from 2.36 (40 ms apart, each 0.38 s; done 2.90). |
| B6 | 3.20–3.36 | **Notice.** | — | Eyes slide +3 units right first (3.20–3.26); head −3° → +7° (3.22–3.34); torso +3° (lag 60 ms); root leans +6°. The bob eases out. Wings perk +8° for one beat. **P7 Notice** | — |
| B6′ | 3.36–3.48 | **Dip** (the wind-up). | — | Root drops 0.035H. Squash to sx 1.06 / sy 0.90 about the soles. Wings raised and folded, arms tucked, feet flexed. **P8 Dip** | Line 1 starts to dissolve at 3.48. |
| B7 | 3.48–3.60 | **Launch.** | Pan starts: `p` 0 → 0.03W to the left, against his flight. | Stretch to sx 0.95 / sy 1.10, then back to 1. He accelerates along a cubic from `G` to the **hook tail**, flying *away* from camera: size 1.0 → 0.25 S0 (`ln s` linear, ratio 1.12 per frame). Bank toward the tangent. **P9 Launch** | Words rise 16 px and fade over 0.28 s, 30 ms apart: line 1 from 3.48, **line 2 last, from 3.62**; gone by 3.98. Line 2 is fully set 2.90–3.62 and readable from about 2.55. |
| B7′ | 3.60–4.15 | **The question mark.** | Pan holds. Near and mid stars fade 1 → 0 (3.60–4.05). The far layer cross-fades into the page's own sparkles (§2.6). | Rides the ? lookup table by arc length, `u` 0 → 1 (`sine.inOut`). Bank = clamp(turn rate × 0.09, ±28°). Flap 8 Hz ±20°. Size 0.25 S0. **P10 Flight** | Trail drawn behind him (§2.2). At 3.70 (under the opaque ground, after FCP) the copy's and phone's from-states are written (§5.6). |
| B8 | 3.75–4.25 | **The world comes in.** | Ground (below the header band) opacity 1 → 0. Under it the page is already there: rings, stars, glow. | — | — |
| B8′ | 4.15–4.72 | **The ? complete.** | The dot blooms where he passed (4.15–4.32): scale 0 → 1.1 → 1, turning to the logo's angle. The full ? holds at full opacity **4.15–4.48**, then trail and dot fade (4.48–4.72). | — | — |
| B8″ | 3.95–4.95 | **Hero copy.** | — | — | 0.6 s each, rising 28 px, `out`: pill-tag 3.95, h1 4.03, deck 4.11, lede 4.19, `.cta-row` 4.27, fine print 4.35. On desktop the copy is on the left and the ? on the right: they never overlap. |
| B8‴ | 4.40–4.98 | **The phone rises; the header band clears.** | The header band's ground fades 4.72–4.98, once the trail is gone, so the header logo (Merc in a ?) never shares the frame with the drawn ?. | — | `.phone` moves up 0.12H → 0 (power3.out, 4.40–4.98); opacity 0 → 1 over 4.40–4.70, as the trail fades. |
| B9 | 4.15–4.78 | **Descent.** | Pan returns 0.03W → 0 (`io`). Glow 0.6 → 0, handing over to the page's own glow behind the phone. | A cubic from the stem's end through the dot: `P1 = dot + (0, 0.04H)`, `P2 = M.c + (0.06W, −0.10H)`, `P3 = M.c`. Ease: power2.out. Size 0.25 S0 → `M.h` (`ln s`). Bank → 0. Wings flare to brake (4.40–4.65), fold to rest (4.65–4.78); legs reach down, feet flex −8° → 0. **P11 Descent** | The foot (pause control and caption) comes up through the veil (§5.5), 4.55–4.95, rising 16 px. |
| B9′ | 4.78–4.92 | **Land.** | — | Squash about the feet: sy 0.96 / sx 1.03 at 4.82 → 1/1 at 4.92 (`spring`). Every joint → 0. **P12 Rest** | — |
| — | 4.92–5.00 | **Hold.** The overlay frame now equals the page's scroll-0 frame. | — | Exactly the art. | At 5.00, `finish()` (§5.4). |

Geometry at the beat boundaries:

| | 1440×900 | 1280×800 |
|---|---|---|
| S0 / SMAX (px tall) | 405 / 474 | 360 / 421 |
| `div.mi-merc` layout box | 379 × 474 | 337 × 421 |
| Greeting centre G | 720, 360 (Merc 558–882 × 158–563) | 640, 320 (496–784 × 140–500) |
| "Hey, I’m Merc." | centred, top at 603: Fraunces 600, the h1's size (72 px), line-height 1.04 | top at 536, 72 px |
| "Let’s figure out AI together." | centred, 16 px under line 1: Inter 500, 22 px/1.4, `--ink-body` | the same |
| Shooting star O → G | (1267, 90) → (720, 360), control (1152, 342) | (1126, 80) → (640, 320), control (1024, 304) |
| Merc during the ? → landing | 0.25 S0 = 101 px → 164 px (`M.h`) | 90 → 140 |
| Final wrapper scale | 164 / 474 = 0.346 | 140 / 421 = 0.333 |

**Why this composition.**
- The greeting is a centred title card. It's the one moment the page is only about Merc, and it rhymes with the reels' end cards.
- The intro's display line is set at exactly the h1's size and weight. It leaves upward just as the h1 comes up on the left, so the type hands over too.
- Merc "notices the right side" because the right side is where the phone is about to arrive, and he launches toward it.
- The question mark is drawn in the empty space the phone will rise into. Its stem and dot point at the place he lands.

**Other desktop sizes.** 1920×1080, 1024×768, 1024×1366 and the short v2 sizes such as 1440×700 use the same formulas. Every handoff value is read from the live layout, so nothing is tuned per size. On short windows, if `G.y + S0/2 + 0.045H + 113 > H`, shrink `S0` until the two type lines fit with a 24 px margin. This is the only clamp besides `0.55 W`.

### 2.4 Master timeline: mobile (390×844 @3x; END = 5.00 s)

This is a separate vertical composition. Same beats through B7, different staging after:

| Element | Mobile value (390×844) |
|---|---|
| S0 / SMAX | 380 / 445 px tall (304 / 356 wide). Merc fills 78% of the width at the hover. |
| Greeting centre G | `(0.5W, 0.37H)` = (195, 312). Merc 43–347 × 122–502. |
| "Hey, I’m Merc." | Centred, top at 530. Fraunces 600, 40 px (the h1 is 43 px; this keeps the intro line's area under the h1's, §5.6). |
| Line 2 | Inter 500, 18 px/1.4, top at 588. |
| "Skip intro" | Bottom right, `right: max(16px, env(safe-area-inset-right))`, `bottom: max(16px, env(safe-area-inset-bottom))`. |
| Shooting star | From `(0.92W, 0.06H)` = (359, 51), control `(0.70W, 0.30H)`, to G. |
| Arrival | Peak 1.17 S0 = 445 px: the widest point is the wings at 0.8 × 445 = 356 px, inside 390. |
| Loop (B2) | **Clamped so nothing clips.** The figure's swept radius about the root (120, 170) is 172 art units (the wing tips). The loop radius `ρ` and his loop size `s` satisfy `172·s/300 + ρ ≤ 0.5W − 8`: on 390×844, `ρ = 0.025H = 21 px` and `s ≤ 0.70 S0` (266 px). He shrinks to 0.70 S0 through the loop and grows back to 1.0 S0 at its exit. check-intro asserts the bounding box of every non-transparent Merc pixel stays inside the viewport during 1.10–1.85 s. |
| Notice (B6) | He looks **down and to the right**, toward where the phone will come up from the bottom edge: head +5°, eyes +2 right and +2 down. Root lean +4°. |
| Launch (B7) | From G to the hook tail (85, 327). Size 1.0 → 0.25 S0 (95 px). |
| ? flight | 3.60–4.00. Bowl `C` = (195, 287), r 117 (§2.2). |
| ? complete | Dot blooms 4.00–4.15. The full ? holds at full opacity 4.00–4.30, then fades 4.30–4.50. |
| Type dissolve | Line 1 from 3.48, line 2 from 3.62, as on desktop. |
| Ground fade | 3.75–4.25 (below the header band); header band 4.50–4.80. |
| Hero copy comes up | **After the trail**, quicker: pill 4.42, h1 4.47, deck 4.52, lede 4.57, CTA row 4.62, fine print 4.67; each 0.33 s, rising 20 px, `out` (done 5.00). At 4.42 the trail is at 40% and falling; it is gone by 4.50. |
| Phone rises | 4.45–5.00, from 0.20H (+169 px, below the fold) to its scroll-0 place (top 698), opacity 0 → 1 over 4.45–4.75. |
| Descent | From the stem's end through the dot, a cubic `P1 = (0.30W, dot.y + 0.10H)` = (117, 578), `P2 = (0.12W, M.cy − 0.30H)` = (47, 908), `P3 = M.c` = (71.5, 1161). He dives past the phone's top-left corner and **leaves the frame at the bottom at about 4.45**. Size → `M.h`. |
| Land and hold | Off screen (4.60–5.00); the handoff in §5.4 happens while he's out of view. |
| End frame | The page's scroll-0 frame: copy, the top 146 px of the phone, **and no Merc**. He is in his slot below the fold, where he has always been on phones. |

Mobile's honest compromise: at scroll 0 on a phone, Merc's existing spot (y 1093) is below the fold. So the shot ends with him diving down beside the phone, which doubles as a "scroll" cue, and the handoff happens out of view. This keeps the static page exactly as it is. The alternative is to give him a new, visible perch on phones, which changes the static page for everyone; it is open question 4 (§9).

### 2.5 Key poses (joint angles)

- **Units.** Joints and pivots are in the 240 × 300 art grid (§3). Angles are in degrees; positive is **clockwise on screen** (SVG's convention).
- **Wings φ.** Positive is the down-stroke (spread, tips out and down). The rig applies `rotate(−φ)` to the left wing and `rotate(+φ)` to the right.
- **Arms** `shoulder / elbow`. Right arm (the viewer's right): negative swings it out to the right and up (−140° is a raised wave); elbow negative bends the forearm further the same way. Left arm: positive swings it out to the viewer's left; the art's baked 10° is kept underneath.
- **Legs** `hip / ankle`. A splay is left +, right −. Feet also take `sy` (< 1 reads as pointed toes, foreshortened).
- **Torso** `lean / breath`. Lean rotates everything above the hips (arms, head) about (120, 240). Breath is a vertical scale about the hips (≤ 1.5%).
- **Head** rotates about the neck (120, 142); the wings, eyes, mouth and sparkle ride on it.
- **Drape** skews the toga's overfold about its top (116, 146): clothing follow-through.
- The values below are starting points, tuned on the rig's contact sheet; the final values are `POSES` in `intro.js`.

| Pose | Root rot | Squash sx/sy | Torso lean | Head | Eyes (blink; look dx,dy) | Mouth | Wings φ L/R | R arm sh / el | L arm sh / el | Hips L/R; feet | Drape | Sparkle |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| P0 Star | 0 | 1/1 | 0 | 0 | 0; 0,0 | — | −10 (folded) | 0 / 0 | 0 / 0 | 0 / 0 | 0 | 1 |
| P1 Incoming | −14 | 1/1 | −4 | −4 | 0; 0,0 | open 1.4 | 7 Hz ±22 about +8 | −35 / −20 | +30 / +15 | +12 / −12; sy 0.85 | +4 | 1 |
| P2 Loop | tangent (lag 60 ms) | 0.9–1/1 | −6 | −8 (leads) | 0; 0,−1 | — | −16 (swept) | +20 / +25 (trailing) | −10 / −20 | −10 / +10; sy 0.85 | ±5, trailing | 1 |
| P3 Brake | +4 (spring) | 1/1 | +3 | +3 | 0; 0,−1 | — | +30 (flared) | −20 / −10 | +15 / +10 | +6 / −6; +8° | −3 | 1 |
| P4 Hover | 0 | 1/1 | 0, breath | 0 | blink 1.88–2.04; 0,0 | — | ±6 at 2.4 Hz | 0 / 0 | 0 / 0 | ±2 (bob lag) | 0 | 1 |
| P5 Tilt | 0 | 1/1 | −3 | −9 | 0; −1,0 | open 1.6 on "Hey" | ±6 | 0 / 0 | +4 / 0 | 0 / 0 | 0 | 1 |
| P6 Wave | 0 | 1/1 | +2 | −3 | 0; 0,0 | smile sx 1.15 | ±6, R +6 | −140 / −30 ± 22 at 3 Hz | +6 / 0 | 0 / 0 | ±2 | twinkle: s 1→1.4→1, rot 0→45° |
| P7 Notice | +6 | 1/1 | +3 | +7 | 0; +3,0 (mobile +2,+2) | — | +8 perk | −20 / 0 | +4 / 0 | 0 / 0 | 0 | 1 |
| P8 Dip | +4 | 1.06/0.90 | +4 | +4 | 0; +3,0 | — | −24 (raised) | +5 / −30 | −5 / +20 | +4 / −4; +10° | +2 | 1 |
| P9 Launch | toward tangent | 0.95/1.10 → 1/1 | −4 | +2 | 0; +2,0 | — | +10 (down-stroke) | +20 / +10 (trailing) | −20 / −10 | −10 / +10; sy 0.85 | −5 | 1 |
| P10 Flight | bank ±28 (clamped) | 1/1 | bank × 0.2 | bank × 0.25 | 0; follows travel ±2 | — | 8 Hz ±20 about +6 | +15 / +10 | −15 / −10 | −8 / +8; sy 0.85 | ±4 at 4 Hz | 1 |
| P11 Descent | bank → 0 | 1/1 | → 0 | 0 | 0; 0,+1 | — | +28 (brake) → 0 | −10 → 0 / 0 | +8 → 0 / 0 | → 0; −8 → 0 | → 0 | 1 |
| P12 Rest | 0 | 1/1 | 0 | 0 | 0; 0,0 | — | 0 | 0 / 0 (the original single-piece arm shows again) | 0 / 0 | 0 / 0 | 0 | 1 |

**Motion rules.**
- Oscillations are `A(t)·sin(2πft + φ0)`, with the amplitude `A(t)` eased in and out over 0.12 s at each window's edges, so no joint ever snaps.
- **Overlap** is built in by sampling each joint's pose curve at `t − lag`: head leads (negative lag), torso 60 ms, wings 70 ms, arms 40–60 ms, legs 60 ms, feet 80 ms, drape 80 ms. Lags are clamped to the beat windows, so `render(END)` is still exactly rest.
- An arm's two-piece rig (§3.3) shows only while its elbow is non-zero. At an elbow of exactly 0 the original single-piece arm shows; the swap is invisible (they are the same outline).

### 2.6 Stars, light and the shooting star

- **Star canvas.** One `canvas.mi-stars`, drawn every frame from 0 to 4.05 s, then cleared and hidden.
  - Its backing store is `W × H × min(devicePixelRatio, 2)²`.
  - Stars come from a seeded PRNG (mulberry32, a fixed seed), so frames are deterministic for the tests.
- **Counts.**

| Layer (depth) | Desktop | Mobile | Size and alpha | Behaviour |
|---|---|---|---|---|
| Far (0.15) | 110 | 70 | radius 0.5–1.1 px, alpha 0.25–0.60 | Twinkles: alpha ±20% at 0.3–0.8 Hz per star. |
| Mid (0.45) | 60 | 36 | radius 0.8–1.5, alpha 0.35–0.75 | Dolly and pan by depth. |
| Near (1.0) | 26 | 16 | radius 1.2–2.2, alpha 0.5–0.9 | During B1 only, short radial streaks from `VP`: length `min(36, 0.25·speed·d)` px, alpha ≤ 0.5. A response, not a warp. |

- **The page's own sparkles.** The hero's `svg.stars` (10 four-point sparkles, plus `g.s-low`) aren't on the canvas. A clone of that SVG sits in the overlay. On STORY sizes `motion.js` moves `svg.stars` into the fixed `.story-sky` and re-lays-out the hero after `intro.js` has run, so the clone is **positioned from rect reads at 3.00 s and again at 3.70 s** (just before the ground fades), never from the start. It shares the far layer's dolly and pan, which are back at rest by 3.60. When the ground fades, the clone is pixel-for-pixel over the page's own sparkles, so nothing changes. **Ids in the clone are renamed** (`hero-spark` → `mi-spark`, its `<use href>`s updated), so the document never has a duplicate id. It's removed at the end. (It is a picture of stars, not Merc, so "no duplicate Merc" still holds.)
- **The shooting star.** It is drawn on the canvas: a radial-gradient core (white → `--sparkle` → transparent, radius 3–6 px) and a tapered streak along its velocity (a linear gradient white at alpha 0.9 → `--periwinkle` at 0): the brief's blue-and-purple trail. From 0.66 its core fades as Merc fades in at the same point. No white flash: the core never covers more than 12 px, and the halo peaks at 0.9 × `--glow-merc` (already a soft purple).
- **The arrival burst** (B1″) is six SVG `<use>`s of a renamed copy of the hero's sparkle path in the overlay, `--sparkle` fill: four-pointed, the site's own shape, and gone by 1.40.
- **Light.** `div.mi-glow` is a `--glow-merc` radial at 1.9 × Merc's width that follows his root (transform plus opacity):
  - 0 → 0.9 on arrival;
  - 0.6 while he hovers;
  - → 0 during the descent, while the page's own glow behind the phone comes in with the ground's fade.
  There is no rim light on the SVG (it would mean a filter).

### 2.7 Type

- **Markup.** `p.mi-hey` and `p.mi-sub` sit in the overlay (`aria-hidden`). Words are wrapped in spans by `intro.js` when it builds the overlay. These are short, fixed strings, so this isn't a split of page copy.
- **"Hey, I’m Merc."** `font: 600 var(--fs-display)/1.04 var(--font-display)` (the h1's tokens). On mobile it's 40 px (§2.4). "Merc." is an `<em>` (Fraunces italic) in a **colour token, never a raw hex**: `var(--sparkle)` (`#C2AEFF`, Merc's own sparkle, 9.5:1 on `--night`) as the brief's "lavender", or `var(--periwinkle)` (`#9DB2FF`, 9.0:1) to match the site's `h1 em` rule. The founder chooses (open question 3); the build starts with `--sparkle`.
- **"Let’s figure out AI together."** Inter 500, `--ink-body` (`#E7EBFA`, 15.5:1).
- **Apostrophes.** Typographic `’` in both lines (the brief writes "Let’s"; at 72 px Fraunces a straight `'` reads as a typewriter mark).
- **Fonts.** Both faces are already loaded by the page: the h1's `em` is Fraunces italic and the lede is Inter. There's no extra request. If Fraunces hasn't arrived by 2.05 s, the line shows in the metric-matched "Fraunces Fallback" face, just as the h1 does.

---

## 3. The rig

### 3.1 The art and its layers

The site's Merc is the 240 × 300 drawing from the "Mercurius Social Ad" canvas. `marketing/assets/brand/merc.svg` stacks the 7 layers from `merc/`, and the same paths are inlined in `index.html` as `.film-merc svg.merc-svg` (gradient ids `mercs-*`). The logo mark uses the same head and wings.

| Layer (group) | Contents | Bounds (art units) |
|---|---|---|
| 1 `g.merc-wing-l` | wing path and quill stroke (gradient `mercs-wing-left-gw`) | x 37–88, y 19–107 |
| 2 `g.merc-wing-r` | mirrored | x 152–203, y 19–107 |
| 3 `g.merc-body` | **left arm** (rect 62,160 15×62 `rotate(10 70 162)`), legs (99,240 and 125,240, 16×28), feet (87,262 and 121,262, 32×17), neck (110,138 20×22), toga (77,142 86×104 rx 26), overfold path, two fold lines, belt, buckle and its highlight | x 52–163, y 138–279 |
| 4 `g.merc-arm` | **right arm**: one rect 157,140 18×68 rx 9, gradient 0 → 1 | x 157–175, y 140–208 |
| 5 `g.merc-head` | face (to y 146), cap (to y 82), headband 68,73 104×21, mouth | x 68–172, y 31–146 |
| 6 `g.merc-eyes` | two bars 16×4 at y 97 and two lash lines at y 106 | x 92–148, y 97–107 |
| 7 `g.merc-sparkle` | the 4-point sparkle at (204, 58), scale 0.45 | x 195–213, y 49–67 |

### 3.2 A generated, static rig

The rig is **markup, generated once, in the page**: `scripts/build-merc-rig.mjs` reads `marketing/assets/brand/merc.svg` (the source of truth) and writes the articulated SVG into `index.html` between `<!-- MERC-RIG:START -->` and `<!-- MERC-RIG:END -->`, inside `.film-merc`. Like the other generators it has a `--check` mode, and it refuses to run if the art's shape changes (7 groups, the 12 body parts in order, their attributes), so the page can't drift from the file. `--out <file>` also writes a standalone copy for the checks (never into `marketing/`).

Why static rather than wrapping nodes at runtime (revision 1): the same element is the static Merc, the hero's Merc and the intro's Merc, so there is nothing to build, tear down or restore; reduced-motion, no-JS and Save-Data visitors get the same pixels (§3.4); and the rig is reusable by anything else that wants to pose Merc (the replay, a future reel) without copying art.

What the generator changes, and nothing else:
- It keeps every shape, attribute, gradient id (`mercs-*`), the `<title>`/`<desc>`, the root's `role`, `aria-labelledby` and `focusable`, and the **original group classes** (`merc-wing-l`, `merc-wing-r`, `merc-arm`, `merc-head`, `merc-eyes`, `merc-sparkle`), so `styles.css`'s one-time idle keyframes still run on the static page exactly as today.
- It adds wrapper groups `g.mr-*`, one per joint, each with `data-pivot="x y"` (its transform origin, in art units). At rest they carry no transform.
- It moves the gradients into one `<defs>` at the top (the same ids), and drops the `merc-body` wrapper (nothing references it).
- It adds two rig-only, two-piece arms with `display="none"` (§3.3).

**The joint tree** (paint order top to bottom):

```
svg.merc-svg
  defs                                   (all mercs-* gradients + mr-arm-l-g, mr-arm-r-g)
  g.mr-root        pivot 120 170         whole figure in the art: bob, bank, scale
    g.mr-squash    pivot 120 279         squash and stretch about the soles
      g.mr-leg-l   pivot 107 242 (hip)   left leg
        g.mr-foot-l   pivot 107 266 (ankle)  left foot
      g.mr-leg-r   pivot 133 242         right leg
        g.mr-foot-r   pivot 133 266      right foot
      g.mr-torso   pivot 120 240 (hips)  lean and breath; everything above the hips
        g.mr-arm-l    pivot 70 162 (shoulder)   original left-arm rect + hidden two-piece
          g.mr-arm-l2 (display none; carries the art's rotate(10 70 162))
            upper rect;  g.mr-elbow-l pivot 69.5 191 → forearm rect
        neck, toga
        g.mr-drape    pivot 116 146      the overfold
        fold lines, belt, buckle, highlight
        g.mr-head     pivot 120 142 (neck)
          g.mr-wing-l pivot 86 84  → g.merc-wing-l
          g.mr-wing-r pivot 154 84 → g.merc-wing-r
          g.merc-head (face, cap, band, g.mr-mouth pivot 120 130.5 → mouth)
          g.mr-eyes   pivot 120 102 → g.merc-eyes
          g.mr-sparkle pivot 204 58 → g.merc-sparkle
        g.mr-arm-r    pivot 166 146 (shoulder)  → g.merc-arm (original) + hidden two-piece
          g.mr-arm-r2 (display none): upper rect; g.mr-elbow-r pivot 166 181 → forearm rect
```

**Paint-order changes, and why they can't be seen.** Three things move in the stacking order; each only swaps shapes that never touch at rest:
- The wings now paint after the body (they were first). Wings end at y 107; the body starts at y 138. They still paint before the face, cap and band, which they tuck under.
- The legs and feet paint as legL, footL, legR, footR (was legL, legR, footL, footR). The left foot (x 87–119) and the right leg (x 125–141) are 6 units apart.
- The right arm paints after the head (it was between body and head), so a raised wave is in front of the right wing. At rest the arm (y ≥ 140, x ≥ 157) and the face (x ≤ 153 at y ≥ 134) are apart.
The pixel diff in §3.4 is the proof.

**Transforms.** The rig API writes each joint's pose as an SVG `transform` **attribute**: one `matrix(…)` equal to `translate(pivot + t) · rotate(r) · skewX(k) · scale(sx, sy) · translate(−pivot)`. The pivot is baked into the matrix, so no browser's `transform-origin` / `transform-box` handling is involved (consistent in Safari, Chrome and Firefox), and nested joints (the elbow inside the shoulder inside the torso) compose naturally. At an identity pose the attribute is **removed**, not written as `matrix(1 0 0 1 0 0)`. Values are rounded to 1e-4 and unchanged values are skipped (a write cache, like `motion.js`'s `put()`).

**While Merc is in the overlay**, `.merc-intro .merc-svg, .merc-intro .merc-svg g { animation-name: none; }` turns off `styles.css`'s one-time idle keyframes (bob, flap, wave, blink, twinkle): moving the SVG restarts them, and they would fight the rig on the original groups. Back in the slot, `.is-greeted` (§5.4) does the same job.

### 3.3 The only redrawn parts: two-piece arms

Both arms need an elbow (the brief asks for upper arms and forearms; the wave needs it). Merc's arms have no drawn hand (they end in a rounded tip), so **the hand is the forearm's rounded end**. No mitten or fingers are added, which keeps the character the same. The wave is the elbow's swing plus the shoulder's follow-through.

- **Right arm**, rig-only `g.mr-arm-r2`: upper arm rect x 157, y 140, 18 × 50, rx 9; forearm rect x 157, y 172, 18 × 36, rx 9, inside `g.mr-elbow-r` (pivot 166, 181).
- **Left arm**, `g.mr-arm-l2`, which carries the art's own `rotate(10 70 162)`: upper rect x 62, y 160, 15 × 38.5, rx 7.5; forearm rect x 62, y 183.5, 15 × 38.5, rx 7.5, inside `g.mr-elbow-l` (pivot 69.5, 191).
- **Why the joint is seamless.** Each elbow pivot is the centre of both pieces' rounded ends (the upper arm's bottom cap and the forearm's top cap are the same circle). So at any bend the union is a rounded elbow, never a gap or a corner.
- **Colour.** Each pair uses one gradient in user space (`mr-arm-r-g`: (0, 140) → (0, 208); `mr-arm-l-g`: (0, 160) → (0, 222); `#5D5CF4` → `#7337E5`), exactly the original's bounding-box gradient, so the colours are the art's and rotate with each piece.
- **When it shows.** The two-piece arm is shown (and the original arm hidden, both with the `display` attribute) only while that elbow is non-zero. At an elbow of 0 the original shows, and the shoulder joint rotates it. The swap is at the same outline; only the anti-aliasing of the overlap's straight edges can differ, by a fraction of a pixel, for one frame.

**Not redrawn.**
- The eyes: a blink squeezes the dash eyes about their middle (`scale(1, 1 − 0.88·blink)` about (120, 102)), so bars and lash lines close to one line.
- The mouth: `g.mr-mouth` scales the mouth bar (open: `sy` up to 1.8; smile: `sx` 1.15).
- The toga and belt: rigid, apart from the drape's skew and the breath.
- The head, wings and feet: rigid shapes on their joints.

**The rig API** (in `marketing/intro.js`; internal to the intro, exposed as `window.__mercRig` only with `?introdebug`):

```js
const rig = MercRig(svg);   // binds to an svg.merc-svg that has the generated joints
rig.pose(p)       // set the whole pose; any field left out is at rest
rig.set(p)        // change only the fields given
rig.rest()        // every joint to identity: removes every attribute it wrote
rig.blink(v)      // 0 open … 1 closed
rig.flap(l, r)    // wing angles φ (one argument sets both)
rig.mix(a, b, t)  // a pose between two poses (numeric fields lerped)
rig.POSES         // P0…P12 from §2.5, by name
rig.pivots        // joint → [x, y] in art units, read from data-pivot
```

Pose fields (degrees, art units, factors): `root {x, y, r, s}`, `squash {sx, sy}`, `torso {r, breath}`, `head {r, x, y}`, `eyes {dx, dy, blink}`, `mouth {open, smile}`, `wingL`, `wingR`, `armL {sh, el}`, `armR {sh, el}`, `legL {hip, ankle, sy}`, `legR {hip, ankle, sy}`, `drape {skew}`, `sparkle {s, r, o}`. Signs as in §2.5.

### 3.4 The rest pose stays identical

1. At rest no joint has a `transform` attribute and both two-piece arms are `display="none"`. After any sequence of poses, `rig.rest()` returns the SVG to that state: `svg.outerHTML` after `rest()` equals the generated markup (check-intro asserts it).
2. **Pixel diff.** Headless Chrome, DPR 2 and 4: (a) `merc.svg` drawn standalone; (b) the rigged SVG standalone; (c) the page's slot Merc before the rig (main `a235990`) and (d) after, both with reduced motion (no idle). (a) = (b) and (c) = (d) must hold; any non-zero difference is reported as a percentage of pixels and a max channel delta, and anything beyond anti-aliasing noise fails. If a change ever produces one, fix the rig, not the threshold.
**As built (step 1, 2026-12-17).** `outerHTML` after posing every key pose, bending both elbows and fading the sparkle, then `rest()`, is identical to the generated markup. Pixel diffs, headless Chrome (sRGB), navy ground:

| Comparison | DPR 2 | DPR 4 |
|---|---|---|
| `merc.svg` vs rig, standalone, 112 px wide | 1 pixel of 62,720 differs (0.0016%), max channel delta 1 | 0 |
| the same at 240 px and 466 px wide | 0 | 0 |
| page slot, main `a235990` vs rigged page, 1440×900, reduced motion | 0 | 0 |
| page slot, 390×844 @3x | 0 (DPR 3) | — |

On the rigged page the original groups still get their idle keyframes (`merc-bob`, `merc-flap-l/r`, `merc-wave`, `merc-blink`, `merc-twinkle`), and the document has no duplicate ids.

3. A contact sheet of the key poses (rest, star, incoming, loop, brake, blink, tilt, wave up/down, notice, dip, launch, flight, descent, land) is reviewed by eye for anatomy (no detached limbs, no gaps at joints, wings attached to the band).

### 3.5 Compared with the app's Merc (the Nov 2026 helmet): flagged

`ios/Packages/DesignSystem/Sources/Merc.swift` draws a **different Merc**. Its art box is 160 × 180, from the `Merc.dc.html` handoff, with the November "helmet dome on his head" fix (`21d97c4`). The renders from the app's own code in `~/Desktop/Mercurius Cutout Art 2/Merc/merc-idle.png` (2026-11-30) next to `merc.svg` show:

| | Site / logo / ads Merc (`merc.svg`) | App Merc (`Merc.swift`) |
|---|---|---|
| Eyes | Flat dashes with a lash line below: they read as calm, half-closed | Open: rounded 7 × 11 eyes with a white highlight, and brows above |
| Head | A blocky cap and face as one tall rounded block; the band level | A rounder head under a separate purple dome; the white band tilted −4° with a soft shadow |
| Neck | Hidden | Visible |
| Toga | A plain block with a level overfold | A diagonal sash (rotated 24°), a shoulder piece, and the belt at −2° |
| Wings | One smooth wing shape each | Four teardrop feathers fanning out |
| Extras | — | A ground shadow, breathing scale, a confetti state |

**Recommendation:** keep the **site's** art for this intro. It's the drawing in the logo (and in the header mark the shot ends on), the reels' end cards and the OG card, so the question mark Merc draws matches the Merc who draws it. The design flags two consequences:
- **The blink is subtle.** On dash eyes a blink is a squeeze, not an open-close. At S0 = 405 px the eyes are 5.4 px tall, so the squeeze reads, but gently. Switching to the app's open eyes would be a brand change across the site and logo, not an intro detail (open question 2).
- **The two Mercs will drift further apart** as the app evolves. Reconciling them is a separate brand task.

---

## 4. The DOM and the scripts

### 4.1 Files

| File | Change |
|---|---|
| `marketing/intro.js` (**new**) | The rig API (§3.2), the eligibility re-check, the overlay, `render(t)`, skip and finish, replay, the debug hook. Lower-case single-word name (`/[a-z]+\.js/`). Budget: **≤ 32 KB raw, ≤ 11 KB gzipped** (in line with `motion.js`'s revised budget; a rig, a canvas, 13 poses, a trail lookup table, the finish ledger, replay and the debug hook don't fit in 16 KB without cutting animation quality). No dependencies. |
| `scripts/build-merc-rig.mjs` (**new**) | Writes the rigged Merc into `index.html` from `merc.svg` (§3.2), with `--check`. |
| `marketing/home.css` | A new "Opening shot" section: the curtain, its fade and failsafe, the overlay and its layers, Skip and replay buttons, the `.is-greeted` idle suppression, and forced-colours and print rules. Overlay rules are scoped to `.merc-intro` (it sits outside `main.home`). Merc's own rules stay scoped as they are. |
| `marketing/motion.js` | Two small hooks (§5.5): the lesson's replay waits for the intro, and the hero's foot (pause control and caption) reads the intro's veil while the hero scene owns those elements. It also hides the Merc replay button when his pose fades to 0. Nothing else changes. |
| `scripts/build-site-chrome.mjs` | `index.html` only: (1) the inline gate snippet in the head (§5.2), right after the viewport meta; (2) `<script src="/intro.js?v=${INTRO_V}" defer>` as the **first** deferred script, before `script.js` (it needs nothing that loads after it, and it must run as early as possible: §5.2); (3) a new `INTRO_V = '1'`, with `HOME_CSS_V` → 4 and `MOTION_V` → 4. Then run `node scripts/build-site-chrome.mjs` and its `--check`. |
| `index.html` | Nothing by hand. The head snippet and script tag come from `build-site-chrome`, the rigged Merc from `build-merc-rig`. The hero's copy and `#demo` are untouched. |
| `scripts/check-intro.mjs` (**new**) | §8. |
| `scripts/check-tokenizer.mjs` | §8.2. Its existing assertions are kept, and it gains an intro-on pass. |
| `docs/marketing-site.md`, `docs/marketing-home-v2.md` | Structure list, Performance, Accessibility, and the motion section: a pointer to this document. |

`vendor-gsap.mjs`, `build-home.mjs`, `build-tokenizer.mjs` and `build-reels.mjs` don't change.

### 4.2 Where the overlay lives (hero → `#demo` intact)

```html
<body class="mi-...">
  <button type="button" class="mi-skip">Skip intro</button>   ← inserted by intro.js as body's FIRST child (first Tab stop)
  <a class="skip-link" href="#main">Skip to content</a>
  <header class="site-header">…</header>
  <main id="main" class="home">
    <section class="hero">… .film-merc[data-hero-merc] (empty while the intro runs) …</section>
    <section id="demo">…</section>          ← still hero's next sibling
    …
    <div class="story-stage" aria-hidden="true">…</div>   ← main's last child (motion.js, STORY only)
  </main>
  <footer>…</footer>
  <script …>…
  <div class="merc-intro" aria-hidden="true">                  ← appended by intro.js as body's LAST child
    <div class="mi-ground"></div>
    <div class="mi-ground-head"></div>   ← the header band's own ground (fades last, B8‴)
    <canvas class="mi-stars"></canvas>
    <svg class="mi-sky">(clone of the hero's svg.stars, ids renamed)</svg>
    <svg class="mi-trail">(four stacked strokes, the hot head, the dot, the arrival burst)</svg>
    <div class="mi-glow"></div>
    <div class="mi-type"><p class="mi-hey">Hey, I’m <em>Merc.</em></p><p class="mi-sub">Let’s figure out AI together.</p></div>
    <div class="mi-merc">(the hero's own svg.merc-svg: the rig, §3)</div>
  </div>
</body>
```

- **Overlay styles.** `.merc-intro { position: fixed; inset: 0; z-index: 70; overflow: clip; pointer-events: auto; contain: layout paint; }`.
  - z-index 70 puts it above the sticky header (50). The skip link (100) can still show on top.
  - `overflow: clip` stops the oversized Merc box and the off-screen shooting star from adding horizontal overflow. Fixed descendants don't extend the document's scroll width either.
- **Nothing in `main` changes.** Main's children are untouched: `section.hero` is still followed directly by `#demo`, and `.story-stage` is still main's last child.
- **No transform, filter or will-change** goes on `html`, `body`, `main`, `#demo` or any ancestor of the bank card. The overlay is a sibling of `main`, not its parent.
- **The Skip button** is `position: fixed` (desktop: bottom right, 24 px from the edges; mobile: safe-area insets), `z-index: 71`, at least 44 px tall. It uses the site's button tokens: `--panel-2` ground, 1 px `--line-strong`, `--ink-2` text, and the 3 px periwinkle focus ring.

### 4.3 Lenis, ScrollTrigger, the STORY hero scene, and the smaller layouts

- **No new ScrollTriggers.** The trigger budget in `marketing-home-v2.md` is unchanged.
- **Lenis** (STORY plus a fine pointer) is neither stopped nor wrapped.
  - `intro.js` listens with `{ capture: true, passive: true }` on `window` for `wheel`, `touchstart`, `pointerdown` and `keydown`, and on `window` for `scroll`. Capture listeners on `window` run before Lenis's own `wheel` listener on `window`, so `finish()` (synchronous) has already put the page in its end state when Lenis starts the glide from 0.
  - Scrolling isn't locked while the intro plays: scrolling **is** the skip.
- **The STORY hero scene** (`motion.js`, one `scene()` over the hero's 320vh track) renders at `p = 0` throughout the intro: scroll is 0, and the intro only runs from scroll 0 (§5.1). Its writes and the intro's never touch the same property of the same element:

| Element | `motion.js` writes | The intro writes |
|---|---|---|
| `.hero-copy` | `transform`, `opacity` (copy exit) | nothing |
| its children: pill, h1, deck, lede, `.cta-row`, fine print | nothing | `translate` (the CSS individual property) and `opacity` |
| `.story-dock` (STORY) or `[data-hero-move]` (v2) | `transform`, `opacity` | nothing |
| `.phone[data-hero-phone]` | nothing (its screens' opacities only) | `translate` and `opacity` |
| `.film-merc[data-hero-merc]` | `transform`, `opacity` (follows the phone and fades) | `aspect-ratio: 240 / 300` while empty, so its rect can still be measured; its child moves to the overlay and back |
| `.phone-control`, `.hero-device-cap` | `transform`, `opacity`, **in the hero-film and STORY contexts** | the veil (§5.5): read by motion.js in those contexts, written by the intro directly otherwise |

  The CSS `translate` property composes with `transform` (individual transforms apply before `transform`), so the intro's movement never overwrites the scene's. Opacity is the one shared property. That's why the foot goes through the veil.
- **Below STORY** (the v2 hero film at 1024+ × 640–739, the `motion` layer from 600 px, and the static page under 600 px), the intro is the same code. Its handoff targets are read from whatever layout is active (§5.3), so the end frame is that layout's scroll-0 frame. The mobile composition runs under 900 px or in portrait.
- **Fonts and refreshes.** `ScrollTrigger.refresh()` after fonts load can run during the intro. It re-renders the hero at `p = 0` (identity), which doesn't disturb the intro. The intro reads the layout again at 3.00 s, 3.70 s and 4.15 s (§5.3), so a font swap that moves the slot is followed.
- **The width-change reload** (STORY, > 60 px) and the deep-link re-anchoring in `motion.js` can't fire during the intro: any width change calls `finish()` first, and the intro never runs with a hash.

---

## 5. Integration behaviour

### 5.1 When it plays

The intro runs only if **all** of these hold. The head snippet checks them before the first paint; `intro.js` checks them again:

- **The page:** the homepage. `intro.js` is only included in `index.html`.
- **No deep link:**
  - `location.hash` is empty (so `/#demo`, `/#cta`, `/#reels` and so on skip it);
  - there is no `tokenizer` query parameter (the screenshot hook is a deep link too). UTM parameters don't count: visitors from the reels are the audience for this.
- **Motion is wanted:**
  - `matchMedia('(prefers-reduced-motion: no-preference)')`;
  - not `(forced-colors: active)`, because system colours would turn the night-sky shot into blank boxes;
  - not `navigator.connection.saveData`, and not `(prefers-reduced-data: reduce)`.
- **Once per session:** `sessionStorage['mercurius-intro']` isn't set. It is set to `'1'` **when the intro starts**, so a reload mid-intro or a Back navigation never replays it. If storage throws (blocked or private), the intro plays and nothing is stored.
- **A fresh view:**
  - the navigation type isn't `reload` or `back_forward` (`performance.getEntriesByType('navigation')[0].type`);
  - `scrollY === 0` when `intro.js` runs.
- **Size:** at least 320 × 480 px.
- **The page is visible:** if `document.hidden` when `intro.js` runs, it doesn't start (`html.intro-late`): the page is simply there when the tab is shown.
- **Not a crawler or link preview:** the user agent doesn't match `/bot|crawl|spider|slurp|facebookexternalhit|embedly|preview/i`, so link previews and crawler snapshots show the hero. Lighthouse and headless Chrome are not excluded.

**Debug:** `?introdebug` forces it on, ignoring the session flag, hash and user agent. It still honours reduced motion and forced colours, so those bypass tests can be run with the parameter on. See §8.1 for the hook.

### 5.2 First paint: the gate and the curtain (no flash, no delay, h1 painted)

> **Revised in the engineering pass (see "As built").** The gate no longer records `__mi0`; it also skips the shot on a connection Chrome rates slower than a good 4G (`effectiveType` 2g/3g, or `rtt` > 150 ms; not `downlink`, which a fresh Chrome profile reports as about 1.5 Mbit/s on any line) and, when it covers, preloads `intro.js`. The curtain is now `animation: mi-failsafe 0s linear 0.3s forwards` (it drops at once, 0.3 s after its first frame), `html.intro-late` has no curtain, and `intro.js` takes over only while the curtain is still up (`getComputedStyle(document.body, '::after')`), instead of the 0.9 s window from the gate. The text below is the original design.

A deferred script runs after the first paint. Starting the intro from `intro.js` alone would show the page and then cover it: a flash. So the **decision** moves into a tiny inline script in `<head>`. `build-site-chrome.mjs` writes it for `index.html` only; it is about 500 bytes, inline, synchronous, and touches no network or layout. It also records **when** it decided, `window.__mi0 = performance.now()`, which is the clock for the go/no-go below (not navigation start, which includes redirects, TTFB and in-app-browser cold starts):

```html
<script>(function(d,w){try{var h=d.documentElement,m=w.matchMedia,n=navigator,c=n.connection,q=location.search,e=performance.getEntriesByType&&performance.getEntriesByType('navigation')[0];
if(location.hash||/[?&]tokenizer=/.test(q)||!m||!m('(prefers-reduced-motion: no-preference)').matches||m('(forced-colors: active)').matches||m('(prefers-reduced-data: reduce)').matches||(c&&c.saveData)
||(e&&/reload|back_forward/.test(e.type))||innerWidth<320||innerHeight<480||/bot|crawl|spider|slurp|facebookexternalhit|embedly|preview/i.test(n.userAgent)||sessionStorage.getItem('mercurius-intro'))return;w.__mi0=performance.now();h.classList.add('intro')}catch(x){}})(document,window)</script>
```

(`?introdebug` also adds the class: `/[?&]introdebug/.test(q)` short-circuits the checks except reduced motion and forced colours.)

`home.css`, which is already render-blocking, then draws a **curtain**: the page's own night, with nothing on it.

```css
html.intro body::after {
  content: ""; position: fixed; inset: 0; z-index: 70; background: var(--night);
  animation: mi-failsafe 0.3s linear 1.2s forwards;   /* if intro.js never takes over */
}
html.intro-late body::after { animation: mi-failsafe 0.3s linear forwards; }  /* intro.js came too late: fade, never snap */
@keyframes mi-failsafe { to { opacity: 0; visibility: hidden; } }
@media print { html.intro body::after { display: none; } }
```

- **No flash.** The first paint is the night sky with nothing in it. That is frame 0 of the shot: the ground of the overlay that replaces it, and the same `#0A1130` as the page. Returning visitors, reduced motion, no-JS and every other bypass never get the class, so they see the normal page from the first paint, as today.
- **No artificial delay.** Nothing waits on a timer. `intro.js` is the **first** deferred script, so it runs as soon as the document is parsed and it has arrived (a few KB), without waiting for `gsap.js`, `scrolltrigger.js`, `lenis.js`, `tokenizer.js` or `ads.js`. B0 is the stars fading in, so the parse-and-script time becomes the shot's opening darkness.
- **The h1 paints at first paint.** It is laid out and painted under the curtain, so it's in the DOM and the accessibility tree from the start (§5.6).
- **Too late, or never.**
  - `intro.js` starts the shot only if `performance.now() − __mi0 ≤ 900` ms. Otherwise it swaps `html.intro` for `html.intro-late` (the curtain **fades** over 0.3 s), sets the session flag (the visitor has already waited), and does nothing else.
  - If `intro.js` never runs (404, blocked, threw before take-over), the CSS failsafe fades the curtain from 1.2 s to 1.5 s after the curtain was first styled. So the page or the intro is visible within about 1.5 s of first paint in every case.
  - On take-over it swaps `html.intro` for `html.intro-run`. In the same frame it appends the overlay, whose ground is identical to the curtain, so the swap can't be seen.
- check-intro asserts it: at 390×844 with a cold cache and "Fast 4G" network plus 4× CPU throttling, either the overlay's stars or the hero h1 are visible by 1.5 s after FCP; with `intro.js` blocked, the h1 is visible by 1.6 s after FCP.

### 5.3 Measuring the handoff, and why the last frame is the scroll-0 frame

**Reads.** The handoff targets are read from the live page, never hard-coded. Reads happen at these moments only, never on every frame:
1. **At the start:** `W` and `H`, the composition (§2.1: the hero's columns and `M` in view), `G`, `S0`.
2. **At 3.00 s** (just before the notice; `motion.js` has long since set up STORY and moved `svg.stars` onto the stage): the phone `P` (`[data-hero-phone]`'s rect; the intro has written no `translate` on it yet), the slot `M`, the ? geometry `C`, `k`, and the hero `svg.stars` rect for the sparkle clone. The ? lookup table is built from them: a hidden `<path>` in `svg.mi-trail`, `getTotalLength()`, 160 samples of `getPointAtLength()`, and tangents by central difference. That's the hand-written curve sampling: no MotionPathPlugin.
3. **At 3.70 s** (just before the ground fades): `svg.stars` again (the clone is re-placed if it moved) and `M` again (fonts may have swapped), each read with the intro's own inline values unset for the read.
4. **At 4.15 s:** `M` again, then the descent's cubic is fixed.

**The slot's rect.** `.film-merc` is absolutely positioned and anchored by `bottom`. While it's empty, the intro gives it `aspect-ratio: 240 / 300` (no layout shift: it's out of flow), so its rect is exactly where the SVG will be. `M` is read from `getBoundingClientRect()`, which includes the hero scene's transform. That transform is the identity at `p = 0` (asserted in `check-intro`).

**Landing.** At `t ≥ 4.78` the wrapper's transform maps the SVG's box exactly onto `M`:
- `translate(M.left − box.left, M.top − box.top)`;
- `scale(M.width / box.width)`;
- with the origin at the top-left for this last segment. Earlier, the root's pivot is blended toward the top-left over 4.45–4.70, so nothing jumps.

**The last frame equals the page's own frame, by construction:**
- every intro-written value is the identity at END: copy and phone translate 0 and opacity 1, the veil 1, both grounds 0, the near and mid stars 0, the trail, burst and glow 0;
- the sparkle clone is over the page's sparkles;
- Merc's SVG is over its slot at scale `M.w / box.w`, with every joint at rest (no transform attributes).

So `render(END)` is the page's scroll-0 frame plus an overlay that draws nothing except Merc. `finish()` then removes that overlay and puts Merc back where he's drawn natively: the frame can't change.

### 5.4 `finish()`: the end, the skip, and failure

`finish()` is one synchronous function. It is called at END, or by:
- the Skip button; Escape or any other non-navigation key (§5.6); a `wheel`; `touchstart` or `pointerdown`;
- `scroll`, **only when `scrollY > 2`** (ScrollTrigger refresh and Lenis set-up can fire a scroll event at y = 0);
- `resize`, **only when the width changes, or the height changes by more than 150 px on a fine pointer** (mobile toolbars settling fire height-only resizes at load; `motion.js` ignores them for the same reason);
- focus moving outside the Skip button (`focusin` elsewhere);
- `visibilitychange → hidden`, `pagehide`, a change to the reduced-motion media query;
- any exception inside the intro (each frame's work is wrapped in `try/catch`, plus a `window` `error` listener while it runs).

It does this, in order, in one task, so the next paint is the final page with no intermediate frame:

1. `render(END)`. This is not a fast-forward: no frame is drawn between "now" and END.
2. Move Merc's SVG back into `.film-merc`, at its saved `nextSibling`. `rig.rest()` (already the case after `render(END)`), remove `aspect-ratio`, and add `.is-greeted` to the SVG (see below).
3. Undo every inline property in the ledger (element, property, previous value or absent). The ledger covers the copy children, `.phone`, the foot when the intro owns it, and `.film-merc`.
4. Remove `div.merc-intro` and `button.mi-skip`. Set `html.intro-run` → no class. Free the canvas (`width = height = 0`, which matters on iOS).
5. Set `window.mercIntro.running = false` and the veil to 1, call every `onEnd` callback (the lesson's `sync` starts the replay from frame 0), and remove all the intro's listeners.
6. **Focus.** If the Skip button had focus, move it to the hero `h1` (`tabindex="-1"` for the move, removed on `blur`), so the next Tab reaches the badge. Otherwise focus is left where the visitor put it.
7. **A skipping tap never clicks what is under it.** When the trigger was `pointerdown` or `touchstart`, `finish()` adds a one-shot capture listener on `window` for `click`: if a click arrives within 700 ms and within 24 px of the pointer-down point, it calls `preventDefault()` and `stopPropagation()`. The listener removes itself on that click or after 700 ms. Keyboard, wheel and scroll skips aren't affected. So a visitor who taps to get past the intro isn't sent to the App Store, `#demo` or a header link.

**The `.is-greeted` class.** Moving the SVG back restarts its CSS animations: an element removed from the document loses them, and Safari has no `moveBefore()`. That would replay the one-time load idle (bob, flap, wave, blink), which he has just done for real. `.is-greeted` turns off the **load** keyframes by name only, keeping each rule's duration and delay:

```css
main.home .film-merc .merc-svg.is-greeted,
main.home .film-merc .merc-svg.is-greeted g { animation-name: none; }
main.home .hero-device:hover .film-merc .merc-svg.is-greeted { animation-name: merc-bob-again; }
```

(`animation: none`, the shorthand, would also reset `animation-duration` to 0 s, and the hover rule sets only the name, so the re-bob would never play.) The hover rule carries `.is-greeted` so it out-ranks the suppression; the wing, arm and sparkle `*-again` hover rules get the same treatment. check-intro hovers Merc after `finish()` and expects a non-zero computed transform on the SVG within 1 s. So the end state equals the no-intro page's scroll-0 frame **once its idle has finished** (it ends within 5 s), which is what the frame check compares against.

**If the intro fails:**

| Failure | What happens |
|---|---|
| `intro.js` 404s or is blocked | The curtain's CSS failsafe fades it from 1.2 s, and the page is normal. |
| `intro.js` arrives late (> 0.9 s after the gate) | `html.intro-late`: the curtain fades over 0.3 s; no intro. |
| GSAP missing | Nothing changes: the intro doesn't use it. `motion.js` returns early, so the hand-off goes to the static layout. |
| `intro.js` throws while setting up | Its top-level `try/catch` swaps to `html.intro-late` (fade), removes any partial overlay, and puts Merc back if he was moved. |
| `intro.js` throws mid-shot | `finish()` (above). |
| `motion.js` missing or throws | `window.mercIntro`'s veil and the lesson hold are simply never read. The intro writes the foot directly when no hero context has claimed it. |

### 5.5 Two small hooks in `motion.js`

`intro.js` runs before `motion.js` (script order) and publishes one object:

```js
window.mercIntro = {
  running: true,            // false after finish()
  veil: 0,                  // 0..1, the hero foot's opacity factor while the intro runs (1 when done)
  owner: null,              // set to 'motion' by the hero-film/STORY context while it owns the foot
  holdsLesson() {},         // true while running
  onEnd(fn) {}, onFrame(fn) {}, offFrame(fn) {},
  replay() {},              // start a replay (the Merc button calls this)
};
```

**In `motion.js`:**

1. **The lesson's replay** (the `add(CALM, …)` context). In `sync()`, play only if `onScreen && lessonShown && !held && !(intro && intro.holdsLesson())`, and register `intro.onEnd(sync)`. The phone's lesson holds on its first frame under the overlay, then starts as the phone settles.
2. **The hero scene**, in both the film and STORY branches:
   - set `intro.owner = 'motion'` on setup and back to `null` on cleanup;
   - multiply the foot's opacity by `intro ? intro.veil : 1`;
   - register `intro.onFrame(rerender)` while `intro.running`, where `rerender` is `render(st.progress)`. It is pure, so this re-renders the scene at `p = 0` with the new veil.
   - The intro calls `onFrame` callbacks only while the veil is changing (4.55–4.95), about 24 frames.
3. **The Merc replay button** (§5.7). In the hero render, where Merc's opacity is written, also write `visibility: hidden` while his opacity is 0, so a faded Merc is neither clickable nor a Tab stop. The existing hero `focusin` handler already brings beat 1 back when focus enters `.hero-device`.

Without `window.mercIntro`, all three behave exactly as today.

### 5.6 Accessibility, no layout shift, and LCP

- **The overlay** is `aria-hidden="true"`. Its type is decorative and repeats nothing the page needs. The page under it is not `inert` or hidden: screen-reader users get the normal page from the first paint, h1 and download badge included.
- **"Skip intro"** is a real `<button type="button">` with that visible text.
  - It is the first Tab stop (body's first child) while the intro runs. Focusing it doesn't end the intro; it shows the ring.
  - Enter or Space activates it → `finish()`.
  - Tab or Shift+Tab out of it moves focus as normal, and the `focusin` elsewhere ends the intro.
  - Escape ends it from anywhere.
  - Focus is never trapped and never moved into the overlay.
- **Keys.** Tab, Shift+Tab and modifier keys on their own **don't** end the intro (so the first Tab can land on Skip; the second Tab moves focus on and the `focusin` ends it). Escape and every other key end it and keep their default, so Space, PageDown and the arrows scroll as usual. check-intro: Tab once at t = 1.0 s → the overlay is still up and Skip has focus; Tab again → the intro has ended and focus is on the next control.
- **WCAG 2.2.2.** The intro's motion is 5.0 s, at the 5 s limit, and can be stopped at any time. Nothing loops. Its own content never blinks or flashes more than 3 times a second.
- **Forced colours, print, Increase Contrast.**
  - Forced colours: no intro (§5.1).
  - Print: the overlay and the curtain are `display: none`.
  - Increase Contrast: the intro plays. Its text is 9.5:1 and 15.5:1.
- **No layout shift.**
  - The overlay, the curtain and the Skip button are `position: fixed`.
  - `.film-merc` is absolute, so emptying it and giving it an aspect ratio shifts nothing.
  - Hero copy and phone move only with `translate`/`opacity`, which layout-shift scoring ignores.
  - `check-intro` asserts CLS = 0 with the intro and equal to the no-intro page's CLS (≤ 0.01 at 1440×900, per `marketing-home-v2.md`).
- **LCP.**
  - Today's LCP element is the hero h1, painted at first paint. With the gate, the h1 is still laid out and **painted at first paint**, under the curtain. Chrome's LCP doesn't account for occlusion (an element under a fixed layer still records its paint), so the LCP entry is still the h1, at about first paint.
  - **That only holds if the h1 is at opacity 1 in that first paint.** Deferred scripts can run before the first frame is drawn (a warm HTTP cache in a new session, a fast parse). So `intro.js` writes **no** starting state on the copy or the phone until both (a) a `first-contentful-paint` entry has been observed (`PerformanceObserver` on `paint`, `buffered: true`) followed by a double `requestAnimationFrame`, and (b) the clock has reached **3.70 s**, just before the ground starts to fade. Until then the copy and phone sit at their natural state under the opaque ground, where they are invisible anyway. If (a) hasn't happened by 3.70 s, the copy simply isn't animated (it is revealed in place by the ground's fade).
  - Later frames can't take the h1's place:
    - the copy's from-states come after its first paint, and an element is reported only once;
    - the intro's own text is smaller than the h1: "Hey, I’m Merc." is about 480 × 75 px at 1440 against the h1's 620 × 150, and about 265 × 42 against 358 × 90 on phones;
    - Merc and the trail are inline SVG, and the stars a canvas, and none of these is an LCP candidate.
  - `check-intro` asserts this: the last `largest-contentful-paint` entry is `#hero-headline`, with `startTime` within 100 ms of `first-contentful-paint`, at 1440×900 and at 390×844, **with a cold cache and again with a warm HTTP cache and a fresh `sessionStorage`**.
  - **The honest trade-off:** on a first visit the visitor *sees* the h1 at about 4.0 s (B8″), not at first paint. That's the point of the shot. Skip, scrolling, a tap or Escape show it at once. If the metric behaves differently in a future Chrome (an occlusion-aware LCP), the fallback is to start the copy's emergence earlier, not to drop the h1 from the first paint.
- **Network.** The intro makes no request of its own after `intro.js` (no fonts, no images, no fetch). `check-tokenizer`'s "no request while the card is used" can't be affected.

### 5.7 Replay through Merc

- **Who gets it.** When motion is allowed (no reduced motion, no Save-Data, no forced colours), `intro.js` turns the hero Merc into a real button, whether or not the intro played this session.
- **The button.** It wraps `svg.merc-svg` in `<button type="button" class="merc-replay" aria-label="Replay Merc's hello">` inside `.film-merc`. The SVG gets `aria-hidden="true"` while it's inside the button, so its `role="img"` title isn't read twice. Cleanup unwraps it.
- **Look.**
  - `pointer-events: auto` on the button only, because `.film-merc` stays `pointer-events: none` around it.
  - A transparent ground, the 3 px periwinkle focus ring round his box, and `cursor: pointer`.
  - Merc is 93–185 px wide depending on size, so the target is well over 44 px. It sits beside the phone's bezel, clear of the pause control (which is under the phone).
- **What it does.**
  1. The overlay is created with its ground at 0 and fades in to 1 over 0.30 s, covering the page. Merc's SVG moves into the overlay once the ground is opaque.
  2. If `scrollY > 0` (on phones he's below the fold, so the visitor has scrolled), jump to the top instantly under the opaque ground. Use `lenis.scrollTo(0, { immediate: true, force: true })` when Lenis exists, else `scrollTo(0, 0)`. The skip listeners are attached only after the jump.
  3. Play from t = 0.30 (B1).
  4. At the end, focus goes back to the Merc button.
- The replay doesn't touch the session flag. The lesson keeps its own state: if it had ended, the phone still shows its last frame, and its control reads Replay.
- **Open question 5:** the button's label is new UI copy.

---

## 6. The debug hook (frame capture)

With `?introdebug`, and only then, `intro.js` defines:

```js
window.__mercIntro = {
  duration,              // END
  beats,                 // { B0: [0, .4], B1: [.3, .86], … } from the tables above
  seek(t),               // pause and render(t) exactly; Merc stays in the overlay
  play(), pause(),
  finish(),              // the real finish()
  layout(),              // { W, H, S0, G, C, k, P, M } as measured
  frames,                // rAF timestamps recorded while playing (for smoothness stats)
  rig,                   // the rig API bound to Merc (§3.2), for pose tests
};
```

`?introdebug=hold` builds the overlay and holds at t = 0 without playing, so a capture script can step `seek()` every 1/60 s and screenshot. `?introdebug` never ships behind any other switch. It is read from `location.search` only.

---

## 7. Performance

### 7.1 Per-frame work

| Item | What changes per frame | Cost class |
|---|---|---|
| `div.mi-merc` | `transform` (translate, rotate, scale) and `opacity` | Compositor |
| Merc's joints (≤ 20 `g.mr-*`) | the SVG `transform` attribute | Repaints Merc's layer: about 30 shapes with gradients, ≤ 373 × 466 CSS px |
| `canvas.mi-stars` | a 2D redraw: ≤ 196 arcs, ≤ 26 streaks, the shooting star (0–4.05 s only) | One canvas repaint, about 0.3–0.6 ms desktop, ≤ 1.5 ms on an A14 iPhone |
| `svg.mi-trail` | `stroke-dashoffset` on 5 paths, opacity (3.60–4.72) | Repaints the trail's box |
| `.mi-glow`, `.mi-ground`, `.mi-sky` | transform and opacity | Compositor |
| type words (≤ 9 spans) | transform and opacity | Compositor, while moving |
| Hero copy children (6), `.phone` | `translate` and opacity | Compositor, while moving |

- **Main thread:** under 4 ms per frame on a desktop, under 8 ms at a 4× CPU throttle.
- **Writes:** fewer than 40 style or attribute writes per frame, each through a `put()` cache that skips unchanged values, as in `motion.js`.
- **Layout reads:** none per frame (§5.3).
- **Long tasks:** no task over 50 ms. Building the rig and the lookup table is under 2 ms.

### 7.2 Layers and `will-change`

- **`will-change: transform`** goes on `.mi-glow` and `.mi-ground` while the intro runs, and on each hero copy child and `.phone` only during its own emergence window (removed at rest). Text that rests on a composited layer can lose subpixel anti-aliasing, and the final frame must match the page's.
- **Not on `.mi-merc`.** His joints change SVG attributes every frame, so his layer is re-rasterised every frame anyway; `will-change: transform` buys nothing there. Worse, Chrome may keep a `will-change` layer's raster scale from when the layer was created, which for Merc is during the approach at about 0.02–0.1 of his size, so he could look soft at the peak. Without it, his transform changes each frame and Chrome rasterises at the current scale. His box is laid out at SMAX and only ever scaled ≤ 1. check-intro compares a real-time screencast frame at 1.05 s with `seek(1.05)`: the sharpness (mean gradient magnitude over his box) must match within 5%.
- **Never animated:** `filter`, blur, `box-shadow`, `backdrop-filter`, `clip-path`, `mix-blend-mode`, SVG filters, colour, font-weight or letter-spacing.

### 7.3 Canvas or SVG

- **Stars: one canvas.** About 200 particles with per-frame parallax, streaks and the shooting star is a particle job. One canvas means one backing store and no DOM churn. An SVG with 200 circles in three transformed layers would need three composited layers, each with a full-viewport raster. That costs more memory on iOS and can't draw velocity streaks cheaply.
  - The backing store is capped at DPR 2: 390 × 844 × 4 × 4 B ≈ 5.3 MB on an iPhone, 1440 × 900 × 4 × 4 B ≈ 20.7 MB on a 2× laptop.
  - It is freed at the end.
- **The page's sparkles: an SVG clone,** so the handoff is pixel-exact with the page's own `svg.stars`.
- **Trail: SVG.** The path data *is* the logo's path, so it's crisp at any size, and `stroke-dashoffset` reveals it exactly. The same `<path>` provides the lookup table. Its gradient is the logo's own. A canvas trail would need a hand-built gradient along the curve and would blur at the edges.

### 7.4 Mobile Safari

- **Restarted animations.** No `Element.moveBefore()`: moving the SVG restarts its CSS animations. `.mi-rig` (while away) and `.is-greeted` (back home) handle it (§5.4).
- **SVG transforms.** Joints are attributes, not CSS transforms, so they don't depend on WebKit's `transform-box` handling.
- **The individual `translate` property** is supported from Safari 14.1. On older engines `intro.js` checks `CSS.supports('translate', '1px')`; without it, the copy and phone only fade (opacity), with no rise.
- **Dynamic toolbars.** The overlay is `position: fixed; inset: 0`, sized from `innerWidth/innerHeight` at the start. Scrolling ends the intro before the toolbar can collapse.
- **Low Power Mode and ProMotion.** At 30 fps or 120 fps the clock is time-based, so the shot runs the same length.
- **Background tabs.** `visibilitychange → hidden` and `pagehide` → `finish()`. A tab brought back never resumes mid-shot.
- **Storage.** `sessionStorage` is in `try/catch`. Old private modes throw; the intro then plays once per page view.
- **Touch.** `touchstart`/`pointerdown` listeners are passive (no `preventDefault`, so scrolling stays native). The click that iOS synthesises from a skipping tap is swallowed by the one-shot listener in §5.4, so the tap never opens what is under it.
- **Memory.** One canvas at most 5.3 MB, removed at the end. No offscreen canvases or images.
- **Data.** Save-Data isn't exposed in Safari (`navigator.connection` is undefined). Low Data Mode users get the intro; it fetches nothing extra, so that's acceptable.

---

## 8. Verification

### 8.1 `scripts/check-intro.mjs` (new)

> Built in the engineering pass; "As built" lists which of the items below it covers.

Headless Chrome over CDP, the same driver as `check-tokenizer.mjs`. Usage:

```bash
node scripts/check-intro.mjs [url]
```

Sizes: 1440×900, 1280×800, 1920×1080, 1024×768, 1440×700, 768×1024 @2x touch, 1024×1366 @2x touch (iPad Pro portrait: desktop composition), 820×1180 @2x touch (mobile composition), 1180×820 @2x touch, 390×844 @3x (touch, an iPhone UA, `mobile: true`) and 320×568.

1. **The rig.** `build-merc-rig.mjs --check`; the pixel diffs in §3.4 at DPR 2 and 4; `outerHTML` identical after `rig.rest()`.
2. **The end frame.**
   - Load A: `?introdebug`, then `seek(END)` and `finish()`.
   - Load B: session flag set, so no intro.
   - In both, pause the lesson replay at 0 and wait for the idle to end (or `animation: none`).
   - Full-viewport screenshots must be **identical**.
   - Also screenshot at `seek(4.99)` before `finish()` against after it: the swap is invisible, with a max channel delta ≤ 2 on ≤ 0.05% of pixels (Merc's resampling only).
3. **One Merc.** Step `seek()` every 1/60 s over [0, END]:
   - there is exactly one `svg.merc-svg` in the document, and while the intro runs it's inside `.mi-merc`;
   - `.film-merc` has no child;
   - after `finish()` the SVG is back in `.film-merc`.
4. **Skips.**
   - Escape, a wheel, `touchstart`, a click on Skip, Tab past Skip, `resize`, and `visibilitychange`: each removes the overlay within one animation frame.
   - The next screenshot equals the end frame (or, for a wheel, the page scrolled from 0).
   - The h1 is visible and focus is sane.
   - Esc at t = 0.1, 1.0, 2.5, 3.6 and 4.6.
   - A tap at the App Store badge's coordinates at t = 2.5: the overlay goes, and no navigation or new target follows (the click swallow).
   - Tab at t = 1.0: the overlay stays and Skip has focus; Tab again: it ends (§5.6).
   - A `scroll` event at y = 0 and a height-only `resize` (−80 px, coarse pointer) at t = 0.5: the intro keeps playing.
   - After `finish()`, hovering Merc gives a non-zero computed transform on his SVG within 1 s (the re-bob still works).
5. **Bypasses.** No overlay, no `html.intro`, and the page is the static page as it is today:
   - `/#demo`, `/#cta`, `/#reels`, `?tokenizer=money`;
   - reduced motion (also with `?introdebug`);
   - forced colours;
   - Data Saver (`Emulation.setDataSaverOverride`);
   - JS off;
   - the session flag set;
   - Reload and Back.
6. **Failure.**
   - `intro.js` blocked: the page is visible by 1.9 s, with no console error.
   - `gsap.js` blocked: the intro plays and hands off to the static layout.
   - An exception injected into `render()`: the end frame, no overlay.
7. **No requests** after `load` while the intro plays. **No console errors or warnings.**
8. **CLS and LCP** as in §5.6.
9. **No horizontal overflow**, 320–1920, sampled at t = 0.5, 1.02, 1.4, 2.5, 3.8, 4.5 and after the end.
10. **Accessibility.**
    - The AX tree has `#hero-headline` and the badge link from the first sample (t ≈ 0).
    - The Skip button: role button, name "Skip intro", the first Tab stop.
    - The overlay is `aria-hidden`.
    - The Merc replay button's name, and that its replay ends with focus back on it.
11. **Smoothness.**
    - A real-time `Page.startScreencast` at 1440×900 and 390×844 (also at a 4× CPU throttle on mobile). Save the frames.
    - Frame deltas from `__mercIntro.frames`:
      - desktop p95 ≤ 20 ms and no frame over 50 ms;
      - throttled mobile p95 ≤ 34 ms.
    - No long tasks (`PerformanceObserver` `longtask`).

12. **The arrival is an approach, not a pop.** From the stepped frames over 0.30–1.10 s at 60 fps, Merc's rendered height never changes by more than 1.2× between consecutive frames, and the size's rate of change has no sign flip except at the 1.02 peak.
13. **The sparkles hand off exactly.** At 1440×900 (STORY), `seek(3.74)` and `seek(4.26)`: the overlay clone's sparkle positions equal the page's own `svg.stars` positions (0 px), and the document has no duplicate ids.
14. **Nothing clips on mobile.** At 390×844, the bounding box of every non-transparent Merc pixel stays inside the viewport during 1.10–1.85 s.
15. **Lateness.** Cold cache, Fast 4G + 4× CPU at 390×844: the stars or the h1 are visible by 1.5 s after FCP; with `intro.js` delayed 2 s, the curtain fades (no snap: two consecutive screenshots 100 ms apart show partial opacity) and no intro starts.
16. **Merc's sharpness** at 1.05 s in a real-time screencast matches `seek(1.05)` within 5% (§7.2).

### 8.2 `scripts/check-tokenizer.mjs`

- **Its existing loads** run as a visitor's second page view. It calls `Page.addScriptToEvaluateOnNewDocument` to set `sessionStorage['mercurius-intro']`, so every one of its ~144 assertions measures the page exactly as it measures it today.
- **A new block** loads at 1280×900 and 390×844 with the intro **on**, lets it play to 1.0 s, and presses Escape. It then re-runs the card's key assertions:
  - `section.hero` is followed by `#demo`;
  - no request while the card is used;
  - "Try it" lands step 4's h4 within 60 px of the header;
  - no overflow;
  - the card's contrast;
  - CLS.
- Coverage only grows.

### 8.3 Frames for review

- **Stepped frames.** With `?introdebug=hold`, `seek(t)` at 30 fps over [0, END], screenshotted at 1440×900 and 390×844, into the scratch folder. A contact sheet of the beats, an animated WebP made with PIL, and an `.mp4` made with a small Swift AVFoundation (`AVAssetWriter`) script, because ffmpeg isn't installed.
- **Real-time screencasts** of a normal (non-debug) first visit, to judge the motion as a visitor sees it.

### 8.4 Then, as always

- `node scripts/build-site-chrome.mjs --check`
- `build-home.mjs --check`, `build-reels.mjs --check`, `build-tokenizer.mjs --check`
- `npm test` (the marketing tests)
- `check-tokenizer.mjs` and `check-intro.mjs` against a local server

---

## 9. Open questions for the founder

**Decided (founder, 2026-12-17):** the look is approved as built: choreography, timing, poses, sizes, colours, type and composition stay as they are. Questions 2, 3, 4, 5 and 8 are decided as marked below, and question 9 was an engineering problem, solved in the engineering pass ("As built"). Questions 1, 6 and 7 are still open.

1. **GSAP.** The brief says to use the existing GSAP infrastructure (and to consider MotionPathPlugin). This design deliberately doesn't (§1.5): the intro must start before GSAP has downloaded and must work if it fails, so it runs on its own clock with hand-written eases and hand-sampled curves. The scroll film still runs on GSAP, untouched. OK?
2. **Which Merc.** The site's art and the app's Nov 2026 Merc differ clearly (§3.5). This design keeps the site's, the logo's Merc. The blink is a squeeze of his dash eyes. Adopting the app's open eyes would be a site-wide brand change. **Decided: keep the site's Merc art.**
3. **The colour of "Merc."** The brief says lavender. This design uses `var(--sparkle)` (`#C2AEFF`, Merc's sparkle, 9.5:1). The site's headline rule uses `var(--periwinkle)` (`#9DB2FF`, 9.0:1). Which one? **Decided: keep the lavender "Merc." as built (`var(--sparkle)`).**
4. **Mobile ending.** On phones his existing spot is below the fold, so he dives out of frame toward it (§2.4). The alternative is a new, visible perch on the phone's top edge at scroll 0. That would change the static mobile page for everyone, reduced motion and no-JS included. **Decided: keep the dive-out ending.**
5. **New UI text.**
   - "Skip intro";
   - the Merc button's accessible name, "Replay Merc's hello";
   - the intro's two lines, which come from the brief and are on screen only (`aria-hidden`).
   The v3 rule is no new copy without the founder's OK. **Decided: keep "Skip intro" and "Replay Merc’s hello".**
6. **First-visit cost.** First-time visitors see the headline at about 4.0 s, not at first paint, unless they skip, scroll or tap. The metrics (LCP and CLS) are unaffected (§5.6). Is that the trade the founder wants?
7. **Replay scrolls to the top.** A replay from a scrolled position jumps to the top under the curtain, because the shot ends on the hero (§5.7). Fine?
8. **Length.** The shot is 5.0 s, the top of the brief's 4–5 s, to give the tagline about a second of reading time and the finished ? a 0.3 s hold. Shorter is possible only by cutting one of those. **Decided: keep the current length (5.0 s).**
9. **Slow connections (from the final measurements, "As built").** On Lighthouse's slow 4G the shot never plays, yet the curtain hides the painted page for about 1.45 s longer than main (gone at about 3.3 s instead of the h1 showing at about 1.8 s). Options: start the CSS failsafe earlier (it also bounds the fast-4G case, where take-over is 0.6–0.8 s after the gate); have the gate skip the curtain when `navigator.connection.effectiveType` is slower than 4G (Chrome and Android only; Safari doesn't expose it); or make the shot's start not depend on the whole HTML arriving (an inline bootstrap). Each needs a decision before deploy. **Resolved in the engineering pass (no change to the look): the gate skips the shot on connections Chrome rates slow and preloads `intro.js` when it plays; the curtain drops by itself, at once, 0.3 s after its first frame, and `intro.js` never takes over once it has dropped. Measurements in "As built".**

## 10. Build order (each step committed, all checks re-run)

1. **The rig.** `scripts/build-merc-rig.mjs` (and `--check`), the rigged Merc in `index.html`, the rig API at the top of `intro.js` (not yet loaded by the page), the rest-pose pixel diffs (§3.4) and a contact sheet of the key poses.
2. **The gate and curtain.** The head snippet and the first-deferred `intro.js` through `build-site-chrome.mjs`, the curtain, its fade and failsafe in `home.css`, the bypasses, and the `check-intro` bypass, lateness and failure items.
3. **The desktop shot.** `render(t)` B0–B9, with the stars, burst, trail and type; the end-frame identity at 1440×900 and 1280×800; the debug hook; stepped frames and a contact sheet.
4. **Integration.** `finish()` and the ledger, the skips (with the click swallow and the scroll/resize thresholds), focus, and `motion.js`'s two hooks (the lesson hold and the foot veil); the end frame at every desktop-composition size, including v2 at 1440×700 and the iPads.
5. **The mobile composition.** 390×844 @3x, 768×1024 and 820×1180; the loop clamp; the off-screen handoff; touch skip.
6. **Replay through Merc.**
7. **The full check pass.** Real-time screencasts, smoothness numbers, docs updated (`marketing-site.md`, `marketing-home-v2.md`).