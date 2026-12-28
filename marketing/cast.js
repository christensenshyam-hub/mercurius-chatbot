/* The cast: Merc, Mina, Mars and Sol, drawn and moved in code.
 *
 * Mina, Mars and Sol are the app's own drawings, line for line: the shapes,
 * colours and timing come from ios/Packages/DesignSystem/Sources/Cast
 * (MinaArt, MarsArt, SolArt, CastActing). Merc is assets/brand/merc.svg.
 * The same code writes the still pictures in assets/brand/cast/
 * (scripts/build-cast.mjs), so a still and a moving figure always match.
 *
 * Used by the homepage's #cast, /debate (Mars) and the 404 page (Sol).
 * Without JS, or with reduced motion, the stills show (on /debate Mars takes
 * the pose a cue ends in, as one picture). A figure moves when something
 * happens and is at rest again within five seconds (WCAG 2.2.2);
 * nothing draws while it rests or is off the screen. No network requests.
 */
(function (root) {
  'use strict';

  // ── Paint ──────────────────────────────────────────────────────────────
  const flat = (hex, a = 1) => ({ hex, a });
  const lin = (x0, y0, x1, y1, ...stops) => ({ lin: [x0, y0, x1, y1], stops });
  const rad = (x, y, r, ...stops) => ({ rad: [x, y, r], stops });
  const DEG = Math.PI / 180;
  const n2 = (v) => String(Math.round(v * 100) / 100);
  const box = (x, y, w, h, r0) => {
    const r = Math.max(0, Math.min(r0, w / 2, h / 2)), a = `A${n2(r)} ${n2(r)} 0 0 1 `;
    return `M${n2(x + r)} ${n2(y)}H${n2(x + w - r)}${a}${n2(x + w)} ${n2(y + r)}V${n2(y + h - r)}${a}${n2(x + w - r)} ${n2(y + h)}H${n2(x + r)}${a}${n2(x)} ${n2(y + h - r)}V${n2(y + r)}${a}${n2(x + r)} ${n2(y)}Z`;
  };
  const oval = (rx, ry) => `M${n2(-rx)} 0A${n2(rx)} ${n2(ry)} 0 1 1 ${n2(rx)} 0A${n2(rx)} ${n2(ry)} 0 1 1 ${n2(-rx)} 0Z`;
  const SPARK = 'M0 -1C.14 -.23 .20 -.13 .9 0C.19 .11 .12 .20 0 1C-.14 .23 -.20 .13 -.9 0C-.19 -.11 -.12 -.20 0 -1Z';

  /** The marks every pen has, over move/turn/scale/saved/fill/stroke/glow. */
  class Pen {
    oval(x, y, rx, ry, paint, deg = 0) {
      if (rx <= 0 || ry <= 0) return;
      if (!deg) return this.fill(`M${n2(x - rx)} ${n2(y)}a${n2(rx)} ${n2(ry)} 0 1 1 ${n2(rx * 2)} 0a${n2(rx)} ${n2(ry)} 0 1 1 ${n2(-rx * 2)} 0Z`, paint);
      this.saved(() => { this.move(x, y); this.turn(deg * DEG); this.fill(oval(rx, ry), paint); });
    }
    box(x, y, w, h, r, paint) { this.fill(box(x, y, w, h, r), paint); }
    line(x, y, x1, y1, w, paint) { this.stroke(`M${n2(x)} ${n2(y)}L${n2(x1)} ${n2(y1)}`, paint, w); }
    curve(x, y, mx, my, x1, y1, w, paint) { this.stroke(`M${n2(x)} ${n2(y)}Q${n2(mx)} ${n2(my)} ${n2(x1)} ${n2(y1)}`, paint, w); }
    star(x, y, r, hex, a = 1, turned = 0) {
      if (r <= 0.01) return;
      this.saved(() => { this.move(x, y); this.turn(turned); this.scale(r, r); this.fill(SPARK, flat(hex, a)); });
    }
  }

  /** Draws on a canvas. */
  class CanvasPen extends Pen {
    constructor(ctx) { super(); this.c = ctx; }
    move(x, y) { this.c.translate(x, y); }
    turn(r) { this.c.rotate(r); }
    scale(x, y) { this.c.scale(x, y); }
    saved(draw) { this.c.save(); draw(); this.c.restore(); }
    paint(p) {
      if (p.hex) return rgba(p.hex, p.a);
      const g = p.lin ? this.c.createLinearGradient(...p.lin) : this.c.createRadialGradient(p.rad[0], p.rad[1], 0, p.rad[0], p.rad[1], p.rad[2]);
      p.stops.forEach((s, i) => (Array.isArray(s) ? g.addColorStop(s[0], rgba(s[1], s[2])) : g.addColorStop(i / (p.stops.length - 1), s)));
      return g;
    }
    fill(d, p) { this.c.fillStyle = this.paint(p); this.c.fill(path(d)); }
    stroke(d, p, w) {
      Object.assign(this.c, { strokeStyle: this.paint(p), lineWidth: w, lineCap: 'round', lineJoin: 'round' });
      this.c.stroke(path(d));
    }
  }
  const rgba = (hex, a = 1) => {
    if (a >= 1) return hex;
    const v = parseInt(hex.slice(1), 16);
    return `rgba(${v >> 16}, ${(v >> 8) & 255}, ${v & 255}, ${Math.max(0, a)})`;
  };
  const paths = new Map();
  const path = (d) => {
    let p = paths.get(d);
    if (!p) {
      if (paths.size > 600) paths.clear();
      paths.set(d, p = new root.Path2D(d));
    }
    return p;
  };

  // ── Merc (assets/brand/merc.svg, 240 × 300, soles at 279) ──────────────
  const INK = '#24184F';
  const WING = (x) => lin(x, 19, x + 20, 107, [0, '#C3D3FF'], [0.45, '#7E98FB'], [1, '#3E5CF1']);
  const LIMB = (y, y1) => lin(0, y, 0, y1, '#5D5CF4', '#7337E5');
  const BELT = (y, y1) => lin(0, y, 0, y1, '#F0CF6A', '#C79D3C');
  function merc(pen, p) {
    const g = p.gesture, f = p.time * 3.2;
    pen.move(-120, -279);
    for (const s of [-1, 1]) pen.box(s < 0 ? 99 : 125, 240, 16, 28, 5, flat('#7335E4'));
    for (const x of [87, 121]) pen.box(x, 262, 32, 17, 8.5, flat('#7A37E8'));
    pen.move(0, 0.9 * Math.sin(f) - 2 * g);
    const about = (x, y, r, draw) => pen.saved(() => { pen.move(x, y); pen.turn(r * DEG); pen.move(-x, -y); draw(); });
    const headed = (draw) => pen.saved(() => {
      pen.move(120 + 2 * p.lookX, 146 + 0.8 * Math.sin(f - 0.4)); pen.turn((p.tilt + 0.8 * Math.sin(f - 0.7)) * DEG); pen.move(-120, -146); draw();
    });
    // The wings are on his helmet, behind his head.
    headed(() => {
      about(86, 84, 1.2 * Math.sin(f * 1.1) + 13 * g, () => {
        pen.fill('M86 74C82 56 74 38 64 26C57 19 49 23 50 33C42 35 39 45 44 53C37 57 37 69 44 73C38 79 40 91 49 93C48 101 57 107 66 101C74 97 81 95 88 92Z', WING(45));
        pen.stroke('M57 31C63 41 70 54 76 68', flat('#FFFFFF', 0.35), 3);
      });
      about(154, 84, -1.2 * Math.sin(f * 1.1 - 0.3) - 13 * g, () => {
        pen.fill('M154 74C158 56 166 38 176 26C183 19 191 23 190 33C198 35 201 45 196 53C203 57 203 69 196 73C202 79 200 91 191 93C192 101 183 107 174 101C166 97 159 95 152 92Z', WING(160));
        pen.stroke('M183 31C177 41 170 54 164 68', flat('#FFFFFF', 0.35), 3);
      });
    });
    about(70, 162, 10, () => pen.box(62, 160, 15, 62, 7.5, LIMB(160, 222)));
    pen.box(110, 138, 20, 22, 6, flat('#7438E6'));
    pen.box(77, 142, 86, 104, 26, lin(0, 142, 0, 246, '#FFFFFF', '#E4E3F5'));
    const drape = 'M74 170C70 152 84 141 104 141C124 141 146 146 158 156C166 164 164 176 154 180C132 178 98 176 74 170Z';
    pen.fill(drape, flat('#FFFFFF'));
    pen.stroke(drape, flat('#DCDAF0'), 1.2);
    pen.stroke('M88 196L152 207M94 223L142 231', flat('#D6D4EB'), 2);
    pen.box(86, 202, 68, 7, 3.5, BELT(202, 209));
    pen.oval(120, 205.5, 6.5, 6.5, BELT(199, 212));
    pen.oval(118, 203.5, 2, 2, flat('#F8E7A6'));
    headed(() => {
      pen.fill('M80 86L160 86L160 116C160 134 144 146 120 146C96 146 80 134 80 116Z', lin(88, 86, 152, 146, [0, '#5F40F1'], [0.6, '#8A3CEA'], [1, '#AE3CE2']));
      pen.fill('M80 82L80 56C80 40 96 31 120 31C144 31 160 40 160 56L160 82Z', lin(0, 31, 0, 82, [0, '#7B3DEF'], [0.55, '#6A5BF7'], [1, '#4F78FF']));
      pen.saved(() => {
        pen.move(4 * p.lookX, 2.5 * p.lookY);
        // His eyes open a little as he asks.
        const h = Math.max(1.4, (4 + 5 * g) * (1 - p.blink));
        for (const x of [92, 132]) pen.box(x, 99.5 - h / 2, 16, h, 2.5, flat(INK));
        pen.stroke('M95 107L106 107M134 107L145 107', flat(INK, 0.75 * (1 - g)), 1.6);
        pen.box(113 + p.open * 1.5, 128 - 2 * p.open, 14 - 3 * p.open, 5 + 6 * p.open, 4, flat(INK));
      });
      pen.box(68, 73, 104, 21, 10.5, lin(0, 73, 0, 94, [0, '#FFFFFF'], [0.6, '#F7F6FD'], [1, '#D9D7F0']));
    });
    about(166, 149, -128 * g, () => pen.box(157, 140, 18, 68, 9, LIMB(140, 208)));
    pen.star(204, 58, 9 * (1 + 0.5 * g + 0.12 * Math.sin(f)), '#C2AEFF');
  }

  // ── Mina (MinaArt.swift) ───────────────────────────────────────────────
  const goldM = (y, y1) => lin(0, y, 0, y1, '#FFF2A3', '#FFC543', '#D68522');
  const step = (t, a, b) => { const u = Math.min(Math.max((t - a) / (b - a), 0), 1); return u * u * (3 - 2 * u); };
  const LEAVES = [[2, -3, 0.99], [0, -8, -0.58], [-3, -16, 0.54], [-6, -22, -0.89], [-11, -28, 0.17], [-16, -34, -1.33], [-22, -40, -0.39]];
  function mina(pen, p) {
    const t = p.time, g = Math.min(Math.max(p.gesture, 0), 1), ink = flat('#11254B');
    const rise = 1.25 * Math.sin(t * 3) - 2 * g, glide = 0.65 * Math.sin(t * 3 - 0.4);
    const turn = (p.tilt + 1.45 * Math.sin(t * 2.2) - 3 * g) * DEG;
    const lift = 3.2 * step(g, 0.78, 1), bookTurn = -0.235 + Math.sin(t * 2.4) * 0.02 - 0.07 * g;
    pen.move(0, -280);
    for (const s of [-1, 1]) {
      pen.line(s * 15, 229, s * 18, 271, 17, lin(0, 232, 0, 271, '#068999', '#45DCB9'));
      pen.box(s * 21 - 15, 264, 30, 16, 8, lin(0, 264, 0, 280, '#026879', '#00AA97'));
      pen.line(s * 18 - 7, 262, s * 18 + 7, 262, 4, flat('#FFD36A'));
    }
    pen.move(0, rise);
    // Her robe.
    pen.fill('M-34 163Q-31 145 -7 144Q28 143 34 168L49 232Q53 247 0 247Q-54 247 -49 232Z', lin(-38, 163, 40, 240, '#FFFEFA', '#FCF8EA', '#DBDEEF'));
    pen.fill('M-42 240L-21 207L-30 244ZM22 207L31 243L40 241ZM-3 246L0 216L6 246Z', flat('#CED2E4', 0.55));
    pen.stroke('M-49 233Q-9 249 49 234', flat('#E2A246'), 3.6);
    pen.fill('M-35 166Q3 155 24 142Q42 139 46 162Q8 194 -39 198Z', lin(-22, 158, 0, 191, '#66F4CB', '#20C4A8', '#069593'));
    pen.stroke('M-33 192Q6 184 41 161', flat('#83EACF'), 2.4);
    pen.box(-38, 194, 76, 8, 4, goldM(194, 202));
    pen.box(-12, 119, 24, 40, 11, lin(0, 129, 0, 157, '#066D7E', '#4EE2C5'));
    pen.oval(27, 155, 9, 9, goldM(146, 165));
    pen.oval(27, 155, 4.7, 4.7, flat('#007C78'));
    // Her head.
    pen.saved(() => {
      pen.move(0, 141 + glide); pen.turn(turn); pen.move(0, -141);
      pen.saved(() => {
        pen.move(-10 + 1.9 * Math.sin(t * 3 - 0.33), 26 + 1.2 * Math.sin(t * 3 - 0.25));
        pen.oval(0, 0, 31, 25, lin(-18, -22, 11, 23, '#079995', '#05637A', '#0E3E64'), -8);
        pen.stroke('M-22 -6Q-19 -17 -4 -18', flat('#29B5AE'), 4.6);
        pen.box(-16, 10, 42, 11, 5, goldM(11, 21));
      });
      pen.fill('M-54 101C-77 24 19 9 46 53Q63 74 53 111Q52 129 38 133L-38 132Q-55 125 -54 101Z', lin(-3, 35, 0, 131, '#087F85', '#065B71', '#093657'));
      for (const s of [-1, 1]) {
        pen.oval(s * 48, 110, 9, 11, flat('#20BFAE'));
        pen.oval(s * 51, 122, 4.8, 6.1, goldM(116, 128));
      }
      pen.fill('M-49 79Q-51 104 -46 116C-34 154 35 153 46 115Q52 92 47 74L29 54L-17 56Z', lin(2, 69, 2, 143, '#24AFA4', '#67EACF', '#2DD2B7'));
      pen.fill('M-49 102Q-69 42 -3 39Q57 29 50 99Q41 97 35 87Q22 76 16 61Q-7 89 -39 83Q-40 96 -49 102Z', lin(-3, 36, -1, 100, '#087F85', '#046170', '#0A465F'));
      pen.fill('M-39 75Q-5 76 13 55Q-8 70 -39 75Z', flat('#0C9192'));
      pen.saved(() => {
        pen.move(44, 80); pen.turn(-0.13 + 0.035 * Math.sin(t * 3.5));
        pen.stroke('M2 1Q0 -29 -28 -43', flat('#EFB33D'), 3.8);
        for (const [x, y, a] of LEAVES) pen.saved(() => { pen.move(x, y); pen.turn(a); pen.fill('M0 1Q-12 -10 0 -23Q11 -9 0 1Z', goldM(-22, 1)); });
      });
      for (const s of [-1, 1]) {
        const x = 22 * s, ex = x + p.lookX * 4.1, ey = 104 + p.lookY * 3.1, h = 10.2 * (1 - p.blink);
        pen.oval(x + 6 * s, 119, 6, 3.5, flat('#FFA695', 0.57));
        pen.saved(() => { pen.move(x + p.lookX * 2, 80 + s * 1.5 - g); pen.turn(s * 0.12); pen.stroke('M-6 0Q0 -3 6 0', flat('#104964'), 4.1); });
        if (h > 1.9) {
          pen.box(ex - 6.4, ey - h, 12.8, 2 * h, Math.min(6.4, h), ink);
          pen.line(ex + 4 * s, ey - h * 0.51, ex + 8.6 * s, ey - h * 0.87, 3.4, ink);
          pen.oval(ex + 1.6, ey - h * 0.42, 2.05, Math.min(2.16, h * 0.44), flat('#FFFFFF'));
        } else pen.curve(ex - 6, ey + 1, ex, ey - 4, ex + 6, ey + 1, 3.8, ink);
      }
      pen.saved(() => {
        pen.move(1.8 * p.lookX, 126);
        if (p.open > 0.08) {
          pen.scale(1, 0.22 + 0.78 * p.open);
          pen.fill('M-10 -2Q0 0 10 -2Q8 11 0 11Q-8 11 -10 -2Z', ink);
          pen.fill('M-6 8Q0 2 6 8Q0 14 -6 8Z', flat('#FF8F9F'));
        } else pen.curve(-7, -1, 0, 8 * p.smile, 8, -1 - p.smile, 3.8, ink);
      });
      pen.saved(() => {
        pen.move(0, 1.5 - lift);
        for (const [l, r] of [[-49, -41], [-4, 4], [41, 49]]) {
          pen.line(l, 101, r, 101, 4.6, flat('#995B28'));
          pen.line(l, 100, r, 100, 3.1, flat('#FFE790'));
        }
        for (const x of [-22, 22]) {
          const ring = `M${x - 18.9} 104a18.9 18.9 0 1 1 37.8 0a18.9 18.9 0 1 1 -37.8 0Z`;
          pen.fill(ring, flat('#C8FAFA', 0.1));
          pen.stroke(ring, flat('#876239'), 5.4);
          pen.stroke(ring, goldM(85, 123), 3.9);
          pen.stroke(`M${x - 12} 98Q${x - 11} 94 ${x - 6} 92`, flat('#EAFFF4', 0.525), 3);
        }
        pen.star(-35, 90.5, 14 * p.glint, '#FFDF87', 1, 0.18);
        pen.star(-35, 90.5, 9 * p.glint, '#FFFFFF', 1, 0.18);
      });
    });
    // The arm round the book, the book, and the forearm over it.
    pen.curve(-32, 163, -63, 172, -52, 217, 20, lin(0, 161, 2, 222, '#038F8E', '#46DDBB'));
    pen.saved(() => {
      pen.move(-29, 196 + 2 * g); pen.turn(bookTurn);
      pen.box(-30, -38, 60, 76, 6, flat('#253167'));
      pen.box(-26, -35, 57, 67, 3, flat('#FFF1CA'));
      pen.box(-30, -32, 60, 70, 6, lin(-31, -32, 21, 36, '#4560B5', '#243D8B', '#212D67'));
      pen.line(-22, -30, -22, 35, 3.3, flat('#5871BC'));
      pen.stroke(box(-15, -25, 38, 55, 3), flat('#EDC564'), 2);
      pen.star(4, 1, 14, '#FFDC72');
      pen.fill('M6 34L6 47L11 43L16 47L16 34Z', flat('#FC926A'));
    });
    pen.curve(-53, 199, -58, 222, -35, 214, 20, lin(-60, 203, -36, 215, '#08AC9E', '#49E8C5'));
    pen.oval(-34, 214, 12, 11, flat('#50E6C8'));
    const dx = 43, dy = -37 - lift, to = (a, b) => a + (b - a) * g;
    const hx = to(34, dx * Math.cos(turn) - dy * Math.sin(turn)) + 16 * Math.sin(Math.PI * g);
    const hy = to(200, 141 + glide + dx * Math.sin(turn) + dy * Math.cos(turn));
    const ex = 68 + 10 * g, ey = to(192, 166);
    pen.curve(38, 166, ex + 12, ey - 5, hx, hy, 20, lin(42, 168, hx, hy, '#079D98', '#47DEC1'));
    pen.oval(hx, hy, 11.5, 11.4, lin(hx, hy - 10, hx, hy + 11, '#75F3D5', '#32CFB9'));
  }

  // ── Mars (MarsArt.swift) ───────────────────────────────────────────────
  const goldR = (y, y1) => lin(-7, y, 8, y1, '#FFF3A4', '#FFC047', '#ED8626');
  function mars(pen, p) {
    const g = p.gesture, t = p.time, f = t * 3.77, ink = flat('#36183E'), S = Math.sin;
    pen.move(0, -280);
    pen.saved(() => {
      pen.move(24, 158); pen.turn((-3 + 3 * S(f - 0.7) - g * 7) * DEG); pen.move(-24, -158);
      pen.fill('M-32 154Q-43 216 -53 244Q-18 255 17 248Q46 247 66 237Q51 207 38 158Z', lin(3, 167, 12, 254, '#DE2350', '#96204C', '#FB3652'));
    });
    for (const s of [-1, 1]) pen.saved(() => {
      pen.scale(s, 1);
      pen.line(16, 230, 23, 266, 19, lin(12, 236, 23, 274, '#DE4641', '#FF8A36'));
      pen.box(12, 255, 21, 20, 7, lin(12, 258, 34, 274, '#7A3C6B', '#522565'));
      pen.box(11, 255, 22, 6, 3, goldR(254, 263));
      pen.box(12, 266, 32, 14, 7, lin(22, 266, 28, 279, '#8F466E', '#5D295F'));
    });
    pen.move(0, 1.15 * S(f - 0.25) - 2.5 * g);
    // The forearm turns about the elbow as he puts his point forward.
    const x = -39, y = 172, ex = -57 - 7 * g, ey = 195 - 12 * g, hx = -44 - 34 * g, hy = 207 - 48 * g + S(t * 4.1) * g * 2;
    pen.stroke(`M${x} ${y}L${n2(x * 0.25 + ex * 0.75)} ${n2(y * 0.25 + ey * 0.75)}Q${n2(ex)} ${n2(ey)} ${n2(ex * 0.65 + hx * 0.35)} ${n2(ey * 0.65 + hy * 0.35)}L${n2(hx)} ${n2(hy)}`,
      lin(x, y, hx, hy, '#E8473C', '#FF7242'), 21);
    pen.oval(hx, hy, 11.75, 11.5, lin(hx, hy - 10, hx, hy + 9, '#FF9945', '#FF6840'));
    // His tunic.
    pen.fill('M-44 182Q-44 148 -11 147L11 147Q45 148 45 182L48 231Q49 245 31 245L-31 245Q-48 245 -48 231Z', lin(-27, 161, 30, 242, '#6758C8', '#3C3386', '#2B2161'));
    pen.fill('M-48 226Q0 232 48 226L48 233Q0 239 -48 233Z', lin(-42, 228, 34, 228, '#FFBC47', '#FFF2AC', '#FFAA33'));
    pen.fill('M-43 198Q-2 204 43 198L44 211Q0 217 -44 211Z', flat('#892D4E'));
    pen.box(-12, 198, 24, 17, 5, goldR(199, 216));
    pen.box(-6, 202, 12, 9, 2, flat('#C15728'));
    pen.fill('M-37 159Q-25 178 0 191Q24 177 37 158Q22 143 -12 146Z', lin(2, 151, 2, 192, '#EFDDFF', '#FFF9E7'));
    pen.fill('M-54 176Q-50 147 -26 147Q-2 158 33 144L45 166Q16 185 -28 167Q-36 177 -54 176Z', lin(0, 146, 2, 178, '#FF7B4A', '#FA3949', '#CE1D55'));
    pen.oval(-29, 163, 9.5, 9.5, goldR(154, 173));
    pen.oval(-29, 163, 4.4, 4.4, flat('#FFB332'));
    // His head.
    pen.saved(() => {
      pen.move(3 * p.lookX, 146 + 0.8 * S(f - 0.6)); pen.turn((p.tilt - 2.5 * g + 0.9 * S(f - 0.9)) * DEG); pen.move(0, -146);
      pen.saved(() => {
        pen.move(3, 58); pen.turn((3.1 * S(f - 1.1) + g * 6) * DEG); pen.move(-3, -58);
        pen.fill('M-16 54Q-37 23 -16 9C6 -5 54 -1 68 35Q71 41 65 40L54 36Q64 44 61 49C59 52 29 34 10 53Z', lin(-6, 4, 18, 50, '#FF6744', '#FD3147', '#C51A55'));
        pen.fill('M-19 26Q-13 2 27 10Q-7 11 -19 26Z', flat('#FF9870'));
        pen.fill('M14 26Q31 18 48 28Q30 24 14 33Z', flat('#D01B43', 0.36));
      });
      pen.box(-15, 40, 30, 18, 7, goldR(36, 55));
      pen.fill('M-55 88C-55 52 -24 44 0 44Q55 44 55 95L52 143Q49 148 38 143L28 114L-28 114L-38 143Q-49 148 -52 143Z', lin(-39, 44, 25, 145, '#FFF6AA', '#FFCA43', '#F3951A', '#DF5D15'));
      pen.fill('M-45 76Q-33 51 -12 53L-18 66Q-32 67 -45 76Z', flat('#FFF2B1'));
      pen.fill('M-47 89Q-51 151 0 153Q51 151 47 89Z', lin(0, 88, 3, 150, '#E84739', '#FF8042', '#FF9D49'));
      pen.fill('M-47 93L-46 104Q-29 99 0 106Q19 98 46 104L47 93Z', flat('#D24036', 0.37));
      pen.saved(() => {
        pen.move(5 * p.lookX, 3 * p.lookY);
        for (const s of [-1, 1]) {
          const px = 20 * s, h = 10.2 * (1 - p.blink), py = 116 + 1.2 * p.lookY;
          pen.saved(() => { pen.move(px, s < 0 ? 99 - g * 2 : 102); pen.turn(s < 0 ? -0.28 : -0.18); pen.stroke('M-7 0Q0 -2 7 0', ink, 4.7); });
          if (h < 1.8) pen.line(px - 5.7, py, px + 5.7, py, 3.7, ink);
          else {
            pen.box(px - 6.6, py - h, 13.2, 2 * h, Math.min(6.6, h), ink);
            pen.oval(px + 1.55 + 1.6 * p.lookX, py - h * 0.38, 2.2, Math.min(2.3, h * 0.46), flat('#FFFFFF'));
          }
          pen.oval(s * 28, 128, 6.25, 3.4, flat('#FF4A4A', 0.467));
        }
        pen.saved(() => {
          pen.move(0, 135); pen.turn(-0.14);
          if (p.open > 0.12) {
            const mouth = 'M-12 -1Q-1 2 12 -1C11 16 -10 16 -12 -1Z';
            pen.scale(0.75 + 0.23 * p.smile, 0.39 + 0.61 * p.open);
            pen.fill(mouth, ink); pen.stroke(mouth, ink, 1.6);
            pen.fill('M-6 9Q-2 3 6 9Q0 14 -6 9Z', flat('#FC7580'));
          } else pen.curve(-8, 0, 3, 6.5 * p.smile, 10, -3 * p.smile, 4, ink);
        });
      });
      pen.fill('M-57 85Q-56 76 -45 77Q-17 77 0 82Q19 77 45 77Q58 76 57 86L56 93Q25 87 0 97Q-28 87 -56 93Z', lin(0, 76, 0, 97, '#FFF5B2', '#FFDD68', '#FFB83D'));
      pen.fill('M-8 83L0 75L8 83L0 92Z', flat('#E35323'));
      pen.fill('M-8 83L0 75L0 92Z', flat('#FC8240'));
    });
    // The shield comes after the shoulder.
    pen.saved(() => {
      pen.move(53 + 1.5 * S(f - 0.45) - 31 * p.guard, 195 + 2.2 * S(f - 0.95) - 6 * g - 21 * p.guard); pen.turn((7 + 1.3 * S(f) - g * 9 - 13 * p.guard) * DEG);
      pen.oval(0, 2, 36, 37, flat('#A73736'));
      pen.oval(0, 0, 36, 37, goldR(-33, 34));
      pen.oval(0, 0, 29, 30, lin(-12, -24, 12, 24, '#FF7151', '#EA3041', '#A2134C'));
      pen.fill('M3 -20L-14 3Q-16 6 -12 6L-3 6L-7 19Q-8 23 -4 20L14 -3Q16 -6 11 -6L3 -6L8 -19Q9 -23 3 -20Z', goldR(-20, 27));
    });
  }

  // ── Sol (SolArt.swift): 180 units about his middle, floating ───────────
  const SOL_UP = 128;      // his middle, above the ground the others stand on
  const SOL_SIZE = 158 / 180;
  function sol(pen, p) {
    const t = p.time, ink = flat('#512047'), S = Math.sin, C = Math.cos;
    pen.move((p.shiftX || 0) * 158, -SOL_UP + (p.shiftY || 0) * 158);
    pen.turn((p.tilt + 3.8 * S(t * 2.44)) * DEG);
    pen.scale(SOL_SIZE, SOL_SIZE);
    const halo = (y, r, hex, a) => pen.fill(`M${-r} ${y}a${r} ${r} 0 1 1 ${2 * r} 0a${r} ${r} 0 1 1 ${-2 * r} 0Z`,
      rad(0, y, r, [0, hex, 0.925 * a], [0.5, hex, 0.416 * a], [1, hex, 0]));
    // 143 in the app; 128 ends inside this box.
    halo(4, 128, '#FF9E31', 0.36);
    halo(2, 102, '#FFBD41', 0.48);
    pen.fill('M-8 -81Q0 -99 8 -81L22 -53Q29 -32 57 -23L82 -12Q99 -4 85 6L57 19Q29 31 21 52L8 81Q1 97 -8 81L-23 50Q-31 30 -55 20L-83 7Q-100 -3 -82 -12L-54 -23Q-32 -31 -23 -50Z', lin(0, -85, -12, 91, '#FFFCB9', '#FFDC45', '#FF991A', '#F17426'));
    pen.fill('M-82 -3Q-58 -9 -36 -24Q-20 -36 -13 -56L-4 -79Q0 -89 5 -78L18 -49Q25 -26 50 -18L77 -8Q89 -3 76 3L48 17Q26 27 14 52Q0 80 -20 47Q-29 26 -58 15L-81 4Q-87 0 -82 -3Z', rad(-5, -27, 92, '#FFF69D', '#FFDD49', '#FFAF21'));
    pen.fill('M-74 -7Q-26 -22 -16 -47Q-19 -21 -45 -11Q-72 -2 -74 -7', flat('#FFFFCD', 0.6));
    pen.saved(() => {
      pen.move(p.lookX * 5, p.lookY * 4);
      for (const s of [-1, 1]) {
        const x = s * 18, h = (1 - p.blink) * (1 - p.joy) * 10;
        if (h > 1.4) {
          pen.box(x - 6, -4 - h, 12, h * 2, Math.min(h, 6), ink);
          pen.oval(x + 1.3, -4 - h * 0.39, 2.14, Math.min(2.14, h * 0.36), flat('#FFFEFA'));
        } else pen.curve(x - 6, -4, x, -6 - 7 * p.joy, x + 6, -4, 4.2, ink);
        pen.oval(x * 1.59, 6, 7, 4, flat('#FF7B40', 0.737));
      }
      if (p.open > 0.08) {
        const low = n2(13 + 13 * p.open), mouth = `M-10 10Q0 12 10 10C9 ${low} -9 ${low} -10 10Z`;
        pen.fill(mouth, ink); pen.stroke(mouth, ink, 2);
        if (p.open > 0.45) pen.oval(0, 13 + 7 * p.open, 4.5, 2.8, flat('#FF92AA'));
      } else pen.curve(-7, 11, 0, 18, 7, 11, 4, ink);
    });
    const w = 0.82 + 0.13 * C(3.8 * t) + p.gesture * 0.25;
    pen.star(62 + 3 * S(2.5 * t), -59 + 7 * S(1.91 * t), 14 * w, '#FFEC83', 1, 0.1);
    pen.star(-61 + 3 * C(3 * t), 49 + 6 * S(2.31 * t), 9 * w, '#FFF6C2', 1, -0.08);
  }

  // ── Acting (CastActing.swift; Merc's is this page's own) ───────────────
  const ease = (u) => { const c = Math.min(Math.max(u, 0), 1); return c * c * (3 - 2 * c); };
  const ramp = (t, a, b) => ease((t - a) / (b - a));
  const pulse = (t, a, b, c, d) => ramp(t, a, b) * (1 - ramp(t, c, d));
  const bump = (u) => (u <= 0 || u >= 1 ? 0 : Math.sin(u * Math.PI));
  // hop (up, in the figure's units), lean (degrees, about the soles), squash and
  // guard (Mars's shield, in front of him) are /debate's: nobody else uses them.
  const POSE = { time: 0, gesture: 0, lookX: 0, lookY: 0, tilt: 0, blink: 0, smile: 0.8, open: 0, joy: 0, glint: 0, shiftX: 0, shiftY: 0, hop: 0, lean: 0, squash: 0, guard: 0 };
  /** A mouth that is talking, from `a` to `b`. */
  const talk = (t, a, b) => pulse(t, a, a + 0.12, b - 0.15, b) * (0.3 + 0.32 * Math.abs(Math.sin((t - a) * 9.5)));
  /** Up and down again in `d` seconds, with a dip before and after. */
  const jump = (t, a, d, high) => {
    const u = (t - a) / d;
    return { hop: high * bump(u), squash: 0.07 * (bump((u + 0.3) / 0.3) + bump((u - 1) / 0.35)) - 0.03 * bump(u) };
  };
  const act = {
    merc(cue, t) {
      if (cue === 'act') {
        const g = pulse(t, 0.2, 0.62, 1.7, 2.2);
        return { gesture: g, tilt: 7 * pulse(t, 0.3, 0.7, 1.9, 2.5), lookY: -0.8 * g, open: 0.8 * pulse(t, 0.55, 0.75, 1.15, 1.4) };
      }
      return {};
    },
    mina(cue, t) {
      if (cue !== 'act') return { smile: 0.82 };
      const scan = pulse(t, 1.15, 1.38, 2.34, 2.62);
      return {
        gesture: pulse(t, 0.25, 0.74, 1.14, 1.64), glint: pulse(t, 0.77, 0.93, 0.95, 1.13),
        tilt: -4 * pulse(t, 0.34, 0.68, 1, 1.42) + 6 * pulse(t, 1.23, 1.59, 2.45, 2.85),
        // In the app the source is under her; here it is over her head.
        lookX: scan * (-1 + 1.64 * ramp(t, 1.46, 2.22)), lookY: -scan, smile: 0.82 - 0.44 * scan,
      };
    },
    mars(cue, t) {
      if (cue === 'act') {
        const listens = pulse(t, 1.62, 2.01, 2.68, 3.17);
        return {
          gesture: pulse(t, 0.3, 0.71, 1.48, 1.95), lookX: -0.81 * pulse(t, 0.12, 0.25, 0.84, 1.05), lookY: 0.57 * pulse(t, 0.14, 0.34, 0.82, 1.06),
          tilt: -5 * pulse(t, 0.19, 0.47, 0.89, 1.23) + 7 * listens, smile: 0.94 - 0.26 * listens, open: 0.69 * pulse(t, 0.38, 0.56, 0.84, 1.17),
        };
      }
      // The rest are Daily Debate's (debate.js). Its student is below him or to his
      // right, so that is where he looks. Every one ends in a pose he can hold.
      switch (cue) {
        // Over to the side you didn't pick, in two hops; then his point, as above.
        case 'cross': {
          const a = jump(t, 0, 0.22, 13), b = jump(t, 0.24, 0.2, 8), on = act.mars('act', t - 0.3);
          return { ...on, hop: a.hop + b.hop, squash: a.squash + b.squash };
        }
        case 'speaking': return { gesture: 0.85, lookX: 0.4, lookY: 0.4, tilt: -3, smile: 0.86, open: talk(t, 0.45, 1.9) };
        case 'listening': return { tilt: 7, lookX: 0.35, lookY: 0.8, smile: 0.68 };
        // Eyes up, turning it over, for as long as it takes.
        case 'working': return { tilt: 6 + 1.5 * Math.sin(t * 1.7), lookX: -0.6 * Math.cos(t * 1.1), lookY: -0.75, smile: 0.5 };
        // Green, "you got me": up he goes, arm high, laughing.
        case 'green': return { ...jump(t, 0.1, 0.42, 30), guard: -0.3 * ramp(t, 0.02, 0.26), gesture: 1.45 * ramp(t, 0.02, 0.26), tilt: -6 * ramp(t, 0.05, 0.3), lookX: 0.3, smile: 1, open: Math.max(0.85 * ramp(t, 0.05, 0.25) - 0.1 * ramp(t, 1, 1.3), 0) };
        // Yellow, "not so fast": the shield comes up and he looks over it.
        case 'yellow': return { guard: ramp(t, 0.05, 0.3) + 0.12 * bump((t - 0.3) / 0.22), tilt: 9 * ramp(t, 0.15, 0.5), lookX: 0.7, lookY: 0.1, smile: 0.45, squash: 0.04 * bump((t - 0.05) / 0.35), open: talk(t, 0.75, 1.9) };
        // Gray, "your turn": he leans in, hand open. Never a frown.
        case 'gray': return { guard: -0.15 * ramp(t, 0.05, 0.4), lean: 6 * ramp(t, 0.05, 0.5), gesture: 0.5 * ramp(t, 0.2, 0.5) + 0.22 * bump((t - 0.55) / 0.3) + 0.22 * bump((t - 0.9) / 0.3), lookX: 0.55, lookY: 0.9, tilt: 5 * ramp(t, 0.1, 0.5), smile: 0.75, open: talk(t, 0.75, 1.9) };
        // The end, the same for every score: the whole of him cheers.
        case 'finish': {
          const a = jump(t, 0.12, 0.42, 30), b = jump(t, 0.62, 0.34, 16);
          return { hop: a.hop + b.hop, squash: a.squash + b.squash, gesture: 1.5 * ramp(t, 0.02, 0.28), guard: -0.45 * ramp(t, 0.05, 0.3), tilt: 4 * ramp(t, 0.05, 0.4), smile: 1, open: 0.6 * ramp(t, 0.05, 0.25) };
        }
        // Beside a crisis answer: a quiet face, and nothing else. The tilt is what makes
        // his slanted mouth level; without it he looks as if he doubts you.
        case 'calm': return { smile: 0.28, tilt: 8 };
        default: return { tilt: 1.5, smile: 0.86 };
      }
    },
    sol(cue, t, now) {
      const hover = 0.013 * Math.sin(now * 3.22);
      if (cue !== 'act') return { shiftY: -hover };
      const perk = pulse(t, 0.12, 0.45, 0.48, 0.78), shows = pulse(t, 0.32, 0.66, 1.86, 2.36);
      return {
        gesture: perk, lookX: 0.98 * pulse(t, 0.06, 0.36, 1.85, 2.11), lookY: 0.93 * shows, tilt: -10 * perk + 6 * shows,
        open: 0.62 * pulse(t, 0.28, 0.55, 0.8, 1.1), joy: 0.43 * pulse(t, 2.24, 2.37, 2.38, 2.56),
        shiftX: 0.036 * shows - 0.041 * perk, shiftY: -hover - 0.06 * perk,
      };
    },
  };
  // Where only his head shows (/debate's small slot), there is no arm, shield or hop
  // to tell his reactions apart, so the face does it: green laughs (as above), yellow
  // looks away with a flat mouth, gray looks down at your box, eyes soft.
  const FACE = {
    yellow: { tilt: -8, lookX: -1, lookY: -0.2, smile: 0.3 },
    gray: { tilt: 8, lookX: 0.5, lookY: 1, smile: 0.85, blink: 0.4 },
  };
  const headOnly = (cue, p) => ({ ...p, hop: 0, lean: 0, squash: 0, guard: 0, gesture: 0, ...FACE[cue] });
  const ART = { merc, mina, mars, sol };
  // The figure's box: 230 wide, the ground at 304 of 320.
  const W = 230, H = 320, GROUND = 304;
  const draw = (pen, member, pose) => pen.saved(() => {
    const p = { ...POSE, ...pose };
    pen.move(W / 2, GROUND - p.hop);
    pen.turn(p.lean * DEG);
    if (p.squash) pen.scale(1 + p.squash, 1 - p.squash);
    ART[member](pen, p);
  });

  const core = { Pen, draw, act, headOnly, W, H, POSE };
  if (typeof document === 'undefined') { root.CastCore = core; return; }

  // ── On the page ────────────────────────────────────────────────────────
  const still = root.matchMedia ? root.matchMedia('(prefers-reduced-motion: reduce)') : { matches: true };
  const SETTLE = 3.4, STOP = 4.6;  // seconds after the last thing that happened
  const BLEND = 0.29;
  const DONE = 60;                 // every cue is over by then
  const live = new Set();
  let frame = 0, last = 0;
  const loop = (ms) => {
    const now = ms / 1000, dt = Math.min(0.25, last ? now - last : 0);
    last = now;
    let busy = false;
    live.forEach((a) => { try { if (a.step(dt)) busy = true; } catch (e) { a.quit(e); } });
    frame = busy ? root.requestAnimationFrame(loop) : 0;
    if (!busy) last = 0;
  };
  const go = () => { if (!frame) frame = root.requestAnimationFrame(loop); };

  /**
   * One moving figure over its still <img>. Nothing happens under reduced
   * motion, or, with `holds`, a cue is one picture of where it ends. `air` is
   * room over his head for a hop: the page's CSS makes the canvas that much taller.
   */
  class Figure {
    constructor(img, member, { holds = false, air = 0 } = {}) {
      this.img = img; this.member = member; this.clock = Math.random() * 6;
      this.holds = holds; this.air = air; this.held = false; this.head = false;
      // Seconds he has been seen since his cue, and since anything happened.
      this.cue_ = 'ready'; this.at = this.since = this.idle = 99; this.from = null; this.pose = null;
      this.look = { x: 0, y: 0 }; this.eyes = { x: 0, y: 0 }; this.seen = false; this.drawn = false;
      const c = document.createElement('canvas');
      c.className = 'cast-canvas'; c.setAttribute('aria-hidden', 'true');
      this.canvas = c; this.ctx = c.getContext('2d');
      if (!this.ctx || !root.Path2D || !root.IntersectionObserver) return;
      img.after(c);
      new root.IntersectionObserver((es) => { this.seen = es[es.length - 1].isIntersecting; if (this.seen) go(); }).observe(c);
      live.add(this);
    }
    /**
     * ready, act, or one of Mars's for /debate. It starts after `wait` seconds, or is over
     * already (`done`). `goesOn` is the second half of one moment: both share its five seconds.
     */
    cue(name, { wait = 0, done = false, goesOn = false } = {}) {
      this.from = done ? null : this.pose; this.cue_ = name; this.at = done ? DONE : -wait; this.since = -wait; this.held = false;
      if (!goesOn) this.idle = 0;
      if (!still.matches) go(); else if (this.holds) this.hold(name);
    }
    /** One picture of a cue as it ends. He doesn't move again until the next cue. */
    hold(name) {
      this.cue_ = name; this.held = true; this.from = null; this.at = DONE;
      this.pose = this.acts(0);
      this.fit();
    }
    acts(now) {
      const p = { ...POSE, ...act[this.member](this.cue_, this.at, now) };
      return this.head ? headOnly(this.cue_, p) : p;
    }
    /** Draw him again where he stands: he has been moved, or it has a new size. `head`: only his head shows there. */
    fit({ head = this.head } = {}) {
      const other = head !== this.head;
      this.head = head;
      if (!live.has(this) || !this.pose || !(this.drawn || this.held)) return;
      if (other) this.pose = { ...this.acts(this.held ? 0 : this.clock), time: this.pose.time };
      this.paint(this.pose);
    }
    /** Where to look, −1 to 1 each way. */
    lookAt(x, y, { goesOn = false } = {}) {
      if (still.matches || this.held) return;
      this.look = { x: Math.max(-1, Math.min(1, x)), y: Math.max(-1, Math.min(1, y)) };
      if (!goesOn) this.idle = 0;
      go();
    }
    step(dt) {
      if (this.held) return false;
      if (still.matches && this.holds) { this.hold(this.cue_); return false; }
      if (still.matches) { this.rest(); return false; }
      // Off the screen he waits: what he was doing goes on when he's back.
      if (!this.seen) return false;
      const works = this.cue_ === 'working';
      if (this.idle > STOP && !works && this.drawn) return false;
      this.at += dt; this.since += dt; this.idle += dt;
      const keep = works ? 1 : 1 - ease((this.idle - SETTLE) / (STOP - SETTLE));
      this.clock += dt * keep;
      const k = 1 - Math.exp(-dt * 9), at = this.at;
      this.eyes.x += (this.look.x - this.eyes.x) * k; this.eyes.y += (this.look.y - this.eyes.y) * k;
      const p = this.acts(this.clock);
      // The pointer has their eyes, except while a gesture needs them.
      const free = this.cue_ === 'act' || this.cue_ === 'cross' ? ramp(at, 2.4, 3) : this.cue_ === 'ready' || this.cue_ === 'listening' ? 1 : 0;
      p.lookX += this.eyes.x * free; p.lookY += this.eyes.y * free; p.tilt += this.eyes.x * 3 * free;
      p.time = this.clock;
      p.blink = Math.max(p.blink, bump(((this.clock + 1.7) % 3.9) / 0.2) * keep);
      if (this.from && this.since < BLEND) {
        const u = ease(this.since / BLEND);
        for (const key in POSE) if (key !== 'time' && key !== 'blink') p[key] = this.from[key] + (p[key] - this.from[key]) * u;
      }
      this.pose = p;
      this.paint(p);
      return true;
    }
    /** Something in the drawing failed: the still takes his place for good, and the page goes on. */
    quit(e) { live.delete(this); this.canvas.remove(); this.img.style.visibility = ''; root.console.error(e); }
    paint(p) { try { this.render(p); } catch (e) { this.quit(e); } }
    render(p) {
      const c = this.canvas, w = this.img.clientWidth || c.clientWidth;
      if (!w) return;
      // 1.09: the picked one is shown that much larger (home.css).
      const s = Math.min(3, root.devicePixelRatio || 1) * 1.09 * w / W, cw = Math.round(W * s), ch = Math.round((H + this.air) * s);
      if (c.width !== cw || c.height !== ch) { c.width = cw; c.height = ch; }
      this.ctx.setTransform(s, 0, 0, s, 0, this.air * s);
      this.ctx.clearRect(0, -this.air, W, H + this.air);
      draw(new CanvasPen(this.ctx), this.member, p);
      if (!this.drawn) { this.drawn = true; this.img.style.visibility = 'hidden'; }
    }
    rest() { if (this.drawn) { this.drawn = false; this.img.style.visibility = ''; this.ctx.clearRect(0, -this.air, W, H + this.air); } }
  }
  // A figure at rest is drawn again at its new size: a rotation, a zoom.
  root.addEventListener('resize', () => live.forEach((a) => a.fit()));
  if (still.addEventListener) still.addEventListener('change', () => { last = 0; go(); });

  /** Sol's glint, from him to a place on the page. */
  function spark(from, to, host) {
    if (still.matches || !host.animate) return;
    const h = host.getBoundingClientRect(), el = document.createElement('span');
    el.className = 'cast-spark'; el.setAttribute('aria-hidden', 'true');
    const x0 = from.left + from.width * 0.72 - h.left, y0 = from.top + from.height * 0.4 - h.top;
    const x1 = to.left + to.width / 2 - h.left, y1 = to.top + to.height / 2 - h.top;
    host.append(el);
    const at = (u, s, o) => {
      const mx = (x0 + x1) / 2 + 60, my = Math.min(y0, y1) - 40, v = 1 - u;
      return { transform: `translate(${v * v * x0 + 2 * v * u * mx + u * u * x1}px, ${v * v * y0 + 2 * v * u * my + u * u * y1}px) rotate(${u * 200}deg) scale(${s})`, opacity: o };
    };
    el.animate([at(0, 0.3, 0), at(0.15, 1, 1), at(0.4, 1.1, 1), at(0.7, 1.1, 1), at(1, 1.7, 0)], { duration: 900, delay: 450, easing: 'cubic-bezier(.4,0,.3,1)', fill: 'both' })
      .finished.then(() => el.remove(), () => el.remove());
  }

  // ── The homepage: one sentence, four ways to question it ───────────────
  function scene(section) {
    const list = section.querySelector('.cast-row'), claim = section.querySelector('[data-cast-claim]');
    const said = section.querySelector('[data-cast-said]'), stage = section.querySelector('.cast-stage');
    if (!list || !claim || !said || !stage) return;
    const who = [...list.querySelectorAll('[data-who]')].map((li) => {
      const span = li.querySelector('.cast-btn'), b = document.createElement('button');
      b.type = 'button'; b.className = 'cast-btn'; b.setAttribute('aria-pressed', 'false');
      b.append(...span.childNodes); span.replaceWith(b);
      return { li, b, id: li.dataset.who, say: li.querySelector('.cast-say'), fig: new Figure(b.querySelector('img'), li.dataset.who) };
    });
    section.classList.add('cast-on');
    let on = null, touched = false, telling = 0;
    // Said once, then cleared, so nobody reading on meets it again (as in tokenizer.js).
    const tell = (text) => {
      root.clearTimeout(telling);
      said.textContent = '';
      telling = root.setTimeout(() => {
        said.textContent = text;
        telling = root.setTimeout(() => { said.textContent = ''; }, 5000);
      }, 60);
    };
    const pick = (w, byHand = true) => {
      section.classList.add('is-in');
      on = w.id;
      stage.dataset.on = w.id;
      who.forEach((o) => { o.li.classList.toggle('is-on', o === w); o.b.setAttribute('aria-pressed', String(o === w)); });
      w.fig.cue('act');
      if (w.id === 'sol') spark(w.b.querySelector('img').getBoundingClientRect(), claim.querySelector('[data-part="proved"]').getBoundingClientRect(), stage);
      if (byHand) {
        tell(w.say.textContent);
        // The others look at whoever has the sentence.
        const i = who.indexOf(w);
        who.forEach((o, k) => { if (o !== w) o.fig.lookAt(Math.sign(i - k) * 0.9, -0.2); });
      }
    };
    who.forEach((w) => w.b.addEventListener('click', () => { touched = true; pick(w); }));
    // Their eyes follow a mouse; a finger has no place until it taps.
    stage.addEventListener('pointermove', (e) => {
      if (e.pointerType !== 'mouse') return;
      who.forEach((w) => { const r = w.b.getBoundingClientRect(); w.fig.lookAt((e.clientX - r.left - r.width / 2) / 260, (e.clientY - r.top - r.height * 0.3) / 220); });
    }, { passive: true });
    stage.addEventListener('pointerleave', () => who.forEach((w) => w.fig.lookAt(0, 0)));
    // They come in one after the other, once; then Merc goes first.
    if (!root.IntersectionObserver) { section.classList.add('is-in'); return; }
    const io = new root.IntersectionObserver((es) => {
      if (!es.some((e) => e.isIntersecting)) return;
      io.disconnect(); section.classList.add('is-in');
      root.setTimeout(() => { if (!touched && !on) pick(who[0], false); }, still.matches ? 0 : 1100);
    }, { rootMargin: '0px 0px -25% 0px' });   // of the window, so it holds at any zoom
    io.observe(list);
  }

  root.Cast = {
    figure: (img, member, how) => new Figure(img, member, how),
    /** A cue as one picture, on someone else's canvas (/debate's share image). */
    picture: (ctx, member, cue) => draw(new CanvasPen(ctx), member, act[member](cue, DONE, 0)),
  };
  const home = document.getElementById('cast');
  if (home) scene(home);

  // ── The 404 page: Sol has a hint, and it's the way home ────────────────
  const lost = document.querySelector('[data-cast-lost]');
  if (lost) {
    const fig = new Figure(lost.querySelector('img'), 'sol'), way = document.querySelector('.cta-row .btn-primary');
    const hint = () => { fig.cue('act'); if (way) spark(lost.getBoundingClientRect(), way.getBoundingClientRect(), document.querySelector('.page-hero')); };
    root.setTimeout(hint, 500);
    lost.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') hint(); });
  }
})(typeof window === 'undefined' ? globalThis : window);
