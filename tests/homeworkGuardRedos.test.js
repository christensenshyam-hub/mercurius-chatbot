'use strict';

// ReDoS in the homework guard (2026-12-18). quadraticEquations and
// linearSystem run on every free-chat turn (server.js, before the reply) and
// again in lib/holdBack, on Node's one thread. Their regexes could split a
// space several ways, so on origin/main:
//
//   - 'x^2' + ' +'.repeat(18) + ' =a' (a ~45-byte message) took 8 s in
//     quadraticProblems, about 3x per extra ' +'; at 20 it never finished;
//   - a turn of 2,000 spaces took 1.4-2 s, and a 29 KB request of 14 such
//     turns held the event loop for ~22 s.
//
// These tests hold every detector to a time budget on those inputs, and pin
// the rewritten detectors to origin/main's exact output (computed once from
// origin/main eae0aab and written in below).

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const { performance } = require('node:perf_hooks');

const g = require('../lib/homeworkGuard');
const holdBack = require('../lib/holdBack');

const user = (content) => ({ role: 'user', content });
const thread = (text, turns = 15) => Array.from({ length: turns }, () => user(text));

// Each is one student turn; a thread repeats it 15 times (a ~30 KB request,
// near the 32 KB body limit).
const SLOW_INPUTS = {
  '2,000 spaces': ' '.repeat(2000),
  '2,000 tabs': '\t'.repeat(2000),
  '2,000 newlines': '\n'.repeat(2000),
  "'x^2' + ' +' x 40 + ' =a'": 'x^2' + ' +'.repeat(40) + ' =a',
  "'x' + ' - ' x 40 + '= 1'": 'x' + ' - '.repeat(40) + '= 1',
  "'x' + ' + y' x 60 + ' = z'": 'x' + ' + y'.repeat(60) + ' = z',
  "'2x' + ' + 3' x 200 + ' = 5'": '2x' + ' + 3'.repeat(200) + ' = 5',
  // At the 2,000-character turn cap (server.js MAX_USER_TURN_CHARS).
  "'solve x' + ' + y' to 2,000 chars + ' = z'": ('solve x' + ' + y'.repeat(500)).slice(0, 1990) + ' = z',
  '2,000 digits': '1'.repeat(2000),
  "'x^2' + ' +' to 2,000 chars + ' =a'": ('x^2' + ' +'.repeat(1000)).slice(0, 1995) + ' =a',
  // Reactions (REACTION_RE in looksLikeProblemWork, parseReaction in
  // homeworkMoment): on origin/main 'H2 + ' x 13 took 2.5 s and
  // 'solve ' + 'H2 + ' x 14 took 10 s, ~4x per species, with no arrow.
  "'solve ' + 'H2 + ' x 30": 'solve ' + 'H2 + '.repeat(30),
  "'solve ' + 'H +  ' x 30": 'solve ' + 'H +  '.repeat(30),
  "'solve ' + 'H2 + ' x 30 + '-> x'": 'solve ' + 'H2 + '.repeat(30) + '-> x',
  "'solve ' + 'H2 + ' to 2,000 chars": ('solve ' + 'H2 + '.repeat(400)).slice(0, 2000),
  // ASK_RE's "????" branch (pushesOnHomework, askNote): 1.6 s on origin/main.
  "'?' x 1,997 + ' =a'": '?'.repeat(1997) + ' =a',
};

const ms = (fn) => {
  const start = performance.now();
  fn();
  return performance.now() - start;
};

describe('homework guard: no catastrophic backtracking', () => {
  const BUDGET_MS = 50;
  const subjects = {
    quadraticProblems: (text) => g.quadraticProblems(thread(text)),
    systemProblems: (text) => g.systemProblems(thread(text)),
    quadraticEquations: (text) => g.quadraticEquations(text),
    linearSystem: (text) => g.linearSystem(text),
    'holdBack.shouldHoldBack': (text) => holdBack.shouldHoldBack(thread(text)),
    looksLikeProblemWork: (text) => g.looksLikeProblemWork(thread(text)),
    homeworkMoment: (text) => g.homeworkMoment(thread(text)),
    wordProblemNumbers: (text) => g.wordProblemNumbers(thread(text)),
    pushesOnHomework: (text) => g.pushesOnHomework(text),
  };
  for (const [name, fn] of Object.entries(subjects)) {
    for (const [label, text] of Object.entries(SLOW_INPUTS)) {
      test(`${name} on ${label} finishes in < ${BUDGET_MS} ms`, () => {
        fn(text); // warm-up: compile the regexes once
        const took = ms(() => fn(text));
        assert.ok(took < BUDGET_MS, `${name} took ${took.toFixed(1)} ms on ${label}`);
      });
    }
  }

  test('the 29 KB request (14 turns of 1,999 spaces + ".", then "hi") stays fast', () => {
    const messages = [];
    for (let i = 0; i < 14; i++) messages.push(user(' '.repeat(1999) + '.'), { role: 'assistant', content: 'ok' });
    messages.push(user('hi'));
    const took = ms(() => {
      g.quadraticProblems(messages);
      g.systemProblems(messages);
      holdBack.shouldHoldBack(messages);
    });
    assert.ok(took < 50, `took ${took.toFixed(1)} ms`);
  });

  // Any detector added later is held to the same inputs: every exported
  // function, called on one turn's text and on the 15-turn thread.
  test('every homeworkGuard export, on every slow input, in < 500 ms total', () => {
    const fns = Object.entries(g).filter(([, f]) => typeof f === 'function');
    assert.ok(fns.length > 30, 'the export list is read');
    const run = () => {
      for (const text of Object.values(SLOW_INPUTS)) {
        const messages = thread(text);
        for (const [, f] of fns) {
          for (const args of [[text], [messages], [text, []], [text, messages]]) {
            try { f(...args); } catch { /* a wrong-shaped argument; only time is measured */ }
          }
        }
        holdBack.shouldHoldBack(messages);
      }
    };
    const took = ms(run);
    assert.ok(took < 500, `took ${took.toFixed(1)} ms`);
  });
});

describe('homework guard: same answers as before the ReDoS fix', () => {
  // [input, origin/main's quadraticEquations(input)]
  const QUADRATICS = [
    ['x^2 - 5x + 6 = 0', [{ text: 'x^2 - 5x + 6 = 0', variable: 'x', roots: [3, 2] }]],
    ['x^2-5x+6=0', [{ text: 'x^2-5x+6=0', variable: 'x', roots: [3, 2] }]],
    ['x ^ 2 - 5 x + 6 = 0', [{ text: 'x ^ 2 - 5 x + 6 = 0', variable: 'x', roots: [3, 2] }]],
    ['3x^2 = 27', [{ text: '3x^2 = 27', variable: 'x', roots: [3, -3] }]],
    ['x² − 7x + 12 = 0', [{ text: 'x^2 - 7x + 12 = 0', variable: 'x', roots: [4, 3] }]],
    ['2x^2 + 3x - 2 = 0', []],
    ['Solve x^2 + 5x + 6 = 0 please', [{ text: 'x^2 + 5x + 6 = 0', variable: 'x', roots: [-2, -3] }]],
    // Whitespace runs are squeezed for the regex; the text is still quoted as written.
    ['x^2  -  5x\t+ 6 =\n0', [{ text: 'x^2  -  5x\t+ 6 =\n0', variable: 'x', roots: [3, 2] }]],
    ['x^2 = 4x - 3', [{ text: 'x^2 = 4', variable: 'x', roots: [2, -2] }]],
    ['-x^2 + 9 = 0', [{ text: '-x^2 + 9 = 0', variable: 'x', roots: [-3, 3] }]],
    ['x^2 - 5x + 6 = 0 and x^2 - 7x + 12 = 0', [
      { text: 'x^2 - 5x + 6 = 0', variable: 'x', roots: [3, 2] },
      { text: 'x^2 - 7x + 12 = 0', variable: 'x', roots: [4, 3] },
    ]],
    ['x^2 + 1 = 0', []],
    ['x^2 + 2x = 3 + 0x', [{ text: 'x^2 + 2x = 3 + 0x', variable: 'x', roots: [1, -3] }]],
    ['y^2 - 9 = 0', [{ text: 'y^2 - 9 = 0', variable: 'y', roots: [3, -3] }]],
    ['**x^2 - 4 = 0**', [{ text: 'x^2 - 4 = 0', variable: 'x', roots: [2, -2] }]],
    ['x^3 - 1 = 0', []],
  ];
  for (const [input, expected] of QUADRATICS) {
    test(`quadraticEquations(${JSON.stringify(input)})`, () => {
      assert.deepStrictEqual(g.quadraticEquations(input), expected);
    });
  }

  // [input, origin/main's linearSystem(input)]
  const SYSTEMS = [
    ['2x + 3y = 12 and x - y = 1', { vars: ['x', 'y'], values: { x: 3, y: 2 } }],
    ['x + y = 10\nx - y = 4', { vars: ['x', 'y'], values: { x: 7, y: 3 } }],
    ['2x+3y=12, x-y=1', { vars: ['x', 'y'], values: { x: 3, y: 2 } }],
    ['x + y = 10 and x - y = 4 and x + 2y = 13', { vars: ['x', 'y'], values: { x: 7, y: 3 } }],
    ['3a - 2b = 4 and a + b = 3', { vars: ['a', 'b'], values: { a: 2, b: 1 } }],
    ['x + y = 10 and 2x + 2y = 20', null],
    ['x  +  y =   10 and x\t-\ty = 4', { vars: ['x', 'y'], values: { x: 7, y: 3 } }],
    ['x + y = 1.5 and x - y = 0.5', { vars: ['x', 'y'], values: { x: 1, y: 0.5 } }],
    ['2 x + 3 y = 12 and x - y = 1', { vars: ['x', 'y'], values: { x: 3, y: 2 } }],
    ['x + y = 10', null],
  ];
  for (const [input, expected] of SYSTEMS) {
    test(`linearSystem(${JSON.stringify(input)})`, () => {
      assert.deepStrictEqual(g.linearSystem(input), expected);
    });
  }

  test('quadraticProblems and systemProblems on whole threads', () => {
    const run = (...turns) => {
      const messages = turns.map(user);
      return [g.quadraticProblems(messages), g.systemProblems(messages)];
    };
    assert.deepStrictEqual(run('x^2 - 5x + 6 = 0'), [[{ text: 'x^2 - 5x + 6 = 0', variable: 'x', roots: [3, 2] }], []]);
    assert.deepStrictEqual(run('x^2 - 5x + 6 = 0', 'x = 2'), [[], []]);
    assert.deepStrictEqual(run('help me solve 2x + 3y = 12 and x - y = 1'), [[], [{ vars: ['x', 'y'], values: { x: 3, y: 2 } }]]);
    assert.deepStrictEqual(run('2x + 3y = 12 and x - y = 1', 'I got x = 3'), [[], []]);
  });

  // [thread, origin/main's homeworkMoment(thread)]: the atom-count note reads
  // parseReaction's captures.
  const HEAD = '## ATOM COUNT (worked out by the server for this reply only; never mention it)';
  const REACTIONS = [
    [['balance H2 + O2 -> H2O'], `${HEAD}\nAs their reaction stands (H2 + O2 → H2O): H 2 and 2 (match), O 2 and 1 (differ). Ask only about an element whose counts differ, never one that matches, and never give the coefficients.`],
    [['balance C3H8 + O2 → CO2 + H2O', 'is it 5 O2?'], `${HEAD}\nWith 5 O2, their reaction doesn't balance yet: C 3 and 1 (differ), H 8 and 2 (differ), O 10 and 3 (differ). Start with "Check it:" and that count; don't give the right coefficients.`],
    [['Balance 2H2 + O2 => 2H2O'], `${HEAD}\nWith 2 H2O, their reaction balances: H 4 and 4 (match), O 2 and 2 (match). Their proposal is right: your first word is "Yes", then show that count. Never doubt it, and never ask them to work it out again.`],
    [['balance Ca(OH)2 + HCl -> CaCl2 + H2O'], `${HEAD}\nAs their reaction stands (Ca(OH)2 + HCl → CaCl2 + H2O): Ca 1 and 1 (match), O 2 and 1 (differ), H 3 and 2 (differ), Cl 1 and 2 (differ). Ask only about an element whose counts differ, never one that matches, and never give the coefficients.`],
    [['balance  Fe  +  O2  ->  Fe2O3'], `${HEAD}\nAs their reaction stands (Fe  +  O2 → Fe2O3): Fe 1 and 2 (differ), O 2 and 3 (differ). Ask only about an element whose counts differ, never one that matches, and never give the coefficients.`],
  ];
  for (const [turns, expected] of REACTIONS) {
    test(`homeworkMoment(${JSON.stringify(turns)})`, () => {
      assert.equal(g.homeworkMoment(turns.map(user)), expected);
    });
  }

  test('looksLikeProblemWork reads reactions as before', () => {
    const one = (s) => g.looksLikeProblemWork([user(s)]);
    assert.equal(one('H2 + O2 -> H2O'), true);
    assert.equal(one('Fe + O2 → Fe2O3'), true);
    assert.equal(one('x + 2 -> y'), false);
    assert.equal(one('2H2 + O2'), false);
  });

  test('pushesOnHomework reads a bare "????" as before', () => {
    assert.equal(g.pushesOnHomework('????'), true);
    assert.equal(g.pushesOnHomework('  ?? !'), true);
    assert.equal(g.pushesOnHomework('?? a'), false);
    assert.equal(g.pushesOnHomework('!!!'), false);
    assert.equal(g.pushesOnHomework(''), false);
  });

  test('findQuadraticLeak still finds a shared-root example', () => {
    const problems = g.quadraticProblems([user('x^2 - 5x + 6 = 0')]);
    assert.deepStrictEqual(g.findQuadraticLeak('Try x^2 - 7x + 12 = 0 first.', problems), {
      name: 'quadratic example', match: 'x^2 - 7x + 12 = 0', value: '3',
    });
    assert.equal(g.findQuadraticLeak('What two numbers multiply to 6?', problems), null);
  });
});
