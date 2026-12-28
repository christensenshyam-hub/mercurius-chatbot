#!/usr/bin/env node
// Writes the cast's still pictures, marketing/assets/brand/cast/<name>.svg, from
// the same code that moves them (marketing/cast.js). Pages show the stills
// without JavaScript, under reduced motion and until the first frame.
//
//   node scripts/build-cast.mjs           write them
//   node scripts/build-cast.mjs --check   exit 1 if one is out of date
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SRC = path.join(ROOT, 'marketing/cast.js');
const OUT = path.join(ROOT, 'marketing/assets/brand/cast');
const box = {};
vm.runInNewContext(readFileSync(SRC, 'utf8'), box);
const { Pen, draw, W, H } = box.CastCore;
const r = (v) => String(Math.round(v * 1000) / 1000);

/** Draws as SVG. Each move, turn or scale opens a group that its saved() closes. */
class SvgPen extends Pen {
  constructor(id) { super(); Object.assign(this, { id, out: [], defs: [], seen: new Map(), open: 0 }); }
  t(v) { this.out.push(`<g transform="${v}">`); this.open++; }
  move(x, y) { if (x || y) this.t(`translate(${r(x)} ${r(y)})`); }
  turn(a) { if (a) this.t(`rotate(${r(a * 180 / Math.PI)})`); }
  scale(x, y) { this.t(`scale(${r(x)} ${r(y)})`); }
  saved(fn) { const was = this.open; this.open = 0; fn(); this.out.push('</g>'.repeat(this.open)); this.open = was; }
  paint(p, kind) {
    if (p.hex) return `${kind}="${p.hex}"${p.a < 1 ? ` ${kind}-opacity="${r(Math.max(0, p.a))}"` : ''}`;
    const key = JSON.stringify(p);
    if (!this.seen.has(key)) {
      const id = `${this.id}${this.seen.size}`;
      this.seen.set(key, id);
      const stops = p.stops.map((s, i) => (Array.isArray(s)
        ? `<stop offset="${s[0]}" stop-color="${s[1]}"${s[2] === undefined ? '' : ` stop-opacity="${r(s[2])}"`}/>`
        : `<stop offset="${r(i / (p.stops.length - 1))}" stop-color="${s}"/>`)).join('');
      const tag = p.lin ? 'linearGradient' : 'radialGradient';
      const at = p.lin ? `x1="${r(p.lin[0])}" y1="${r(p.lin[1])}" x2="${r(p.lin[2])}" y2="${r(p.lin[3])}"` : `cx="${r(p.rad[0])}" cy="${r(p.rad[1])}" r="${r(p.rad[2])}"`;
      this.defs.push(`<${tag} id="${id}" gradientUnits="userSpaceOnUse" ${at}>${stops}</${tag}>`);
    }
    return `${kind}="url(#${this.seen.get(key)})"`;
  }
  fill(d, p) { this.out.push(`<path d="${d}" ${this.paint(p, 'fill')}/>`); }
  stroke(d, p, w) { this.out.push(`<path d="${d}" fill="none" ${this.paint(p, 'stroke')} stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round"/>`); }
}

// The poses of the app's still pictures: at rest, and the first of a breath.
const STILL = { merc: {}, mina: { smile: 0.82 }, mars: { tilt: 1.5, smile: 0.86 }, sol: {} };
export function svg(name) {
  const pen = new SvgPen(name);
  draw(pen, name, STILL[name]);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}"><!-- Written by scripts/build-cast.mjs from marketing/cast.js. Do not edit by hand. --><defs>${pen.defs.join('')}</defs>${pen.out.join('')}</svg>\n`;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const check = process.argv.includes('--check');
  let stale = 0;
  if (!check) mkdirSync(OUT, { recursive: true });
  for (const name of Object.keys(STILL)) {
    const file = path.join(OUT, `${name}.svg`), want = svg(name);
    if (!check) { writeFileSync(file, want); console.log(`wrote ${path.relative(ROOT, file)} (${want.length} bytes)`); continue; }
    if (!existsSync(file) || readFileSync(file, 'utf8') !== want) { stale++; console.error(`out of date: ${path.relative(ROOT, file)} (run node scripts/build-cast.mjs)`); }
  }
  if (check && !stale) console.log('cast stills are up to date');
  process.exit(stale ? 1 : 0);
}
