'use strict';

// Spec R2 Pass 3 (spec §7 "Quick review", "Build a test", "Choose a topic";
// docs/spec-r2/API.md "Pass 3"): POST /api/practice/items with a `plan` of
// several skills, one call per question and one turn for all of them, `basis`
// (topic practice is labelled as such), and the no-official-exam-claims rule.
// The route is mounted on a bare express app with its dependencies injected
// (lib/practice/routes.js `mount`), so the model's replies are scripted
// exactly: `replies` in the order they are asked for, first tries first; tests/practicePlanServer.test.js
// runs the same requests on the real server with the mock model. Synthetic
// data only.

const { describe, test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const { scriptedStructuredCall, CANNOT } = require('./support/scriptedItems');

const schemas = require('../lib/schemas');
const token = require('../lib/coach/token');
const memory = require('../lib/practice/memory');
const routes = require('../lib/practice/routes');
const prompt = require('../lib/practice/prompt');
const { crisisSignal, isCrisisReply } = require('../lib/crisisSignal');

const CHEM = { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find product yield when two reactant amounts are known.' };
const CALC = { version: 1, subject: 'Calculus', topic: 'Derivatives', skill: 'Chain rule', objective: 'Differentiate a function inside another function.' };
const MATH = { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply two whole numbers.' };

const num = (question, value, unit = '', extra = {}) => ({
  responseType: 'numeric', question, answer: { value, unit }, explanation: `Working it through gives ${value}${unit ? ` ${unit}` : ''}.`, ...extra,
});
const mul = (a, b, extra = {}) => num(`A crate holds ${a} rows of ${b} jars. How many jars are in the crate?`, a * b, 'jars', extra);
const mc = (question, extra = {}) => ({
  responseType: 'single_choice',
  question,
  choices: [{ id: 'a', label: '−6x sin(3x²)' }, { id: 'b', label: '−sin(3x²)' }, { id: 'c', label: '6x sin(3x²)' }],
  correctId: 'a',
  explanation: 'Chain rule: the derivative is −6x sin(3x²).',
  ...extra,
});
const chem = (h, o, extra = {}) => num(`If ${h} mol H₂ react with ${o} mol O₂ to form water, how many moles of water form?`, Math.min(h, 2 * o), 'mol H₂O', extra);

// ---------------------------------------------------------------------------
// a bare app with the route's dependencies injected

let replies = [];
const calls = [];
let server;
let base;

function deps() {
  return {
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
    claudeCall: {},
    structuredCall: scriptedStructuredCall({
      calls,
      next: async (call) => { await new Promise((r) => { setImmediate(r); }); const n = replies.shift(); return typeof n === 'function' ? n(call) : n; },
    }),
    helperSystem: (s) => s,
    firstTextOf: (r) => r.text,
    isCrisisReply,
    crisisSignal,
    logger: { forRequest: () => ({ error() {}, warn() {}, info() {} }) },
    metrics: { practiceTotal: { inc() {} } },
    quotas: { check: () => ({ ok: true }) },
    db: { sessionExists: async () => true },
  };
}

before(async () => {
  token.setKey('practice-plan-test-secret-0123456789');
  const app = express();
  app.use(express.json({ limit: '1mb' }));
  routes.mount(app, deps());
  await new Promise((resolve) => { server = app.listen(0, '127.0.0.1', resolve); });
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => new Promise((resolve) => server.close(resolve)));
beforeEach(() => { replies = []; calls.length = 0; memory._resetForTest(); });

const SID = 'plan_0123456789abcdef0123';
async function post(route, payload) {
  const res = await fetch(`${base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
  return { status: res.status, json: await res.json() };
}
const items = (payload) => post('/api/practice/items', { sessionId: SID, ...payload });
const userText = (call) => call.text;

// ---------------------------------------------------------------------------

describe('PracticeItemsRequest: skill or plan', () => {
  const ok = (b) => schemas.PracticeItemsRequest.safeParse({ sessionId: SID, ...b }).success;

  test('exactly one of skill / plan', () => {
    assert.ok(ok({ skill: MATH }));
    assert.ok(ok({ plan: [{ skill: MATH, count: 1 }] }));
    assert.ok(!ok({}));
    assert.ok(!ok({ skill: MATH, plan: [{ skill: CHEM, count: 1 }] }));
  });

  test('a plan holds at most 5 items over at most 5 distinct skills; counts, stems and levels live in its entries', () => {
    assert.ok(ok({ plan: [{ skill: CHEM, count: 3 }, { skill: CALC, count: 1 }, { skill: MATH, count: 1 }] }));
    assert.ok(!ok({ plan: [{ skill: CHEM, count: 3 }, { skill: CALC, count: 3 }] }), 'total 6');
    assert.ok(!ok({ plan: [{ skill: CHEM, count: 0 }] }));
    assert.ok(!ok({ plan: [] }));
    assert.ok(!ok({ plan: [{ skill: CHEM, count: 1 }, { skill: { ...CHEM, subject: ' chemistry ', skill: 'LIMITING  reactants' }, count: 1 }] }), 'same skill twice');
    for (const extra of [{ count: 2 }, { avoid: ['x'] }, { source: { q: 'x' } }, { level: 'intro' }]) {
      assert.ok(!ok({ plan: [{ skill: CHEM, count: 1 }], ...extra }), JSON.stringify(extra));
    }
    assert.ok(ok({ plan: [{ skill: CHEM, count: 2, avoid: ['earlier stem'], level: 'challenge' }] }));
    assert.ok(!ok({ plan: [{ skill: CHEM, count: 1, source: { q: 'x' } }] }), 'strict entries');
  });

  test('basis is one of saved | topic | starter | source', () => {
    for (const basis of ['saved', 'topic', 'starter', 'source']) assert.ok(ok({ skill: MATH, basis }), basis);
    assert.ok(!ok({ skill: MATH, basis: 'official' }));
  });

  test('a skill-only request may still omit count (one item)', () => {
    const r = schemas.PracticeItemsRequest.safeParse({ sessionId: SID, skill: MATH });
    assert.equal(r.data.count, undefined);
  });
});

describe('POST /api/practice/items with a plan (several skills, one turn)', () => {
  test('a 3/1/1 Quick review: a call per question, one of them counted, items grouped by plan entry with their own skill, no key anywhere', async () => {
    replies.push(
      chem(6, 5), chem(4, 3), num('A flask holds 10 mol of hydrogen gas and 2 mol of oxygen gas. After they react completely to form water, how many moles of water are there?', 4, 'mol H₂O'),
      mc('What is the derivative of cos(3x²)?'), mul(3, 4),
    );
    const r = await items({ plan: [{ skill: CHEM, count: 3, avoid: ['If 2 mol H₂ react with 9 mol O₂, how much water forms?'] }, { skill: CALC, count: 1 }, { skill: MATH, count: 1 }], mode: 'practice' });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(calls.length, 5);
    assert.ok(calls.every((c) => c.kind === 'helper' && c.type === 'practice_item'));
    assert.deepEqual(calls.map((c) => c.followUp), [false, true, true, true, true], 'one turn');
    assert.equal(r.json.items.length, 5);
    assert.deepEqual(r.json.items.map((i) => i.planIndex), [0, 0, 0, 1, 2]);
    assert.deepEqual(r.json.items.map((i) => i.skill.skill), ['Limiting reactants', 'Limiting reactants', 'Limiting reactants', 'Chain rule', 'Multiplication']);
    assert.deepEqual(r.json.items.map((i) => i.skill.subject), ['Chemistry', 'Chemistry', 'Chemistry', 'Math', 'Math'], 'the subject on our list');
    assert.deepEqual(r.json.plan, [{ requested: 3, returned: 3 }, { requested: 1, returned: 1 }, { requested: 1, returned: 1 }]);
    assert.deepEqual([r.json.short, r.json.requested, r.json.repaired], [false, 5, false]);
    assert.ok(r.json.items.every((i) => i.origin === 'practice'));
    const text = JSON.stringify(r.json);
    for (const hidden of ['correctId', '"answer"', 'explanation', 'hint', 'misconception', '"key"']) assert.ok(!text.includes(hidden), hidden);
    // Each request: its own skill only, as the student named it, the earlier
    // stem only under its skill, and a brief no other question has.
    const texts = calls.map(userText);
    assert.deepEqual(texts.map((t) => /Subject: (.*)/.exec(t)[1]), ['Chemistry', 'Chemistry', 'Chemistry', 'Calculus', 'Math']);
    assert.deepEqual(texts.map((t) => t.includes('- If 2 mol H₂ react with 9 mol O₂')), [true, true, true, false, false]);
    assert.equal(new Set(texts.map((t) => /<brief>[\s\S]*<\/brief>/.exec(t)[0])).size, 5);
  });

  test('a question that can\'t be used is asked for once more, alone, told why; its siblings are kept', async () => {
    replies.push(chem(6, 5), mul(3, 4, { explanation: 'It is twelve or so.' }), mul(7, 8));
    const r = await items({ plan: [{ skill: CHEM, count: 1 }, { skill: MATH, count: 1 }] });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(calls.length, 2);
    assert.equal(calls[0].notes.length, 0);
    assert.match(calls[1].notes[0], /did not state the keyed answer/);
    assert.deepEqual(r.json.items.map((i) => [i.planIndex, i.question]), [[0, chem(6, 5).question], [1, mul(7, 8).question]]);
    assert.equal(r.json.repaired, true);
  });

  test('a single-entry plan: every item has planIndex 0', async () => {
    replies.push(chem(6, 5), num('Ten moles of oxygen gas meet plenty of hydrogen: how much water, in moles?', 20, 'mol H₂O'));
    const r = await items({ plan: [{ skill: CHEM, count: 2 }] });
    assert.equal(r.status, 200);
    assert.deepEqual(r.json.items.map((i) => i.planIndex), [0, 0]);
  });

  test('the same question for two skills is used once: the second is asked for again and told what is taken', async () => {
    replies.push(mul(3, 4), mul(3, 4), mul(9, 2, { question: 'Nine shelves carry two globes apiece. How many globes is that?', explanation: 'Nine twos make 18 jars.' }));
    const r = await items({ plan: [{ skill: MATH, count: 1 }, { skill: { ...MATH, skill: 'Area of rectangles' }, count: 1 }] });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.match(calls[1].notes[0], /too close to a question.*3 rows of 4 jars/);
    assert.deepEqual(r.json.items.map((i) => i.question), [mul(3, 4).question, 'Nine shelves carry two globes apiece. How many globes is that?']);
  });

  test('a skill whose questions fail twice: a shorter session, said honestly (short + per-entry counts), never a made-up item', async () => {
    const ART = { ...MATH, subject: 'Art', topic: 'Drawing', skill: 'Shading', objective: 'Shade a sphere.' };
    replies.push(chem(6, 5), num('Ten moles of oxygen gas meet plenty of hydrogen: how much water, in moles?', 20, 'mol H₂O'), { rule: 'malformed' }, { rule: 'refusal' });
    const r = await items({ plan: [{ skill: CHEM, count: 2 }, { skill: ART, count: 2 }] });
    assert.equal(r.status, 200);
    assert.deepEqual([r.json.short, r.json.requested, r.json.items.length], [true, 4, 2]);
    assert.deepEqual(r.json.plan, [{ requested: 2, returned: 2 }, { requested: 2, returned: 0 }]);
  });

  test('cannot_generate is believed the second time; 422 when no skill could be written on, a short set otherwise', async () => {
    replies.push(...Array(6).fill(CANNOT));
    let r = await items({ plan: [{ skill: MATH, count: 2 }, { skill: CHEM, count: 1 }] });
    assert.deepEqual([r.status, r.json.error, r.json.retryable], [422, 'cannot_generate', false]);
    assert.equal(calls.length, 3);
    assert.equal(replies.length, 0, 'two tries each');
    replies.push(CANNOT, chem(6, 5), CANNOT); // the two skills are asked about side by side
    r = await items({ plan: [{ skill: MATH, count: 1 }, { skill: CHEM, count: 1 }] });
    assert.deepEqual([r.status, r.json.short, r.json.items.length], [200, true, 1]);
  });

  test('nothing valid after the second tries: 422 invalid_result (retryable)', async () => {
    const bad = mul(3, 4, { explanation: 'Because.' });
    replies.push({ rule: 'malformed' }, bad, bad);
    const r = await items({ plan: [{ skill: MATH, count: 1 }, { skill: CHEM, count: 1 }] });
    assert.deepEqual([r.status, r.json.error, r.json.retryable], [422, 'invalid_result', true]);
  });

  test('the model hands a topic off to the crisis copy: that is the answer, whatever else was written', async () => {
    replies.push(mul(3, 4), { ...num('You matter. Call or text 988, or text HOME to 741741.', 1) });
    const r = await items({ plan: [{ skill: MATH, count: 1 }, { skill: CHEM, count: 1 }] });
    assert.deepEqual([r.status, r.json.error], [503, 'crisis']);
  });

  test('test mode seals origin "test" on every item of a plan', async () => {
    replies.push(chem(6, 5), mul(3, 4));
    const r = await items({ plan: [{ skill: CHEM, count: 1 }, { skill: MATH, count: 1 }], mode: 'test' });
    assert.equal(r.status, 200);
    assert.ok(r.json.items.every((i) => i.origin === 'test'));
  });

  test('a plan item grades like any other (its sealed key, its own entry\'s skill)', async () => {
    replies.push(chem(6, 5), mul(3, 4));
    const r = await items({ plan: [{ skill: CHEM, count: 1 }, { skill: MATH, count: 1 }] });
    const [c, m] = r.json.items;
    const g = await post('/api/practice/grade', { sessionId: SID, submissions: [
      { itemToken: c.itemToken, submissionId: 'sub-chem-0001', response: { text: '6 mol H2O' } },
      { itemToken: m.itemToken, submissionId: 'sub-math-0001', response: { text: '13' } },
    ] });
    assert.equal(g.status, 200);
    assert.deepEqual(g.json.results.map((x) => [x.itemId, x.correct, x.eligible]), [[c.itemId, true, true], [m.itemId, false, true]]);
  });

  test('a crisis typed into any plan entry is answered as one, before any call', async () => {
    const r = await items({ plan: [{ skill: MATH, count: 1 }, { skill: { ...MATH, skill: 'Fractions', objective: 'I want to kill myself' }, count: 1 }] });
    assert.deepEqual([r.status, r.json.error], [503, 'crisis']);
    assert.equal(calls.length, 0);
  });

  test('the single-skill form is unchanged: no planIndex, no plan summary, no basis unless asked', async () => {
    replies.push(mul(3, 4));
    const r = await items({ skill: MATH });
    assert.equal(r.status, 200);
    assert.deepEqual(Object.keys(r.json).sort(), ['items', 'repaired', 'requested', 'short']);
    assert.equal('planIndex' in r.json.items[0], false);
    assert.match(userText(calls[0]), /^<skill>\nSubject: Math/);
    assert.doesNotMatch(userText(calls[0]), /nothing is known about their earlier work/);
  });
});

describe('topic practice is labelled as such (spec §7)', () => {
  test('basis is echoed; a typed or starter topic tells the author there is no evidence about the student', async () => {
    for (const basis of ['topic', 'starter']) {
      replies.push(chem(6, 5));
      calls.length = 0;
      const r = await items({ skill: CHEM, basis });
      assert.equal(r.status, 200);
      assert.equal(r.json.basis, basis);
      assert.match(userText(calls[0]), /nothing is known about their earlier work/);
      assert.match(userText(calls[0]), /never refer to their past answers or weaknesses/);
    }
    replies.push(chem(6, 5), mul(3, 4));
    calls.length = 0;
    const p = await items({ plan: [{ skill: CHEM, count: 1 }, { skill: MATH, count: 1 }], basis: 'topic' });
    assert.equal(p.json.basis, 'topic');
    assert.match(userText(calls[0]), /nothing is known about their earlier work/);
  });

  test('saved evidence and "Practice this" get no such note', async () => {
    for (const basis of ['saved', 'source']) {
      replies.push(chem(6, 5));
      calls.length = 0;
      const r = await items({ skill: CHEM, basis });
      assert.equal(r.json.basis, basis);
      assert.doesNotMatch(userText(calls[0]), /nothing is known about their earlier work/);
    }
  });
});

describe('no official-exam claims (spec §7)', () => {
  test('the author policy says a course name only sets the level, and forbids exam-board, official-content and score claims', () => {
    const p = prompt.PRACTICE_ITEM_PROMPT;
    assert.match(p, /course name in <skill> \(for example "AP Chemistry"\) only sets the level and scope/);
    assert.match(p, /Never say or imply that an item comes from, matches or is endorsed by an official exam/);
    assert.match(p, /never predict a score/);
  });

  test('examClaim: official / released content, exam boards, "on the test", predicted scores; never the course name or ordinary words', () => {
    const { examClaim } = require('../lib/practice/item');
    for (const t of [
      'This is an official AP exam question.', 'From the 2019 AP Calculus exam:', 'College Board approved practice',
      'This will be on the test.', 'Your predicted AP score is 4.', 'This appeared on a released exam.', 'A real SAT question',
      'AP exam question 3', 'Endorsed by an exam board.', 'You will get a 5 on the AP exam if you can do this.',
      'Your expected score on the SAT is 1400.', 'Taken from a past AP exam.',
    ]) assert.equal(examClaim(t), true, t);
    for (const t of [
      'In AP Chemistry, a student mixes 6 mol H2 with 5 mol O2.', 'A past experiment showed that rats learn faster.',
      'The test tube holds 20 mL.', 'The 1935 Act created Social Security.', 'Her score on the memory test rose after sleep.',
      'The actual yield was 4 g.', 'A study tested 30 participants before the exam week.', 'the actual test results',
    ]) assert.equal(examClaim(t), false, t);
  });

  // Finisher review fix: ordinary statistics / probability / data wording is
  // content, not an exam claim (every rule needs an exam name, a board, or
  // "official / released / retired").
  test('examClaim: regression, expected value, dice and "previous test" wordings are not claims', () => {
    const { examClaim } = require('../lib/practice/item');
    for (const t of [
      'The least-squares line is y = 2.5x + 60. What is the predicted score for a student who studies 4 hours?',
      'You guess on 4 true/false items, 1 point each. What is the expected score?',
      'Your expected score is 4 × 0.5 = 2 points.',
      'A fair die is rolled once. What is the probability you will get a 3?',
      'A student scored 72 on a previous test and 84 on the next. By how many points did the score rise?',
      'Ana took 3 past tests with scores 80, 85, 90. What is her mean?',
      'A previous test of the battery showed 9 hours of life.', 'In a past exam, the class mean was 72.',
      'The official test results showed the drug worked.', 'The college board of trustees met on Monday.',
    ]) assert.equal(examClaim(t), false, t);
  });

  test('a regression item ("predicted score") is kept through the single-skill (Pass 2) and the plan routes', async () => {
    const STATS = { version: 1, subject: 'AP Statistics', topic: 'Regression', skill: 'Using a least-squares line', objective: 'Predict a response from a fitted line.' };
    const item = num('The least-squares line is y = 2.5x + 60, where x is hours studied and y is the test score. What is the predicted score for a student who studies 4 hours?', 70, 'points');
    replies.push(item);
    const single = await items({ skill: STATS, count: 1 });
    assert.equal(single.status, 200, JSON.stringify(single.json));
    assert.equal(single.json.repaired, false);
    assert.equal(single.json.items[0].question, item.question);
    replies.push(item);
    const plan = await items({ plan: [{ skill: STATS, count: 1 }] });
    assert.equal(plan.status, 200);
    assert.equal(plan.json.items.length, 1);
    assert.equal(plan.json.items[0].question, item.question);
  });

  test('an item claiming official exam content is dropped and written again (reason "claim")', async () => {
    replies.push(chem(6, 5, { question: 'From the 2019 AP Chemistry exam: if 6 mol H₂ react with 5 mol O₂, how many moles of water form?' }));
    replies.push(chem(4, 3));
    const r = await items({ skill: { ...CHEM, subject: 'AP Chemistry' }, basis: 'topic' });
    assert.equal(r.status, 200);
    assert.match(calls[0].notes[0], /claimed official exam content/);
    assert.equal(r.json.items[0].question, chem(4, 3).question);
  });
});
