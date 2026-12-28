'use strict';

// Spec R2 Pass 3 (spec §6 "Include all new records in 'Delete my data' and
// protect against in-flight requests restoring deleted data"; §11 "Privacy:
// … racing callbacks cannot resurrect private records"). The practice routes'
// only server-side state is lib/practice/memory (graded items, submission
// results, feedback turns; 24 h, in process). DELETE /api/session forgets it;
// these tests prove a grade or feedback request that was already in flight
// when the delete ran can't write any of it back. The route runs on a bare
// express app with its dependencies injected, so the request can be held at
// an exact await. Synthetic data only.

const { describe, test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const { scriptedStream } = require('./support/scriptedStream');

const schemas = require('../lib/schemas');
const token = require('../lib/coach/token');
const memory = require('../lib/practice/memory');
const routes = require('../lib/practice/routes');
const grade = require('../lib/practice/grade');

describe('memory.guard', () => {
  beforeEach(() => memory._resetForTest());

  test('writes through a view taken before forgetSession are dropped; reads still work; a new view writes', () => {
    const view = memory.guard('s1');
    view.set('s1', 'k', 1);
    assert.equal(memory.get('s1', 'k'), 1);
    memory.forgetSession('s1');
    assert.equal(memory.get('s1', 'k'), undefined);
    assert.equal(view.live(), false);
    view.set('s1', 'k', 2);
    view.markGraded('s1', 'item', true);
    view.markAssisted('s1', 'item');
    view.rememberResult('s1', 'sub', { x: 1 });
    view.bump('s1', 'open:item');
    assert.equal(memory.size(), 0, 'nothing came back');
    const fresh = memory.guard('s1');
    fresh.set('s1', 'k', 3);
    assert.equal(memory.get('s1', 'k'), 3);
    assert.equal(memory.generation('s1'), 1);
  });

  test('forgetting another session does not affect a view', () => {
    const view = memory.guard('s1');
    memory.forgetSession('s2');
    view.set('s1', 'k', 1);
    assert.equal(memory.get('s1', 'k'), 1);
  });
});

// ---------------------------------------------------------------------------
// in-flight requests across DELETE /api/session

const SID = 'guard_0123456789abcdef01234';
const TAG = token.sessionTag(SID);
let hold = null;          // a promise the next rate check waits on
let reached = null;       // resolved when a request reaches the rate check (no fixed sleeps)
let modelReply = null;    // () => Promise<string>
let calls = 0;
let server;
let base;

before(async () => {
  token.setKey('practice-guard-test-secret-0123456789');
  const app = express();
  app.use(express.json());
  routes.mount(app, {
    schemas,
    validate: schemas.validate,
    chatLimiter: (req, res, next) => next(),
    asyncRoute: (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next),
    coachOn: () => true,
    refuseIfRateLimited: async () => { if (reached) reached.resolve(); if (hold) await hold; return false; },
    refuseUnseenSession: async () => false,
    readQuotasBack: async () => {},
    gate: () => false,
    quotaErrorHandled: () => false,
    sendCrisisResult: (res) => res.status(503).json({ error: 'crisis' }),
    claudeCall: {
      createMessage: async () => { calls += 1; return { text: await modelReply() }; },
      streamMessage: (o) => { calls += 1; return scriptedStream(() => modelReply(), { signal: o.signal }); },
    },
    helperSystem: (s) => s,
    helperModel: 'mock-helper',
    firstTextOf: (r) => r.text,
    isCrisisReply: () => false,
    crisisSignal: () => false,
    logger: { forRequest: () => ({ error() {}, warn() {}, info() {} }) },
    metrics: { practiceTotal: { inc() {} } },
    db: { sessionExists: async () => true },
  });
  await new Promise((resolve) => { server = app.listen(0, '127.0.0.1', resolve); });
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => new Promise((resolve) => server.close(resolve)));
beforeEach(() => { memory._resetForTest(); hold = null; reached = null; modelReply = null; calls = 0; });

const deferred = () => { let resolve; const promise = new Promise((r) => { resolve = r; }); return { promise, resolve }; };
const post = (route, payload) => fetch(`${base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) })
  .then(async (r) => ({ status: r.status, json: await r.json() }));
const sealed = (origin = 'practice') => {
  const item = { responseType: 'numeric', question: 'A crate holds 3 rows of 4 jars. How many jars are in it?', answer: { value: 12, unit: 'jars', tolerance: { abs: 0 } }, explanation: '3 × 4 = 12 jars.', hint: null };
  const itemId = grade.newItemId();
  return { itemId, itemToken: grade.sealItem({ item, itemId, origin, skill: { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply.' }, sessionId: SID }) };
};

describe('DELETE /api/session while a practice request is in flight', () => {
  test('a grade held before it writes, then "Delete my data": the student still gets the result, the server keeps nothing', async () => {
    const it = sealed();
    const gate = deferred();
    hold = gate.promise;
    reached = deferred();
    const pending = post('/api/practice/grade', { sessionId: SID, submissions: [{ itemToken: it.itemToken, submissionId: 'sub-guard-0001', response: { text: '12' } }] });
    await reached.promise;         // the request is parked at the rate check (was a 30 ms sleep; flaked under load)
    memory.forgetSession(TAG);        // what DELETE /api/session does
    gate.resolve();
    const r = await pending;
    assert.equal(r.status, 200);
    assert.equal(r.json.results[0].correct, true);
    assert.equal(memory.graded(TAG, it.itemId), undefined, 'the graded mark did not come back');
    assert.equal(memory.result(TAG, 'sub-guard-0001'), undefined, 'the submission result did not come back');
    assert.equal(memory.size(), 0, 'nothing for the session at all');
  });

  test('without a delete the same grade is remembered (control)', async () => {
    const it = sealed();
    const r = await post('/api/practice/grade', { sessionId: SID, submissions: [{ itemToken: it.itemToken, submissionId: 'sub-guard-0002', response: { text: '12' } }] });
    assert.equal(r.status, 200);
    assert.deepEqual(memory.graded(TAG, it.itemId), { correct: true });
  });

  test('a feedback reply whose model call is still running when the session is deleted writes no turn back', async () => {
    const it = sealed();
    // A graded miss, then the opening question (a real call).
    const g = await post('/api/practice/grade', { sessionId: SID, submissions: [{ itemToken: it.itemToken, submissionId: 'sub-guard-0003', response: { text: '13' } }] });
    assert.equal(g.json.results[0].correct, false);
    modelReply = async () => JSON.stringify({ v: 1, verdict: 'The count went a different way.', question: 'How many jars are in one row?', choices: [{ id: 'a', label: 'Four' }, { id: 'b', label: 'Three' }], key: 'a' });
    const open = await post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0 });
    assert.equal(open.status, 200, JSON.stringify(open.json));
    assert.equal(open.json.status, 'open');
    // The reply: hold the model call, delete, then let it finish.
    const model = deferred();
    const inModel = deferred();
    modelReply = () => { inModel.resolve(); return model.promise; };
    const pending = post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0, token: open.json.token, text: 'the rows times the jars' });
    await inModel.promise;         // the model call is running (was a 30 ms sleep; flaked under load)
    assert.equal(calls, 2);
    memory.forgetSession(TAG);
    model.resolve(JSON.stringify({ v: 1, assessment: 'partial', outcome: 'continue', verdict: 'Part of that is right.', question: 'What is 3 times 4?' }));
    const r = await pending;
    assert.equal(r.status, 200);
    assert.equal(memory.size(), 0, 'no feedback turn, graded mark or opening count came back');
  });
});
