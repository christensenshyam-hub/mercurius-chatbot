'use strict';

// POST /api/practice/items at the real helper model's pace (2026-12-20 bug:
// with the real API, "Choose a topic" and Quick review sets failed with
// "The server hit an error"). The usage ledger showed a five-item set takes
// ~15 s and ~1,450 output tokens; its repair call was then aborted after
// ~5 s because ONE 20 s AbortSignal covered both calls (and the whole set
// was dropped with a 504), and a five-item Quick review plan hit the full
// 20 s with nothing back. The mock model answers at once, so no test caught
// it.
//
// Here the model's latency is simulated on a fake clock: the route is called
// in-process (no HTTP), setTimeout and Date are mocked, and AbortSignal.timeout
// (whose Node timer the mock can't reach) is rebuilt on the mocked setTimeout,
// so the route's deadlines and the model's streamed replies run on the same
// clock. These pin the route's handling of a slow model; they are NOT
// evidence of the real model's pace (see PROGRESS.md). Synthetic data only.

const { describe, test, before } = require('node:test');
const { EventEmitter } = require('node:events');
const assert = require('node:assert/strict');

const schemas = require('../lib/schemas');
const token = require('../lib/coach/token');
const memory = require('../lib/practice/memory');
const routes = require('../lib/practice/routes');
const { crisisSignal } = require('../lib/crisisSignal');

const SID = 'dead_0123456789abcdef0123';
const BIO = { version: 1, subject: 'Biology', topic: 'Cells', skill: 'Cell organelles', objective: 'Match an organelle to its job in the cell.' };
const MATH = { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply two whole numbers.' };

// Six items with different contexts (the server drops a near copy of another
// item in the same response), all valid; `bad` fails validation.
const num = (question, value, unit) => ({
  responseType: 'numeric', question, answer: { value, unit }, explanation: `Multiply the two counts: ${value} ${unit}.`,
});
const ITEMS = [
  num('A theater has 4 rows with 9 seats in each row. How many seats are there?', 36, 'seats'),
  num('A baker packs 5 cartons with 12 eggs in each carton. How many eggs is that?', 60, 'eggs'),
  num('A reader finishes 15 pages every day for 6 days. How many pages is that?', 90, 'pages'),
  num('An album has 7 sheets of 8 stamps each. How many stamps does it hold?', 56, 'stamps'),
  num('A garden has 3 beds with 11 tulips planted in each bed. How many tulips are planted?', 33, 'tulips'),
  num('A ferry makes 6 trips carrying 14 riders on each trip. How many riders is that?', 84, 'riders'),
];
const bad = { ...num('A shelf holds 9 rows of 7 jars. How many jars are on the shelf?', 63, 'jars'), explanation: 'Multiply the two counts: 61 jars.' };
const bad2 = { ...num('A choir stands in 5 lines of 10 singers. How many singers are there?', 50, 'singers'), answer: { value: '50', unit: 'singers' } };

// The measured pace: ~0.9 s to start, then ~9.3 ms an output token.
const paceMs = (tokens) => Math.round(900 + 9.3 * tokens);

before(() => { token.setKey('practice-deadline-test-secret-0123456789'); });

/**
 * The route on a fake clock. `script`: one step per model call, in order:
 *   { ms, text }        streams `text` evenly from 0.9 s (first token) to `ms`,
 *                       then ends (stop_reason `stopReason`, default end_turn);
 *   { ms: Infinity }    never sends anything;
 *   { ms, error }       fails with `error` after `ms`.
 * Every stream honours its deadline signal and abort() the way the SDK's
 * MessageStream does ('abort' then 'end', the text so far already sent).
 */
function harness(t, script) {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 0 });
  t.mock.method(AbortSignal, 'timeout', (ms) => {
    const c = new AbortController();
    setTimeout(() => c.abort(new DOMException('The operation was aborted due to timeout', 'TimeoutError')), ms);
    return c.signal;
  });
  memory._resetForTest();
  const calls = [];
  const warnings = [];
  const infos = [];
  const errors = [];
  const metric = [];
  const steps = [...script];
  let handler = null;
  const app = { post: (path, ...chain) => { if (path === '/api/practice/items') handler = chain[chain.length - 1]; } };
  routes.mount(app, {
    schemas,
    validate: () => (req, res, next) => next(),
    chatLimiter: (req, res, next) => next(),
    asyncRoute: (fn) => fn,
    coachOn: () => true,
    refuseIfRateLimited: async () => false,
    refuseUnseenSession: async () => false,
    readQuotasBack: async () => {},
    gate: () => false,
    quotaErrorHandled: () => false,
    sendCrisisResult: (res) => res.status(503).json({ error: 'crisis' }),
    claudeCall: {
      isUpstreamError: (err) => Boolean(err && err.upstream),
      streamMessage: (o) => {
        const call = { at: Date.now(), followUp: o.followUp, maxTokens: o.params.max_tokens, content: o.params.messages[0].content, endedAt: null, aborted: false, sent: '' };
        calls.push(call);
        const s = new EventEmitter();
        const timers = [];
        let over = false;
        const end = () => { if (!over) { over = true; call.endedAt = Date.now(); timers.forEach(clearTimeout); s.emit('end'); } };
        s.abort = () => {
          if (over) return;
          call.aborted = true;
          s.emit('abort', new Error('Request was aborted.'));
          end();
        };
        s.releaseLedger = () => {};
        o.signal.addEventListener('abort', s.abort, { once: true });
        const step = steps.shift();
        const at = (ms, fn) => timers.push(setTimeout(() => { if (!over) fn(); }, ms));
        if (!step) { at(0, () => { s.emit('error', new Error('no scripted reply')); end(); }); return s; }
        if (step.error) { at(step.ms, () => { s.emit('error', step.error); end(); }); return s; }
        if (step.ms === Infinity) return s;
        const text = typeof step.text === 'string' ? step.text : JSON.stringify(step.text);
        const first = Math.min(900, step.ms);
        const pieces = 40;
        for (let i = 1; i <= pieces; i += 1) {
          const from = Math.floor((text.length * (i - 1)) / pieces);
          const to = Math.floor((text.length * i) / pieces);
          at(Math.round(first + ((step.ms - first) * (i - 1)) / (pieces - 1)), () => { call.sent += text.slice(from, to); s.emit('text', text.slice(from, to)); });
        }
        at(step.ms, () => { s.emit('message', { stop_reason: step.stopReason || 'end_turn' }); end(); });
        return s;
      },
    },
    helperSystem: (s) => s,
    helperModel: 'mock-helper',
    firstTextOf: (r) => r.text,
    isCrisisReply: () => false,
    crisisSignal,
    logger: { forRequest: () => ({ error(o, m) { errors.push([o, m]); }, warn(o, m) { warnings.push([o, m]); }, info(o, m) { infos.push([o, m]); } }) },
    metrics: { practiceTotal: { inc(l) { metric.push(l.status); } } },
    db: { sessionExists: async () => true },
  });

  /**
   * POST a body; runs the fake clock until the route is done (≤ 120 s).
   * `leaveAt`: the student leaves (the response closes) at that time.
   */
  async function post(body, { leaveAt = null } = {}) {
    const res = new EventEmitter();
    Object.assign(res, {
      statusCode: 200,
      body: undefined,
      at: null,
      writableFinished: false,
      destroyed: false,
      status(code) { this.statusCode = code; return this; },
      json(b) { this.body = b; this.at = Date.now(); this.writableFinished = true; return this; },
    });
    const req = { validated: schemas.PracticeItemsRequest.parse({ sessionId: SID, ...body }), ip: '127.0.0.1', traceId: 'deadline-test', socket: { destroyed: false } };
    let finished = false;
    if (leaveAt !== null) setTimeout(() => { res.destroyed = true; res.emit('close'); }, leaveAt);
    const run = Promise.resolve(handler(req, res)).finally(() => { finished = true; });
    for (let ms = 0; !finished && ms <= 120_000; ms += 100) {
      for (let i = 0; i < 5; i += 1) await new Promise((r) => setImmediate(r));
      if (!finished) t.mock.timers.tick(100);
    }
    await run;
    res.doneAt = Date.now();
    return res;
  }
  return { post, calls, warnings, infos, errors, metric };
}

describe('the deadlines, from the measured pace', () => {
  const T = routes.ITEMS_TIMING;

  test('each call: never under 20 s, 27 s for a five-item reply', () => {
    assert.deepEqual([1, 2, 3, 4, 5].map((n) => T.itemsCallMs(T.itemsMaxTokens(n))), [20_000, 20_000, 20_000, 24_000, 27_000]);
  });

  test('a measured five-item reply (~1,500 tokens) fits with 10 s to spare; a max_tokens reply fits with ~3.8 s (past that, the stream keeps its finished items)', () => {
    const five = T.itemsCallMs(T.itemsMaxTokens(5));
    assert.ok(five - paceMs(1507) >= 10_000, `${five} vs ${paceMs(1507)}`);
    assert.ok(paceMs(T.itemsMaxTokens(5)) < five, `${paceMs(T.itemsMaxTokens(5))} vs ${five}`);
  });

  test('the whole request stays under the app\'s 55 s, and the worst first call leaves the repair ≥ 18 s', () => {
    assert.ok(T.ITEMS_TOTAL_MS < 55_000);
    assert.ok(T.ITEMS_TOTAL_MS - T.ITEMS_CALL_MAX_MS >= 18_000);
    assert.ok(T.ITEMS_TOTAL_MS - T.ITEMS_CALL_MAX_MS >= paceMs(T.itemsMaxTokens(2)), 'a two-item repair at the measured pace');
  });
});

describe('POST /api/practice/items at the real model\'s pace', () => {
  test('"Choose a topic", 5 questions: a 15 s first call with two invalid items, then a 6.7 s repair → all five', async (t) => {
    // As in the ledger: the first call took 14.9 s (1,507 tokens); its repair
    // was aborted 5.1 s later, at the shared 20 s.
    const h = harness(t, [
      { ms: paceMs(1507), text: { items: [ITEMS[0], bad, ITEMS[1], bad2, ITEMS[2]] } },
      { ms: paceMs(620), text: { items: [ITEMS[3], ITEMS[4]] } },
    ]);
    const res = await h.post({ skill: BIO, count: 5, basis: 'topic' });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [5, false, true]);
    assert.equal(h.calls.length, 2);
    assert.deepEqual(h.calls.map((c) => [c.followUp, c.aborted]), [[false, false], [true, false]]);
    assert.match(h.calls[1].content, /^Write 2 items\./);
    assert.ok(res.at >= paceMs(1507) + paceMs(620), `answered at ${res.at} ms`);
    const logged = h.infos.filter(([, m]) => m === 'practice items call').map(([o]) => [o.followUp, o.timedOut, o.stopReason]);
    assert.deepEqual(logged, [[false, false, 'end_turn'], [true, false, 'end_turn']], 'each call is logged with its stop reason');
  });

  test('Quick review, a five-item plan that writes for 23 s (max_tokens at the measured pace) → served', async (t) => {
    const tagged = ITEMS.slice(0, 5).map((it, i) => ({ ...it, skill: i < 3 ? 1 : 2 }));
    const h = harness(t, [{ ms: paceMs(2400), text: { items: tagged } }]);
    const res = await h.post({ plan: [{ skill: BIO, count: 3 }, { skill: MATH, count: 2 }], basis: 'saved' });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [5, false, false]);
    assert.deepEqual(res.body.plan, [{ requested: 3, returned: 3 }, { requested: 2, returned: 2 }]);
    assert.equal(h.calls.length, 1);
    assert.equal(h.calls[0].aborted, false);
  });

  test('Quick review, a plan slower than its deadline: the items finished by 27 s are kept, the repair writes the rest', async (t) => {
    // A reply at well under half the measured pace (45 s for five items):
    // non-streaming, the 27 s abort kept nothing; streamed, it keeps the
    // complete items and the repair asks only for the others.
    const tagged = ITEMS.slice(0, 5).map((it, i) => ({ ...it, skill: i < 3 ? 1 : 2 }));
    const h = harness(t, [
      { ms: 45_000, text: { items: tagged } },
      { ms: paceMs(1100), text: { items: [{ ...ITEMS[5], skill: 1 }, { ...ITEMS[3], skill: 2 }, { ...ITEMS[4], skill: 2 }] } },
    ]);
    const res = await h.post({ plan: [{ skill: BIO, count: 3 }, { skill: MATH, count: 2 }], basis: 'saved' });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.equal(h.calls[0].aborted, true, 'the first call was stopped at its deadline');
    assert.equal(h.calls[0].endedAt - h.calls[0].at, routes.ITEMS_TIMING.ITEMS_CALL_MAX_MS);
    assert.ok(h.calls[0].sent.length > 0, 'it had streamed part of the reply');
    const kept = 5 - Number(/^Write (\d) items? across/.exec(h.calls[1].content)[1]);
    assert.ok(kept >= 1 && kept <= 4, `kept ${kept}`);
    assert.match(h.calls[1].content, /could not be used \([^)]*cut off/);
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [5, false, true]);
    assert.ok(res.at <= routes.ITEMS_TIMING.ITEMS_TOTAL_MS, `answered at ${res.at} ms`);
  });

  test('a repair that never answers: the first call\'s four items are served (short), within the total budget', async (t) => {
    const h = harness(t, [
      { ms: paceMs(1500), text: { items: [ITEMS[0], bad, ITEMS[1], ITEMS[2], ITEMS[3]] } },
      { ms: Infinity },
    ]);
    const res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [4, true, true]);
    assert.equal(h.calls[1].aborted, true, 'the repair was cut off by its own deadline');
    assert.equal(h.calls[1].endedAt - h.calls[1].at, routes.ITEMS_TIMING.itemsCallMs(routes.ITEMS_TIMING.itemsMaxTokens(1)));
    assert.ok(res.at <= routes.ITEMS_TIMING.ITEMS_TOTAL_MS, `answered at ${res.at} ms`);
  });

  test('a first call that never answers: 504 with the "took too long" copy at its own deadline, no repair', async (t) => {
    const h = harness(t, [{ ms: Infinity }]);
    const res = await h.post({ skill: BIO, count: 5, basis: 'topic' });
    assert.equal(res.statusCode, 504);
    assert.deepEqual(res.body, { error: 'timeout', message: 'That took too long. Try again.' });
    assert.equal(h.calls.length, 1);
    assert.equal(res.at, 27_000);
    assert.deepEqual(h.metric, ['timeout']);
  });

  test('a five-item reply cut off by max_tokens keeps its complete items; the repair asks only for the rest', async (t) => {
    const full = JSON.stringify({ items: ITEMS.slice(0, 5) });
    const cut = full.slice(0, full.indexOf(ITEMS[4].question) - 30); // inside the fifth item
    const h = harness(t, [
      { ms: paceMs(2400), text: cut, stopReason: 'max_tokens' },
      { ms: paceMs(390), text: { items: [ITEMS[5]] } },
    ]);
    const res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [5, false, true]);
    assert.match(h.calls[1].content, /^Write 1 item\./);
    assert.match(h.calls[1].content, /cut off/);
  });
});

describe('POST /api/practice/items: the student leaves, the repair fails', () => {
  test('the student leaves during the first call: it is stopped at once, no repair, nothing sent', async (t) => {
    const h = harness(t, [{ ms: paceMs(1500), text: { items: ITEMS.slice(0, 5) } }]);
    const res = await h.post({ skill: MATH, count: 5 }, { leaveAt: 6_000 });
    assert.equal(res.body, undefined);
    assert.equal(h.calls.length, 1);
    assert.equal(h.calls[0].aborted, true);
    assert.equal(h.calls[0].endedAt, 6_000);
    assert.ok(res.doneAt <= 6_200, `route done at ${res.doneAt} ms`);
    assert.deepEqual(h.metric, ['client_gone']);
    assert.deepEqual(h.errors, []);
  });

  test('the student leaves during the repair: it is stopped at once and the short set is not served', async (t) => {
    const leaveAt = 16_000; // the first call ended at 14.85 s
    const h = harness(t, [
      { ms: paceMs(1500), text: { items: [ITEMS[0], bad, ITEMS[1], ITEMS[2], ITEMS[3]] } },
      { ms: paceMs(400), text: { items: [ITEMS[4]] } },
    ]);
    const res = await h.post({ skill: MATH, count: 5 }, { leaveAt });
    assert.equal(res.body, undefined);
    assert.equal(h.calls.length, 2);
    assert.deepEqual([h.calls[1].aborted, h.calls[1].endedAt], [true, leaveAt]);
    assert.deepEqual(h.metric, ['client_gone']);
    assert.deepEqual(h.warnings, []);
  });

  test('a repair refused by the API (or a quota): the first call\'s items are served short, the error class logged', async (t) => {
    const upstream = Object.assign(new Error('Overloaded'), { upstream: true, status: 529 });
    const h = harness(t, [
      { ms: paceMs(1500), text: { items: [ITEMS[0], bad, ITEMS[1], ITEMS[2], ITEMS[3]] } },
      { ms: 800, error: upstream },
    ]);
    const res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short], [4, true]);
    assert.deepEqual(h.warnings.map(([o, m]) => [o.errClass, m]), [['Error', 'practice items repair failed; serving a short set']]);
  });

  test('a bug in the repair path (a TypeError) is not hidden as a short set: 502 and the error metric', async (t) => {
    const h = harness(t, [
      { ms: paceMs(1500), text: { items: [ITEMS[0], bad, ITEMS[1], ITEMS[2], ITEMS[3]] } },
      { ms: 800, error: new TypeError('cannot read properties of undefined') },
    ]);
    const res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 502);
    assert.deepEqual(h.metric, ['error']);
    assert.deepEqual(h.errors.map(([o]) => o.errClass), ['TypeError']);
    assert.deepEqual(h.warnings, []);
  });
});
