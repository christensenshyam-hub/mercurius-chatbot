# Merc's opening cinematic ("Hey, I'm Merc.")

Production design for the homepage's opening shot. A 4.7-second, full-viewport scene: a shooting star in a layered starfield turns out to be Merc flying at the camera. He does a somersault, settles, blinks, tilts his head and waves while "Hey, I'm Merc." and "Let's figure out AI together." appear. Then he notices the right side of the frame, dips and launches. His trail briefly draws the Mercurius question mark. The intro type dissolves, the hero copy comes up, the phone rises, and Merc lands in the spot he already has beside the phone. It is **one continuous shot**: no cut, no flash, and only one Merc.

Status: design only (branch `site/merc-intro`, based on main `a235990`). Nothing in `marketing/` has changed yet. The rules in `docs/marketing-site.md` and `docs/marketing-home-v2.md` (both "Rules that do not bend" and "v3 motion") still apply. Where this document seems to conflict with them, they win.

Source note: the founder's brief was supposed to be at `scratchpad/merc-intro-brief.md`, but that file wasn't there when this was written. This design follows the brief's summary as given in the task (quoted in §0). Check it against the full brief before building (§9, open question 1).

---

## 0. The brief, as received

- **Length.** A 4–5 s, full-viewport opening shot on the homepage.
- **Opening.** A shooting star in a layered starfield turns out to be Merc flying at the camera. When introduced, he is 40–50% of the viewport's height.
- **Greeting.** A playful aerial turn. He settles, blinks, tilts his head and waves while two lines appear:
  - "Hey, I'm Merc." in Fraunces, with "Merc" in italic lavender;
  - "Let's figure out AI together." in Inter.
- **Handoff.**
  - He notices the right side, dips, and launches on a curved path. His glowing trail briefly draws a question mark: the Mercurius logo.
  - The intro type dissolves, the homepage headline and buttons come up, and the hero phone rises.
  - Merc settles into his existing spot beside the phone.
  - All of this is one continuous shot: no cut, no flash, no second Merc.
- **Mobile.** A separate vertical composition, with Merc still large.
- **When it plays.**
  - Once per browser session, on the homepage only.
  - A discreet "Skip intro" button. Scrolling, a tap or Escape finishes it at once. It never traps the visitor.
  - Replay by interacting with Merc.
- **When it is skipped.** Deep links (`#hash`), `prefers-reduced-motion`, and Save-Data / Data Saver.
- **Other rules.**
  - Muted.
  - The site still works if the intro fails.
  - No artificial loading delay and no layout shift.

## 1. Principles

1. **The intro is a layer, not a page state.** It lives in one fixed overlay plus a few reversible inline styles. The page underneath is the normal page, laid out, painted and in the accessibility tree from the first paint. When the intro ends (normally or by skipping), the overlay is removed and every inline style it wrote is restored from a ledger. The result is the same DOM, at the same pixels, as a visit with no intro (§5.4).
2. **One Merc, really one.** The hero's own `svg.merc-svg` element (inside `.film-merc[data-hero-merc]`) is moved into the overlay at the start and back into its slot at the end. There is never a copy. While he is away the slot is empty.
3. **Time-based and pure, like the v3 scenes.** The whole intro is one function, `render(t)`, of one clock `t ∈ [0, END]` (END = 4.70 s on desktop, 4.70 s on mobile). Nothing depends on a previous frame. That makes the following trivial and exact:
   - skip = `render(END)` + teardown;
   - debug seek = `render(t)`;
   - a frame-perfect test = seek and screenshot.
   This mirrors `motion.js`'s scene kit (`beat()`, `smooth()`, the `put()` write cache), applied to a time clock instead of a scroll clock.
4. **Compositor-friendly by default.** Animate transform and opacity. A few things repaint each frame on purpose, and are budgeted in §7:
   - Merc's SVG joints;
   - the star canvas;
   - the trail's `stroke-dashoffset`.
   No `filter`, blur, `box-shadow`, `backdrop-filter` or `mix-blend-mode`.
5. **No new dependency.** GSAP isn't required: the intro runs on `requestAnimationFrame` with its own eases. The question-mark path is sampled by hand from the logo's SVG path (a lookup table built once with `getPointAtLength`). MotionPathPlugin is not needed, and `scripts/vendor-gsap.mjs` doesn't change. If GSAP fails to load, the intro still plays and then hands off to the static page.

---

## 2. Storyboards

### 2.1 Shared conventions

- **Viewport.** `W × H` is the viewport size (`innerWidth × innerHeight`) when the intro starts. The overlay covers it all, including the sticky header (94 px), which is under the overlay's ground until the handoff.
- **Merc's size.** `S0` is Merc's height at his introduction (the hover beat):
  - desktop: `S0 = 0.45 H`;
  - mobile: `S0 = min(0.45 H, 1.0 W)`.
  - His width is `0.8 × height` (240 × 300 art).
  - His largest size, `SMAX = 1.15 S0`, comes for a moment on arrival.
- **Merc's box.** In the overlay, Merc sits in `div.mi-merc`, laid out at `0.8 SMAX × SMAX` CSS px. Every flight scale is ≤ 1, so the SVG is never upscaled from a smaller raster (§7.2). Positions below are the centre of his root joint, art point (120, 170): the middle of the toga.
- **Camera.** A virtual 2D camera with three star depths: far `d = 0.15`, mid `d = 0.45`, near `d = 1`.
  - A *dolly* scales each layer about the vanishing point `VP` by `1 + 0.35·d·k`.
  - A *pan* moves each layer by `−p·d`.
  - Merc's own scale comes from a perspective depth `z`: `s = 1.15 / z`, with `z` running 25 → 1.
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

**Which composition runs.**
- **Desktop:** landscape (`W ≥ H`) and `W ≥ 900`.
- **Mobile:** portrait, or `W < 900`. This covers 768×1024 tablets in portrait.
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
- In the logo, Merc's head sits at the centre of the bowl. Here the bowl is drawn round the phone's screen: the app's questions are what the mark is about.

**Placing it on screen.** Map with `Q(p) = C + k·(p − (200, 185))`.

| | Desktop | Mobile |
|---|---|---|
| `r` | `0.5·P.w` (the bowl is as wide as the phone) | `0.34·W` |
| `k` | `r / 132` | `r / 132` |
| `C` | `(P.cx − 0.18·P.w, P.top + 0.36·P.h)` | `(0.5·W, 0.40·H)` |

| Point (mark units) | 1440×900 (k 1.239) | 1280×800 (k 1.061) | 390×844 (k 1.005) |
|---|---|---|---|
| Bowl centre C (200, 185) | 1050.6, 361.8 | 979.6, 325.8 | 195.0, 337.6 |
| Hook tail (75.96, 230.15): Merc enters here | 897.0, 417.7 | 848.0, 373.6 | 70.4, 383.0 |
| Top of bowl (200, 53) | 1050.6, 198.3 | 979.6, 185.8 | 195.0, 205.0 |
| Arc end (293.34, 278.34) | 1166.2, 477.4 | 1078.6, 424.8 | 288.8, 431.4 |
| Stem end (200, 348) | 1050.6, 563.7 | 979.6, 498.6 | 195.0, 501.3 |
| Dot (200, 418), radius 34k | 1050.6, 650.4 (r 42) | 979.6, 572.9 (r 36) | 195.0, 571.7 (r 34) |
| Merc's slot centre (landing) | 907.5, 728.0 | 856.0, 639.0 | 71.5, 1161 (below the fold) |

**Stroke.**
- Core width `0.45 × 28k` (15.6 px at 1440). Glow: the same path at `2.2×` the core width and 0.28 opacity.
- Both use the logo's `rg` gradient (`gradientUnits="userSpaceOnUse"` over the bowl's box), with `stroke-linecap: round`.
- No SVG filter.

**How it plays.**
- The trail is revealed by `stroke-dashoffset`, with its leading end exactly at Merc's root, so it reads as his wake.
- The dot is the logo's sparkle. It blooms as Merc passes through it on his way down.
- On desktop the bowl sits over the area where the phone's screen will be, the phone rises into it, and the stem leads straight down to Merc's slot. A check overlay of this geometry on the real 1440×900 frame is in the scratch folder (`plan-1440x900.png`).

### 2.3 Master timeline: desktop (1440×900, 1280×800; END = 4.70 s)

Times are seconds on the intro clock. Eases:
- `out` = `cubic-bezier(.22,1,.36,1)`, the site's text-grammar ease;
- `io` = smoothstep;
- `back` = back-out(1.6);
- `spring` = a damped spring (ζ 0.55, settling within the window).

| # | t (s) | Beat | Camera, stars, light | Merc (pose keys in §2.5) | Type and page |
|---|---|---|---|---|---|
| B0 | 0.00–0.40 | **Open.** The CSS curtain (§5.2) becomes the overlay's ground (same `--night`, so nothing changes visibly). | Stars fade in by depth: far 0–0.30, mid 0.10–0.35, near 0.15–0.40. Slow forward drift: dolly `k` 0 → 0.04. | Not visible. | Everything hidden under the ground. "Skip intro" at 0.7 opacity from t = 0. |
| B1 | 0.30–1.00 | **Shooting star.** A 3 px white core with a tapered streak (90 px at the start) appears at `O = (0.88W, 0.10H)` and curves (quadratic, control `(0.80W, 0.38H)`) to `G = (0.5W, 0.40H)`. | Dolly speeds up: `k` 0.04 → 0.55 (power2.in). Near stars stretch into streaks pointing from `VP = G`, length ∝ `d`·speed. | `z` 25 → 1.0 with `u = power2.in(progress)`; `s = 1.15/z`. Pose **P0 Star** to **P1 Incoming**. Opacity 0 until 0.70. | — |
| B1′ | 0.70–0.95 | **Resolve.** The star turns out to be Merc. | Merc's glow halo (`--glow-merc`, which follows him) comes up 0 → 0.9. | Core opacity 1 → 0 while Merc's 0 → 1. At 0.70 he's about 0.11 SMAX (about 50 px at 1440), so his silhouette reads as soon as he appears. The streak becomes his fading wake. | — |
| B1″ | 0.95–1.10 | **Arrival** at camera. | Dolly holds at 0.55. Streaks shorten as he brakes. | Scale peaks at **1.15 S0** (0.52 H) at 1.05, banked −14°. Fast flap (7 Hz, ±22°). Arms out, legs splayed. **P1** | — |
| B2 | 1.10–1.60 | **Aerial turn: a somersault.** | Dolly eases back 0.55 → 0.20. Glow 0.9 → 0.6. | Root turns −14° → −374° (one full counter-clockwise turn), `io`. His root travels a small circle (radius 0.06H, centre `G − (0, 0.06H)`). Scale 1.15 → 1.06 S0. Wings, arms and legs tucked. **P2 Tuck** | — |
| B2′ | 1.60–1.80 | **Brake and settle.** | — | Root −14° → 0° on `spring` (overshoot to +4° at 1.70). Scale 1.06 → 1.00 S0. Wings flare, then settle. Legs extend. **P3 Brake** to **P4 Hover**. | — |
| B3 | 1.80–2.05 | **Hover and blink.** | Stars at rest; dolly 0.20. | Bob ±0.006H at 1.6 Hz, through 2.95. Idle flap ±6° at 2.4 Hz. **Blink** 1.86–2.02: close 1.86–1.92, hold to 1.95, open by 2.02. **P4** | — |
| B4 | 2.05–2.35 | **Head tilt and line 1.** | — | Head 0° → −9° (`back`, 2.05–2.25). Eyes look at the camera. **P5 Tilt** | "Hey," 2.08, "I'm" 2.15, "*Merc.*" 2.24 (lands on the tilt's peak). Each word rises 24 px and fades in over 0.45 s (`out`). |
| B5 | 2.30–2.95 | **Wave and line 2.** | Merc's sparkle twinkles, 2.40–2.80. | Upper arm 0° → −150° (`back`, 2.30–2.48). Elbow −10° ± 20° at 3.2 Hz (2.48–2.85, two waves). Arm comes down −150° → −20° (2.85–3.00). Head −9° → −3°. **P6 Wave** | "Let's figure out AI together." comes in word by word from 2.45 (45 ms apart, each 0.4 s; done by 2.80). |
| B6 | 2.95–3.12 | **Notice.** | — | Head −3° → +7°. Eyes slide +3 units to his right (screen right, toward where the phone will be). Root leans +6°. The bob stops. **P7 Notice** | — |
| B6′ | 3.12–3.26 | **Dip** (the wind-up). | — | Root drops 0.035H. Squash to sx 1.06 / sy 0.90 about the feet. Wings raised and folded, arms tucked. **P8 Dip** | — |
| B7 | 3.26–3.40 | **Launch.** | Pan starts: `p` 0 → 0.03W to the left, against his flight. | Stretch to sx 0.95 / sy 1.10, then back to 1. He accelerates along a cubic from `G` to the **hook tail**, flying *away* from camera: scale 1.0 → 0.50 S0. Bank toward the tangent. **P9 Launch** | Type dissolves: line 2 from 3.26, line 1 from 3.32. Words rise 16 px and fade over 0.28 s, 30 ms apart. Gone by 3.62. |
| B7′ | 3.40–3.95 | **The question mark.** | Pan holds. Near and mid stars fade 1 → 0 (3.35–3.85). The far layer cross-fades into the page's own sparkles (§3.3). | Rides the ? lookup table by arc length, `u` 0 → 1 (`sine.inOut`). Bank = clamp(turn rate × 0.09, ±28°). Flap 8 Hz ±20°. His height shrinks linearly with `u`, from 0.50 S0 at the hook's tail to 1.15 × `M.h` at the stem's end. **P10 Flight** | Trail drawn behind him (dash offset follows `u`). |
| B8 | 3.45–3.90 | **The world comes in.** | Ground opacity 1 → 0. Under it the page is already there: header, rings, stars, glow. | — | Hero copy comes up (§5.5), 0.6 s each, rising 28 px, `out`: pill-tag 3.58, h1 3.66, deck 3.76, lede 3.84, `.cta-row` 3.92, fine print 4.00. Done by 4.60. |
| B8′ | 3.60–4.35 | **The phone rises.** | — | — | `.phone` moves up 0.12H → 0 (power3.out). Opacity 0 → 1 over 3.60–3.95. |
| B8″ | 3.90–4.30 | **Trail out, dot in.** | Trail opacity 1 → 0 (3.90–4.20). | — | The dot sparkle blooms at its point (3.92–4.30): scale 0 → 1 → 0.8, rotate 0 → 45°, opacity 0 → 1 → 0. |
| B9 | 3.95–4.50 | **Descent.** | Pan returns 0.03W → 0 (`io`). Glow 0.6 → 0, handing over to the page's own glow behind the phone. | A cubic from the stem's end: `P1 = dot + (0, 0.04H)`, `P2 = M.c + (0.06W, −0.10H)`, `P3 = M.c`. Ease: power2.out. Scale → `M.h / SMAX` (0.352 at 1440). Bank → 0. Wings flare to brake (3.95–4.30), then fold to rest (4.30–4.50). **P11 Descent** | The foot (pause control and caption) comes up through the veil (§5.5), 4.10–4.50, rising 16 px. |
| B9′ | 4.45–4.62 | **Land.** | — | Squash about the feet: sy 0.96 / sx 1.03 at 4.50 → 1/1 at 4.62 (`spring`). Every joint → 0. **P12 Rest** | — |
| — | 4.62–4.70 | **Hold.** The overlay frame now equals the page's scroll-0 frame. | — | Exactly the art. | At 4.70, `finish()` (§5.4). |

Geometry at the beat boundaries:

| | 1440×900 | 1280×800 |
|---|---|---|
| S0 / SMAX (px tall) | 405 / 466 | 360 / 414 |
| `div.mi-merc` layout box | 373 × 466 | 331 × 414 |
| Greeting centre G | 720, 360 (Merc 558–882 × 158–563) | 640, 320 (496–784 × 140–500) |
| "Hey, I'm Merc." | centred, top at 603: Fraunces 600, the h1's size (72 px), line-height 1.04 | top at 536, 72 px |
| "Let's figure out AI together." | centred, 16 px under line 1: Inter 500, 22 px/1.4, `--ink-body` | the same |
| Shooting star O → G | (1267, 90) → (720, 360), control (1152, 342) | (1126, 80) → (640, 320), control (1024, 304) |
| Merc at hook tail / stem / landing | 0.50 S0 = 203 px → 189 → 164 (`M.h`) | 180 → 161 → 140 |
| Final wrapper scale | 164 / 466 = 0.352 | 140 / 414 = 0.338 |

**Why this composition.**
- The greeting is a centred title card. It's the one moment the page is only about Merc, and it rhymes with the reels' end cards.
- The intro's display line is set at exactly the h1's size and weight. It leaves upward just as the h1 comes up 0.3 s later on the left, so the type hands over too.
- Merc "notices the right side" because the right side is where the phone is about to arrive, and he launches toward it.
- The question mark is drawn over the empty space the phone rises into. Its stem points to the place he lands.

**Other desktop sizes.** 1920×1080, 1024×768 and the short v2 sizes such as 1440×700 use the same formulas. Every handoff value is read from the live layout, so nothing is tuned per size. On short windows, if `G.y + S0/2 + 0.045H + 113 > H`, shrink `S0` until the two type lines fit with a 24 px margin. This is the only clamp.

### 2.4 Master timeline: mobile (390×844 @3x; END = 4.70 s)

This is a separate vertical composition. Same beats, different staging:

| Element | Mobile value (390×844) |
|---|---|
| S0 / SMAX | 380 / 437 px tall (304 / 350 wide). Merc fills 78% of the width at the hover. |
| Greeting centre G | `(0.5W, 0.37H)` = (195, 312). Merc 43–347 × 122–502. |
| "Hey, I'm Merc." | Centred, top at 530. Fraunces 600, 40 px (the h1 is 43 px; this keeps the intro line's area under the h1's, §5.6). |
| Line 2 | Inter 500, 18 px/1.4, top at 588. |
| "Skip intro" | Bottom right, `right: max(16px, env(safe-area-inset-right))`, `bottom: max(16px, env(safe-area-inset-bottom))`. |
| Shooting star | From `(0.92W, 0.06H)` = (359, 51), control `(0.70W, 0.30H)`, to G. |
| Somersault | Circle radius 0.04H, so he stays inside the 390 px width. |
| Notice (B6) | He looks **down and to the right**, toward where the phone will come up from the bottom edge: head +5°, eyes +2 right and +2 down. Root lean +4°. |
| Launch (B7) | From G to the hook tail (70, 383). Scale 1.0 → 0.42 S0 (160 px; close to the slot's 136). |
| ? flight | Bowl `C` = (195, 338), r 133 (§2.2). |
| Type dissolve | 3.26–3.62, as on desktop. |
| Ground fade | 3.45–3.90. |
| Hero copy comes up | **0.1 s later than desktop**: pill 3.68, h1 3.76, deck 3.86, lede 3.94, CTA row 4.02, fine print 4.10 (done 4.70). The trail fades first (3.75–4.05), so its glow and the copy share at most about 0.25 s, the glow already fading. |
| Phone rises | 3.70–4.45, from 0.20H (+169 px, below the fold) to its scroll-0 place (top 698), opacity 0 → 1 over 3.70–4.05. |
| Descent | From the stem's end, a cubic `P1 = (0.30W, dot.y + 0.10H)` = (117, 656), `P2 = (0.12W, M.cy − 0.30H)` = (47, 908), `P3 = M.c` = (71.5, 1161). He dives past the phone's top-left corner and **leaves the frame at the bottom at about 4.30**. Scale → `M.h / SMAX` = 0.311. |
| Land and hold | Off screen (4.45–4.70); the handoff in §5.4 happens while he's out of view. |
| End frame | The page's scroll-0 frame: copy, the top 146 px of the phone, **and no Merc**. He is in his slot below the fold, where he has always been on phones. |

Mobile's honest compromise: at scroll 0 on a phone, Merc's existing spot (y 1093) is below the fold. So the shot ends with him diving down beside the phone, which doubles as a "scroll" cue, and the handoff happens out of view. This keeps the static page exactly as it is. The alternative is to give him a new, visible perch on phones, which changes the static page for everyone; it is open question 4 (§9).

### 2.5 Key poses (joint angles)

- **Units.** Joints and pivots are in the 240 × 300 art grid (§3.1). Angles are in degrees; positive is **clockwise on screen** (SVG's convention).
- **Wing angle φ.** Positive is the down-stroke (spread). The left wing gets `rotate(−φ)` and the right `rotate(+φ)`.
- **Right arm.** Merc's left, the arm on the viewer's right. Negative angles swing it out to the viewer's right and up; the existing `merc-wave` keyframes use −14°.
- **Left arm.** The value is added to its baked 10°. Positive swings it out to the viewer's left.
- **Hips.** Positive on the left leg and negative on the right is a splay.

| Pose | Root rot | Squash sx/sy | Head | Eyes (blink sy; look dx,dy) | Wings φ | R arm upper / elbow | L arm Δ | Hips L / R | Drape skewX | Sparkle |
|---|---|---|---|---|---|---|---|---|---|---|
| P0 Star (0.30) | 0 | 1/1 | 0 | 1; 0,0 | −10 (folded) | 0 / 0 | 0 | 0 / 0 | 0 | 1 |
| P1 Incoming (1.05) | −14 | 1/1 | −4 | 1; 0,0 | 7 Hz ±22 about +8 | −35 / −10 | +25 | +12 / −12 | +4 | 1 |
| P2 Tuck (1.10–1.60) | −14 → −374 | 0.98/0.94 | 0 | 1; 0,0 | −16 (tucked) | −8 / −20 | +6 | +6 / −6, legs sy 0.92 | +5 → −5 | 1 |
| P3 Brake (1.70) | +4 (spring) | 1/1 | +3 | 1; 0,−1 | +30 (flared) | −20 / 0 | +15 | 0 / 0 | −3 | 1 |
| P4 Hover (1.80–2.05) | 0 | 1/1 | 0 | blink 1→0.12→1 at 1.86–2.02; 0,0 | ±6 at 2.4 Hz | 0 / 0 | 0 | 0 / 0 | 0 | 1 |
| P5 Tilt (2.25) | 0 | 1/1 | −9 | 1; −1,0 | ±6 | 0 / 0 | +4 | 0 / 0 | 0 | 1 |
| P6 Wave (2.48–2.85) | 0 | 1/1 | −3 | 1; 0,0 | ±6 | −150 / −10±20 at 3.2 Hz | +6 | 0 / 0 | 0 | twinkle: s 1→1.4→1, rot 0→45° |
| P7 Notice (3.10) | +6 | 1/1 | +7 | 1; +3,0 (mobile +2,+2) | ±4 | −20 / 0 | +4 | 0 / 0 | 0 | 1 |
| P8 Dip (3.24) | +4 | 1.06/0.90 | +4 | 1; +3,0 | −24 (raised) | +5 / −10 | −5 | +4 / −4, legs sy 0.92 | +2 | 1 |
| P9 Launch (3.34) | bank, toward the tangent | 0.95/1.10 → 1/1 | +2 | 1; +2,0 | +10 (down-stroke) | +20 (trailing) / +10 | −20 | −10 / +10 | −5 | 1 |
| P10 Flight (3.40–3.95) | bank ±28 (clamped) | 1/1 | bank × 0.25 | 1; follows travel ±2 | 8 Hz ±20 about +6 | +15 / +5 | −15 | −8 / +8 | ±4 at 4 Hz | 1 |
| P11 Descent (3.95–4.30) | bank → 0 | 1/1 | 0 | 1; 0,0 | +28 (brake) → 0 | −10 → 0 / 0 | +8 → 0 | 0 / 0 | → 0 | 1 |
| P12 Rest (≥ 4.62) | 0 | 1/1 | 0 | 1; 0,0 | 0 | 0 / 0 (the original single-piece arm shows again) | 0 | 0 / 0 | 0 | 1 |

**Wing and arm motion.**
- Oscillations are `A(t)·sin(2πft + φ0)`, with the amplitude `A(t)` eased in and out over 0.12 s at each window's edges, so no joint ever snaps.
- The right arm's two-piece rig (§3.2) shows only while either of its angles is non-zero. The swap happens at frames where both are exactly 0, so it can't be seen.

### 2.6 Stars, light and the shooting star

- **Star canvas.** One `canvas.mi-stars`, drawn every frame from 0 to 3.85 s, then cleared and hidden.
  - Its backing store is `W × H × min(devicePixelRatio, 2)²`.
  - Stars come from a seeded PRNG (mulberry32, a fixed seed), so frames are deterministic for the tests.
- **Counts.**

| Layer (depth) | Desktop | Mobile | Size and alpha | Behaviour |
|---|---|---|---|---|
| Far (0.15) | 110 | 70 | radius 0.5–1.1 px, alpha 0.25–0.60 | Twinkles: alpha ±20% at 0.3–0.8 Hz per star. |
| Mid (0.45) | 60 | 36 | radius 0.8–1.5, alpha 0.35–0.75 | Dolly and pan by depth. |
| Near (1.0) | 26 | 16 | radius 1.2–2.2, alpha 0.5–0.9 | Becomes radial streaks from `VP` during B1. Length = `min(140, 0.9·speed·d)` px. |

- **The page's own sparkles.** The hero's `svg.stars` (10 four-point sparkles, plus `g.s-low`) aren't on the canvas. A clone of that SVG sits in the overlay, at the original's position (read from its rect at the start). It shares the far layer's dolly and pan, which are back at rest by 3.45. When the ground fades, the clone is pixel-for-pixel over the page's own sparkles, so nothing changes. It's removed at the end. (It is a picture of stars, not Merc, so "no duplicate Merc" still holds.)
- **The shooting star.** It is drawn on the canvas: a radial-gradient core (white → `#C2AEFF` → transparent, radius 3–6 px) and a tapered streak along its velocity (a linear gradient `#FFFFFF` at alpha 0.9 → `#9DB2FF` at 0). From 0.70 its core fades as Merc fades in at the same point. No white flash: the core never covers more than 12 px, and the halo peaks at 0.9 × `--glow-merc` (already a soft purple).
- **Light.** `div.mi-glow` is a `--glow-merc` radial at 1.9 × Merc's width that follows his root (transform plus opacity):
  - 0 → 0.9 on arrival;
  - 0.6 while he hovers;
  - → 0 during the descent, while the page's own glow behind the phone comes in with the ground's fade.
  There is no rim light on the SVG (it would mean a filter).
- **Trail.** As in §2.2, the trail's lit end is at Merc's root, and it is drawn under him.

### 2.7 Type

- **Markup.** `p.mi-hey` and `p.mi-sub` sit in the overlay (`aria-hidden`). Words are wrapped in spans at build time. These are short, fixed strings, so this isn't a split of page copy.
- **"Hey, I'm Merc."** `font: 600 var(--fs-display)/1.04 var(--font-display)` (the h1's tokens). On mobile it's 40 px (§2.4). "Merc." is an `<em>` (italic) in **lavender `#C2AEFF`**: Merc's own sparkle colour, 9.5:1 on `--night`. The site's rule for italic headline endings is periwinkle `#9DB2FF` (9.0:1); see open question 3.
- **"Let's figure out AI together."** Inter 500, `--ink-body` (`#E7EBFA`, 15.5:1).
- **Apostrophes.** Straight, as in the brief and the hero's deck.
- **Fonts.** Both faces are already loaded by the page: the h1's `em` is Fraunces italic and the lede is Inter. There's no extra request. If Fraunces hasn't arrived by 2.05 s, the line shows in the metric-matched "Fraunces Fallback" face, just as the h1 does.

---

## 3. The rig

### 3.1 The art and its layers

The site's Merc is the 240 × 300 drawing from the "Mercurius Social Ad" canvas. `marketing/assets/brand/merc.svg` stacks the 7 layers from `merc/`, and the same paths are inlined in `index.html` as `.film-merc svg.merc-svg` (gradient ids `mercs-*`). The logo mark uses the same head and wings.

| Layer (group) | Contents | Bounds (art units) |
|---|---|---|
| 1 `g.merc-wing-l` | wing path and quill stroke (gradient `mercs-wing-left-gw`) | x 37–88, y 19–107 |
| 2 `g.merc-wing-r` | mirrored | x 152–203, y 19–107 |
| 3 `g.merc-body` | **left arm** (rect 62,160 15×62 `rotate(10 70 162)`), legs (99,240 and 125,240, 16×28), feet (87,262 and 121,262, 32×17), neck (110,138 20×22), toga (77,142 86×104 rx 26), overfold path, two fold lines, belt, buckle and its highlight | x 62–163, y 138–279 |
| 4 `g.merc-arm` | **right arm**: one rect 157,140 18×68 rx 9, gradient 0 → 1 | x 157–175, y 140–208 |
| 5 `g.merc-head` | face (to y 146), cap (to y 82), headband 68,73 104×21, mouth | x 68–172, y 31–146 |
| 6 `g.merc-eyes` | two bars 16×4 at y 97 and two lash lines at y 106 | x 92–148, y 97–107 |
| 7 `g.merc-sparkle` | the 4-point sparkle at (204, 58), scale 0.45 | x 195–213, y 49–67 |

### 3.2 Joints, pivots, and what gets wrapped or redrawn

The rig is built **at runtime** by `intro.js`, `rig(svg)` → `unrig(svg)`. The static markup in `index.html` and the file `merc.svg` stay byte for byte the same, so the no-JS, reduced-motion and Save-Data pages can't change. Joint transforms are written as SVG `transform` **attributes** on new `g.mi-*` wrapper groups, as `rotate(a cx cy)` / `translate()` / `matrix()`. Attributes are the most consistent across Safari and Chrome, and need no `transform-origin` or `transform-box`. The original groups are never transformed by the rig. While Merc is in the overlay, `.mi-rig .merc-svg g { animation: none }` turns off styles.css's one-time idle keyframes, which would otherwise fight the rig. They live in CSS on the original groups, so they never touch the wrappers either.

| Joint | Wraps | Pivot | Notes |
|---|---|---|---|
| root | (the HTML `div.mi-merc` around the SVG) | (120, 170): `transform-origin: 50% 56.667%` | Flight translate, scale and bank: the only compositor transform. |
| squash | `g.mi-squash` round everything | (120, 279), the soles | sx/sy for the dip, launch and landing. |
| hips L / R | `g.mi-leg-l` = left leg + left foot; `g.mi-leg-r` = right leg + right foot | (107, 242) / (133, 242) | Changes the paint order from legL, legR, footL, footR to legL, footL, legR, footR. Safe: the left foot (x 87–119) and the right leg (x 125–141) don't overlap. |
| left arm | `g.mi-arm-l` round the left-arm rect | (70, 162) | The rect keeps its own `rotate(10 70 162)`; the wrapper adds Δ. It stays first in the body group, behind the toga. |
| drape | `g.mi-drape` round the overfold path | (116, 160) | `skewX` ±5 for flutter. Paint order unchanged. |
| head | `g.mi-head` = wing L, wing R, head, eyes, sparkle (each still in its original group), placed **after** the body | (120, 142), the neck | Moves the wings from first to after the body. At rest no wing pixel touches the body (wings end at y 107; the body starts at y 138). Over P0–P12 the head turns at most ±12° about (120, 142), so a wing's lowest point moves at most about 9 units and stays above y 120. |
| wings L / R | `g.mi-wing-l` round `g.merc-wing-l`, and so on, inside `mi-head` | (86, 84) / (154, 84), where each wing meets the headband (the same origins as `styles.css`) | Flap φ. |
| eyes | `g.mi-eyes` round `g.merc-eyes` | (120, 102) | Blink = `scale(1, sy)` about the pivot. Look = `translate(dx, dy)`, |dx| ≤ 3 and |dy| ≤ 2, so the eyes never leave the face (x 80–160). |
| sparkle | `g.mi-sparkle` | (204, 58) | Twinkle and bloom. |
| right arm | `g.merc-arm` (the original single rect, shown at rest) **plus** rig-only `g.mi-arm-r`, placed **after** `mi-head` | shoulder (166, 146); elbow (166, 181) | See below. Placing it after the head puts the raised wave in front of the right wing, which is what it should look like. At rest the arm (y ≥ 140) touches neither the face (x 157 is at y ≈ 130 on the face's curve) nor the wing (y ≤ 107). |

**Redrawn: one part only.** The right arm needs an elbow for the wave. Merc's arms have no drawn hand (they end in a rounded tip), so **the "hand" is the forearm's rounded end**. No mitten or fingers are added, which keeps the character the same.
- The rig-only arm is two rounded rects:
  - upper arm: x 157, y 140, 18 × 50, rx 9 (the shoulder joint);
  - forearm: x 157, y 172, 18 × 36, rx 9, nested inside the upper arm's group (the elbow joint, pivot (166, 181)).
- Both use one gradient, `mi-arm-g`, `gradientUnits="userSpaceOnUse"` from (0, 140) to (0, 208), `#5D5CF4` → `#7337E5`. These are exactly the original's bounding-box colours, and they rotate with each piece.
- The two rects overlap between y 172 and 190. Each is full width wherever the other is curving, so the union's outline is the original rect's.
- Only the anti-aliasing at the overlapping vertical edges can differ (slightly denser). That's why the rig arm shows **only** while the arm is bent or raised, and the original rect shows at rest. The swap happens at a frame where both are in the rest pose, so it can't be seen.

**Not redrawn.**
- The eyes: a blink is the dash eyes squeezed (sy 0.12), so the bars and lash lines close to one line at y ≈ 102.
- The toga and belt: rigid, apart from the drape's skew.
- The head, wings and feet.

**The rest pose stays identical.**
1. `rig()` only wraps elements in new groups, never edits an attribute, and adds the hidden arm. At rest every wrapper's transform is the identity (the attribute is absent, not `rotate(0)`).
2. `unrig()` puts every node back in its original order and removes the wrappers and the rig arm. `svg.outerHTML` after `unrig()` must equal the string saved before `rig()`; `check-intro` asserts this.
3. **Pixel diff, threshold 0.** In headless Chrome at device pixel ratios 1, 2 and 3, screenshot the clip of:
   - (a) `merc.svg` drawn standalone at the hero slot's size;
   - (b) the page's slot Merc with no intro (idle finished, `animation: none`);
   - (c) the rigged Merc at rest, inside the overlay, placed onto the slot;
   - (d) the Merc after `unrig()`, back in the slot.
   (b), (c) and (d) must match exactly. (a) against (b) is the reference that the inline art is the file's art. Any differing pixel fails the check. If a change ever produces one, fix the rig, not the threshold.

### 3.3 Compared with the app's Merc (the Nov 2026 helmet): flagged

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
| `marketing/intro.js` (**new**) | Everything in this document: the eligibility re-check, the overlay, the rig, `render(t)`, skip and finish, replay, the debug hook. Lower-case single-word name (`/[a-z]+\.js/`). Budget: ≤ 16 KB raw, ≤ 6 KB gzipped. No dependencies. |
| `marketing/home.css` | A new "Opening shot" section: the curtain and its failsafe, the overlay and its layers, Skip and replay buttons, `.mi-rig`, the `.is-greeted` idle suppression, and forced-colours and print rules. Overlay rules are scoped to `.merc-intro` (it sits outside `main.home`). Merc's own rules stay scoped as they are. |
| `marketing/motion.js` | Two small hooks (§5.5): the lesson's replay waits for the intro, and the hero's foot (pause control and caption) reads the intro's veil while the hero scene owns those elements. It also hides the Merc replay button when his pose fades to 0. Nothing else changes. |
| `scripts/build-site-chrome.mjs` | `index.html` only: (1) the inline gate snippet in the head (§5.2), right after the viewport meta; (2) `<script src="/intro.js?v=${INTRO_V}" defer>` between `lenis.js` and `motion.js`; (3) a new `INTRO_V = '1'`, with `HOME_CSS_V` → 4 and `MOTION_V` → 4. Then run `node scripts/build-site-chrome.mjs` and its `--check`. |
| `index.html` | Nothing by hand. The head snippet and script tag come from the generator. The Merc SVG, the hero and `#demo` are untouched. |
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
    <canvas class="mi-stars"></canvas>
    <svg class="mi-sky">(clone of the hero's svg.stars)</svg>
    <svg class="mi-trail">(glow path, core path, dot sparkle)</svg>
    <div class="mi-glow"></div>
    <div class="mi-type"><p class="mi-hey">Hey, I'm <em>Merc.</em></p><p class="mi-sub">Let's figure out AI together.</p></div>
    <div class="mi-merc">(the hero's own svg.merc-svg, rigged)</div>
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
- **Fonts and refreshes.** `ScrollTrigger.refresh()` after fonts load can run during the intro. It re-renders the hero at `p = 0` (identity), which doesn't disturb the intro. The intro reads the layout again at 3.00 s, 3.45 s and 3.95 s (§5.3), so a font swap that moves the slot is followed.
- **The width-change reload** (STORY, > 60 px) and the deep-link re-anchoring in `motion.js` can't fire during the intro: any `resize` calls `finish()` first, and the intro never runs with a hash.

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
- **The page is visible:** if `document.hidden` at the start, wait for `visibilitychange`. If it's still hidden after 1.4 s, skip.
- **Not a crawler or link preview:** the user agent doesn't match `/bot|crawl|spider|slurp|facebookexternalhit|embedly|preview/i`, so link previews and crawler snapshots show the hero. Lighthouse and headless Chrome are not excluded.

**Debug:** `?introdebug` forces it on, ignoring the session flag, hash, navigation type and user agent. It still honours reduced motion and forced colours, so those bypass tests can be run with the parameter on. See §8.1 for the hook.

### 5.2 First paint: the gate and the curtain (no flash, no delay, h1 painted)

A deferred script runs after the first paint. Starting the intro from `intro.js` alone would show the page and then cover it: a flash. So the **decision** moves into a tiny inline script in `<head>`. `build-site-chrome.mjs` writes it for `index.html` only; it is about 450 bytes, inline, synchronous, and touches no network or layout:

```html
<script>(function(d,w){try{var h=d.documentElement,m=w.matchMedia,n=navigator,c=n.connection,q=location.search,e=performance.getEntriesByType&&performance.getEntriesByType('navigation')[0];
if(location.hash||/[?&]tokenizer=/.test(q)||!m||!m('(prefers-reduced-motion: no-preference)').matches||m('(forced-colors: active)').matches||m('(prefers-reduced-data: reduce)').matches||(c&&c.saveData)
||(e&&/reload|back_forward/.test(e.type))||innerWidth<320||innerHeight<480||/bot|crawl|spider|slurp|facebookexternalhit|embedly|preview/i.test(n.userAgent)||sessionStorage.getItem('mercurius-intro'))return;h.classList.add('intro')}catch(x){}})(document,window)</script>
```

(`?introdebug` also adds the class: `/[?&]introdebug/.test(q)` short-circuits the checks except reduced motion and forced colours.)

`home.css`, which is already render-blocking, then draws a **curtain**: the page's own night, with nothing on it.

```css
html.intro body::after {
  content: ""; position: fixed; inset: 0; z-index: 70; background: var(--night);
  animation: mi-failsafe 0.3s linear 1.6s forwards;   /* if intro.js never takes over */
}
@keyframes mi-failsafe { to { opacity: 0; visibility: hidden; } }
@media print { html.intro body::after { display: none; } }
```

- **No flash.** The first paint is the night sky with nothing in it. That is frame 0 of the shot: the ground of the overlay that replaces it, and the same `#0A1130` as the page. Returning visitors, reduced motion, no-JS and every other bypass never get the class, so they see the normal page from the first paint, as today.
- **No artificial delay.** Nothing waits on a timer. The page loads and paints as now. The intro starts the moment `intro.js` runs (deferred, a few KB, after `gsap.js`/`scrolltrigger.js`/`lenis.js` in order). B0 is the stars fading in, so the parse-and-script time just becomes the shot's opening darkness.
- **The h1 paints at first paint.** It is laid out and painted under the curtain, so it's in the DOM and the accessibility tree from the start (§5.6).
- **The failsafe.** If `intro.js` hasn't taken over by 1.6 s (it failed to load, threw early, or the network is slow), the CSS fades the curtain away and the page shows.
  - `intro.js` won't start after `performance.now() > 1400`. Instead it removes `html.intro` and sets the session flag (the visitor has already seen the page), and that's all.
  - On take-over it swaps `html.intro` for `html.intro-run`. In the same frame it appends the overlay, whose ground is identical to the curtain, so the swap can't be seen.

### 5.3 Measuring the handoff, and why the last frame is the scroll-0 frame

**Reads.** The handoff targets are read from the live page, never hard-coded. Reads happen at four moments only, never on every frame:
1. **At the start:** the hero `svg.stars` rect (for the sparkle clone), `W` and `H`.
2. **At 3.00 s** (just before the launch): the phone `P` (`[data-hero-phone]`'s rect with the intro's own `translate` set to 0 for the read), the slot `M`, and the ? geometry `C`, `k`. The ? lookup table is built from them: a hidden `<path>` in `svg.mi-trail`, `getTotalLength()`, 160 samples of `getPointAtLength()`, and tangents by central difference. That's the hand-written curve sampling: no MotionPathPlugin.
3. **At 3.45 s:** `M` again (fonts may have swapped), for the descent's end point.
4. **At 3.95 s:** `M` again, then the descent's cubic is fixed.

**The slot's rect.** `.film-merc` is absolutely positioned and anchored by `bottom`. While it's empty, the intro gives it `aspect-ratio: 240 / 300` (no layout shift: it's out of flow), so its rect is exactly where the SVG will be. `M` is read from `getBoundingClientRect()`, which includes the hero scene's transform. That transform is the identity at `p = 0` (asserted in `check-intro`).

**Landing.** At `t ≥ 4.62` the wrapper's transform maps the SVG's box exactly onto `M`:
- `translate(M.left − box.left, M.top − box.top)`;
- `scale(M.width / box.width)`;
- with the origin at the top-left for this last segment. Earlier, the root's pivot is blended toward the top-left over 4.30–4.50, so nothing jumps.

**The last frame equals the page's own frame, by construction:**
- every intro-written value is the identity at END: copy and phone translate 0 and opacity 1, the veil 1, the ground 0, the near and mid stars 0, the trail and glow 0;
- the sparkle clone is over the page's sparkles;
- Merc's SVG is over its slot at scale `M.w / box.w`, with every joint at the identity.

So `render(END)` is the page's scroll-0 frame plus an overlay that draws nothing except Merc. `finish()` then removes that overlay and puts Merc back where he's drawn natively: the frame can't change.

### 5.4 `finish()`: the end, the skip, and failure

`finish()` is one synchronous function. It is called at END, by skip, scroll, wheel, tap, Escape, focus leaving the Skip button, `resize`, `visibilitychange → hidden`, `pagehide`, a change to the reduced-motion media query, or any exception inside the intro (each frame's work is wrapped in `try/catch`, plus a `window` `error` listener while it runs). It does this, in order, in one task, so the next paint is the final page with no intermediate frame:

1. `render(END)`. This is not a fast-forward: no frame is drawn between "now" and END.
2. Move Merc's SVG back into `.film-merc`, at its saved `nextSibling`. Then `unrig()`, remove `aspect-ratio`, and add `.is-greeted` to the SVG (see below).
3. Undo every inline property in the ledger (element, property, previous value or absent). The ledger covers the copy children, `.phone`, the foot when the intro owns it, and `.film-merc`.
4. Remove `div.merc-intro` and `button.mi-skip`. Set `html.intro-run` → no class. Free the canvas (`width = height = 0`, which matters on iOS).
5. Set `window.mercIntro.running = false` and the veil to 1, call every `onEnd` callback (the lesson's `sync` starts the replay from frame 0), and remove all the intro's listeners.
6. **Focus.** If the Skip button had focus, move it to the hero `h1` (`tabindex="-1"` for the move, removed on `blur`), so the next Tab reaches the badge. Otherwise focus is left where the visitor put it.

**The `.is-greeted` class.** Moving the SVG back restarts its CSS animations: an element removed from the document loses them, and Safari has no `moveBefore()`. That would replay the one-time load idle (bob, flap, wave, blink), which he has just done for real. `.is-greeted` sets `animation: none` on the SVG and its groups for the **load** keyframes only. The hover replays (`*-again`) still work: `.hero-device:hover .film-merc .merc-svg.is-greeted { animation-name: merc-bob-again; }` keeps today's specificity order. So the end state equals the no-intro page's scroll-0 frame **once its idle has finished** (it ends within 5 s), which is what the frame check compares against.

**If the intro fails:**

| Failure | What happens |
|---|---|
| `intro.js` 404s or is blocked | The curtain's CSS failsafe fades it at 1.6 s, and the page is normal. |
| GSAP missing | Nothing changes: the intro doesn't use it. `motion.js` returns early, so the hand-off goes to the static layout. |
| `intro.js` throws while setting up | Its top-level `try/catch` removes `html.intro`/`intro-run` and any partial overlay, and puts Merc back if he was moved. |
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
   - The intro calls `onFrame` callbacks only while the veil is changing (4.10–4.50), about 24 frames.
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
- **Keys.** Any other key (except modifiers alone) ends it and keeps its default, so Space, PageDown and the arrows scroll as usual.
- **WCAG 2.2.2.** The intro's motion is 4.7 s, under 5 s, and can be stopped at any time. Nothing loops. Its own content never blinks or flashes more than 3 times a second.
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
  - Later frames can't take its place:
    - the hero copy's JS from-states are applied after the h1's first paint, and an element is reported only once;
    - the intro's own text is smaller than the h1: "Hey, I'm Merc." is about 480 × 75 px at 1440 against the h1's 620 × 150, and about 265 × 42 against 358 × 90 on phones;
    - Merc and the trail are inline SVG, and the stars a canvas, and none of these is an LCP candidate.
  - `check-intro` asserts this: the last `largest-contentful-paint` entry is `#hero-headline`, with `startTime` within 100 ms of `first-contentful-paint`, at 1440×900 and at 390×844.
  - **The honest trade-off:** on a first visit the visitor *sees* the h1 at about 3.7 s (B8), not at first paint. That's the point of the shot. Skip, scrolling, a tap or Escape show it at once. If the metric behaves differently in a future Chrome (an occlusion-aware LCP), the fallback is to start the copy's emergence earlier, not to drop the h1 from the first paint.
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
  beats,                 // { B0: [0, .4], B1: [.3, 1.0], … } from the tables above
  seek(t),               // pause and render(t) exactly; Merc stays in the overlay
  play(), pause(),
  finish(),              // the real finish()
  layout(),              // { W, H, S0, G, C, k, P, M } as measured
  frames,                // rAF timestamps recorded while playing (for smoothness stats)
};
```

`?introdebug=hold` builds the overlay and holds at t = 0 without playing, so a capture script can step `seek()` every 1/60 s and screenshot. `?introdebug` never ships behind any other switch. It is read from `location.search` only.

---

## 7. Performance

### 7.1 Per-frame work

| Item | What changes per frame | Cost class |
|---|---|---|
| `div.mi-merc` | `transform` (translate, rotate, scale) and `opacity` | Compositor |
| Merc's joints (≤ 12 `g.mi-*`) | the SVG `transform` attribute | Repaints Merc's layer: about 30 shapes with gradients, ≤ 373 × 466 CSS px |
| `canvas.mi-stars` | a 2D redraw: ≤ 196 arcs, ≤ 26 streaks, the shooting star (0–3.85 s only) | One canvas repaint, about 0.3–0.6 ms desktop, ≤ 1.5 ms on an A14 iPhone |
| `svg.mi-trail` | `stroke-dashoffset` on 2 paths, opacity (3.40–4.20) | Repaints one path |
| `.mi-glow`, `.mi-ground`, `.mi-sky` | transform and opacity | Compositor |
| type words (≤ 9 spans) | transform and opacity | Compositor, while moving |
| Hero copy children (6), `.phone` | `translate` and opacity | Compositor, while moving |

- **Main thread:** under 4 ms per frame on a desktop, under 8 ms at a 4× CPU throttle.
- **Writes:** fewer than 40 style or attribute writes per frame, each through a `put()` cache that skips unchanged values, as in `motion.js`.
- **Layout reads:** none per frame (§5.3).
- **Long tasks:** no task over 50 ms. Building the rig and the lookup table is under 2 ms.

### 7.2 Layers and `will-change`

- **`will-change: transform`** goes on `.mi-merc`, `.mi-glow` and `.mi-ground` while the intro runs, and on each hero copy child and `.phone` only during its own emergence window (removed at rest). Text that rests on a composited layer can lose subpixel anti-aliasing, and the final frame must match the page's.
- **Merc stays crisp.** Merc's box is laid out at his largest size (SMAX) and only ever scaled ≤ 1, so the layer is rasterised at its largest size and scaled down, never up. His joints repaint the layer every frame anyway. `will-change` comes off `.mi-merc` at 4.30, so Chrome re-rasterises him at the landing scale before the handoff (no resampling shimmer at the swap).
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
- **Touch.** `touchstart`/`pointerdown` listeners are passive, with no `preventDefault`, so a tap that skips still works as a tap on whatever is under it after the frame. It reaches the page only after `finish()` has removed the overlay.
- **Memory.** One canvas at most 5.3 MB, removed at the end. No offscreen canvases or images.
- **Data.** Save-Data isn't exposed in Safari (`navigator.connection` is undefined). Low Data Mode users get the intro; it fetches nothing extra, so that's acceptable.

---

## 8. Verification

### 8.1 `scripts/check-intro.mjs` (new)

Headless Chrome over CDP, the same driver as `check-tokenizer.mjs`. Usage:

```bash
node scripts/check-intro.mjs [url]
```

Sizes: 1440×900, 1280×800, 1920×1080, 1024×768, 1440×700, 768×1024 @2x touch, 390×844 @3x (touch, an iPhone UA, `mobile: true`) and 320×568.

1. **The rig.** The pixel diffs in §3.2 at DPR 1, 2 and 3, threshold 0. `outerHTML` is identical after `unrig()`.
2. **The end frame.**
   - Load A: `?introdebug`, then `seek(END)` and `finish()`.
   - Load B: session flag set, so no intro.
   - In both, pause the lesson replay at 0 and wait for the idle to end (or `animation: none`).
   - Full-viewport screenshots must be **identical**.
   - Also screenshot at `seek(4.69)` before `finish()` against after it: the swap is invisible, with a max channel delta ≤ 2 on ≤ 0.05% of pixels (Merc's resampling only).
3. **One Merc.** Step `seek()` every 1/60 s over [0, END]:
   - there is exactly one `svg.merc-svg` in the document, and while the intro runs it's inside `.mi-merc`;
   - `.film-merc` has no child;
   - after `finish()` the SVG is back in `.film-merc`.
4. **Skips.**
   - Escape, a wheel, `touchstart`, a click on Skip, Tab past Skip, `resize`, and `visibilitychange`: each removes the overlay within one animation frame.
   - The next screenshot equals the end frame (or, for a wheel, the page scrolled from 0).
   - The h1 is visible and focus is sane.
   - Esc at t = 0.1, 1.0, 2.5, 3.6 and 4.4.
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
9. **No horizontal overflow**, 320–1920, sampled at t = 0.5, 1.05, 2.5, 3.7 and after the end.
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

1. **The brief.** The full brief (`merc-intro-brief.md`) wasn't at its path when this was written. Check §0 against it, especially the exact lines, the lavender, and whether "notices the right side" means the phone.
2. **Which Merc.** The site's art and the app's Nov 2026 Merc differ clearly (§3.3). This design keeps the site's, the logo's Merc. The blink is a squeeze of his dash eyes. Adopting the app's open eyes would be a site-wide brand change.
3. **The colour of "Merc."** The brief says lavender. This design uses `#C2AEFF` (Merc's sparkle, 9.5:1). The site's headline rule says periwinkle `#9DB2FF` (9.0:1). Which one?
4. **Mobile ending.** On phones his existing spot is below the fold, so he dives out of frame toward it (§2.4). The alternative is a new, visible perch on the phone's top edge at scroll 0. That would change the static mobile page for everyone, reduced motion and no-JS included.
5. **New UI text.**
   - "Skip intro";
   - the Merc button's accessible name, "Replay Merc's hello";
   - the intro's two lines, which come from the brief and are on screen only (`aria-hidden`).
   The v3 rule is no new copy without the founder's OK.
6. **First-visit cost.** First-time visitors see the headline at about 3.7 s, not at first paint, unless they skip, scroll or tap. The metrics (LCP and CLS) are unaffected (§5.6). Is that the trade the founder wants?
7. **Replay scrolls to the top.** A replay from a scrolled position jumps to the top under the curtain, because the shot ends on the hero (§5.7). Fine?

## 10. Build order (each step committed, all checks re-run)

1. **The rig.** `rig()`/`unrig()` in `intro.js` behind `?introdebug=rig`, and `check-intro`'s rig pixel diffs passing at 0.
2. **The gate and curtain.** The head snippet through `build-site-chrome.mjs`, the curtain and failsafe in `home.css`, the bypasses, and the `check-intro` bypass and failure items.
3. **The desktop shot.** `render(t)` B0–B9, with the stars, trail and type; the end-frame identity at 1440×900 and 1280×800; the debug hook; stepped frames and a contact sheet.
4. **Integration.** `finish()` and the ledger, the skips, focus, and `motion.js`'s two hooks (the lesson hold and the foot veil); the end frame at every desktop size, including v2 at 1440×700.
5. **The mobile composition.** 390×844 @3x and 768×1024; the off-screen handoff; touch skip.
6. **Replay through Merc.**
7. **The full check pass.** Real-time screencasts, smoothness numbers, docs updated (`marketing-site.md`, `marketing-home-v2.md`).
