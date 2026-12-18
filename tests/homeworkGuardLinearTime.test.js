'use strict';

// linearEquations in linear time (2026-12-18).
//
// Each side of an "=" used to be read by cleaning, tokenizing and parsing
// every candidate piece in full (lib/homeworkGuard.js, parsedSide), so a
// 2,000-character turn like 'solve x x x … =a' or '1 1 1 … =a' cost O(n²).
// The detectors that read every turn of a thread several times
// (studentProblems, handBackFromLatest, findPastStep, holdBack.shouldHoldBack,
// homeworkMoment) took about 1-1.3 s each on a 15-turn thread of such turns
// (shouldHoldBack up to 2.1 s), and a 31 KB /api/chat request held the event
// loop for 2.2-2.8 s.
//
// These tests hold the detectors to a time budget on those threads, and pin
// linearEquations to what it returned before the rewrite: answers computed
// once from origin/night/homework-guard-redos (3ce86b5), and a seeded
// differential run against the old side reader, kept below as the reference.
// (Before merging, the rewrite was also fuzzed against the old module on
// 2.4M texts and 100K whole threads, every export compared: no difference.)

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const { performance } = require('node:perf_hooks');

const g = require('../lib/homeworkGuard');
const holdBack = require('../lib/holdBack');

const user = (content) => ({ role: 'user', content });
const thread = (text, turns = 15) => Array.from({ length: turns }, () => user(text));

// One student turn each, at the 2,000-character turn cap; a thread repeats it
// 15 times (a ~30 KB request).
const SLOW_TURNS = {
  "'solve x x x … =a'": ('solve ' + 'x '.repeat(1000)).slice(0, 1997) + '=a',
  "'1 1 1 … =a'": '1 '.repeat(999) + '=a',
  "'x x x … = 5'": 'x '.repeat(997) + '= 5',
  "'solve x x x … = 5'": ('solve ' + 'x '.repeat(1000)).slice(0, 1995) + '= 5',
  "'3x = 1 1 1 …'": '3x = ' + '1 '.repeat(995),
  "'3x = x x x …'": '3x = ' + 'x '.repeat(995),
  "'( ( ( … x = 5'": '( '.repeat(995) + 'x = 5',
  "'x = ) ) ) …'": 'x = ' + ') '.repeat(997),
  "'x . x . x … =a'": 'x . '.repeat(499) + '=a',
  "'( x ) ( x ) … =a'": '( x ) '.repeat(332) + '=a',
  "'x x … ====== x x …'": 'x '.repeat(500) + '='.repeat(10) + ' x'.repeat(490),
};

// The best of three runs, after a warm-up: one slow run on a busy machine is
// not what the budget measures.
const bestOf = (fn) => {
  fn();
  let best = Infinity;
  for (let i = 0; i < 3; i++) {
    const start = performance.now();
    fn();
    best = Math.min(best, performance.now() - start);
  }
  return best;
};

describe('homework guard: linear-equation detectors in linear time', () => {
  const BUDGET_MS = 20;
  const reply = 'What is your next step? Try a similar one: 2x + 3 = 11.';
  const subjects = {
    linearEquations: (t) => g.linearEquations(t, { all: true }),
    studentProblems: (t) => g.studentProblems(thread(t)),
    handBackFromLatest: (t) => g.handBackFromLatest(reply, thread(t)),
    findPastStep: (t) => g.findPastStep(reply, thread(t)),
    'holdBack.shouldHoldBack': (t) => holdBack.shouldHoldBack(thread(t)),
    homeworkMoment: (t) => g.homeworkMoment(thread(t), { deep: true, calcCheck: true }),
  };
  for (const [name, fn] of Object.entries(subjects)) {
    for (const [label, text] of Object.entries(SLOW_TURNS)) {
      test(`${name} on 15 turns of ${label} in < ${BUDGET_MS} ms`, () => {
        const took = bestOf(() => fn(text));
        assert.ok(took < BUDGET_MS, `${name} took ${took.toFixed(1)} ms on ${label}`);
      });
    }
  }
});

describe('homework guard: linearEquations reads the same as before', () => {
  // [text, linearEquations(text), linearEquations(text, { all: true })] as
  // [text, value] pairs, from 3ce86b5.
  const PINNED = [
    ['3x+5=20', [['3x+5 = 20', '5']], [['3x+5 = 20', '5']]],
    ['5x + 12 = 2x − 3', [['5x + 12 = 2x - 3', '-5']], [['5x + 12 = 2x - 3', '-5']]],
    ['3(x − 4) + 5 = 2x + 9', [['3(x - 4) + 5 = 2x + 9', '16']], [['3(x - 4) + 5 = 2x + 9', '16']]],
    ['what is 3x+5 = 20 (a b)', [['3x+5 = 20', '5']], [['3x+5 = 20', '5']]],
    ['= 20 (pls)', [], []],
    ['(so 3x = 15', [['3x = 15', '5']], [['3x = 15', '5']]],
    ['Yes – 3x = 15', [['3x = 15', '5']], [['3x = 15', '5']]],
    ['so x = 5 ok', [['x = 5', '5']], [['x = 5', '5']]],
    ['solve 2 x + 3 = 9 now', [['x + 3 = 9', '6']], [['x + 3 = 9', '6']]],
    ['i think 3(x - 1) = 6 maybe', [['3(x - 1) = 6', '3']], [['3(x - 1) = 6', '3']]],
    ['a b c 3x + 1 = 7 d e f', [['3x + 1 = 7', '2']], [['3x + 1 = 7', '2']]],
    ['((3x = 6', [['3x = 6', '2']], [['3x = 6', '2']]],
    ['3x = 6))', [['3x = 6', '2']], [['3x = 6', '2']]],
    ['( x ) = 4', [['( x ) = 4', '4']], [['( x ) = 4', '4']]],
    ['x 2 = 4', [], []],
    ['a b ( x ) + 1 = 4', [['( x ) + 1 = 4', '3']], [['( x ) + 1 = 4', '3']]],
    ['x . . 3 = 5', [], []],
    ['3x = 25', [], [['3x = 25', null]]],
    ['x/3 + 2 = 7 and 2x = 8', [['x/3 + 2 = 7', '15'], ['2x = 8', '4']], [['x/3 + 2 = 7', '15'], ['2x = 8', '4']]],
    ['x^2 + 3 = 7', [], []],
    ['2 ( x + 1 ) = 8 b', [['( x + 1 ) = 8', '7']], [['( x + 1 ) = 8', '7']]],
    ['. . 2x = 4 . .', [['2x = 4', '2']], [['2x = 4', '2']]],
    ['- 3x = 9', [['3x = 9', '3']], [['3x = 9', '3']]],
    ['x = 5', [['x = 5', '5']], [['x = 5', '5']]],
  ];
  const pairs = (eqs) => eqs.map((e) => [e.text, e.value]);
  for (const [text, some, all] of PINNED) {
    test(`linearEquations(${JSON.stringify(text)})`, () => {
      assert.deepStrictEqual(pairs(g.linearEquations(text)), some);
      assert.deepStrictEqual(pairs(g.linearEquations(text, { all: true })), all);
    });
  }

  // The old linearEquations, verbatim but for the helpers it shares with the
  // module (normalizeMath, parseLinear): the reference for the rewrite.
  const isLetter = (c) => Boolean(c) && /[a-z]/i.test(c);
  const isVarAt = (s, i) => isLetter(s[i]) && !isLetter(s[i - 1]) && !isLetter(s[i + 1]);
  const SCAN_CHAR = /[0-9.+\-*/()^²³ \t]/;
  const round = (n) => Math.round(n * 1e9) / 1e9;
  const formatAnswer = (n) => {
    const r = round(n);
    if (!Number.isFinite(r) || !Number.isInteger(round(r * 100))) return null;
    return String(r);
  };
  function referenceLinearEquations(text, { all = false } = {}) {
    const s = g.normalizeMath(text);
    const out = [];
    for (let p = s.indexOf('='); p !== -1; p = s.indexOf('=', p + 1)) {
      let l = p;
      while (l > 0 && s[l - 1] !== '=' && (SCAN_CHAR.test(s[l - 1]) || isVarAt(s, l - 1))) l--;
      let r = p + 1;
      while (r < s.length && s[r] !== '=' && (SCAN_CHAR.test(s[r]) || isVarAt(s, r))) r++;
      const clean = (x) => x.replace(/^[\s.]+|[\s.]+$/g, '');
      const count = (x, c) => x.split(c).length - 1;
      let lhsSrc = clean(s.slice(l, p)).replace(/^[-+]\s+(?=\S)/, '');
      while (count(lhsSrc, ')') > count(lhsSrc, '(')) lhsSrc = clean(lhsSrc.slice(lhsSrc.indexOf(')') + 1));
      while (count(lhsSrc, '(') > count(lhsSrc, ')')) lhsSrc = clean(lhsSrc.slice(lhsSrc.indexOf('(') + 1));
      let rhsSrc = clean(s.slice(p + 1, r));
      while (count(rhsSrc, '(') > count(rhsSrc, ')')) rhsSrc = clean(rhsSrc.slice(0, rhsSrc.lastIndexOf('(')));
      while (count(rhsSrc, ')') > count(rhsSrc, '(')) rhsSrc = clean(rhsSrc.slice(0, rhsSrc.lastIndexOf(')')));
      const firstParsed = (cands) => cands.map((c) => clean(c)).filter(Boolean).map((c) => [c, g.parseLinear(c)]).find(([, v]) => v) || [null, null];
      const cut = (src, fromLeft) => {
        const cands = [src];
        const at = [...src.matchAll(/\s+/g)].map((m) => m.index);
        const words = (piece) => !/[-+*/^²³]/.test(piece);
        if (fromLeft) for (const i of at) { if (words(src.slice(0, i)) && !/^\s*[-+*/]/.test(src.slice(i))) cands.push(src.slice(i)); }
        else for (const i of at.reverse()) { if (words(src.slice(i)) && !/[-+*/]\s*$/.test(src.slice(0, i))) cands.push(src.slice(0, i)); }
        return cands;
      };
      let L;
      let R;
      [lhsSrc, L] = firstParsed(cut(lhsSrc, true));
      [rhsSrc, R] = firstParsed(cut(rhsSrc, false));
      if (!L || !R) continue;
      if (L.variable && R.variable && L.variable !== R.variable) continue;
      const variable = L.variable || R.variable;
      if (!variable) continue;
      const A = round(L.k - R.k);
      const D = round(R.c - L.c);
      if (A === 0) continue;
      const answer = round((R.c - L.c) / (L.k - R.k));
      const value = formatAnswer(answer);
      if (value === null && !all) continue;
      const literals = [...new Set([...L.tokens, ...R.tokens].filter((t) => t.t === 'num').map((t) => round(Math.abs(t.v))))];
      const isBare = (side, other) => side.k === 1 && side.c === 0 && side.tokens.length === 1 && other.k === 0;
      out.push({
        text: `${lhsSrc} = ${rhsSrc}`,
        compact: `${lhsSrc}=${rhsSrc}`.replace(/\s+/g, '').toLowerCase(),
        variable,
        answer,
        value,
        A,
        D,
        numbers: [...new Set([...literals, Math.abs(A), Math.abs(D)].map(round))],
        literals,
        assignment: isBare(L, R) || isBare(R, L),
        lhs: lhsSrc,
        rhs: rhsSrc,
        L: { k: L.k, c: L.c },
        R: { k: R.k, c: R.c },
      });
    }
    return out;
  }

  // Seeded inputs: words the scan takes for variables, brackets, dots, gaps
  // and operators around one or two "=", where the side's fallback pieces
  // (and the checks that skip them) matter.
  test('a seeded differential run against the reference: 20,000 texts', () => {
    let seed = 20261218;
    const rnd = () => { seed ^= seed << 13; seed >>>= 0; seed ^= seed >>> 17; seed ^= seed << 5; seed >>>= 0; return seed / 4294967296; };
    const pick = (a) => a[Math.floor(rnd() * a.length)];
    const gap = () => pick(['', ' ', ' ', '  ', '\t', ' . ', '.']);
    const expr = (d) => {
      const r = rnd();
      if (d <= 0 || r < 0.3) return pick(['x', 'y', '2', '3', '12', '0.5', '1.5', 'x', 'a']);
      if (r < 0.45) return pick(['(', '( ', '(  ']) + expr(d - 1) + pick([')', ' )', '  )']);
      if (r < 0.55) return pick(['-', '+', '- ', '−']) + expr(d - 1);
      if (r < 0.7) return expr(d - 1) + pick(['x', '(x)', `(${expr(d - 1)})`]);
      return expr(d - 1) + gap() + pick(['+', '-', '*', '/', '^', '×', '÷']) + gap() + expr(d - 1);
    };
    const words = () => {
      const k = Math.floor(rnd() * 6);
      let out = '';
      for (let i = 0; i < k; i++) out += (i ? pick([' ', '  ', ' . ', '\t']) : '') + pick(['a', 'b', 'x', '2', '(', ')', '( a', 'b )', '.', '5.', 'so', '(x)', 'x2', '( x )', '(pls)', '^', '²']);
      return out;
    };
    const SIDE = ['x', 'y', 'a', '2', '3', '10', '.', '1.5', ' ', ' ', ' ', '\t', '(', ')', '(', ')', '+', '-', '*', '/', '^', '²', 'is', 'so', 'x2', '2x', '3(', ')x', ')(', '. ', ' .', '−', '\n'];
    const side = () => {
      let out = '';
      const k = Math.floor(rnd() * 14);
      for (let i = 0; i < k; i++) out += pick(SIDE);
      return out;
    };
    const eq = () => pick(['=', ' = ', '= ', ' =']);
    let compared = 0;
    for (let i = 0; i < 20000; i++) {
      const text = rnd() < 0.6
        ? words() + gap() + expr(3) + eq() + expr(3) + gap() + words() + (rnd() < 0.2 ? eq() + expr(2) : '')
        : side() + eq() + side() + (rnd() < 0.2 ? '=' + side() : '');
      for (const all of [false, true]) {
        assert.deepStrictEqual(g.linearEquations(text, { all }), referenceLinearEquations(text, { all }), JSON.stringify([text, all]));
        compared++;
      }
    }
    assert.equal(compared, 40000);
  });
});
