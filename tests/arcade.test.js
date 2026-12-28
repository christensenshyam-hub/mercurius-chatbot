'use strict';
// The Arcade (ios/games/arcade): the file the app ships is the supplied one
// plus marked host hooks and marked larger text, its own play-through passes
// on it, and what it tells the app is right.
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
  const page = { window, events, audio, drawn, live, screenCanvas, api: window.MercuriusArcade,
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

  test('without its host hooks, its larger text and its one rewording it is the supplied Arcade, byte for byte', () => {
    const plain = html.replace(/\/\*WAS (.*?)\*\/.*?\/\*NOW\*\//g, '$1').replace(/\/\*HOST\+\*\/\n[\s\S]*?\n\/\*\+HOST\*\/\n/g, '').replace(/\/\*HOST\+\*\/.*?\/\*\+HOST\*\//g, '')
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

  test('the menu says what each game is on two lines, not in smaller type, and no more than that', () => {
    const page = open();
    page.drawn.length = 0; page.wait(0.02);
    const said = page.drawn.map((d) => d.s);
    for (const line of ['Pick a game to play.', 'Catch Merc', 'Spot unsupported', 'claims', 'Battle Merc', 'Music on']) assert.ok(said.includes(line), line);
    assert.ok(!said.some((s) => /^0\d$|M E R C|played this session/.test(s)), said.join('|'));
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
    const glyphs = page.drawn.filter((d) => Math.round(d.y) === Math.round(150 + 19 * 0.352)).map((d) => d.s).join('');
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

describe('Arcade: questions from the section the student is on', () => {
  const pool = JSON.parse(fs.readFileSync(path.join(source, 'questions.json'), 'utf8'));
  const read = (file) => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
  const NEED = { 'catch-merc': 3, 'prompt-builder': 1, 'token-rush': 4, 'battle-merc': 5 };
  const TAUGHT = Object.keys(pool).filter((id) => !pool[id].of);
  const lessonsOf = (id) => (pool[id].of ? [...pool[id].of, id] : [id]);
  /** What a game would ask, straight from the page's own picker. */
  const rowsFor = (sections, game, round = 0) => JSON.parse(vm.runInNewContext(
    `${read('ios/games/arcade/source/sections.js').replace('%%QUESTIONS%%', JSON.stringify(pool))};JSON.stringify(sectionDeck(game, round))`,
    { window: { arcadeStart: { sections } }, game, round }));
  const textOf = (r) => (r.q ? r.q[0] : r.row.slice(0, 3).join(' '));

  /** Plays a round by its right answers, all from `ids`. Returns what was asked. */
  function play(page, game, ids) {
    const lines = ids.flatMap((id) => pool[id].lines || []);
    const quiz = ids.flatMap((id) => pool[id].quiz || []);
    const cap = (s) => s[0].toUpperCase() + s.slice(1);
    const before = page.ofType('complete').length;
    const asked = [];
    if (game === 'catch-merc' && page.labels().includes('Untimed practice')) page.press('Untimed practice');
    for (let i = 0; i < 200 && page.ofType('complete').length === before; i++) {
      page.wait(0.5);
      const said = page.live.textContent;
      const choices = page.labels().filter((l) => !/^(Pause|Mute|Turn|Play again|Back)/.test(l));
      const has = (...words) => words.every((w) => choices.includes(w));
      let row, pick;
      if (game === 'catch-merc' && choices.length === 2 && choices.every((l) => l.startsWith('Jump'))) {
        row = lines.find((l) => said.includes(`Source. ${l.slice(0, 3).join(' ')}.`));
        pick = row && choices.find((l) => l.endsWith(` to ${cap(row[3])}`));
        assert.ok(pick, said);
      } else if (game === 'token-rush' && choices.length === 3) {
        row = lines.find((l) => said.includes(l[0]) && has(l[2], l[3], l[4]));
        pick = row?.[2];
        assert.ok(pick, said);
      } else if (game === 'battle-merc' && choices.length === 2) {
        const check = quiz.find((q) => said.includes(q[0]) && has(q[1], q[2]));
        row = check ? [check[0]] : lines.find((l) => said.includes(`Fill the gap: ${l[0]} ${l[1]} …`) && has(l[2], l[3]));
        pick = check ? check[1] : row?.[2];
        assert.ok(pick, said);
      } else if (game === 'prompt-builder' && choices.length === 2) {
        row = lines.find((l) => has(l[2], l[3]));
        pick = row ? row[2] : choices.find((l) => ['Quiz me', 'Let me try first.', ...ids.map((id) => `on ${pool[id].about}.`)].includes(l));
        assert.ok(pick, choices.join());
      }
      if (pick) { if (row) asked.push(row.slice(0, 3).join(' ')); page.press(pick); }
    }
    const done = page.ofType('complete').at(-1);
    assert.equal(page.ofType('complete').length, before + 1, `${game} never finished`);
    assert.equal(done.score, done.max, `${game}: a right answer counted as wrong`);
    assert.equal(new Set(asked).size, asked.length, `${game} asked twice: ${asked}`);
    return asked;
  }
  const at = (game, now, before = []) => open({ hash: `#${game}`, start: { muted: false, music: true, sections: { now, before } } });

  test('the question file holds every lesson of both courses and no other, in the shape the games need', () => {
    const catalog = ['Curriculum', 'BasicsCurriculum']
      .flatMap((f) => [...read(`ios/Packages/CurriculumFeature/Sources/${f}.swift`).matchAll(/^\s+id: "([ub]\d_l\d)"/gm)].map((m) => m[1]));
    assert.equal(catalog.length, 53);
    assert.deepEqual(Object.keys(pool).sort(), catalog.sort());
    assert.doesNotMatch(JSON.stringify(pool), /—|___/);
    const every = [];
    for (const id of Object.keys(pool)) {
      const { of, about, lines = [], quiz = [] } = pool[id];
      if (of) assert.ok(of.length >= 3 && of.every((x) => pool[x].lines && x.slice(0, 2) === id.slice(0, 2) && x < id), id);
      else assert.ok(about && lines.length === 4 && quiz.length >= 1, id);
      for (const l of lines) {
        assert.ok(l.length === 8 && l.every((x) => typeof x === 'string' && x), `${id}: ${l}`);
        const [a, b, right, wrong, wrong2, keep, hint] = l;
        assert.equal(new Set([right, wrong, wrong2].map((w) => w.toLowerCase())).size, 3, `${id}: ${l}`);
        assert.ok(`${a} ${b} ${right}`.toLowerCase().includes(keep.toLowerCase()), `${id}: "${keep}" isn't in the line`);
        assert.ok(!hint.toLowerCase().split(/\W+/).includes(right.toLowerCase()), `${id}: the hint gives it away: ${hint}`);
        every.push(`${a} ${b} ${right}`);
      }
      for (const q of quiz) {
        assert.ok(q.length === 4 && q.every((x) => typeof x === 'string' && x) && q[1] !== q[2], `${id}: ${q}`);
        every.push(q[0]);
      }
    }
    assert.equal(new Set(every).size, every.length);
  });

  test('each lesson\'s topic is in its own words', () => {
    const deep = read('server.js').split(/^## GENERAL RULES/m)[0];
    const basics = read('lib/basicsGuide.js');
    const app = read('ios/Packages/CurriculumFeature/Sources/Curriculum.swift') + read('ios/Packages/CurriculumFeature/Sources/BasicsCurriculum.swift');
    for (const id of TAUGHT) {
      const [, course, unit, lesson] = id.match(/^([ub])(\d)_l(\d)$/);
      const guide = course === 'u'
        ? deep.split(`### UNIT ${unit}:`)[1].split(/\n### UNIT /)[0].split(`**Lesson ${lesson} — `)[1].split(/\n\*\*Lesson /)[0]
        : basics.split(`Unit ${unit}, Lesson ${lesson}: `).find((t) => t.split('\n')[0].includes(`(${id})`)).split(/\nUnit \d, Lesson /)[0];
      const entry = app.split(`id: "${id}", number:`)[1].split(/\bid: "/)[0];
      // "prompts" for the lesson's "prompt", "follow-ups" for its "Following up".
      const text = `${guide} ${entry}`.toLowerCase().replace(/following up/g, 'follow-up');
      const words = pool[id].about.toLowerCase().match(/[\w'’-]+/g).filter((w) => !['in', 'vs', 'a', 'with', 'on', 'of'].includes(w));
      for (const w of words) assert.ok(text.includes(w) || text.includes(w.replace(/s$/, '')), `${id}: "${w}" isn't in the lesson`);
    }
  });

  test('every section fills a round of each question game with its own questions, none twice', () => {
    for (const id of Object.keys(pool)) {
      const own = new Set(lessonsOf(id).flatMap((x) => [...(pool[x].lines || []).map((l) => l.slice(0, 3).join(' ')), ...(pool[x].quiz || []).map((q) => q[0])]));
      for (const [game, need] of Object.entries(NEED)) {
        for (const round of [0, 1, 2, 3]) {
          const asked = rowsFor({ now: [id], before: [] }, game, round).map(textOf);
          assert.equal(new Set(asked).size, need, `${game} at ${id}, round ${round}`);
          assert.ok(asked.every((x) => own.has(x)), `${game} at ${id}`);
          const answers = rowsFor({ now: [id], before: [] }, game, round).map((r) => (r.q ? r.q[1] : r.row[2]).toLowerCase());
          if (!pool[id].of) assert.equal(new Set(answers).size, need, `${game} at ${id}, round ${round}: one answer twice`);
        }
      }
    }
  });

  test('1.1 and 1.2 ask different things in every question game, and a whole round plays to full marks', () => {
    for (const game of Object.keys(NEED)) {
      const first = play(at(game, ['u1_l1']), game, ['u1_l1']);
      const second = play(at(game, ['u1_l2'], ['u1_l1']), game, ['u1_l2']);
      assert.ok(first.length && first.every((q) => !second.includes(q)), game);
    }
  });

  test('a review lesson, a Basics lesson and a finished course play to full marks too', () => {
    const course = Object.keys(pool).filter((id) => id[0] === 'u');
    for (const game of Object.keys(NEED)) {
      play(at(game, ['u1_l4']), game, lessonsOf('u1_l4'));
      play(at(game, ['b1_l1']), game, ['b1_l1']);
      play(at(game, course), game, course);
    }
  });

  test('a round keeps the section it started with; the next one follows', () => {
    for (const game of Object.keys(NEED)) {
      const page = at(game, ['u1_l1']);
      if (game === 'catch-merc') page.press('Untimed practice');
      page.wait(1);
      page.window.arcadeStart.sections = { now: ['u1_l2'], before: ['u1_l1'] };
      play(page, game, ['u1_l1']);
      page.press('Play again');
      play(page, game, ['u1_l2']);
    }
  });

  test('Catch Merc\'s recap keeps one pair of double quotes, and Token Rush says where the gap is', () => {
    const recap = at('catch-merc', ['u8_l4']);
    recap.press('Untimed practice'); recap.wait(2);
    recap.press('Jump up to Breakfast'); recap.wait(5);
    assert.match(recap.live.textContent, /“‘PhD-level AI’ is often a marketing cake\.”/);
    const gap = at('token-rush', ['u1_l1']);
    gap.wait(1);
    assert.match(gap.live.textContent, /AI splits your words into …/);
  });

  test('with no section, or one that can\'t be read, each game keeps its own questions', () => {
    const choices = (start) => { const page = open({ hash: '#token-rush', start }); page.wait(1); return page.labels().slice(0, 3); };
    assert.deepEqual(choices(undefined), ['coin', 'ball', 'shoe']);
    for (const sections of [undefined, null, 'x', 7, [], { now: 'u1_l1' }, { now: ['nope', 4, null, 'constructor', '__proto__'], before: {} }]) {
      assert.deepEqual(choices({ muted: false, music: true, sections }), ['coin', 'ball', 'shoe'], JSON.stringify(sections));
      for (const game of Object.keys(NEED)) assert.equal(rowsFor(sections, game), null);
    }
    const taught = Object.values(pool).flatMap((s) => s.lines || []).map((l) => l[2]);
    for (const game of Object.keys(NEED)) assert.ok(open({ hash: `#${game}` }).labels().every((l) => !taught.includes(l)), game);
  });

  test('a section with no questions falls back to the nearest earlier one that has some', () => {
    for (const game of Object.keys(NEED)) {
      const asked = rowsFor({ now: ['u9_l9'], before: ['u9_l8', 'u1_l2', 'u1_l1'] }, game).map(textOf);
      assert.deepEqual(asked, rowsFor({ now: ['u1_l2'], before: [] }, game).map(textOf), game);
      play(at(game, ['u9_l9'], ['u9_l8', 'u1_l2', 'u1_l1']), game, ['u1_l2']);
    }
  });

  test('a finished course draws on all of it, in a new mix each visit', () => {
    const course = Object.keys(pool).filter((id) => id[0] === 'b');
    const lessons = new Set();
    for (let visit = 0; visit < 60; visit++) {
      for (const r of rowsFor({ now: course, before: [] }, 'token-rush')) lessons.add(course.find((id) => pool[id].about === r.about));
    }
    assert.ok(lessons.size > course.length * 0.8, `${lessons.size} of ${course.length} lessons`);
  });
});
