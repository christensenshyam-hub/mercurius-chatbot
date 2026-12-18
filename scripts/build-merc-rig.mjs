#!/usr/bin/env node
// Writes the homepage's articulated Merc (the "rig") from the brand file:
//
//   node scripts/build-merc-rig.mjs              # rewrite the generated block in marketing/index.html
//   node scripts/build-merc-rig.mjs --check      # exit 1 if it differs from what merc.svg gives
//   node scripts/build-merc-rig.mjs --out <file> # also write a standalone copy (checks only; never into marketing/)
//
// - Between <!-- MERC-RIG:START --> and <!-- MERC-RIG:END --> (inside .film-merc): the hero's
//   svg.merc-svg, built from marketing/assets/brand/merc.svg. Same shapes, attributes, gradient ids,
//   title, desc and original group classes (styles.css's idle keyframes still run on them), plus:
//   one wrapper g.mr-<joint> per joint, each with data-pivot="x y" (its transform origin in the
//   240 x 300 art grid, untransformed at rest), and two rig-only two-piece arms (display="none")
//   so both arms can bend at the elbow. Nothing else changes, so the static page's pixels don't.
//
// intro.js's MercRig(svg) poses this markup by writing SVG transform attributes about each
// data-pivot, and removes them at rest. The joint tree, the pivots and why the rest pose is
// pixel-identical are in docs/merc-intro.md §3. The script refuses to run if merc.svg's shape
// changes (its 7 groups, the 12 body parts in order, the attributes the joints depend on), so
// the page can't drift from the brand file silently.
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHECK = process.argv.includes('--check');
const OUT = process.argv.includes('--out') ? process.argv[process.argv.indexOf('--out') + 1] : null;
const SRC = 'marketing/assets/brand/merc.svg';
const PAGE = path.join(ROOT, 'marketing/index.html');
const fail = (msg) => { console.error(`build-merc-rig: ${msg}`); process.exit(1); };
const expect = (cond, msg) => { if (!cond) fail(msg); };

const src = readFileSync(path.join(ROOT, SRC), 'utf8');
const sha = createHash('sha256').update(src).digest('hex').slice(0, 16);

// ---------- Read the art ----------

const title = (/<title id="merc-title">([^<]+)<\/title>/.exec(src) || [])[1];
const desc = (/<desc>([^<]+)<\/desc>/.exec(src) || [])[1];
expect(title && desc, `${SRC} lost its <title id="merc-title"> or <desc>`);
expect(/viewBox="0 0 240 300"/.test(src), `${SRC} is no longer on the 240 x 300 grid`);

const groups = {};
for (const m of src.matchAll(/<g class="(merc-[a-z-]+)">([\s\S]*?)<\/g>/g)) {
  expect(!groups[m[1]], `${SRC} has two g.${m[1]}`);
  const defs = (/<defs>([\s\S]*?)<\/defs>/.exec(m[2]) || [])[1] || '';
  const body = m[2].replace(/<defs>[\s\S]*?<\/defs>/, '');
  const parts = [...body.matchAll(/<(rect|path|circle)\b[^>]*\/>/g)].map((p) => p[0]);
  expect(parts.join('') === body, `g.${m[1]} in ${SRC} has something other than rect/path/circle shapes`);
  groups[m[1]] = { defs, parts };
}
const ORDER = ['merc-wing-l', 'merc-wing-r', 'merc-body', 'merc-arm', 'merc-head', 'merc-eyes', 'merc-sparkle'];
expect(JSON.stringify(Object.keys(groups)) === JSON.stringify(ORDER),
  `${SRC} groups are ${Object.keys(groups).join(', ')}; expected ${ORDER.join(', ')}`);

const attr = (el, name) => (new RegExp(`\\s${name}="([^"]*)"`).exec(el) || [])[1];
const shape = (el, want, label) => {
  for (const [k, v] of Object.entries(want)) {
    expect(attr(el, k) === String(v), `${label}: ${k}="${attr(el, k)}", expected "${v}" (the rig's joints depend on it)`);
  }
  return el;
};

const wingL = groups['merc-wing-l'].parts;
const wingR = groups['merc-wing-r'].parts;
expect(wingL.length === 2 && wingR.length === 2, 'each wing should be a shape and a quill stroke');
expect(attr(wingL[0], 'd').startsWith('M86 74') && attr(wingR[0], 'd').startsWith('M154 74'),
  'the wings no longer start at the headband (86,74)/(154,74): re-check the wing pivots');

const b = groups['merc-body'].parts;
expect(b.length === 12, `g.merc-body has ${b.length} shapes, expected 12`);
const body = {
  armL: shape(b[0], { x: 62, y: 160, width: 15, height: 62, rx: 7.5, transform: 'rotate(10 70 162)' }, 'left arm'),
  legL: shape(b[1], { x: 99, y: 240, width: 16, height: 28 }, 'left leg'),
  legR: shape(b[2], { x: 125, y: 240, width: 16, height: 28 }, 'right leg'),
  footL: shape(b[3], { x: 87, y: 262, width: 32, height: 17 }, 'left foot'),
  footR: shape(b[4], { x: 121, y: 262, width: 32, height: 17 }, 'right foot'),
  neck: shape(b[5], { x: 110, y: 138, width: 20, height: 22 }, 'neck'),
  toga: shape(b[6], { x: 77, y: 142, width: 86, height: 104, rx: 26 }, 'toga'),
  drape: b[7],
  folds: b[8],
  belt: shape(b[9], { x: 86, y: 202, width: 68, height: 7 }, 'belt'),
  buckle: shape(b[10], { cx: 120, cy: 205.5 }, 'buckle'),
  shine: shape(b[11], { cx: 118, cy: 203.5 }, 'buckle highlight'),
};
expect(attr(body.drape, 'd').startsWith('M74 170'), 'the 8th body shape is no longer the toga overfold');
expect(attr(body.folds, 'd').startsWith('M88 196'), 'the 9th body shape is no longer the fold lines');
const bodyGrad = groups['merc-body'].defs;
const armLFill = attr(body.armL, 'fill');
expect(armLFill === 'url(#mercs-body-gl)', `left arm fill is ${armLFill}`);

const armR = groups['merc-arm'].parts;
expect(armR.length === 1, 'g.merc-arm should be one rect');
shape(armR[0], { x: 157, y: 140, width: 18, height: 68, rx: 9, fill: 'url(#mercs-arm-gl)' }, 'right arm');

const head = groups['merc-head'].parts;
expect(head.length === 4, 'g.merc-head should be face, cap, band and mouth');
const mouth = shape(head[3], { x: 113, y: 128, width: 14, height: 5 }, 'mouth');
const eyes = groups['merc-eyes'].parts;
expect(eyes.length === 3, 'g.merc-eyes should be two bars and the lash lines');
shape(eyes[0], { y: 97 }, 'left eye');
const sparkle = groups['merc-sparkle'].parts;
expect(sparkle.length === 1 && attr(sparkle[0], 'transform') === 'translate(204 58) scale(0.45)', 'the sparkle moved from (204, 58)');

/** The stops of gradient `id` in the art's defs, so the two-piece arms use the art's colours. */
const stops = (id) => {
  const all = Object.values(groups).map((g) => g.defs).join('');
  const g = new RegExp(`<linearGradient id="${id}"[^>]*>([\\s\\S]*?)</linearGradient>`).exec(all);
  expect(g, `no gradient #${id} in ${SRC}`);
  return g[1];
};
const armLGradStops = stops('mercs-body-gl');
const armRGradStops = stops('mercs-arm-gl');
expect(/x1="0" y1="0" x2="0" y2="1"/.test(new RegExp('<linearGradient id="mercs-arm-gl"[^>]*>').exec(groups['merc-arm'].defs)[0]),
  'the right arm gradient is no longer top-to-bottom over its box');

// ---------- Build the rig ----------

const j = (name, pivot, inner, extra = '') => [`<g class="mr-${name}" data-pivot="${pivot}"${extra}>`, ...[].concat(inner).map((l) => `  ${l}`), '</g>'];
const g = (cls, inner, extra = '') => [`<g class="${cls}"${extra}>`, ...[].concat(inner).map((l) => `  ${l}`), '</g>'];

const defs = [
  '<defs>',
  ...ORDER.map((k) => groups[k].defs).filter(Boolean).flatMap((d) => [...d.matchAll(/<linearGradient[\s\S]*?<\/linearGradient>/g)].map((m) => `  ${m[0]}`)),
  `  <linearGradient id="mr-arm-l-g" gradientUnits="userSpaceOnUse" x1="0" y1="160" x2="0" y2="222">${armLGradStops}</linearGradient>`,
  `  <linearGradient id="mr-arm-r-g" gradientUnits="userSpaceOnUse" x1="0" y1="140" x2="0" y2="208">${armRGradStops}</linearGradient>`,
  '</defs>',
];
expect(bodyGrad.includes('mercs-body-gl'), 'body gradients moved');

const armL2 = g('mr-arm-l2', [
  '<rect x="62" y="160" width="15" height="38.5" rx="7.5" fill="url(#mr-arm-l-g)"/>',
  ...j('elbow-l', '69.5 191', '<rect x="62" y="183.5" width="15" height="38.5" rx="7.5" fill="url(#mr-arm-l-g)"/>'),
], ' display="none" transform="rotate(10 70 162)"');
const armR2 = g('mr-arm-r2', [
  '<rect x="157" y="140" width="18" height="50" rx="9" fill="url(#mr-arm-r-g)"/>',
  ...j('elbow-r', '166 181', '<rect x="157" y="172" width="18" height="36" rx="9" fill="url(#mr-arm-r-g)"/>'),
], ' display="none"');

const tree = j('root', '120 170', j('squash', '120 279', [
  ...j('leg-l', '107 242', [body.legL, ...j('foot-l', '107 266', body.footL)]),
  ...j('leg-r', '133 242', [body.legR, ...j('foot-r', '133 266', body.footR)]),
  ...j('torso', '120 240', [
    ...j('arm-l', '70 162', [body.armL, ...armL2]),
    body.neck,
    body.toga,
    ...j('drape', '116 146', body.drape),
    body.folds, body.belt, body.buckle, body.shine,
    ...j('head', '120 142', [
      ...j('wing-l', '86 84', g('merc-wing-l', wingL)),
      ...j('wing-r', '154 84', g('merc-wing-r', wingR)),
      ...g('merc-head', [head[0], head[1], head[2], ...j('mouth', '120 130.5', mouth)]),
      ...j('eyes', '120 102', g('merc-eyes', eyes)),
      ...j('sparkle', '204 58', g('merc-sparkle', sparkle)),
    ]),
    ...j('arm-r', '166 146', [...g('merc-arm', armR), ...armR2]),
  ]),
]));

const svgLines = [
  '<svg class="merc-svg" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 300" width="240" height="300" role="img" aria-labelledby="merc-title" focusable="false">',
  `  <title id="merc-title">${title}</title><desc>${desc}</desc>`,
  ...defs.map((l) => `  ${l}`),
  ...tree.map((l) => `  ${l}`),
  '</svg>',
];

// Every shape of the art appears exactly once, verbatim (the rig adds only wrappers and the two arms).
const rigText = svgLines.join('\n');
for (const k of ORDER) for (const p of groups[k].parts) {
  expect(rigText.split(p).length === 2, `a shape of g.${k} is missing or duplicated in the rig`);
}

// ---------- Write ----------

const I = ' '.repeat(16);
const block = [
  '<!-- MERC-RIG:START -->',
  `${I}<!-- Generated by scripts/build-merc-rig.mjs from ${SRC} (sha256 ${sha}): Merc with his joints (docs/merc-intro.md §3). Do not edit by hand. -->`,
  ...svgLines.map((l) => I + l),
  `${I}<!-- MERC-RIG:END -->`,
].join('\n');

const page = readFileSync(PAGE, 'utf8');
let after;
const marked = page.match(/<!-- MERC-RIG:START -->[\s\S]*?<!-- MERC-RIG:END -->/g);
if (marked) {
  expect(marked.length === 1, 'marketing/index.html needs exactly one <!-- MERC-RIG:START --> … <!-- MERC-RIG:END --> pair');
  after = page.replace(marked[0], () => block);
} else {
  // First run: replace the hand-written inline Merc inside .film-merc.
  const inline = page.match(/(<div class="film-merc" data-hero-merc>\n\s*)(<svg class="merc-svg"[\s\S]*?<\/svg>)/);
  expect(inline && !CHECK, 'marketing/index.html has no MERC-RIG block (run without --check to create it)');
  after = page.replace(inline[0], () => inline[1] + block);
}

if (OUT) {
  writeFileSync(path.resolve(OUT), `${svgLines.join('\n')}\n`);
}
if (CHECK) {
  if (after !== page) fail('marketing/index.html is out of date: run node scripts/build-merc-rig.mjs');
  console.log('build-merc-rig: marketing/index.html is up to date');
} else if (after !== page) {
  writeFileSync(PAGE, after);
  console.log('build-merc-rig: wrote the rigged Merc into marketing/index.html');
} else {
  console.log('build-merc-rig: marketing/index.html already up to date');
}
