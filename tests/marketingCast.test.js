'use strict';

// The cast on trymercurius.com (marketing/cast.js): the stills match the code
// that moves the figures, the homepage section reads in full without JS, and
// the page doesn't say Mina, Mars and Sol are in the app before they are.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const vm = require('node:vm');

const ROOT = path.join(__dirname, '..');
const SITE = path.join(ROOT, 'marketing');
const read = (f) => fs.readFileSync(path.join(SITE, f), 'utf8');
const home = read('index.html');
const cast = (/<section id="cast"[\s\S]*?<\/section>/.exec(home) || [])[0] || '';
const js = read('cast.js');

test('the still pictures are what cast.js draws', () => {
  const r = spawnSync(process.execPath, [path.join(ROOT, 'scripts/build-cast.mjs'), '--check'], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
});

test('without JS the section is a sentence and four described figures', () => {
  assert.equal((cast.match(/data-who="/g) || []).length, 4);
  for (const [id, name] of [['merc', 'Merc'], ['mina', 'Mina'], ['mars', 'Mars'], ['sol', 'Sol']]) {
    const li = (new RegExp(`<li data-who="${id}">[\\s\\S]*?</li>`).exec(cast) || [])[0] || '';
    assert.match(li, new RegExp(`<span class="cast-name">${name}</span>`));
    assert.match(li, /<p class="cast-say">[^<]{30,}<\/p>/);
    assert.match(li, new RegExp(`src="/assets/brand/cast/${id}\\.svg" alt=""`));
  }
  assert.doesNotMatch(cast, /<button/, 'cast.js makes the buttons: without it they would do nothing');
});

test('the page says the sentence is made up and who is in the app', () => {
  assert.match(cast, /We made up the sentence and the notes for this page\./);
  assert.match(cast, /Merc is in the app now\. Mina, Mars and Sol are on their way\./);
});

test('cast.js loads nothing and writes no HTML from a string', () => {
  assert.doesNotMatch(js, /fetch\(|XMLHttpRequest|innerHTML|insertAdjacentHTML|new Image|localStorage/);
});

test('each figure comes to rest within five seconds, and holds still for reduced motion', () => {
  const stop = Number((/STOP = ([\d.]+)/.exec(js) || [])[1]);
  assert.ok(stop > 0 && stop <= 5, `STOP is ${stop}`);
  assert.match(js, /if \(still\.matches\) \{ this\.rest\(\); return false; \}/);
});

/** cast.js on a pretend page: `run(seconds)` plays its frames, `drawn()` counts drawings. */
function pretend() {
  let next = null, now = 0, drawn = 0, broken = false;
  const seen = [], errors = [];
  const ctx = new Proxy({}, { get: (o, k) => k in o ? o[k] : /Gradient$/.test(String(k)) ? () => ({ addColorStop() {} })
    : k === 'clearRect' ? () => { drawn++; } : () => { if (broken) throw new Error('no drawing'); } });
  const canvas = { width: 0, height: 0, gone: false, getContext: () => ctx, setAttribute() {}, remove() { this.gone = true; } };
  const win = {
    matchMedia: () => ({ matches: false }), addEventListener() {}, devicePixelRatio: 1, Path2D: class {},
    requestAnimationFrame: (f) => { next = f; return 1; }, console: { error: (e) => errors.push(e) },
    IntersectionObserver: class { constructor(f) { seen.push(f); } observe() {} },
    document: { createElement: () => canvas, getElementById: () => null, querySelector: () => null },
  };
  win.window = win;
  vm.runInNewContext(js, win);
  const img = { clientWidth: 100, style: {}, after() {} };
  const fig = win.Cast.figure(img, 'mars', { holds: true, air: 40 });
  seen[0]([{ isIntersecting: true }]);
  const run = (sec) => { let end = 0; for (let t = 0; t < sec * 60; t++) { now += 1000 / 60; const f = next; next = null; const was = drawn; if (f) f(now); if (drawn > was) end = t / 60; } return end; };
  return { fig, img, canvas, run, errors, drawn: () => drawn, break: () => { broken = true; } };
}

test('one moment told in two cues (the result) still ends within five seconds of its start', () => {
  const p = pretend();
  p.fig.cue('ready'); p.fig.lookAt(-0.8, -1);
  p.run(1.95);
  p.fig.cue('finish', { goesOn: true }); p.fig.lookAt(0, 0, { goesOn: true });
  const more = p.run(8);
  assert.ok(more > 1.2 && 1.95 + more <= 5, `he cheers, and stops ${1.95 + more} s in`);
  const d = read('debate.js');
  assert.match(d, /pose\('finish', \{ goesOn: true \}\); \};/);
  assert.match(d, /tellMars\('cue', name, how\); tellMars\('lookAt', 0, 0, how\);/);
});

test('a drawing that fails leaves the still, and never reaches the page', () => {
  for (const doing of [(f) => f.hold('calm'), (f) => f.fit(), (f) => f.cue('green')]) {
    const p = pretend();
    p.run(0.5);
    assert.equal(p.img.style.visibility, 'hidden');
    p.break();
    doing(p.fig); p.run(0.5);
    assert.ok(p.canvas.gone && p.img.style.visibility === '', 'the still is back');
    assert.equal(p.errors.length, 1, 'said once, in the console');
    p.fig.cue('working'); p.fig.hold('calm'); p.fig.lookAt(1, 1); p.run(0.2);
    assert.equal(p.errors.length, 1);
  }
});

test('debate.js runs before cast.js and never waits for it: Mars joins in when he arrives', () => {
  const page = read('debate.html'), d = read('debate.js');
  assert.ok(page.indexOf('/debate.js?') > 0 && page.indexOf('/debate.js?') < page.indexOf('/cast.js?'));
  assert.match(d, /cast\.addEventListener\('load', marsIn\);/);
  // Every word to him goes through the one function that catches.
  assert.doesNotMatch(d.replace(/function tellMars[\s\S]*?\n  \}/, ''), /\bmars(?:\[|\.(?:cue|hold|fit|lookAt)\b)/);
  assert.match(page, /id="dd-mars" src="\/assets\/brand\/cast\/mars\.svg"/);
});
