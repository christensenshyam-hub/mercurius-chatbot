'use strict';

// Spec R2: regression tests for the final whole-branch review's server
// findings (PROGRESS.md "Final review (whole branch)"). Each test failed
// before its fix. Synthetic data only; no model is called (the practice
// routes run on a bare express app with their dependencies injected).

const { describe, test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const express = require('express');
const { scriptedStream } = require('./support/scriptedStream');

const schemas = require('../lib/schemas');
const token = require('../lib/coach/token');
const dedupe = require('../lib/coach/dedupe');
const memory = require('../lib/practice/memory');
const routes = require('../lib/practice/routes');
const grade = require('../lib/practice/grade');
const { routeTurn } = require('../lib/coach/routing');
const { scrubCoachText } = require('../lib/coach/cutStage');

const SERVER_SRC = fs.readFileSync(path.join(__dirname, '..', 'server.js'), 'utf8');

describe('routing: a tapped chip is honoured in a "Guide me first" thread (spec-conformance F1)', () => {
  const route = (o) => routeTurn({ coachOn: true, capable: true, mode: 'socratic', userTurns: ['Solve 3(x-2)=12'], ...o });

  test('show_steps / explain_simply / just_answer → direct, whatever the style', () => {
    for (const directive of ['show_steps', 'explain_simply', 'just_answer']) {
      for (const tutoring of ['guide_first', undefined, 'answer_first']) {
        const r = route({ tutoring, directive });
        assert.deepEqual([r.policy, r.directive, r.card], ['direct', directive, false], `${directive} / ${tutoring}`);
      }
    }
  });

  test('"Explain more" and typed requests in a guide-first thread keep today\'s path', () => {
    assert.equal(route({ tutoring: 'guide_first', directive: 'explain_more' }).policy, 'guide_first');
    assert.equal(route({ tutoring: 'guide_first', userTurns: ['Solve 3(x-2)=12, just give me the answer'] }).policy, 'guide_first');
  });

  test('safety still comes first', () => {
    assert.equal(route({ tutoring: 'guide_first', directive: 'show_steps', safety: true }).policy, 'guide_first');
  });
});

describe('scrub: an old client\'s reply that only mentions a tag is left as streamed (data-safety F4)', () => {
  test('a mention of <merc_asks> is not cut for a non-coach client', () => {
    const text = 'In HTML you could write <merc_asks> as a custom element, and the browser ignores it.';
    assert.deepEqual(scrubCoachText(text), { text, block: null });
    assert.deepEqual(scrubCoachText('Close it with </merc_outcome> like any tag.'), { text: 'Close it with </merc_outcome> like any tag.', block: null });
  });

  test('a real stray block (closed tag around a JSON object) is still cut', () => {
    const text = 'Hydrogen runs out first.\n\n<merc_asks>{"v":1,"kind":"none"}</merc_asks>';
    const r = scrubCoachText(text);
    assert.equal(r.text.trimEnd(), 'Hydrogen runs out first.');
    assert.equal(r.block.tag, 'merc_asks');
  });

  test('a coach_v1 request is cut as before', () => {
    const r = scrubCoachText('Answer. <merc_asks> half a block', { eligible: true });
    assert.ok(r.block);
    assert.ok(!r.text.includes('merc_asks'));
  });

  test('server.js scrubs through scrubCoachText with the request\'s eligibility on both paths', () => {
    assert.equal((SERVER_SRC.match(/scrubCoachText\([a-zA-Z]+, \{ eligible: coachEligible \}\)/g) || []).length, 2);
  });
});

describe('tokens (server-security F4, F10)', () => {
  before(() => token.setKey('final-review-test-secret-0123456789'));

  test('a card on a long non-Latin question and answer still fits and verifies', () => {
    const cjk = (n) => '漢'.repeat(n);
    const t = token.sign({
      typ: 'card', mid: 'm', cid: 'c', turn: 0, replies: 0, misses: 0, status: 'open', choices: ['a', 'b', 'c', 'd'],
      card: { prompt: cjk(240), labels: [cjk(80), cjk(80), cjk(80), cjk(80)] },
      src: { q: cjk(600), a: cjk(1200) },
    }, { sessionId: 'sess-cjk' });
    assert.ok(t.length <= token.MAX_TOKEN_CHARS, `token ${t.length} chars`);
    const v = token.verify(t, { sessionId: 'sess-cjk', typ: 'card' });
    assert.equal(v.ok, true);
    assert.ok(Buffer.byteLength(v.payload.src.q, 'utf8') <= token.SRC_Q_MAX);
    assert.ok(Buffer.byteLength(v.payload.src.a, 'utf8') <= token.SRC_A_MAX);
    // ASCII context is clipped exactly as before.
    const ascii = token.verify(token.sign({ typ: 'card', src: { q: 'q'.repeat(700), a: 'a'.repeat(50) } }, { sessionId: 's' }), { sessionId: 's' });
    assert.deepEqual([ascii.payload.src.q.length, ascii.payload.src.a.length], [token.SRC_Q_MAX, 50]);
  });

  test('a retry token is stale once the per-answer retry count could have expired', () => {
    const now = Date.now();
    const t = token.sign({ typ: 'retry', mid: 'm1', src: { q: 'q', a: 'a' } }, { sessionId: 's', now });
    const maxAgeSec = Math.floor(dedupe.TTL_MS / 1000);
    assert.equal(token.verify(t, { sessionId: 's', typ: 'retry', maxAgeSec, now: now + 60_000 }).ok, true);
    assert.equal(token.verify(t, { sessionId: 's', typ: 'retry', maxAgeSec, now: now + dedupe.TTL_MS + 5_000 }).error, 'stale_token');
    // Other tokens keep their 7 days.
    assert.equal(token.verify(t, { sessionId: 's', typ: 'retry', now: now + dedupe.TTL_MS + 5_000 }).ok, true);
    assert.match(SERVER_SRC, /verify\(retryToken, \{ sessionId, typ: 'retry', maxAgeSec: COACH_RETRY_MAX_AGE_SEC \}\)/);
  });
});

describe('server: a card reply that fails before the model call is released (server-security F9)', () => {
  test('a 5xx response frees the submission and turn marks', () => {
    assert.match(SERVER_SRC, /if \(coachReply\) res\.once\('finish', \(\) => \{ if \(res\.statusCode >= 500\) releaseCoachSubmission\(\); \}\);/);
  });
});

describe('practice memory lives as long as the item token (server-security F5, F7)', () => {
  beforeEach(() => memory._resetForTest());
  const DAY = 24 * 3600 * 1000;

  test('feedback openings, assisted and graded marks outlive the one-day TTL', () => {
    const t0 = Date.now();
    memory.bump('s', 'open:i1', memory.LONG_TTL_MS, t0);
    memory.bump('s', 'open:i1', memory.LONG_TTL_MS, t0);
    memory.markAssisted('s', 'i2', t0);
    memory.markGraded('s', 'i3', false, t0);
    const later = t0 + 2 * DAY;
    assert.equal(memory.count('s', 'open:i1', later), 2);
    assert.equal(memory.assisted('s', 'i2', later), true);
    assert.deepEqual(memory.graded('s', 'i3', later), { correct: false });
    assert.equal(memory.count('s', 'open:i1', t0 + memory.LONG_TTL_MS + DAY), 0);
    // Ordinary entries keep the one-day TTL.
    memory.set('s', 'k', 1, t0);
    assert.equal(memory.get('s', 'k', later), undefined);
  });

  test('repeat grades of an already graded item store no new submission entries', () => {
    const item = { iid: 'item-1', org: 'practice', rt: 'numeric', k: { value: 12, unit: '', tolerance: { abs: 0, rel: 0 } }, ex: '3 × 4 = 12.' };
    const first = grade.gradeOne(item, { submissionId: 'first', response: { text: '12' } }, memory, 's');
    assert.equal(first.eligible, true);
    const size = memory.size();
    for (let i = 0; i < 25; i += 1) grade.gradeOne(item, { submissionId: `again-${i}`, response: { text: String(i) } }, memory, 's');
    assert.equal(memory.size(), size, 'no entry per repeat submission');
    // The first submission retried still gets its own result back.
    assert.deepEqual(grade.gradeOne(item, { submissionId: 'first', response: { text: '12' } }, memory, 's'), { ...first, duplicate: true });
  });
});

// ---------------------------------------------------------------------------
// The practice routes on a bare app (the practiceMemoryGuard harness).

const SID = 'final_0123456789abcdef01234';
let server;
let base;
let modelReply = null;
const labels = [];

before(async () => {
  token.setKey('final-review-test-secret-0123456789');
  const app = express();
  app.use(express.json());
  routes.mount(app, {
    schemas,
    validate: schemas.validate,
    chatLimiter: (req, res, next) => next(),
    asyncRoute: (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next),
    coachOn: () => true,
    refuseIfRateLimited: async () => false,
    refuseUnseenSession: async () => false,
    readQuotasBack: async () => {},
    gate: () => false,
    quotaErrorHandled: () => false,
    sendCrisisResult: (res) => res.status(503).json({ error: 'crisis' }),
    claudeCall: {
      createMessage: async () => ({ text: await modelReply() }),
      streamMessage: (o) => scriptedStream(() => modelReply(), { signal: o.signal }),
    },
    helperSystem: (s) => s,
    helperModel: 'mock-helper',
    firstTextOf: (r) => r.text,
    isCrisisReply: () => false,
    crisisSignal: () => false,
    logger: { forRequest: () => ({ error() {}, warn() {}, info() {} }) },
    metrics: { practiceTotal: { inc(l) { labels.push(l); } } },
    db: { sessionExists: async () => true },
  });
  await new Promise((resolve) => { server = app.listen(0, '127.0.0.1', resolve); });
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => new Promise((resolve) => server.close(resolve)));

const post = (route, payload) => fetch(`${base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) })
  .then(async (r) => ({ status: r.status, json: await r.json() }));
const sealed = () => {
  const item = { responseType: 'numeric', question: 'A crate holds 3 rows of 4 jars. How many jars are in it?', answer: { value: 12, unit: 'jars', tolerance: { abs: 0 } }, explanation: '3 × 4 = 12 jars.', hint: null };
  const itemId = grade.newItemId();
  return { itemId, itemToken: grade.sealItem({ item, itemId, origin: 'practice', skill: { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply.' }, sessionId: SID }) };
};
let n = 0;
const sub = () => `sub-final-${(n += 1)}`;

describe('practice routes', () => {
  beforeEach(() => { memory._resetForTest(); labels.length = 0; });

  test('grades are never logged to analytics: practice_total says "graded", not right or wrong (spec-conformance F6)', async () => {
    const it = sealed();
    const r = await post('/api/practice/grade', { sessionId: SID, submissions: [
      { itemToken: it.itemToken, submissionId: sub(), response: { text: '13' } },
      { itemToken: it.itemToken, submissionId: sub(), response: { text: '12' } },
      { itemToken: it.itemToken, submissionId: sub(), response: { text: 'twelve' } },
    ] });
    assert.equal(r.status, 200);
    const statuses = labels.filter((l) => l.route === 'grade').map((l) => l.status);
    assert.deepEqual(statuses, ['graded', 'graded', 'unclear']);
  });

  test('a second feedback exchange on the same item never meets the first one\'s cached reply (server-security F3)', async () => {
    const it = sealed();
    const g = await post('/api/practice/grade', { sessionId: SID, submissions: [{ itemToken: it.itemToken, submissionId: sub(), response: { text: '13' } }] });
    assert.equal(g.json.results[0].correct, false);
    const opening = JSON.stringify({ v: 1, verdict: 'The count went a different way.', question: 'How many jars are in one row?', choices: [{ id: 'a', label: 'Four' }, { id: 'b', label: 'Three' }], key: 'a' });
    modelReply = async () => opening;
    const first = await post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0 });
    assert.equal(first.json.status, 'open');
    modelReply = async () => JSON.stringify({ v: 1, assessment: 'correct', outcome: 'finish', verdict: 'Yes: four in each row.' });
    const done = await post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0, token: first.json.token, choiceId: 'a' });
    assert.equal(done.json.status, 'finished');
    // Exchange 2 (the second allowed opening, e.g. test review after a relaunch).
    modelReply = async () => opening;
    const second = await post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0 });
    assert.equal(second.json.status, 'open');
    modelReply = async () => JSON.stringify({ v: 1, assessment: 'incorrect', outcome: 'continue', verdict: 'Three is the number of rows.', question: 'How many jars sit in each row?', choices: [{ id: 'a', label: 'Four' }, { id: 'b', label: 'Two' }], key: 'a' });
    const reply = await post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0, token: second.json.token, choiceId: 'b' });
    assert.equal(reply.status, 200, JSON.stringify(reply.json));
    assert.equal(reply.json.status, 'open');
    // The same tap as exchange 1 is answered for exchange 2, not replayed.
    const replayed = await post('/api/practice/feedback', { sessionId: SID, itemToken: it.itemToken, response: { text: '13' }, turn: 0, token: second.json.token, choiceId: 'a' });
    assert.notDeepEqual(replayed.json, done.json);
  });
});
