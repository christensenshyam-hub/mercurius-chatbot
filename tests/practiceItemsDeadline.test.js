'use strict';

// POST /api/practice/items when the model is slow, fails or never answers.
//
// History (2026-12-20): one call wrote a whole set, and one 20 s deadline
// covered it and its repair, so a set with one bad question was thrown away
// with a 504. Since 2026-12-22 every question has a call of its own, all
// started together, with 30 s for both of its tries (lib/callConfig); the
// request as a whole has ITEMS_TOTAL_MS.
//
// The route is called in-process (no HTTP) on a fake clock (setTimeout and
// Date), with the real lib/structured and a stand-in for the stream it reads
// from lib/claudeCall. These pin how the route handles a slow model; they are
// NOT evidence of the real model's pace. Invented data only.

const { describe, test, before } = require('node:test');
const { EventEmitter } = require('node:events');
const assert = require('node:assert/strict');

const claudeCall = require('../lib/claudeCall');
const schemas = require('../lib/schemas');
const token = require('../lib/coach/token');
const memory = require('../lib/practice/memory');
const routes = require('../lib/practice/routes');
const { callConfig, RETRY_MARK } = require('../lib/callConfig');
const { crisisSignal, isCrisisReply } = require('../lib/crisisSignal');
const { itemFields } = require('./support/scriptedItems');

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

// One practice question on the live API took 2.0 to 6.3 s (CONTRACT-PASS1.md
// section 7).
const SLOW = 6_300;
const QUESTION_MS = callConfig('practice_item').timeouts.totalMs;

before(() => { token.setKey('practice-deadline-test-secret-0123456789'); });

/**
 * The route on a fake clock. `script`: one step per model call, in the order
 * they are made (the questions' first tries first):
 *   { ms, item }        answers with `item` after `ms`; `stop` is the
 *                       stop_reason (default end_turn);
 *   { ms: Infinity }    never sends anything;
 *   { ms, error }       fails with `error` after `ms`.
 */
function harness(t, script) {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 0 });
  memory._resetForTest();
  const calls = [];
  const infos = [];
  const errors = [];
  const metric = [];
  const steps = [...script];
  t.mock.method(claudeCall, 'isUpstreamError', (err) => Boolean(err && err.upstream));
  t.mock.method(claudeCall, 'streamMessage', (o) => {
    const said = JSON.stringify(o.params.messages);
    const call = { at: Date.now(), followUp: o.followUp, second: said.includes(RETRY_MARK), route: o.route, type: o.callType, endedAt: null, aborted: false, code: undefined };
    calls.push(call);
    const s = new EventEmitter();
    let over = false;
    let timer = null;
    const end = (event, value) => {
      if (over) return;
      over = true;
      clearTimeout(timer);
      call.endedAt = Date.now();
      s.emit(event, value);
      s.emit('end');
    };
    s.abort = () => { if (!over) { call.aborted = true; end('abort', new Error('Request was aborted.')); } };
    s.accounting = () => ({ answered: !o.followUp && !call.aborted });
    s.reportValidation = (code) => { call.code = code; };
    o.signal.addEventListener('abort', s.abort, { once: true });
    const step = steps.shift() || { ms: 0, error: new Error('no scripted reply') };
    if (step.ms === Infinity) return s;
    timer = setTimeout(() => {
      if (step.error) end('error', step.error);
      else end('message', { stop_reason: step.stop || 'end_turn', content: [{ type: 'text', text: JSON.stringify(itemFields(step.item)) }] });
    }, step.ms);
    return s;
  });

  let handler = null;
  const app = { get() {}, post: (path, ...chain) => { if (path === '/api/practice/items') handler = chain[chain.length - 1]; } };
  const log = { error(o, m) { errors.push([o, m]); }, warn() {}, info(o, m) { infos.push([o, m]); } };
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
    claudeCall,
    quotas: { check: () => ({ ok: true }) },
    helperSystem: (s) => s,
    firstTextOf: (r) => r.text,
    isCrisisReply,
    crisisSignal,
    logger: { ...log, forRequest: () => log },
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
  return { post, calls, infos, errors, metric };
}
const five = (ms = SLOW) => ITEMS.slice(0, 5).map((item) => ({ ms, item }));

describe('the limits', () => {
  test('the whole request stays under the app\'s 55 s, and a question with both its tries fits in it', () => {
    assert.ok(routes.ITEMS_TOTAL_MS <= 45_000);
    assert.ok(QUESTION_MS < routes.ITEMS_TOTAL_MS);
    assert.ok(2 * SLOW < QUESTION_MS, 'two slow tries, as measured on the live API');
  });
});

describe('POST /api/practice/items with a slow model', () => {
  test('five questions are written together: the set takes as long as one of them', async (t) => {
    const h = harness(t, five());
    const res = await h.post({ skill: BIO, count: 5, basis: 'topic' });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [5, false, false]);
    assert.deepEqual(h.calls.map((c) => c.at), [0, 0, 0, 0, 0]);
    assert.deepEqual(h.calls.map((c) => c.followUp), [false, true, true, true, true], 'one turn');
    assert.ok(res.at <= SLOW + 200, `answered at ${res.at} ms`);
  });

  test('one question fails validation: only it is written again, and the set is whole', async (t) => {
    const steps = five();
    steps[2] = { ms: SLOW, item: bad };
    const h = harness(t, [...steps, { ms: SLOW, item: ITEMS[5] }]);
    const res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short, res.body.repaired], [5, false, true]);
    assert.equal(h.calls.length, 6);
    assert.deepEqual([h.calls[5].second, h.calls[5].followUp], [true, true]);
    assert.deepEqual(h.calls.map((c) => c.code), ['ok', 'ok', 'explanation', 'ok', 'ok', 'ok']);
    assert.equal(res.body.items[2].question, ITEMS[5].question, 'in its own place');
    assert.ok(res.at <= 2 * SLOW + 300, `answered at ${res.at} ms`);
  });

  test('a question that never answers costs itself, not the set: four are served at its limit', async (t) => {
    const steps = five();
    steps[1] = { ms: Infinity };
    const h = harness(t, steps);
    const res = await h.post({ plan: [{ skill: BIO, count: 3 }, { skill: MATH, count: 2 }], basis: 'saved' });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short], [4, true]);
    assert.deepEqual(res.body.plan, [{ requested: 3, returned: 2 }, { requested: 2, returned: 2 }]);
    assert.deepEqual([h.calls[1].aborted, h.calls[1].endedAt], [true, QUESTION_MS]);
    assert.ok(res.at <= routes.ITEMS_TOTAL_MS, `answered at ${res.at} ms`);
  });

  test('nothing answers: 504 with the "took too long" copy, no second try', async (t) => {
    const h = harness(t, Array.from({ length: 5 }, () => ({ ms: Infinity })));
    const res = await h.post({ skill: BIO, count: 5, basis: 'topic' });
    assert.equal(res.statusCode, 504);
    assert.deepEqual(res.body, { error: 'timeout', message: 'That took too long. Try again.' });
    assert.equal(h.calls.length, 5);
    assert.ok(res.at <= QUESTION_MS + 200, `answered at ${res.at} ms`);
    assert.deepEqual(h.metric, ['timeout']);
  });

  test('a reply cut off by max_tokens is never read, whole or not: the question is written again', async (t) => {
    const h = harness(t, [{ ms: SLOW, item: ITEMS[0], stop: 'max_tokens' }, { ms: SLOW, item: ITEMS[1] }]);
    const res = await h.post({ skill: MATH, count: 1 });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.equal(res.body.items[0].question, ITEMS[1].question);
    assert.deepEqual(h.calls.map((c) => c.code), ['max_tokens', 'ok']);
  });
});

describe('POST /api/practice/items: the student leaves, a call fails', () => {
  test('the student leaves: every call is stopped at once, nothing is sent', async (t) => {
    const h = harness(t, five());
    const res = await h.post({ skill: MATH, count: 5 }, { leaveAt: 3_000 });
    assert.equal(res.body, undefined);
    assert.equal(h.calls.length, 5);
    assert.ok(h.calls.every((c) => c.aborted && c.endedAt === 3_000));
    assert.ok(res.doneAt <= 3_200, `route done at ${res.doneAt} ms`);
    assert.deepEqual(h.metric, ['client_gone']);
    assert.deepEqual(h.errors, []);
  });

  test('the student leaves during a second try: it is stopped at once and the short set is not served', async (t) => {
    const steps = five();
    steps[0] = { ms: SLOW, item: bad };
    const h = harness(t, [...steps, { ms: SLOW, item: ITEMS[5] }]);
    const res = await h.post({ skill: MATH, count: 5 }, { leaveAt: 9_000 });
    assert.equal(res.body, undefined);
    assert.equal(h.calls.length, 6);
    assert.deepEqual([h.calls[5].aborted, h.calls[5].endedAt], [true, 9_000]);
    assert.deepEqual(h.metric, ['client_gone']);
  });

  test('the API refuses one question twice: the others are served short; all of them: 502', async (t) => {
    const upstream = () => Object.assign(new Error('Overloaded'), { upstream: true, status: 529 });
    const steps = five();
    steps[4] = { ms: 800, error: upstream() };
    let h = harness(t, [...steps, { ms: 800, error: upstream() }]);
    let res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 200, JSON.stringify(res.body));
    assert.deepEqual([res.body.items.length, res.body.short], [4, true]);
    assert.deepEqual(h.infos.find(([, m]) => m === 'practice items result')[0].reasons, ['overloaded']);
    t.mock.timers.reset();
    t.mock.restoreAll();
    h = harness(t, [{ ms: 800, error: upstream() }, { ms: 800, error: upstream() }]);
    res = await h.post({ skill: MATH });
    assert.deepEqual([res.statusCode, res.body.error], [502, 'api_error']);
  });

  test('a bug (a TypeError) is not hidden as a short set: 502, the error metric, and the other calls stopped', async (t) => {
    const steps = five();
    steps[3] = { ms: 800, error: new TypeError('cannot read properties of undefined') };
    const h = harness(t, steps);
    const res = await h.post({ skill: MATH, count: 5 });
    assert.equal(res.statusCode, 502);
    assert.deepEqual(h.metric, ['error']);
    assert.deepEqual(h.errors.map(([o]) => o.errClass), ['TypeError']);
    assert.deepEqual(h.calls.map((c) => c.aborted), [true, true, true, false, true]);
  });
});
