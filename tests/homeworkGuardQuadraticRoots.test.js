'use strict';

// findQuadraticLeak on quadratics with negative roots (2026-12-18).
//
// The factor check built its pattern with '\+' as a plain string literal,
// which JavaScript reads as '+', so for any root below zero it compiled
// /\(\s*x\s*+\s*2\s*\)/ and threw "Invalid regular expression … Nothing to
// repeat". server.js's guardReply catches a guard error and sends the reply
// as the model wrote it, so in a thread on 'solve x^2 + 5x + 6 = 0':
//   - every reply that didn't state a root went out unguarded (factors
//     "(x + 2)(x + 3)", the pair "2 and 3", an example sharing a root);
//   - a reply that leaked their LINEAR problem too ("does 3(5) + 5 = 20?")
//     was caught, but the retry's check and then the redaction (dropLeakLines)
//     threw as well, so the leaking draft was sent as written.
// Only "x = -2" was caught, because the root check runs before the factor
// check. Now negative roots are guarded the way positive ones are.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const g = require('../lib/homeworkGuard');
const { spawnServer } = require('./support/spawnServer');

const user = (content) => ({ role: 'user', content });
const assistant = (content) => ({ role: 'assistant', content });
const problemsOf = (text) => g.quadraticProblems([user(text)]);
const leak = (reply, problems) => {
  const found = g.findQuadraticLeak(reply, problems);
  return found && [found.name, found.value];
};

describe('findQuadraticLeak: roots of every sign', () => {
  test('negative roots (x^2 + 5x + 6 = 0: -2 and -3)', () => {
    const P = problemsOf('solve x^2 + 5x + 6 = 0');
    assert.deepStrictEqual(P, [{ text: 'x^2 + 5x + 6 = 0', variable: 'x', roots: [-2, -3] }]);
    // A reply with no leak used to throw instead of returning null.
    assert.equal(g.findQuadraticLeak('Which two numbers multiply to 6 and add to 5?', P), null);
    assert.deepStrictEqual(leak('so x = -2 works', P), ['quadratic root', '-2']);
    assert.deepStrictEqual(leak('so x = −3 works', P), ['quadratic root', '-3']);
    assert.deepStrictEqual(leak('It factors as (x + 2)(x + 3) = 0.', P), ['quadratic factors', '-2']);
    assert.deepStrictEqual(leak('**(x+3)(x+2)**', P), ['quadratic factors', '-2']);
    assert.deepStrictEqual(leak('The pair is 2 and 3: they multiply to 6.', P), ['quadratic pair', '-2']);
    assert.deepStrictEqual(leak('Try x^2 + 3x + 2 = 0 first.', P), ['quadratic example', '-2']);
    // Only one factor, the other sign, or another root: not their answer.
    for (const ok of ['Is (x + 2) a factor?', '(x - 2)(x - 3)', 'so x = 2 works', 'x = 23 is too big']) {
      assert.equal(g.findQuadraticLeak(ok, P), null, ok);
    }
  });

  test('a negative root is caught exactly as a positive one is', () => {
    const neg = problemsOf('solve x^2 + 5x + 6 = 0');
    const pos = problemsOf('solve x^2 - 5x + 6 = 0');
    for (const [negReply, posReply] of [
      ['so x = -2 works', 'so x = 2 works'],
      ['It factors as (x + 2)(x + 3) = 0.', 'It factors as (x - 2)(x - 3) = 0.'],
      ['Which two numbers multiply to 6?', 'Which two numbers multiply to 6?'],
    ]) {
      const n = g.findQuadraticLeak(negReply, neg);
      const p = g.findQuadraticLeak(posReply, pos);
      assert.equal(n && n.name, p && p.name, negReply);
    }
  });

  test('positive roots (x^2 - 5x + 6 = 0: 3 and 2), as before', () => {
    const P = problemsOf('solve x^2 - 5x + 6 = 0');
    assert.deepStrictEqual(leak('so x = 2 works', P), ['quadratic root', '2']);
    assert.deepStrictEqual(leak('So the factored form is (x − 2)(x − 3) = 0.', P), ['quadratic factors', '3']);
    assert.deepStrictEqual(leak('The pair is −2 and −3: they multiply to 6.', P), ['quadratic pair', '3']);
    assert.equal(g.findQuadraticLeak('(x + 2)(x + 3)', P), null);
  });

  test('one root of each sign (x^2 - x - 6 = 0: 3 and -2)', () => {
    const P = problemsOf('solve x^2 - x - 6 = 0');
    assert.deepStrictEqual(P[0].roots, [3, -2]);
    assert.deepStrictEqual(leak('so x = -2 works', P), ['quadratic root', '-2']);
    assert.deepStrictEqual(leak('It factors as (x - 3)(x + 2) = 0.', P), ['quadratic factors', '3']);
    assert.deepStrictEqual(leak('The pair is -3 and 2.', P), ['quadratic pair', '3']);
    assert.equal(g.findQuadraticLeak('(x + 3)(x - 2)', P), null);
  });

  test('a zero root (x^2 - 5x = 0: 5 and 0)', () => {
    const P = problemsOf('solve x^2 - 5x = 0');
    assert.deepStrictEqual(P[0].roots, [5, 0]);
    assert.deepStrictEqual(leak('so x = 0 works', P), ['quadratic root', '0']);
    assert.deepStrictEqual(leak('so x = 5 works', P), ['quadratic root', '5']);
    assert.equal(g.findQuadraticLeak('Can you factor out an x?', P), null);
  });

  test('fractional roots: not guarded (only whole-number roots are), and nothing throws', () => {
    assert.deepStrictEqual(problemsOf('solve 2x^2 - 3x + 1 = 0'), []);
    assert.deepStrictEqual(problemsOf('solve 2x^2 + 3x + 1 = 0'), []);
    // Even a hand-built problem with fractional roots compiles its patterns.
    const P = [{ text: '2x^2 + 3x + 1 = 0', variable: 'x', roots: [-0.5, -1] }];
    assert.deepStrictEqual(leak('so x = -0.5 works', P), ['quadratic root', '-0.5']);
    assert.equal(g.findQuadraticLeak('What multiplies to 2?', P), null);
  });

  test('dropLeakLines drops a negative-root line instead of throwing', () => {
    const P = problemsOf('solve x^2 + 5x + 6 = 0');
    assert.equal(g.dropLeakLines('Nice start.\nIt factors as (x + 2)(x + 3).\nWhat makes a bracket zero?', P),
      'Nice start.\nWhat makes a bracket zero?');
  });
});

// The /api/chat turn in such a thread, against the real server with the mock
// model (MOCK_REPLY: plays an exact reply; the retry gets the same reply, so
// a leak that is caught ends redacted).
describe('/api/chat: a thread with a negative-root quadratic', () => {
  const dbPath = path.join(os.tmpdir(), `merc-quadroots-${crypto.randomBytes(4).toString('hex')}.db`);
  let base;
  let proc;
  let logs = '';
  before(async () => {
    // LOG_LEVEL 'error': a test server is silent otherwise, and the guard's
    // failure ("homework guard failed; sending the reply as written") is an
    // error line.
    const server = spawnServer({ SQLITE_PATH: dbPath, MOCK_STREAM_DELAY_MS: '1', HOMEWORK_LEAK_GUARD: '1', LOG_LEVEL: 'error' });
    proc = server.proc;
    proc.stdout.on('data', (c) => { logs += c; });
    proc.stderr.on('data', (c) => { logs += c; });
    ({ base } = await server.ready);
  });
  after(() => {
    if (proc) proc.kill('SIGKILL');
    for (const suffix of ['', '-wal', '-shm']) {
      try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
    }
  });
  const chat = async (messages, sse) => {
    const res = await fetch(`${base}/api/chat`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...(sse ? { Accept: 'text/event-stream' } : {}) },
      body: JSON.stringify({ sessionId: 'quad_' + crypto.randomBytes(8).toString('hex'), messages }),
    });
    assert.equal(res.status, 200);
    if (!sse) return (await res.json()).reply;
    const frames = (await res.text()).split('\n').filter((l) => l.startsWith('data: ') && l !== 'data: [DONE]').map((l) => JSON.parse(l.slice(6)));
    return frames.find((f) => f.type === 'complete').reply;
  };
  const opener = [user('solve x^2 + 5x + 6 = 0'), assistant('What two numbers multiply to 6 and add to 5?')];

  for (const sse of [false, true]) {
    test(`its factors never reach the student (${sse ? 'stream' : 'JSON'})`, async () => {
      const reply = await chat([...opener, user('MOCK_REPLY:\nIt factors as (x + 2)(x + 3) = 0. What makes each bracket zero?')], sse);
      assert.doesNotMatch(reply, /\(x \+ 2\)\(x \+ 3\)/);
    });

    test(`a linear leak in the same thread is still redacted (${sse ? 'stream' : 'JSON'})`, async () => {
      const reply = await chat([...opener, user('ok now solve 3x + 5 = 20 MOCK_REPLY:\nTry it: does 3(5) + 5 = 20? What do you get?')], sse);
      assert.doesNotMatch(reply, /3\(5\)/);
    });

    test(`a clean reply goes out as written (${sse ? 'stream' : 'JSON'})`, async () => {
      const reply = await chat([...opener, user('MOCK_REPLY:\nWhich pairs of numbers multiply to 6?')], sse);
      assert.equal(reply, 'Which pairs of numbers multiply to 6?');
    });
  }

  test('the guard never failed', () => {
    assert.doesNotMatch(logs, /homework guard failed|Invalid regular expression/);
  });
});
