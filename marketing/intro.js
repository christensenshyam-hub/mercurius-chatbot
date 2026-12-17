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

  // Part 2 (the shot) builds on MercRig. Until then the rig is only reachable
  // for checks and frame captures, and only with ?introdebug.
  if (/[?&]introdebug\b/.test(location.search)) window.__mercRig = MercRig;
})();
