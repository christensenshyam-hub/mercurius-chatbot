'use strict';
// The Arcade (ios/games/arcade): the file the app ships is the supplied one
// plus marked host hooks, its own play-through passes on it, and what it
// tells the app is right.
const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { execFileSync } = require('node:child_process');

const source = path.join(__dirname, '../ios/games/arcade/source');
const shipped = path.join(__dirname, '../ios/Packages/Arcade/Sources/Page/Mercurius-Arcade.html');
// The one change of words the owner asked for (2026-12-24): a student who only
// ran out of time had not missed a first try.
const REWORDED = [' of 3 caught before the clue', ' of 3 on the first try'];
const SUPPLIED = 'f06569bc9e9bd5a2ade70d324f84863945719f5c29997bb133d48d968fa3e46a';
const html = fs.readFileSync(shipped, 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

/** The page in a stand-in browser. `native` lacks canvas letterSpacing when false. */
function open({ hash = '', start, spacing = true } = {}) {
  const events = [];
  const on = {};
  const live = {};
  const audio = { state: 'running', made: 0 };
  const drawn = [];
  let buttons = [];
  let frame = null;
  let now = 0;
  class CanvasRenderingContext2D {
    constructor() { this.font = '10px Inter'; this.textAlign = 'left'; this.held = []; }
    measureText(s) { return { width: [...s].length * 10 }; }
    fillText(s, x, y) { drawn.push({ s, x, y }); }
    save() { this.held.push([this.font, this.textAlign]); }
    restore() { const k = this.held.pop(); if (k) [this.font, this.textAlign] = k; }
    createLinearGradient() { return { addColorStop() {} }; }
    createRadialGradient() { return { addColorStop() {} }; }
  }
  for (const m of ['scale', 'translate', 'rotate', 'beginPath', 'closePath', 'moveTo', 'lineTo', 'arc', 'arcTo', 'ellipse', 'rect',
    'roundRect', 'quadraticCurveTo', 'bezierCurveTo', 'fill', 'stroke', 'fillRect', 'strokeRect', 'clearRect', 'clip', 'drawImage',
    'setTransform', 'setLineDash', 'transform', 'resetTransform']) CanvasRenderingContext2D.prototype[m] = () => {};
  if (spacing) CanvasRenderingContext2D.prototype.letterSpacing = '0px';
  const canvas = () => { const g = new CanvasRenderingContext2D(); return { getContext: () => g, getBoundingClientRect: () => ({ left: 0, top: 0, width: 432, height: 768 }) }; };
  const screenCanvas = canvas();
  const controls = { append: (b) => buttons.push(b), replaceChildren: () => { buttons = []; }, contains: () => false };
  const document = { activeElement: null, hidden: false, addEventListener: (n, f) => { on[n] = f; },
    fonts: { status: 'loaded', load: async () => [], addEventListener() {} },
    createElement: (n) => (n === 'canvas' ? canvas() : { style: {}, setAttribute(k, v) { this[k] = v; }, focus() {} }),
    getElementById: (n) => (n === 'screen' ? screenCanvas : n === 'controls' ? controls : live) };
  const param = () => ({ value: 0, cancelScheduledValues() {}, setValueAtTime() {}, linearRampToValueAtTime() {} });
  function AudioContext() {
    audio.made++;
    return { get state() { return audio.state; }, get currentTime() { return now / 1000; }, destination: {},
      resume: async () => { audio.state = 'running'; }, decodeAudioData: (b, ok) => ok({ duration: 28 }),
      createGain: () => ({ gain: param(), connect() {}, disconnect() {} }),
      createBufferSource: () => ({ connect() {}, disconnect() {}, start() {}, stop() {} }) };
  }
  const window = { devicePixelRatio: 2, AudioContext, arcadeStart: start, addEventListener: (n, f) => { on[n] = f; },
    dispatchEvent: (e) => events.push(JSON.parse(JSON.stringify(e.detail))) };
  vm.runInNewContext(script, { window, document, CanvasRenderingContext2D, Path2D: class {}, location: { hash }, screen: { width: 1032, height: 1376 },
    atob: (s) => Buffer.from(s, 'base64').toString('binary'), requestAnimationFrame: (f) => { frame = f; },
    CustomEvent: class { constructor(n, o) { this.detail = o.detail; } } });
  const page = { events, audio, drawn, live, screenCanvas, api: window.MercuriusArcade,
    labels: () => buttons.map((b) => b['aria-label']),
    wait(s) { for (let i = 0; i < Math.round(s * 60); i++) { now += 1000 / 60; frame(now); } },
    press(label) {
      const b = buttons.find((x) => x['aria-label'].startsWith(label));
      assert.ok(b, `no "${label}" among ${page.labels()}`);
      b.onclick({ detail: 0 });
    },
    ofType: (type) => events.filter((e) => e.type === type) };
  page.wait(0.1);
  return page;
}

describe('Arcade: the shipped file', () => {
  test('is what the source builds', () => {
    const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'arcade-')), 'a.html');
    execFileSync(process.execPath, [path.join(source, 'build.cjs'), '--out', out]);
    assert.ok(fs.readFileSync(out).equals(fs.readFileSync(shipped)), 'rebuild it: see ios/games/arcade/README.md');
  });

  test('without its host hooks and its one rewording it is the supplied Arcade, byte for byte', () => {
    const plain = html.replace(/\/\*HOST\+\*\/\n[\s\S]*?\n\/\*\+HOST\*\/\n/g, '').replace(/\/\*HOST\+\*\/.*?\/\*\+HOST\*\//g, '')
      .replaceAll(...REWORDED);
    assert.equal(crypto.createHash('sha256').update(plain).digest('hex'), SUPPLIED);
  });

  test('passes its own play-through: all eight games, tracks, pauses, replays, timeouts and a zero-score finish', () => {
    const out = execFileSync(process.execPath, [path.join(source, 'test.cjs'), shipped], { encoding: 'utf8' });
    assert.equal(out.match(/^PASS/gm).length, 2);
  });

  test('names no address to load anything from', () => {
    const code = html.replace(/<!--[\s\S]*?-->/g, '').replace(/[A-Za-z0-9+/=]{400,}/g, '');
    assert.doesNotMatch(code, /https?:|fetch\(|XMLHttpRequest|WebSocket|sendBeacon|<link|<iframe|<[a-z]+[^>]*\ssrc=/i);
  });
});

describe('Arcade: with the app', () => {
  test('opens at the game a lesson names, and at the menu otherwise', () => {
    assert.deepEqual(open({ hash: '#token-rush' }).events, [{ type: 'open', game: 'token-rush' }]);
    assert.deepEqual(open().events, [{ type: 'open', game: 'arcade' }]);
    assert.deepEqual(open({ hash: '#nonsense' }).events, [{ type: 'open', game: 'arcade' }]);
  });

  test('the reference Catch Merc run is told once, with its mode and first tries', () => {
    const page = open({ hash: '#catch-merc' });
    page.press('10-second sprint'); page.wait(2);
    page.press('Jump up to A storm'); page.wait(5);
    page.press('Jump up to Three points'); page.wait(3);
    page.press('Jump down to Overtime'); page.wait(5);
    page.press('Jump up to Novels'); page.wait(6);
    const [done, ...more] = page.ofType('complete');
    assert.equal(more.length, 0);
    assert.ok(page.drawn.some((d) => d.s === '2 of 3 caught before the clue'));
    assert.deepEqual({ ...done, run: undefined, title: undefined },
      { type: 'complete', game: 'catch-merc', run: undefined, title: undefined, score: 40, max: 45, mode: 'sprint', firstTry: 2 });
    page.press('Play again'); page.wait(1);
    page.press('Pause'); page.press('Back to arcade'); page.wait(1);
    assert.equal(page.ofType('complete').length, 1);
  });

  test('starts with the sound as the student left it, and says when it changes', () => {
    const quiet = open({ start: { muted: true, music: false } });
    assert.ok(quiet.labels().includes('Unmute all') && quiet.labels().includes('Turn music on'));
    assert.equal(quiet.ofType('sound').length, 0);
    quiet.press('Unmute all'); quiet.press('Turn music on'); quiet.wait(0.2);
    assert.deepEqual(quiet.ofType('sound'), [{ type: 'sound', muted: false, music: false }, { type: 'sound', muted: false, music: true }]);
    const plain = open();
    assert.ok(plain.labels().includes('Mute all') && plain.labels().includes('Turn music off'));
  });

  test('sound comes back after a call, on the student\'s next tap', () => {
    const page = open();
    page.press('Bias Buster'); page.wait(1);
    page.api.pause(); page.audio.state = 'interrupted';
    page.wait(1);
    assert.equal(page.audio.state, 'interrupted');
    page.press('Resume');
    assert.equal(page.audio.state, 'running');
    assert.equal(page.audio.made, 1);
  });

  test('an iPad\'s wider stage gets a phone\'s sharpness', () => {
    assert.equal(open().screenCanvas.width, 1080);
  });

  test('a canvas without letterSpacing still spaces its text, and restore() undoes it', () => {
    const page = open({ spacing: false });
    const word = 'Pick a game to play.';
    page.drawn.length = 0; page.wait(0.02);
    const glyphs = page.drawn.filter((d) => Math.round(d.y) === Math.round(150 + 16 * 0.352)).map((d) => d.s).join('');
    assert.ok(glyphs.includes(word), glyphs);
    const context = page.screenCanvas.getContext();
    // Three glyphs 10 wide, 4 apart, from the left, the middle and the right.
    context.save(); context.font = '10px Test'; context.letterSpacing = '4px';
    assert.equal(context.measureText('abc').width, 42);
    for (const [align, xs] of [['left', [100, 114, 128]], ['center', [79, 93, 107]], ['right', [58, 72, 86]]]) {
      page.drawn.length = 0;
      context.textAlign = align; context.fillText('abc', 100, 5);
      assert.deepEqual(page.drawn.map((d) => d.x), xs, align);
    }
    context.restore();
    context.letterSpacing = '0px'; context.save(); context.letterSpacing = '4px'; context.restore();
    assert.equal(context.letterSpacing, '0px');
  });
});
