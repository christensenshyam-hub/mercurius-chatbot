/* Mercurius AI: Merc's opening shot on the homepage (docs/merc-intro.md).
   Part 1, the rig: MercRig(svg) poses the articulated Merc that
   scripts/build-merc-rig.mjs writes into index.html (§3). Every joint is a
   g.mr-<name> with data-pivot="x y" in the 240 x 300 art grid; a pose is
   written as one SVG transform attribute per joint, about its pivot, and
   removed again at rest, so the rest pose is the art itself, byte for byte.
   Angles are degrees, clockwise on screen; lengths are art units. No
   dependencies, no network, nothing runs until something calls it. */
(() => {
  'use strict';
  const D2R = Math.PI / 180;
  const r4 = (v) => Math.round(v * 1e4) / 1e4;

  // The rest pose. A pose is any subset of this; what it leaves out is at rest.
  //   root    the figure in its own box: x, y (translate), r (bank), s (scale)
  //   squash  sx, sy about the soles (120, 279)
  //   torso   r (lean, about the hips), breath (0..1: up to +1.5% tall)
  //   head    r (tilt, about the neck), x, y
  //   eyes    dx, dy (look; keep |dx| <= 3, |dy| <= 2), blink (0 open .. 1 shut)
  //   mouth   open (0..1), smile (0..1)
  //   wingL/R phi: + is the down-stroke (spread out and down), - folds up
  //   armL/R  sh (shoulder), el (elbow). armR: - swings out right and up;
  //           armL: + swings out left. Elbows bend the same way as - / +.
  //   legL/R  hip (+ swings the leg to the viewer's left), ankle, sy (foot; < 1 points the toes)
  //   drape   skew (the overfold's hem, clothing follow-through)
  //   sparkle s, r, o
  const REST = {
    root: { x: 0, y: 0, r: 0, s: 1 },
    squash: { sx: 1, sy: 1 },
    torso: { r: 0, breath: 0 },
    head: { r: 0, x: 0, y: 0 },
    eyes: { dx: 0, dy: 0, blink: 0 },
    mouth: { open: 0, smile: 0 },
    wingL: 0,
    wingR: 0,
    armL: { sh: 0, el: 0 },
    armR: { sh: 0, el: 0 },
    legL: { hip: 0, ankle: 0, sy: 1 },
    legR: { hip: 0, ankle: 0, sy: 1 },
    drape: { skew: 0 },
    sparkle: { s: 1, r: 0, o: 1 },
  };

  // Key poses (docs/merc-intro.md §2.5), tuned on the rig's contact sheet.
  // Oscillations (flaps, the wave's wag, the bob) are added by the shot.
  const POSES = {
    rest: {},
    star: { wingL: -10, wingR: -10, legL: { sy: 0.85 }, legR: { sy: 0.85 } },
    incoming: {
      root: { r: -14 }, torso: { r: -4 }, head: { r: -4 }, mouth: { open: 0.4 },
      wingL: 14, wingR: 14, armL: { sh: 30, el: 15 }, armR: { sh: -35, el: -20 },
      legL: { hip: 12, ankle: 6, sy: 0.85 }, legR: { hip: -12, ankle: -6, sy: 0.85 }, drape: { skew: 4 },
    },
    loop: {
      torso: { r: -6 }, head: { r: -8 }, eyes: { dy: -1 }, wingL: -16, wingR: -16,
      armL: { sh: 10, el: -14 }, armR: { sh: -10, el: 14 },
      legL: { hip: -3, ankle: 2, sy: 0.85 }, legR: { hip: 3, ankle: -2, sy: 0.85 }, drape: { skew: -5 },
    },
    brake: {
      root: { r: 4 }, torso: { r: 3 }, head: { r: 3 }, eyes: { dy: -1 }, wingL: 30, wingR: 30,
      armL: { sh: 15, el: 10 }, armR: { sh: -20, el: -10 },
      legL: { hip: 6, ankle: 8 }, legR: { hip: -6, ankle: -8 }, drape: { skew: -3 },
    },
    hover: { torso: { breath: 0.5 } },
    blink: { eyes: { blink: 1 } },
    tilt: { torso: { r: -3 }, head: { r: -9 }, eyes: { dx: -1 }, mouth: { open: 0.6 }, armL: { sh: 4 } },
    waveUp: {
      torso: { r: 2 }, head: { r: -3 }, mouth: { smile: 1 }, wingR: 6,
      armR: { sh: -125, el: -45 }, armL: { sh: 6 }, drape: { skew: 2 },
    },
    waveOut: {
      torso: { r: 2 }, head: { r: -3 }, mouth: { smile: 1 }, wingR: 6,
      armR: { sh: -125, el: -15 }, armL: { sh: 6 }, drape: { skew: -2 },
    },
    notice: { root: { r: 6 }, torso: { r: 3 }, head: { r: 7 }, eyes: { dx: 3 }, wingL: 8, wingR: 8, armR: { sh: -20 }, armL: { sh: 4 } },
    dip: {
      root: { r: 4 }, squash: { sx: 1.06, sy: 0.9 }, torso: { r: 4 }, head: { r: 4 }, eyes: { dx: 3 },
      wingL: -24, wingR: -24, armL: { sh: -5, el: 20 }, armR: { sh: 5, el: -30 },
      legL: { hip: 4, ankle: 10 }, legR: { hip: -4, ankle: -10 }, drape: { skew: 2 },
    },
    launch: {
      squash: { sx: 0.95, sy: 1.1 }, torso: { r: -4 }, head: { r: 2 }, eyes: { dx: 2 }, wingL: 10, wingR: 10,
      armL: { sh: 14, el: -10 }, armR: { sh: -14, el: 10 },
      legL: { hip: -4, ankle: 3, sy: 0.85 }, legR: { hip: 4, ankle: -3, sy: 0.85 }, drape: { skew: -5 },
    },
    flight: {
      torso: { r: -3 }, head: { r: -4 }, eyes: { dx: 2 }, wingL: 6, wingR: 6,
      armL: { sh: 12, el: -8 }, armR: { sh: -12, el: 8 },
      legL: { hip: -4, ankle: 3, sy: 0.85 }, legR: { hip: 4, ankle: -3, sy: 0.85 }, drape: { skew: -4 },
    },
    descent: {
      eyes: { dy: 1 }, wingL: 28, wingR: 28, armL: { sh: 8 }, armR: { sh: -10 },
      legL: { ankle: -8 }, legR: { ankle: 8 },
    },
    land: { squash: { sx: 1.03, sy: 0.96 } },
  };

  const isObj = (v) => v !== null && typeof v === 'object';
  /** b laid over a (both pose-shaped); a is not changed. */
  const over = (a, b) => {
    const out = {};
    for (const k of Object.keys(REST)) {
      out[k] = isObj(REST[k]) ? { ...a[k], ...(b && b[k]) } : (b && b[k] !== undefined ? b[k] : a[k]);
    }
    return out;
  };
  const full = (p) => over(REST, p);
  /** The pose t of the way from a to b (t may overshoot for springs). */
  const mix = (a, b, t) => {
    const A = full(a);
    const B = full(b);
    const out = {};
    for (const k of Object.keys(REST)) {
      if (isObj(REST[k])) {
        out[k] = {};
        for (const f of Object.keys(REST[k])) out[k][f] = A[k][f] + (B[k][f] - A[k][f]) * t;
      } else out[k] = A[k] + (B[k] - A[k]) * t;
    }
    return out;
  };

  /** [a b c d e f] for translate(p + t) rotate(r) skewX(k) scale(sx, sy) translate(-p). */
  const matrix = (px, py, { r = 0, k = 0, sx = 1, sy = 1, tx = 0, ty = 0 }) => {
    const c = Math.cos(r * D2R);
    const s = Math.sin(r * D2R);
    const t = Math.tan(k * D2R);
    const a = c * sx;
    const b = s * sx;
    const cc = (c * t - s) * sy;
    const d = (s * t + c) * sy;
    return [a, b, cc, d, px + tx - (a * px + cc * py), py + ty - (b * px + d * py)].map(r4);
  };

  function MercRig(svg) {
    const joints = {};
    const pivots = {};
    svg.querySelectorAll('[data-pivot]').forEach((el) => {
      const name = (/(?:^|\s)mr-([a-z-]+)/.exec(el.getAttribute('class')) || [])[1];
      if (!name) return;
      joints[name] = el;
      pivots[name] = el.getAttribute('data-pivot').split(' ').map(Number);
    });
    const two = { l: svg.querySelector('.mr-arm-l2'), r: svg.querySelector('.mr-arm-r2') };
    const one = { l: joints['arm-l'] && joints['arm-l'].firstElementChild, r: svg.querySelector('.merc-arm') };
    const cache = new Map();
    const attr = (el, name, value) => {
      if (!el) return;
      const key = `${name}\u0000`;
      let seen = cache.get(el);
      if (!seen) cache.set(el, (seen = {}));
      if (seen[key] === value) return;
      seen[key] = value;
      if (value === null) el.removeAttribute(name);
      else el.setAttribute(name, value);
    };
    const put = (name, spec) => {
      const el = joints[name];
      if (!el) return;
      const [px, py] = pivots[name];
      const m = matrix(px, py, spec);
      const identity = m[0] === 1 && m[1] === 0 && m[2] === 0 && m[3] === 1 && m[4] === 0 && m[5] === 0;
      attr(el, 'transform', identity ? null : `matrix(${m.join(' ')})`);
    };
    // An arm shows its two-piece version only while its elbow is bent (§3.3).
    const arm = (side, { sh, el }) => {
      put(`arm-${side}`, { r: sh });
      put(`elbow-${side}`, { r: el });
      const bent = Math.abs(el) > 1e-4;
      attr(two[side], 'display', bent ? 'inline' : 'none'); // kept, never removed: the markup's own attribute
      attr(one[side], 'display', bent ? 'none' : null);
    };

    let state = full();
    const apply = () => {
      const p = state;
      put('root', { tx: p.root.x, ty: p.root.y, r: p.root.r, sx: p.root.s, sy: p.root.s });
      put('squash', { sx: p.squash.sx, sy: p.squash.sy });
      put('torso', { r: p.torso.r, sx: 1 + 0.005 * p.torso.breath, sy: 1 + 0.015 * p.torso.breath });
      put('head', { r: p.head.r, tx: p.head.x, ty: p.head.y });
      put('eyes', { tx: p.eyes.dx, ty: p.eyes.dy, sy: 1 - 0.88 * p.eyes.blink });
      put('mouth', { sx: 1 + 0.15 * p.mouth.smile, sy: 1 + 0.8 * p.mouth.open });
      put('wing-l', { r: -p.wingL });
      put('wing-r', { r: p.wingR });
      arm('l', p.armL);
      arm('r', p.armR);
      put('leg-l', { r: p.legL.hip });
      put('foot-l', { r: p.legL.ankle, sy: p.legL.sy });
      put('leg-r', { r: p.legR.hip });
      put('foot-r', { r: p.legR.ankle, sy: p.legR.sy });
      put('drape', { k: p.drape.skew });
      put('sparkle', { r: p.sparkle.r, sx: p.sparkle.s, sy: p.sparkle.s });
      attr(joints.sparkle, 'opacity', p.sparkle.o === 1 ? null : String(r4(p.sparkle.o)));
    };

    return {
      svg,
      joints,
      pivots,
      POSES,
      REST,
      mix,
      /** Sets the whole pose: anything p leaves out goes to rest. */
      pose(p) { state = full(p); apply(); return this; },
      /** Changes only the fields p gives. */
      set(p) { state = over(state, p); apply(); return this; },
      /** Every joint to identity: removes every attribute the rig wrote. */
      rest() { return this.pose({}); },
      blink(v) { return this.set({ eyes: { blink: v } }); },
      flap(l, r = l) { return this.set({ wingL: l, wingR: r }); },
      get state() { return full(state); },
    };
  }

  // ---------------------------------------------------------------------------
  // Part 2, the shot (§2, §5). One pure function of one clock, render(t) for
  // t in [0, END]: skip = render(END) + teardown, and a debug seek is exact.
  // The hero's own svg.merc-svg is moved into the overlay and back: one Merc.
  const doc = document;
  const html = doc.documentElement;
  const QS = location.search;
  const DEBUG = /[?&]introdebug\b/.test(QS);
  const HOLD = /[?&]introdebug=hold\b/.test(QS);
  const KEY = 'mercurius-intro';
  const END = 5;
  const BEATS = {
    B0: [0, 0.4], B1: [0.3, 0.86], B1a: [0.86, 1.1], B2: [1.1, 1.62], B2a: [1.62, 1.85], B3: [1.85, 2.05], B4: [2.05, 2.35],
    B5: [2.25, 3.15], B6: [3.2, 3.36], B6a: [3.36, 3.48], B7: [3.48, 3.62], B7a: [3.62, 4.15], B8: [3.75, 4.25], B9: [4.15, 4.78], B9a: [4.78, 4.92],
  };
  const mq = (q) => Boolean(window.matchMedia && window.matchMedia(q).matches);
  const CALM = '(prefers-reduced-motion: no-preference)';
  const quiet = () => Boolean(navigator.connection && navigator.connection.saveData) || mq('(prefers-reduced-data: reduce)');
  const allowed = () => mq(CALM) && !mq('(forced-colors: active)') && !quiet();
  const store = () => { try { sessionStorage.setItem(KEY, '1'); } catch (e) { /* private mode: plays once per view */ } };

  const main = doc.querySelector('main.home');
  const slot = main && main.querySelector('[data-hero-merc]');
  const svg = slot && slot.querySelector('svg.merc-svg');
  const late = () => { if (html.classList.contains('intro')) { html.classList.remove('intro'); html.classList.add('intro-late'); } };
  if (!svg || !window.requestAnimationFrame) { late(); return; }

  // ---- Numbers ----
  const TAU = Math.PI * 2;
  const clamp = (v, a = 0, b = 1) => (v < a ? a : v > b ? b : v);
  const lin = (t, a, b) => clamp((t - a) / (b - a));
  const io = (x) => x * x * (3 - 2 * x);
  const lerp = (a, b, k) => a + (b - a) * k;
  const p2in = (x) => x * x;
  const p2out = (x) => 1 - (1 - x) * (1 - x);
  const p3out = (x) => 1 - (1 - x) ** 3;
  const back = (x, c = 1.6) => 1 + (c + 1) * (x - 1) ** 3 + c * (x - 1) ** 2;
  const bezier = (x1, y1, x2, y2) => {
    const f = (t, a, b) => ((1 - 3 * b + 3 * a) * t + (3 * b - 6 * a)) * t * t + 3 * a * t;
    const df = (t, a, b) => 3 * (1 - 3 * b + 3 * a) * t * t + 2 * (3 * b - 6 * a) * t + 3 * a;
    return (x) => {
      if (x <= 0) return 0;
      if (x >= 1) return 1;
      let t = x;
      for (let i = 0; i < 8; i++) { const e = f(t, x1, x2) - x; const d = df(t, x1, x2); if (Math.abs(e) < 1e-6 || !d) break; t = clamp(t - e / d); }
      return f(t, y1, y2);
    };
  };
  const out = bezier(0.22, 1, 0.36, 1);   // the site's text-grammar ease
  // An amplitude that eases in and out over e at each edge of [a, b] (no joint snaps).
  const env = (t, a, b, e = 0.12) => io(lin(t, a, a + e)) * (1 - io(lin(t, b - e, b)));
  // 0 → 1 → 0 over a, peak m, b.
  const bump = (t, a, m, b) => (t <= a || t >= b ? 0 : t < m ? io((t - a) / (m - a)) : 1 - io((t - m) / (b - m)));
  const quad = (a, c, b, u) => [(1 - u) ** 2 * a[0] + 2 * (1 - u) * u * c[0] + u * u * b[0], (1 - u) ** 2 * a[1] + 2 * (1 - u) * u * c[1] + u * u * b[1]];
  const cubic = (a, b, c, d, u) => {
    const v = 1 - u;
    return [0, 1].map((i) => v * v * v * a[i] + 3 * v * v * u * b[i] + 3 * v * u * u * c[i] + u * u * u * d[i]);
  };
  const hermite = (p0, m0, p1, m1, s) => (2 * s ** 3 - 3 * s * s + 1) * p0 + (s ** 3 - 2 * s * s + s) * m0 + (-2 * s ** 3 + 3 * s * s) * p1 + (s ** 3 - s * s) * m1;
  const mulberry = (a) => () => { a |= 0; a = (a + 0x6D2B79F5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  const n3 = (v) => Math.round(v * 1000) / 1000;

  // ---- The question mark: the logo mark's own path (mercurius-mark.svg), §2.2 ----
  const MARK_D = 'M75.96 230.15 A132 132 0 1 1 293.34 278.34 C262.54 309.14 200 308 200 348';
  const SPARK_D = 'M0 -20 C3 -6 6 -3 20 0 C6 3 3 6 0 20 C-3 6 -6 3 -20 0 C-6 -3 -3 -6 0 -20 Z';
  const MARK_C = [200, 185];
  const MARK_DOT = [200, 418];

  // ---- Poses for the shot (on top of the rig's key poses) ----
  POSES.tiltUp = over(full(POSES.tilt), { armR: { sh: 8 }, mouth: { open: 0 } });
  POSES.tiltHold = over(full(POSES.tilt), { mouth: { open: 0 } });
  POSES.hoverTilt = { head: { r: -3 }, torso: { breath: 0.5 } };
  POSES.noticeLow = over(full(POSES.notice), { root: { r: 4 }, head: { r: 5 }, eyes: { dx: 2, dy: 2 } });
  POSES.dipLow = over(full(POSES.dip), { eyes: { dx: 2, dy: 2 } });
  const FULL = {};
  Object.keys(POSES).forEach((k) => { FULL[k] = full(POSES[k]); });
  // [time, pose, ease into it]. Mobile differs after the question mark.
  const KEYS = (m) => [
    [0, 'star'], [0.66, 'star'], [0.95, 'incoming', io], [1.06, 'incoming'], [1.2, 'loop', io], [1.5, 'loop'], [1.68, 'brake', io],
    [1.9, 'hover', io], [2.05, 'hover'], [2.22, 'tiltHold', back], [2.26, 'tiltHold'], [2.31, 'tiltUp', io], [2.48, 'waveUp', back], [2.95, 'waveUp'],
    [3.15, 'hoverTilt', (x) => back(x, 1.1)], [3.2, 'hoverTilt'], [3.34, m ? 'noticeLow' : 'notice', back], [3.38, m ? 'noticeLow' : 'notice'],
    [3.48, m ? 'dipLow' : 'dip', io], [3.56, 'launch', out], [3.7, 'flight', io],
    ...(m
      ? [[4, 'flight'], [4.2, 'descent', io], [4.45, 'descent'], [4.58, 'rest', io]]
      : [[4.15, 'flight'], [4.42, 'descent', io], [4.68, 'descent'], [4.8, 'land', out], [4.92, 'rest', io]]),
  ];
  let keys = KEYS(false);
  const poseAt = (t) => {
    if (t <= keys[0][0]) return FULL[keys[0][1]];
    for (let i = 1; i < keys.length; i++) {
      const [tb, b, ease = io] = keys[i];
      if (t < tb) {
        const [ta, a] = keys[i - 1];
        return mix(FULL[a], FULL[b], ease((t - ta) / (tb - ta)));
      }
    }
    return FULL[keys[keys.length - 1][1]];
  };

  // ---- State ----
  const S = {
    running: false, replay: false, paused: false, t: 0, t0: 0, raf: 0, home: true, painted: false,
    L: null, Z: null, el: null, rig: null, frames: DEBUG ? [] : null, clock: DEBUG ? [] : null, listeners: [],
  };
  const api = {
    running: false,
    veil: 1,
    owner: null,
    holdsLesson: () => S.running && !S.replay,
    onEnd(fn) { ends.add(fn); },
    onFrame(fn) { frameFns.add(fn); },
    offFrame(fn) { frameFns.delete(fn); },
    replay: () => replay(),
  };
  const ends = new Set();
  const frameFns = new Set();
  window.mercIntro = api;

  // The page's other deferred scripts: done once DOMContentLoaded has fired.
  let pageReady = true;
  try {
    const nav = performance.getEntriesByType('navigation')[0];
    if (nav && !(nav.domContentLoadedEventEnd > 0)) {
      pageReady = false;
      doc.addEventListener('DOMContentLoaded', () => { pageReady = true; }, { once: true });
    }
  } catch (e) { /* no Navigation Timing: no hold */ }

  // Paint timing: no from-state on the hero copy or phone before the first
  // contentful paint (and a double frame after it): the h1 stays the LCP (§5.6).
  const twoFrames = (fn) => requestAnimationFrame(() => requestAnimationFrame(fn));
  try {
    const po = new PerformanceObserver((list) => {
      if (list.getEntries().some((e) => e.name === 'first-contentful-paint')) { po.disconnect(); twoFrames(() => { S.painted = true; }); }
    });
    po.observe({ type: 'paint', buffered: true });
  } catch (e) { twoFrames(() => { S.painted = true; }); }

  // ---- Writes: a cache that skips unchanged values, and a ledger of every
  // inline property written on the page, restored by finish() (§5.4). ----
  const cache = new WeakMap();
  const ledger = new Map();
  const css = (el, prop, v, page = false) => {
    if (!el) return;
    let c = cache.get(el);
    if (!c) cache.set(el, (c = {}));
    if (c[prop] === v) return;
    if (page) {
      let o = ledger.get(el);
      if (!o) ledger.set(el, (o = {}));
      if (!(prop in o)) o[prop] = el.style.getPropertyValue(prop);
    }
    c[prop] = v;
    if (v === '') el.style.removeProperty(prop); else el.style.setProperty(prop, v);
  };
  const at = (el, name, v) => {
    let c = cache.get(el);
    if (!c) cache.set(el, (c = {}));
    const k = `@${name}`;
    if (c[k] === v) return;
    c[k] = v;
    if (v === null) el.removeAttribute(name); else el.setAttribute(name, v);
  };
  const TRANSLATE = Boolean(window.CSS && CSS.supports && CSS.supports('translate', '1px'));
  // A page element's rise: translate (the individual property, so it composes
  // with motion.js's transform) and opacity; the identity writes nothing.
  const rise = (el, y, o) => {
    if (!ledger.has(el) && Math.abs(y) < 0.01 && o >= 1) return;   // never written: leave it as the page has it
    if (TRANSLATE) css(el, 'translate', Math.abs(y) < 0.01 ? '' : `0px ${n3(y)}px`, true);
    css(el, 'opacity', o >= 1 ? '' : String(n3(o)), true);
  };

  // ---- Layout (§2.1): read once at the start, and late reads (§5.3) ----
  const rect = (el) => el.getBoundingClientRect();
  const hero = {
    copy: main.querySelector('[data-hero-copy]'),
    h1: doc.getElementById('hero-headline'),
    phone: main.querySelector('[data-hero-phone]'),
    foot: [...main.querySelectorAll('[data-hero-device] .phone-control, [data-hero-device] .hero-device-cap')],
    stars: main.querySelector('[data-hero-stage] .stars'),
  };
  hero.parts = hero.copy ? [...hero.copy.children] : [];
  const header = doc.querySelector('.site-header');

  function layout() {
    const W = window.innerWidth;
    const H = window.innerHeight;
    const P = hero.phone ? rect(hero.phone) : null;
    const C = hero.copy ? rect(hero.copy) : null;
    const M = rect(slot);
    const mobile = !(P && C && P.left >= C.right - 1 && M.bottom <= H + 1 && M.height > 0);
    const hdr = header ? Math.round(rect(header).bottom) : 0;
    const h1fs = hero.h1 ? parseFloat(getComputedStyle(hero.h1).fontSize) || 48 : 48;
    const fsHey = mobile ? Math.round(Math.min(h1fs * 0.93, 0.105 * W)) : h1fs;
    const fsSub = mobile ? 18 : 22;
    const gap = mobile ? Math.round(0.028 * H) : Math.round(0.03 * H);
    const typeH = fsHey * 1.04 + (mobile ? 12 : 16) + fsSub * 1.4;
    // Merc's introduction size, S0 (§2.1), shrunk only if the greeting and
    // its two lines can't fit the window with a margin.
    let S0 = mobile ? Math.min(0.45 * H, W) : Math.min(0.45 * H, 0.55 * W);
    S0 = Math.min(S0, H - 2 * Math.max(24, 0.06 * H) - gap - typeH);
    const block = S0 + gap + typeH;
    const top = (mobile ? 0.47 : 0.49) * H - block / 2;
    const G = [W / 2, top + (170 / 300) * S0];
    const SMAX = 1.17 * S0;
    return {
      W, H, mobile, hdr, S0, SMAX, bw: 0.8 * SMAX, bh: SMAX, G,
      heyTop: top + S0 + gap, fsHey, fsSub,
      O: mobile ? [0.92 * W, 0.06 * H] : [0.88 * W, 0.1 * H],
      Oc: mobile ? [0.7 * W, 0.3 * H] : [0.8 * W, 0.38 * H],
      fine: mq('(pointer: fine)'),
    };
  }

  // The ? lookup table, in mark units: 161 samples by arc length (§5.3).
  let LUT = null;
  function buildLUT(path) {
    const len = path.getTotalLength();
    const pts = [];
    for (let i = 0; i <= 160; i++) { const p = path.getPointAtLength((len * i) / 160); pts.push([p.x, p.y]); }
    return { len, pts, at(u) { const f = clamp(u) * 160; const i = Math.min(159, Math.floor(f)); const k = f - i; return [lerp(pts[i][0], pts[i + 1][0], k), lerp(pts[i][1], pts[i + 1][1], k)]; } };
  }

  function buildMark() {
    const E = S.el;
    if (!LUT) LUT = buildLUT(E.strokes[0]);
    E.strokes.forEach((p) => at(p, 'stroke-dasharray', `${n3(LUT.len)} ${n3(LUT.len + 40)}`));
  }

  // Late reads: the phone P, the slot M, the ? placement and the sparkles,
  // each with the intro's own inline values lifted for the read.
  function measure() {
    const L = S.L;
    const E = S.el;
    buildMark();
    const lift = [];
    const pageEls = [hero.phone, slot].filter(Boolean);
    pageEls.forEach((el) => { lift.push([el, el.style.translate]); el.style.translate = ''; });
    const P = hero.phone ? rect(hero.phone) : null;
    const M = rect(slot);
    if (hero.stars) S.sky = rect(hero.stars);
    lift.forEach(([el, v]) => { el.style.translate = v; });
    const Mc = [M.left + M.width / 2, M.top + (170 / 300) * M.height];
    let C;
    let r;
    if (L.mobile) { r = 0.3 * L.W; C = [0.5 * L.W, 0.34 * L.H]; }
    else if (P && P.width > 0) { r = 0.5 * P.width; C = [P.left + P.width / 2 - 0.18 * P.width, P.top + 0.36 * P.height]; }
    else { r = 0.11 * L.W; C = [0.72 * L.W, 0.4 * L.H]; }
    const k = r / 132;
    const map = (p) => [C[0] + k * (p[0] - MARK_C[0]), C[1] + k * (p[1] - MARK_C[1])];
    const dot = map(MARK_DOT);
    const end = map(LUT.at(1));
    const W = L.W;
    const H = L.H;
    S.Z = {
      P, M, Mc, C, k, map, dot, end,
      tail: map(LUT.at(0)),
      D1: L.mobile ? [0.3 * W, dot[1] + 0.1 * H] : [dot[0], dot[1] + 0.04 * H],
      D2: L.mobile ? [0.12 * W, Mc[1] - 0.3 * H] : [Mc[0] + 0.06 * W, Mc[1] - 0.1 * H],
      at: (u) => map(LUT.at(u)),
    };
    placeSky();
    const g = E.trailG;
    if (g) at(g, 'transform', `matrix(${n3(k)} 0 0 ${n3(k)} ${n3(C[0] - k * MARK_C[0])} ${n3(C[1] - k * MARK_C[1])})`);
  }

  // ---- The overlay (§4.2) ----
  const NS = 'http://www.w3.org/2000/svg';
  const mk = (tag, cls, parent) => { const e = doc.createElement(tag); if (cls) e.className = cls; if (parent) parent.append(e); return e; };
  const mks = (tag, attrs, parent) => { const e = doc.createElementNS(NS, tag); Object.entries(attrs).forEach(([a, v]) => e.setAttribute(a, v)); if (parent) parent.append(e); return e; };

  function build() {
    const L = S.L;
    const E = {};
    const ov = mk('div', 'merc-intro');
    ov.setAttribute('aria-hidden', 'true');
    E.ov = ov;
    E.ground = mk('div', 'mi-ground', ov);
    E.ground.style.top = `${L.hdr}px`;
    E.head = mk('div', 'mi-ground-head', ov);
    E.head.style.height = `${L.hdr}px`;
    E.canvas = mk('canvas', 'mi-stars', ov);
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    E.canvas.width = Math.round(L.W * dpr);
    E.canvas.height = Math.round(L.H * dpr);
    E.canvas.style.width = `${L.W}px`;
    E.canvas.style.height = `${L.H}px`;
    E.ctx = E.canvas.getContext('2d');
    if (E.ctx) E.ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    // The page's own sparkles, cloned (ids renamed), so the ground's fade
    // lands on them without a change (§2.6).
    if (hero.stars) {
      E.sky = hero.stars.cloneNode(true);
      E.sky.classList.add('mi-sky');
      E.sky.removeAttribute('data-hero-stage');
      const def = E.sky.querySelector('#hero-spark');
      if (def) def.id = 'mi-spark';
      E.sky.querySelectorAll('use').forEach((u) => u.setAttribute('href', '#mi-spark'));
      ov.append(E.sky);
    }
    E.glow = mk('div', 'mi-glow', ov);
    // The trail, the dot, the arrival burst: one SVG over the whole viewport.
    E.trail = mks('svg', { class: 'mi-trail', width: L.W, height: L.H, viewBox: `0 0 ${L.W} ${L.H}`, focusable: 'false' }, ov);
    E.trail.innerHTML = '<defs>'
      + '<linearGradient id="mi-rg" x1="0.05" y1="0.95" x2="0.95" y2="0.05"><stop offset="0" stop-color="#1FA2FF"/><stop offset="0.5" stop-color="#4E5CF6"/><stop offset="1" stop-color="#B14CF2"/></linearGradient>'
      + '<linearGradient id="mi-gs" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#D9CCFF"/><stop offset="1" stop-color="#9B6BFF"/></linearGradient>'
      + `<path id="mi-spark-b" d="${SPARK_D}"/></defs>`;
    E.trailG = mks('g', { class: 'mi-q', visibility: 'hidden' }, E.trail);
    E.strokes = [[1, 0.95], [1.45, 0.4], [2, 0.2], [2.7, 0.11], [3.6, 0.06], [4.6, 0.03]].reverse().map(([w, o]) => mks('path', {
      d: MARK_D, fill: 'none', stroke: 'url(#mi-rg)', 'stroke-width': n3(0.45 * 28 * w), 'stroke-linecap': 'round', opacity: o,
    }, E.trailG));
    E.hot = mks('path', { d: MARK_D, fill: 'none', stroke: '#EFE9FF', 'stroke-width': n3(0.45 * 28 * 1.3), 'stroke-linecap': 'round' }, E.trailG);
    E.dot = mks('path', { d: SPARK_D, fill: 'url(#mi-gs)' }, E.trailG);
    E.burst = mks('g', { class: 'mi-burst' }, E.trail);
    const rnd = mulberry(0x6d657263);
    E.sparks = Array.from({ length: 6 }, (_, i) => ({
      el: mks('use', { href: '#mi-spark-b', fill: '#C2AEFF', opacity: 0 }, E.burst),
      a: (-100 + i * 60 + (rnd() - 0.5) * 24) * (Math.PI / 180),
      size: 6 + rnd() * 8,
      drift: 30 + rnd() * 30,
      t0: 1.0 + i * 0.02,
    }));
    // The greeting (decorative: the page's h1 says what matters).
    E.type = mk('div', 'mi-type', ov);
    E.type.style.top = `${n3(L.heyTop)}px`;
    E.type.style.setProperty('--mi-fs', `${L.fsHey}px`);
    E.type.style.setProperty('--mi-fs2', `${L.fsSub}px`);
    E.type.innerHTML = '<p class="mi-hey"><span class="mi-w">Hey,</span> <span class="mi-w">I’m</span> <em class="mi-w">Merc.</em></p>'
      + '<p class="mi-sub">' + 'Let’s figure out AI together.'.split(' ').map((w) => `<span class="mi-w">${w}</span>`).join(' ') + '</p>';
    E.words1 = [...E.type.querySelectorAll('.mi-hey .mi-w')];
    E.words2 = [...E.type.querySelectorAll('.mi-sub .mi-w')];
    E.merc = mk('div', 'mi-merc', ov);
    E.merc.style.width = `${n3(L.bw)}px`;
    E.merc.style.height = `${n3(L.bh)}px`;
    E.merc.style.transformOrigin = `${n3(L.bw / 2)}px ${n3((170 / 300) * L.bh)}px`;
    // The canvas's stars: three depths, seeded, so frames are deterministic.
    const rs = mulberry(0x4d455243);
    const tints = ['238,241,255', '238,241,255', '238,241,255', '194,174,255', '157,178,255'];
    E.stars = [];
    [[0.15, L.mobile ? 70 : 110, 0.5, 1.1, 0.25, 0.6], [0.45, L.mobile ? 36 : 60, 0.8, 1.5, 0.35, 0.75], [1, L.mobile ? 16 : 26, 1.2, 2.2, 0.5, 0.9]]
      .forEach(([d, n, r0, r1, a0, a1], layer) => {
        for (let i = 0; i < n; i++) {
          E.stars.push({
            layer, d, x: (rs() * 1.2 - 0.1) * L.W, y: (rs() * 1.2 - 0.1) * L.H, r: lerp(r0, r1, rs()), a: lerp(a0, a1, rs()),
            f: 0.3 + rs() * 0.5, ph: rs() * TAU, c: tints[Math.floor(rs() * tints.length)],
          });
        }
      });
    S.el = E;
    return ov;
  }

  function placeSky() {
    const E = S.el;
    const r = S.sky;
    if (!E || !E.sky || !r) return;
    css(E.sky, 'left', `${n3(r.left)}px`);
    css(E.sky, 'top', `${n3(r.top)}px`);
    css(E.sky, 'width', `${n3(r.width)}px`);
    css(E.sky, 'height', `${n3(r.height)}px`);
  }

  // ---- Merc: one element, home or away ----
  let homeEl = slot;   // the Merc button, once there is one (§5.7)
  let homeNext = svg.nextSibling;
  function place(home) {
    if (home === S.home) return;
    S.home = home;
    if (home) {
      homeEl.insertBefore(svg, homeNext && homeNext.parentNode === homeEl ? homeNext : null);
      svg.classList.add('is-greeted');
      css(slot, 'aspect-ratio', '', true);
      try { if (S.rig) S.rig.rest(); } catch (e) { /* the page's Merc is home either way */ }
    } else {
      homeNext = svg.nextSibling;
      css(slot, 'aspect-ratio', '240 / 300', true);
      S.el.merc.append(svg);
    }
  }

  // ---- Merc's flight: where (x, y: art point 120,170), how tall (h, px), bank (r) ----
  function flight(t) {
    const L = S.L;
    const Z = S.Z;
    const S0 = L.S0;
    const G = L.G;
    let x = G[0];
    let y = G[1];
    let h = S0;
    let r = 0;
    let sx = 1;
    const lnA = Math.log(0.02 * S0);
    const lnB = Math.log(0.4 * S0);
    const qEnd = L.mobile ? 4.0 : 4.15;
    const land = L.mobile ? 4.62 : 4.78;
    if (t < 0.86) {
      // B1: the shooting star comes at the camera. Size accelerates (log
      // scale, power2.in); position sweeps in and brakes as he arrives.
      const xx = (t - 0.3) / 0.56;
      const u = xx < 0 ? 0.25 * xx : 0.25 * xx + 0.75 * io(clamp(xx) ** 1.25);
      [x, y] = quad(L.O, L.Oc, G, u);
      h = Math.exp(lnA + (lnB - lnA) * p2in(clamp(xx)));
      r = -14;
    } else if (t < 1.1) {
      // B1″: arrival. A Hermite in ln(size) with the approach's exit slope
      // to the 1.17 S0 peak at 1.02 (slope 0), then settles to 1.15 S0.
      const lnP = Math.log(1.17 * S0);
      const m0 = ((2 * (lnB - lnA)) / 0.56) * 0.16;
      const ln = t < 1.02 ? hermite(lnB, m0, lnP, 0, (t - 0.86) / 0.16) : lerp(lnP, Math.log(1.15 * S0), io(lin(t, 1.02, 1.1)));
      h = Math.exp(ln);
      y = G[1] - 0.012 * L.H * bump(t, 0.86, 1.0, 1.1);
      r = -14 * (1 - io(lin(t, 0.92, 1.1)));
    } else if (t < 1.62) {
      // B2: the aerial turn, a loop in the flight path; his body follows its
      // tangent 60 ms behind (below).
      const rho = (L.mobile ? 0.025 : 0.05) * L.H;
      const phi = TAU * io(lin(t, 1.1, 1.62));
      x = G[0] + rho * Math.sin(phi);
      y = G[1] - rho + rho * Math.cos(phi);
      const top = L.mobile ? 0.7 : 0.86;
      const ln = t < 1.36 ? lerp(Math.log(1.15), Math.log(top), io(lin(t, 1.1, 1.36))) : lerp(Math.log(top), 0, io(lin(t, 1.36, 1.62)));
      h = S0 * Math.exp(ln);
    } else if (t < 3.48) {
      // B2′–B6′: brake, hover (the bob), notice, dip.
      const bob = 0.006 * L.H * Math.sin(TAU * 1.6 * (t - 1.85)) * env(t, 1.85, 3.3, 0.2);
      y = G[1] + bob + 0.01 * L.H * bump(t, 1.62, 1.74, 1.9) + 0.035 * L.H * io(lin(t, 3.36, 3.48));
    } else if (t < 3.62) {
      // B7: launch, a J-swoop into the ?'s hook tail, flying away from camera.
      const D = [G[0], G[1] + 0.035 * L.H];
      const tail = Z.tail;
      const tan = Z.at(0.012);
      const dx = tan[0] - tail[0];
      const dy = tan[1] - tail[1];
      const dl = Math.hypot(dx, dy) || 1;
      const P1 = L.mobile ? [D[0] - 0.02 * L.W, D[1] + 0.05 * L.H] : [D[0] + 0.08 * L.W, D[1] + 0.06 * L.H];
      const P2 = [tail[0] - (dx / dl) * 0.1 * L.H, tail[1] - (dy / dl) * 0.1 * L.H];
      const xx = lin(t, 3.48, 3.62);
      [x, y] = cubic(D, P1, P2, tail, xx ** 1.5);
      h = S0 * Math.exp(Math.log(0.25) * xx);
    } else if (t < qEnd) {
      // B7′: the question mark, by arc length.
      const xx = lin(t, 3.62, qEnd);
      [x, y] = Z.at(0.55 * xx + 0.45 * Math.sin((xx * Math.PI) / 2));
      h = 0.25 * S0;
    } else {
      // B9: the descent, from the stem's end past the dot to his slot.
      const xx = p2out(lin(t, qEnd, land));
      [x, y] = cubic(Z.end, Z.D1, Z.D2, Z.Mc, xx);
      h = Math.exp(lerp(Math.log(0.25 * S0), Math.log(Z.M.height), xx));
    }
    // His body follows the loop's tangent, 60 ms behind it (a full turn).
    r += -360 * io(lin(t - 0.06, 1.1, 1.62)) + 4 * bump(t, 1.62, 1.72, 1.85);
    if (t > 1.1 && t < 1.75) sx = 1 - 0.1 * Math.abs(Math.sin((r * Math.PI) / 180));
    return { x, y, h, r, sx };
  }
  // Bank into the turn once he's flying a path (B7–B9): turn rate × 0.09,
  // clamped to ±28°, weighted by speed, averaged over ±30 ms.
  function bank(t) {
    const L = S.L;
    const a = 3.48;
    const b = L.mobile ? 4.62 : 4.78;
    if (t <= a || t >= b) return 0;
    let sum = 0;
    for (const dt of [-0.03, 0, 0.03]) {
      const tt = clamp(t + dt, a + 0.011, b - 0.011);
      const p0 = flight(tt - 0.01);
      const p1 = flight(tt);
      const p2 = flight(tt + 0.01);
      const v1 = [p1.x - p0.x, p1.y - p0.y];
      const v2 = [p2.x - p1.x, p2.y - p1.y];
      const turn = Math.atan2(v1[0] * v2[1] - v1[1] * v2[0], v1[0] * v2[0] + v1[1] * v2[1]) * (180 / Math.PI) / 0.01;
      const speed = Math.hypot(v2[0], v2[1]) / 0.01;
      sum += clamp(turn * 0.09, -28, 28) * clamp(speed / (0.6 * L.H));
    }
    return (sum / 3) * env(t, a, b, 0.1);
  }

  // Keeps him inside the frame while he turns (wing tips included): his
  // art box about the root, rotated, must clear the viewport by 8 px.
  function fit(f, t) {
    if (t < 0.9 || t > 3.4) return f;
    const L = S.L;
    const rad = (f.r * Math.PI) / 180;
    const c = Math.cos(rad);
    const s = Math.sin(rad);
    let ex = 0;
    let ey = 0;
    // (x ±120: the wings' reach on a full down-stroke, banked)
    for (const [px, py] of [[-120, -151], [120, -151], [-120, 109], [120, 109]]) {
      ex = Math.max(ex, Math.abs(px * c * f.sx - py * s));
      ey = Math.max(ey, Math.abs(px * s * f.sx + py * c));
    }
    const m = 8;
    const hx = (Math.min(f.x, L.W - f.x) - m) / ex;
    const hy = (Math.min(f.y, L.H - f.y) - m) / ey;
    // A soft limit: the size eases into it (slope 1 at 80%), never a kink.
    const lim = 300 * Math.min(hx, hy);
    const x = f.h / lim;
    if (x > 0.8) f.h = lim * (1 - 0.2 * Math.exp(-(x - 0.8) / 0.2));
    return f;
  }

  // The pose, with overlap: each joint samples the key track at its own lag
  // (head and eyes lead; torso, wings, arms, legs, feet, drape follow), then
  // the oscillations and gestures are added (§2.5).
  function poseFor(t) {
    const A = (dt) => poseAt(t - dt);
    const p = full(A(0));
    const head = A(-0.05);
    const torso = A(0.06);
    const wings = A(0.07);
    const legs = A(0.06);
    const feet = A(0.08);
    const drape = A(0.08);
    p.head = { ...head.head };
    p.eyes = { ...A(-0.04).eyes };
    p.torso = { ...torso.torso };
    p.wingL = wings.wingL;
    p.wingR = A(0.08).wingR;
    p.armL = { ...A(0.06).armL };
    p.armR = { ...A(0.04).armR };
    p.legL = { hip: legs.legL.hip, ankle: feet.legL.ankle, sy: feet.legL.sy };
    p.legR = { hip: A(0.07).legR.hip, ankle: feet.legR.ankle, sy: feet.legR.sy };
    p.drape = { ...drape.drape };
    p.sparkle = { ...p.sparkle };
    const L = S.L;
    const qEnd = L.mobile ? 4.0 : 4.15;
    // Wings: each its own phase and amplitude (independent), per beat.
    const flap = (ph, amp) => 22 * amp * Math.sin(TAU * 7 * t + ph) * env(t, 0.66, 1.02, 0.08)
      + 6 * amp * Math.sin(TAU * 5 * t + ph) * env(t, 1.1, 1.62, 0.1)
      + 6 * amp * Math.sin(TAU * 2.4 * (t - 1.85) + ph) * env(t, 1.85, 3.36, 0.15)
      + 20 * amp * Math.sin(TAU * 8 * (t - 3.56) + ph) * env(t, 3.56, qEnd + 0.12, 0.08);
    p.wingL += flap(0, 1);
    p.wingR += flap(0.5, 0.92) + 6 * bump(t, 2.3, 2.5, 3.1);
    // Breath (torso, about the hips) and the legs trailing the bob by 80 ms.
    p.torso.breath += 0.5 * Math.sin(TAU * 0.8 * (t - 1.85)) * env(t, 1.85, 3.36, 0.2);
    const sway = Math.sin(TAU * 1.6 * (t - 1.93)) * env(t, 1.85, 3.3, 0.2);
    p.legL.hip += 2 * sway;
    p.legR.hip += 2 * sway;
    p.legL.ankle += 2 * sway;
    p.legR.ankle += 2 * sway;
    // Flight: arms and drape flutter.
    const fl = env(t, 3.6, qEnd + 0.1, 0.1);
    p.armL.sh += 4 * Math.sin(TAU * 4 * t) * fl;
    p.armR.sh += 4 * Math.sin(TAU * 4 * t + 1) * fl;
    p.drape.skew += 4 * Math.sin(TAU * 4 * t + 0.6) * fl;
    // The wave: two wags of the forearm at 3 Hz, the shoulder following through.
    const wag = env(t, 2.48, 2.95, 0.06);
    p.armR.el += 30 * (0.5 - 0.5 * Math.cos(TAU * 3 * (t - 2.48))) * wag;
    p.armR.sh += -5 * Math.sin(TAU * 3 * (t - 2.48) - 0.9) * wag;
    p.drape.skew += 2 * Math.sin(TAU * 3 * (t - 2.52)) * wag;
    // Blinks: one as he settles (1.88–2.04), a double-take as he notices.
    const blink = (a) => io(lin(t, a, a + 0.06)) * (1 - io(lin(t, a + 0.09, a + 0.16)));
    p.eyes.blink = Math.max(p.eyes.blink, blink(1.88), blink(3.12) * 0.9);
    // "Hey," (mouth), then a few syllables of the second line.
    p.mouth.open += 0.6 * bump(t, 2.06, 2.12, 2.22) + 0.35 * bump(t, 2.38, 2.44, 2.52) + 0.3 * bump(t, 2.56, 2.62, 2.7) + 0.3 * bump(t, 2.74, 2.8, 2.88);
    // The sparkle twinkles (a quarter turn is the same shape, so it ends at rest).
    p.sparkle.s += 0.4 * bump(t, 2.4, 2.6, 2.8);
    p.sparkle.r = (90 * io(lin(t, 2.4, 2.8))) % 90;
    return p;
  }

  // ---- The star canvas (0–4.25 s) ----
  function dollyK(t) {
    if (t < 0.3) return 0.04 * (t / 0.3);
    if (t < 0.86) return 0.04 + 0.41 * p2in(lin(t, 0.3, 0.86));
    if (t < 1.1) return 0.45;
    return lerp(0.45, 0.2, io(lin(t, 1.1, 1.62)));
  }
  function drawSky(t, f) {
    const E = S.el;
    const L = S.L;
    const ctx = E.ctx;
    if (!ctx) return;
    const on = t < 4.25;
    css(E.canvas, 'visibility', on ? '' : 'hidden');
    if (!on) return;
    ctx.clearRect(0, 0, L.W, L.H);
    const k = dollyK(t);
    const dk = t > 0.3 && t < 0.86 ? (0.41 * 2 * lin(t, 0.3, 0.86)) / 0.56 : 0;
    const radial = env(t, 0.4, 1.0, 0.15);
    const pan = L.W * (0.03 * io(lin(t, 3.48, 3.62)) * (1 - io(lin(t, 4.15, 4.6))));
    const VP = L.G;
    const fade = [
      io(lin(t, 0, 0.3)) * (1 - io(lin(t, 3.75, 4.25))),
      io(lin(t, 0.1, 0.35)) * (1 - io(lin(t, 3.6, 4.05))),
      io(lin(t, 0.15, 0.4)) * (1 - io(lin(t, 3.6, 4.05))),
    ];
    ctx.lineCap = 'round';
    for (const s of E.stars) {
      const fa = fade[s.layer];
      if (fa <= 0) continue;
      const g = 1 + 0.8 * s.d * k;
      const x = VP[0] + (s.x - VP[0]) * g - pan * s.d;
      const y = VP[1] + (s.y - VP[1]) * g;
      let a = s.a * fa;
      if (s.layer === 0) a *= 1 + 0.2 * Math.sin(TAU * s.f * t + s.ph);
      if (x < -40 || y < -40 || x > L.W + 40 || y > L.H + 40) continue;
      if (s.layer > 0 && radial > 0 && dk > 0) {
        const dx = x - VP[0];
        const dy = y - VP[1];
        const dist = Math.hypot(dx, dy) || 1;
        const len = Math.min(36, dist * 0.8 * s.d * dk * 0.06) * radial;
        if (len > 1) {
          ctx.strokeStyle = `rgba(${s.c},${n3(Math.min(0.5, a) * radial)})`;
          ctx.lineWidth = s.r * 1.2;
          ctx.beginPath();
          ctx.moveTo(x, y);
          ctx.lineTo(x - (dx / dist) * len, y - (dy / dist) * len);
          ctx.stroke();
        }
      }
      ctx.fillStyle = `rgba(${s.c},${n3(clamp(a))})`;
      ctx.beginPath();
      ctx.arc(x, y, s.r, 0, TAU);
      ctx.fill();
    }
    // The shooting star: a white core with a violet halo and a tapered
    // blue-to-purple streak along its path; it is Merc, who takes its place.
    const sa = io(lin(t, 0.3, 0.4)) * (1 - io(lin(t, 0.66, 0.86)));
    const wa = io(lin(t, 0.3, 0.4)) * (1 - io(lin(t, 0.7, 0.98)));
    const rc = 2.5 + 3.5 * lin(t, 0.3, 0.86);
    if (wa > 0) {
      const head = streak(ctx, t, 0.1, 0.859, 0.016, rc * 0.95, wa);
      if (sa > 0) {
        const hx = f && t >= 0.86 ? f.x : head[0];
        const hy = f && t >= 0.86 ? f.y : head[1];
        const halo = ctx.createRadialGradient(hx, hy, 0, hx, hy, rc * 5);
        halo.addColorStop(0, `rgba(194,174,255,${n3(0.5 * sa)})`);
        halo.addColorStop(1, 'rgba(194,174,255,0)');
        ctx.fillStyle = halo;
        ctx.beginPath();
        ctx.arc(hx, hy, rc * 5, 0, TAU);
        ctx.fill();
        const core = ctx.createRadialGradient(hx, hy, 0, hx, hy, rc);
        core.addColorStop(0, `rgba(255,255,255,${n3(sa)})`);
        core.addColorStop(0.6, `rgba(194,174,255,${n3(0.8 * sa)})`);
        core.addColorStop(1, 'rgba(194,174,255,0)');
        ctx.fillStyle = core;
        ctx.beginPath();
        ctx.arc(hx, hy, rc, 0, TAU);
        ctx.fill();
      }
    }
    // The launch's wake (B7), leading into the question mark's trail.
    const la = io(lin(t, 3.5, 3.56)) * (1 - io(lin(t, 3.62, 3.8)));
    if (la > 0 && S.Z) streak(ctx, t, 3.48, 3.75, 0.012, 0.04 * L.S0, la);
  }
  // A tapered streak along Merc's own path, from t back to a (never past b),
  // white at the head to periwinkle to transparent purple: returns the head.
  function streak(ctx, t, a, b, dt, w0, alpha) {
    const pts = [];
    for (let j = 0; j <= 14; j++) {
      const f = flight(clamp(t - j * dt, a, b));
      pts.push([f.x, f.y]);
    }
    const head = pts[0];
    const tail = pts[pts.length - 1];
    if (Math.hypot(head[0] - tail[0], head[1] - tail[1]) <= 2) return head;
    const left = [];
    const right = [];
    pts.forEach((p, j) => {
      const q = pts[Math.min(pts.length - 1, j + 1)];
      const o = pts[Math.max(0, j - 1)];
      let dx = o[0] - q[0];
      let dy = o[1] - q[1];
      const dl = Math.hypot(dx, dy) || 1;
      dx /= dl;
      dy /= dl;
      const w = w0 * (1 - j / (pts.length - 1));
      left.push([p[0] - dy * w, p[1] + dx * w]);
      right.push([p[0] + dy * w, p[1] - dx * w]);
    });
    const gr = ctx.createLinearGradient(head[0], head[1], tail[0], tail[1]);
    gr.addColorStop(0, `rgba(255,255,255,${n3(0.9 * alpha)})`);
    gr.addColorStop(0.35, `rgba(157,178,255,${n3(0.55 * alpha)})`);
    gr.addColorStop(1, 'rgba(177,76,242,0)');
    ctx.fillStyle = gr;
    ctx.beginPath();
    left.forEach((p, j) => (j ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])));
    right.reverse().forEach((p) => ctx.lineTo(p[0], p[1]));
    ctx.closePath();
    ctx.fill();
    return head;
  }

  // ---- render(t): the whole frame from the clock ----
  function render(t) {
    const L = S.L;
    const E = S.el;
    const mobile = L.mobile;
    // Late reads at 3.00, 3.70 and 4.15 s (§5.3).
    if (t >= 2 && !LUT) buildMark();   // in the hover, well before it's needed
    const due = t >= 4.15 ? 3 : t >= 3.7 ? 2 : t >= 3 ? 1 : 0;
    if (due > S.reads) { S.reads = due; measure(); }
    const Z = S.Z;
    const qEnd = mobile ? 4.0 : 4.15;
    const homeAt = mobile ? 4.6 : 4.92;
    // Grounds: the night over the page, then the header band's (§2.3 B8, B8‴).
    const pre = S.replay ? io(lin(t, 0, 0.3)) : 1;
    css(E.ground, 'opacity', String(n3(pre * (1 - io(lin(t, 3.75, 4.25))))));
    css(E.head, 'opacity', String(n3(pre * (1 - io(mobile ? lin(t, 4.5, 4.8) : lin(t, 4.72, 4.98))))));
    // The page's sparkles: the clone shows until the ground is gone.
    if (E.sky) css(E.sky, 'opacity', String(n3(Math.min(1, 3 * pre * (1 - io(lin(t, 3.75, 4.25)))) * io(lin(t, 0, 0.3)))));

    // Merc.
    const away = t < homeAt && !(S.replay && t < 0.3);
    let f = null;
    if (away) {
      place(false);
      f = fit(flight(t), t);
      f.r += bank(t);
      const k = f.h / L.SMAX;
      const o = io(lin(t, 0.66, 0.8));
      const rr = ((f.r % 360) + 540) % 360 - 180;
      const tx = f.x - L.bw / 2;
      const ty = f.y - (170 / 300) * L.bh;
      css(E.merc, 'transform', `translate(${n3(tx)}px, ${n3(ty)}px) rotate(${n3(rr)}deg) scale(${n3(k * f.sx * 1000) / 1000}, ${n3(k * 1000) / 1000})`);
      css(E.merc, 'opacity', String(n3(o)));
      css(E.merc, 'visibility', o > 0 ? '' : 'hidden');
      S.rig.pose(poseFor(t));
      // His glow follows him.
      const go = 0.9 * io(lin(t, 0.66, 0.95)) - 0.3 * io(lin(t, 1.1, 1.62)) - 0.6 * io(lin(t, qEnd, qEnd + 0.45));
      const gs = (1.9 * 0.8 * f.h) / 200;
      css(E.glow, 'transform', `translate(${n3(f.x - 100)}px, ${n3(f.y - 0.08 * f.h - 100)}px) scale(${n3(gs)})`);
      css(E.glow, 'opacity', String(n3(clamp(go))));
    } else {
      css(E.merc, 'visibility', 'hidden');
      css(E.glow, 'opacity', '0');
      place(true);
    }
    drawSky(t, f);

    // The arrival burst (B1″): six four-point sparkles round his silhouette.
    if (t > 0.95 && t < 1.5) {
      const h = 1.17 * L.S0;
      E.sparks.forEach((s) => {
        const x = lin(t, s.t0, s.t0 + 0.36);
        const sc = Math.sin(Math.PI * x) * (s.size / 20);
        const d = s.drift * out(x);
        const cx = L.G[0] + Math.cos(s.a) * (0.38 * 0.8 * h + d);
        const cy = L.G[1] - 0.07 * h + Math.sin(s.a) * (0.46 * h + d);
        at(s.el, 'opacity', x > 0 && x < 1 ? '1' : '0');
        at(s.el, 'transform', `translate(${n3(cx)} ${n3(cy)}) rotate(${n3(45 * x)}) scale(${n3(Math.max(0.001, sc))})`);
      });
    } else E.sparks.forEach((s) => at(s.el, 'opacity', '0'));

    // The question mark (B7′–B8′): stacked strokes revealed by dash offset
    // with the leading end at his root, the hot head, then the dot blooms;
    // the whole mark holds, then fades.
    if (Z && t >= 3.62 && t < (mobile ? 4.5 : 4.72)) {
      at(E.trailG, 'visibility', 'visible');
      const xx = lin(t, 3.62, qEnd);
      const u = 0.55 * xx + 0.45 * Math.sin((xx * Math.PI) / 2);
      const len = LUT.len;
      E.strokes.forEach((p) => at(p, 'stroke-dashoffset', n3(len * (1 - u))));
      const hold = mobile ? [4.3, 4.5] : [4.45, 4.68];
      at(E.trailG, 'opacity', String(n3(1 - io(lin(t, hold[0], hold[1])))));
      const hot = 1 - io(lin(t, qEnd, qEnd + 0.15));
      at(E.hot, 'stroke-dasharray', `${n3(0.1 * len)} ${n3(2 * len)}`);
      at(E.hot, 'stroke-dashoffset', n3(-(u * len - 0.1 * len)));
      at(E.hot, 'opacity', String(n3(hot * clamp(u * 8))));
      const db = mobile ? [4.0, 4.15] : [4.15, 4.32];
      const bx = lin(t, db[0], db[1]);
      const ds = bx <= 0 ? 0 : bx < 0.65 ? 1.1 * out(bx / 0.65) : lerp(1.1, 1, io((bx - 0.65) / 0.35));
      at(E.dot, 'opacity', bx > 0 ? '1' : '0');
      at(E.dot, 'transform', `translate(${MARK_DOT[0]} ${MARK_DOT[1]}) rotate(${n3(-45 * (1 - out(bx)))}) scale(${n3(Math.max(0.001, 1.7 * ds))})`);
    } else at(E.trailG, 'visibility', 'hidden');

    // The greeting, timed to his gestures (B4, B5), dissolving upward (B7).
    const word = (el, tin, din, dy, tout) => {
      const a = out(lin(t, tin, tin + din));
      const b = out(lin(t, tout, tout + 0.28));
      const o = n3(a * (1 - b));
      css(el, 'transform', `translateY(${n3(dy * (1 - a) - 16 * b)}px)`);
      css(el, 'opacity', String(o));
      return o;
    };
    let shown = 0;
    [2.08, 2.15, 2.24].forEach((ti, i) => { shown += word(E.words1[i], ti, 0.45, 24, 3.48 + 0.03 * i); });
    E.words2.forEach((el, i) => { shown += word(el, 2.36 + 0.04 * i, 0.38, 24, 3.62 + 0.03 * i); });
    // Unpainted while no word shows: a font swap under the curtain then
    // moves no text, so the greeting adds nothing to layout shift (CLS).
    css(E.type, 'visibility', shown > 0 ? '' : 'hidden');

    // Skip: discreet from the start, gone before the last frame.
    if (E.skip) {
      const so = 0.7 * (1 - io(lin(t, 4.6, 4.9)));
      css(E.skip, 'opacity', String(n3(so)));
      css(E.skip, 'visibility', so > 0.01 ? '' : 'hidden');
    }

    // The page (B8″, B8‴): from-states only after the first paint and from
    // 3.70 s, under the opaque ground (§5.6); at END every value is the identity.
    const live = t >= 3.7 && S.painted;
    hero.parts.forEach((el, i) => {
      if (!live) return rise(el, 0, 1);
      const a = mobile ? out(lin(t, 4.42 + 0.05 * i, 4.75 + 0.05 * i)) : out(lin(t, 3.95 + 0.08 * i, 4.55 + 0.08 * i));
      return rise(el, (mobile ? 20 : 28) * (1 - a), a);
    });
    if (hero.phone) {
      if (!live) rise(hero.phone, 0, 1);
      else {
        const pa = mobile ? lin(t, 4.45, 5) : lin(t, 4.4, 4.98);
        rise(hero.phone, (mobile ? 0.2 : 0.12) * L.H * (1 - p3out(pa)), io(mobile ? lin(t, 4.45, 4.75) : lin(t, 4.52, 4.82)));
      }
    }
    // The hero's foot (pause control, caption): through the veil while
    // motion.js's hero scene owns it, written here otherwise (§5.5).
    const veil = t < 3.7 ? 1 : out(lin(t, 4.55, 4.95));
    if (veil !== api.veil) {
      api.veil = veil;
      if (api.owner) frameFns.forEach((fn) => fn());
    }
    hero.foot.forEach((el) => {
      if (api.owner || !live) rise(el, 0, 1);
      else rise(el, 16 * (1 - veil), veil);
    });
  }

  // ---- Running it ----
  function loop(now) {
    if (!S.running || S.paused) return;
    // The clock starts on the second frame: the first shows frame 0 and
    // carries intro.js's own set-up (its timestamp can be older than that
    // work). On a first load frame 0 also holds, for at most 250 ms, until
    // the page's other deferred scripts have run (DOMContentLoaded), so
    // their start-up lands before the clock instead of in it. A later
    // stall is absorbed by the dark opening, before the shooting star:
    // there the clock moves on by at most one frame per frame, so it never
    // skips ahead.
    if (!S.t0) {
      if (!S.armed) {
        S.armed = pageReady || now - S.hold > 250;
        S.raf = requestAnimationFrame(loop);
        return;
      }
      S.t0 = now;
    } else if (now - S.last > 34 && now - S.t0 < 300) S.t0 += now - S.last - 1000 / 60;
    S.last = now;
    const t = (now - S.t0) / 1000;
    if (S.frames) { S.frames.push(now); S.clock.push(t); }
    S.t = t;
    if (S.replay && S.jump && t >= 0.3) {
      S.jump = false;
      jumpTop();
      if (hero.stars) { S.sky = rect(hero.stars); placeSky(); }
    }
    try { render(Math.min(t, END)); } catch (e) { finish('error'); return; }
    if (t >= END) { finish('end'); return; }
    S.raf = requestAnimationFrame(loop);
  }
  function jumpTop() {
    S.ignoreScroll = performance.now() + 300;
    window.scrollTo(0, 0);
  }

  function listen(target, type, fn, opts) { target.addEventListener(type, fn, opts); S.listeners.push(() => target.removeEventListener(type, fn, opts)); }
  function attach() {
    const cap = { capture: true, passive: true };
    const w0 = window.innerWidth;
    const h0 = window.innerHeight;
    listen(window, 'keydown', (e) => {
      if (['Tab', 'Shift', 'Control', 'Alt', 'Meta', 'CapsLock'].includes(e.key)) return;
      finish('key');
    }, { capture: true });
    listen(window, 'wheel', () => finish('wheel'), cap);
    const tap = (e) => {
      const p = e.touches && e.touches[0] ? e.touches[0] : e;
      finish('tap', [p.clientX, p.clientY]);
    };
    listen(window, 'touchstart', tap, cap);
    listen(window, 'pointerdown', tap, cap);
    listen(window, 'scroll', () => { if (window.scrollY > 2 && !(S.ignoreScroll > performance.now())) finish('scroll'); }, cap);
    listen(window, 'resize', () => {
      if (window.innerWidth !== w0 || (S.L.fine && Math.abs(window.innerHeight - h0) > 150)) finish('resize');
    }, cap);
    listen(window, 'focusin', (e) => { if (!S.el || e.target !== S.el.skip) finish('focus'); }, { capture: true });
    listen(doc, 'visibilitychange', () => { if (doc.hidden) finish('hidden'); });
    listen(window, 'pagehide', () => finish('pagehide'));
    listen(window, 'error', () => finish('error'));
    const m = window.matchMedia && window.matchMedia(CALM);
    if (m && m.addEventListener) listen(m, 'change', () => finish('motion'));
  }

  function start(replaying) {
    const W = window.innerWidth;
    const H = window.innerHeight;
    // The composition is decided from the scroll-0 layout; a replay from a
    // scrolled page keeps the first one made at this size.
    S.L = S.comp && S.comp.W === W && S.comp.H === H ? { ...S.comp } : layout();
    S.comp = S.L;
    S.Z = null;
    S.reads = 0;
    keys = KEYS(S.L.mobile);
    S.replay = replaying;
    S.jump = replaying && window.scrollY > 0;
    if (S.frames) { S.frames = []; S.clock = []; }
    const ov = build();
    // Before the clock starts: the ? lookup table (161 getPointAtLength
    // calls, about 45 ms on a 4x-throttled phone) would otherwise cost a
    // frame in the hover.
    buildMark();
    S.rig = MercRig(svg);
    if (hero.stars && !S.jump) S.sky = rect(hero.stars);
    placeSky();
    // Skip intro: a real button, the first Tab stop (§5.6).
    const skip = mk('button', 'mi-skip');
    skip.type = 'button';
    skip.textContent = 'Skip intro';
    skip.addEventListener('click', () => finish('skip'));
    S.el.skip = skip;
    doc.body.prepend(skip);
    doc.body.append(ov);
    html.classList.remove('intro');
    html.classList.add('intro-run');
    S.running = true;
    api.running = true;
    api.veil = 0;
    S.home = true;
    // Warm-up, also before the clock: the first frames of each beat would
    // otherwise compile render()'s paths (flight, poses, sky, greeting)
    // mid-shot. Nothing is painted in between: render(0) rewrites every
    // value they wrote, in the same task, except the burst's (hidden)
    // transforms, which are taken off.
    [0.35, 0.7, 1.05, 1.5, 2.2, 2.6].forEach(render);
    S.el.sparks.forEach((s) => at(s.el, 'transform', null));
    render(0);
    if (HOLD) { S.paused = true; attach(); return; }
    S.t0 = 0;
    S.last = 0;
    S.armed = false;
    S.hold = performance.now();
    S.paused = false;
    if (replaying) requestAnimationFrame(() => { if (S.running) attach(); });
    else attach();
    S.raf = requestAnimationFrame(loop);
  }

  function finish(reason, point) {
    if (!S.running) return;
    S.running = false;
    cancelAnimationFrame(S.raf);
    const hadFocus = S.el && doc.activeElement === S.el.skip;
    // Each step on its own: a failure in one never leaves the overlay up.
    try { render(END); } catch (e) { /* the teardown below still runs */ }
    try { place(true); } catch (e) { /* below */ }
    if (svg.parentNode !== homeEl) homeEl.append(svg);
    svg.classList.add('is-greeted');
    ledger.forEach((o, el) => Object.entries(o).forEach(([prop, v]) => { if (v) el.style.setProperty(prop, v); else el.style.removeProperty(prop); }));
    ledger.clear();
    const E = S.el;
    if (E) {
      if (E.canvas) { E.canvas.width = 0; E.canvas.height = 0; }
      E.ov.remove();
      if (E.skip) E.skip.remove();
    }
    S.el = null;
    html.classList.remove('intro', 'intro-run');
    api.running = false;
    api.veil = 1;
    S.listeners.forEach((fn) => fn());
    S.listeners = [];
    frameFns.forEach((fn) => fn());
    ends.forEach((fn) => { try { fn(); } catch (e) { /* a hook's failure isn't the page's */ } });
    if (hadFocus && hero.h1) {
      hero.h1.setAttribute('tabindex', '-1');
      hero.h1.addEventListener('blur', () => hero.h1.removeAttribute('tabindex'), { once: true });
      hero.h1.focus({ preventScroll: true });
    } else if (S.replay && reason === 'end' && homeEl !== slot) homeEl.focus({ preventScroll: true });
    // A skipping tap never clicks what is under it (§5.4).
    if (point) {
      const t0 = performance.now();
      const swallow = (e) => {
        window.removeEventListener('click', swallow, true);
        if (performance.now() - t0 < 700 && Math.hypot(e.clientX - point[0], e.clientY - point[1]) < 24) { e.preventDefault(); e.stopPropagation(); }
      };
      window.addEventListener('click', swallow, true);
      setTimeout(() => window.removeEventListener('click', swallow, true), 700);
    }
    if (DEBUG && window.__mercIntro) window.__mercIntro.last = reason;
  }

  // ---- Replay through Merc (§5.7) ----
  function replay() {
    if (S.running || !allowed()) return;
    if (window.innerWidth < 320 || window.innerHeight < 480) return;
    start(true);
  }
  function wrapMerc() {
    if (homeEl !== slot || !allowed()) return;
    const b = doc.createElement('button');
    b.type = 'button';
    b.className = 'merc-replay';
    b.setAttribute('aria-label', 'Replay Merc’s hello');
    const inSlot = svg.parentNode === slot;
    if (inSlot) slot.insertBefore(b, svg);
    else slot.append(b);
    if (inSlot) b.append(svg);
    homeNext = null;
    svg.setAttribute('aria-hidden', 'true');
    b.addEventListener('click', () => replay());
    homeEl = b;
    const m = window.matchMedia && window.matchMedia(CALM);
    const undo = () => {
      if (allowed() || homeEl === slot) return;
      if (svg.parentNode === b) slot.insertBefore(svg, b);
      b.remove();
      svg.removeAttribute('aria-hidden');
      homeEl = slot;
    };
    if (m && m.addEventListener) m.addEventListener('change', undo);
  }

  // ---- Go or no-go (§5.1, §5.2) ----
  // Is home.css's curtain still up? It drops by itself 0.3 s after its first
  // frame (mi-failsafe), so a late intro.js never covers a page the visitor
  // already sees: once it has dropped, or if there is none (home.css
  // failed), there is no shot.
  const curtainUp = () => {
    try {
      const cs = getComputedStyle(doc.body, '::after');
      return cs.content !== 'none' && cs.visibility !== 'hidden';
    } catch (e) { return false; }
  };
  let go = html.classList.contains('intro');
  if (go && !allowed()) go = false;
  if (go && !DEBUG && (doc.hidden || window.scrollY !== 0 || location.hash || !curtainUp())) go = false;
  if (html.classList.contains('intro')) store();
  try {
    if (go) start(false); else late();
  } catch (e) {
    // Setting up failed: the curtain fades, Merc goes home, the page is the page.
    try { if (svg.parentNode !== homeEl) homeEl.append(svg); } catch (x) { /* nothing more to undo */ }
    if (S.el) { S.el.ov.remove(); if (S.el.skip) S.el.skip.remove(); }
    S.running = false;
    api.running = false;
    api.veil = 1;
    html.classList.remove('intro-run');
    html.classList.add('intro');
    late();
  }
  wrapMerc();

  if (DEBUG) {
    window.__mercRig = MercRig;
    window.__mercIntro = {
      duration: END,
      beats: BEATS,
      get frames() { return S.frames; },
      get clock() { return S.clock; },
      get rig() { return S.rig; },
      get running() { return S.running; },
      seek(t) {
        if (!S.running) return;
        S.paused = true;
        cancelAnimationFrame(S.raf);
        S.t = t;
        if (t >= 3) { S.reads = t >= 4.15 ? 3 : t >= 3.7 ? 2 : 1; measure(); }
        render(clamp(t, 0, END));
      },
      play() {
        if (!S.running) return;
        S.paused = false;
        S.t0 = performance.now() - S.t * 1000;
        S.last = performance.now();
        S.raf = requestAnimationFrame(loop);
      },
      pause() { S.paused = true; cancelAnimationFrame(S.raf); },
      finish: () => finish('debug'),
      replay: () => replay(),
      layout: () => ({ ...S.L, ...(S.Z || {}) }),
    };
  }
})();
