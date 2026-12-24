'use strict';

// The cast on trymercurius.com (marketing/cast.js): the stills match the code
// that moves the figures, the homepage section reads in full without JS, and
// the page doesn't say Mina, Mars and Sol are in the app before they are.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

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

test('cast.js runs before debate.js, which asks it for Mars', () => {
  const page = read('debate.html');
  assert.ok(page.indexOf('/cast.js?') > 0 && page.indexOf('/cast.js?') < page.indexOf('/debate.js?'));
  assert.match(page, /id="dd-mars" src="\/assets\/brand\/cast\/mars\.svg"/);
});
