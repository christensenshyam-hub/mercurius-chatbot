'use strict';

// Spec R2 Pass 4 (spec §9 "Provide a brief estimate of model requests per
// ordinary question, action and five-question review from the implemented
// code. Include a skipped card and a two-turn coaching exchange as separate
// cases"): the estimate table in docs/spec-r2/API.md, pinned on the real
// server with ANTHROPIC_MOCK=1 (synthetic §5.6 fixtures; no model is called,
// no real student data).
//
// For every case it counts MODEL CALLS (one line per call in the mock's
// capture file) and COUNTED TURNS (usage rows with answered = 1: the calls
// that use one of the student's daily turns). A follow-up call (dollar rails,
// no turn) is a model call with answered = 0. These are counts of requests,
// not dollars and not latency.
//
// An answer and the question under it are two calls (three when the question
// fails its check once), and still one turn.
//
// It also checks the Pass 4 metric split (lib/coach/frames.js
// frameMetricLabels): a card reply's coach_state and a "Retry question" no
// longer land in coach_card_total, so card coverage can be read from it.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');
const token = require('../lib/coach/token');
const { retryToken } = require('../lib/coach/frames');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));
const CHEM_FOLLOWUP = fixture('followup-chemistry.json');
const CALC = fixture('calculus-sinx2.json');
const MALFORMED = fixture('malformed-card.json');

const COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
// The token key, so a test can mint a "Retry question" token as an older
// server did.
const COACH_SECRET = 'request-count-test-secret';
token.setKey(COACH_SECRET);
const ADMIN = `admin-${crypto.randomBytes(6).toString('hex')}`;
const CHEM_SKILL = { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find product yield when two reactant amounts are known.' };
const CALC_SKILL = { version: 1, subject: 'Calculus', topic: 'Derivatives', skill: 'Chain rule', objective: 'Differentiate a function inside another function.' };
const MATH_SKILL = { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply two whole numbers.' };

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const sid = () => `rc_${crypto.randomBytes(12).toString('hex')}`;
const rid = () => crypto.randomUUID();

let server;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-reqcount-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-reqcount-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const s = spawnServer({
    SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '1', COACH_SECRET,
    ADMIN_PASSWORD: ADMIN, SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
  });
  const { base } = await s.ready;
  server = { base, proc: s.proc, dbPath, captureFile };
});

after(() => {
  try { server.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

// ---------------------------------------------------------------------------
// helpers

function body(sessionId, text, o = {}) {
  return {
    sessionId, responseMode: 'concise', capabilities: COACH, tutoring: 'answer_first', requestId: rid(),
    messages: [...(o.history || []), { role: 'user', content: text }],
    ...o.extra,
  };
}

async function chat(payload) {
  const res = await fetch(`${server.base}/api/chat`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(payload),
  });
  const text = await res.text();
  return text.split('\n\n').filter((l) => l.startsWith('data: ')).map((l) => (l === 'data: [DONE]' ? { type: '[DONE]' } : JSON.parse(l.slice(6))));
}

async function post(route, payload) {
  const res = await fetch(`${server.base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
  return { status: res.status, json: await res.json() };
}

const one = (fr, type) => {
  const list = fr.filter((f) => f.type === type);
  assert.equal(list.length, 1, `exactly one ${type}: ${JSON.stringify(fr.map((f) => f.type))}`);
  return list[0];
};

/** Model calls so far (the mock writes one capture line per call). */
const calls = () => (fs.existsSync(server.captureFile) ? fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).length : 0);

/** Usage rows for one session: [{route, kind, answered}]. */
function usage(sessionId) {
  const Database = require('better-sqlite3');
  const sqlite = new Database(server.dbPath, { readonly: true });
  try {
    return sqlite.prepare("SELECT route, call_type, kind, answered FROM usage WHERE session_id = ? AND kind <> 'session' ORDER BY ts, id").all(sessionId);
  } finally {
    sqlite.close();
  }
}

/**
 * Runs `step`, then reports how many model calls it made and how many of its
 * usage rows used a turn. Waits for the usage rows to land (a streamed turn's
 * row is written when the turn ends), then a short settle so a stray extra
 * call would be seen.
 */
async function measure(sessionId, expectedCalls, step) {
  const c0 = calls();
  const u0 = usage(sessionId).length;
  const result = await step();
  await waitFor(() => usage(sessionId).length - u0, (n) => n >= expectedCalls, { timeoutMs: 5000 });
  await new Promise((r) => setTimeout(r, 150));
  const rows = usage(sessionId).slice(u0);
  return { result, calls: calls() - c0, counted: rows.filter((r) => r.answered === 1).length, rows };
}

async function scrape() {
  const res = await fetch(`${server.base}/metrics`, { headers: { 'x-admin-password': ADMIN } });
  assert.equal(res.status, 200);
  return res.text();
}
function metricValue(text, name, labels) {
  const want = Object.entries(labels).map(([k, v]) => `${k}="${v}"`);
  const line = text.split('\n').find((l) => l.startsWith(`${name}{`) && want.every((w) => l.includes(w)));
  return line ? Number(line.trim().split(/\s+/).pop()) : 0;
}

// ---------------------------------------------------------------------------

describe('Spec R2 request counts per case (mock-counted; API.md "Request estimate")', () => {
  const s = sid();
  const walk = { history: [], state: null };
  let offerSkill = null;
  let before;

  test('metrics baseline', async () => {
    before = await scrape();
  });

  test('ordinary question: 2 model calls (the answer, then its card), 1 counted turn', async () => {
    const q = `${CHEM_FOLLOWUP.question} MOCK_STEP2_B64:${b64(JSON.stringify(CHEM_FOLLOWUP.stepTwo))} MOCK_SAY_B64:${b64(CHEM_FOLLOWUP.card)}`;
    const m = await measure(s, 2, () => chat(body(s, q)));
    const coach = one(m.result, 'coach');
    assert.equal(coach.status, 'open');
    assert.deepEqual([m.calls, m.counted], [2, 1]);
    assert.deepEqual(m.rows.map((r) => [r.route, r.kind, r.answered]), [['/api/chat', 'chat', 1], ['/api/chat', 'helper', 0]]);
    walk.history.push({ role: 'user', content: q }, { role: 'assistant', content: one(m.result, 'complete').reply });
    walk.state = { messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token, choices: coach.card.choices };
  });

  test('card ignored ("Move on" / no reply): 0 more calls while idle', async () => {
    const c0 = calls();
    const u0 = usage(s).length;
    await new Promise((r) => setTimeout(r, 400));
    assert.equal(calls() - c0, 0, 'no generation while the card sits unanswered');
    assert.equal(usage(s).length - u0, 0);
  });

  test('a second question without touching the card: 2 calls, 1 turn, its own card', async () => {
    const other = sid();
    const m = await measure(other, 2, () => chat(body(other, `${CALC.question} MOCK_SAY_B64:${b64(CALC.model)}`)));
    assert.equal(one(m.result, 'coach').status, 'open');
    assert.deepEqual([m.calls, m.counted], [2, 1]);
  });

  test('two taps (wrong, then right): 1 model call, the smaller question; 0 counted turns, no second card', async () => {
    const perTap = [];
    let last = null;
    for (const step of CHEM_FOLLOWUP.steps) {
      const { visible } = step;
      const st = walk.state;
      // The tap names its option; the server chose the option's letter.
      const label = (/^I picked [A-D]\) (.+)$/.exec(step.visible) || [])[1];
      const hit = (st.choices || []).find((c) => c.label === label);
      const m = await measure(s, perTap.length ? 0 : 1, () => chat(body(s, visible, {
        history: walk.history,
        extra: { coach: { messageId: st.messageId, cardId: st.cardId, turn: st.turn, submissionId: rid(), token: st.token, ...step.reply, ...(hit ? { choiceId: hit.id } : {}) } },
      })));
      assert.ok(!m.result.some((f) => f.type === 'coach'), 'never a second card');
      last = one(m.result, 'coach_state');
      walk.history.push({ role: 'user', content: visible }, { role: 'assistant', content: one(m.result, 'complete').reply });
      walk.state = { ...st, turn: last.turn, token: last.token, choices: last.choices || st.choices };
      perTap.push([m.calls, m.counted]);
    }
    assert.deepEqual(perTap, [[1, 0], [0, 0]]);
    assert.equal(last.status, 'finished');
    assert.ok(last.practiceOffer, 'the exchange ends with a practice offer');
    offerSkill = last.practiceOffer.skill;
  });

  test('"Show steps" (directive): 1 call, 1 counted turn, no card', async () => {
    const m = await measure(s, 1, () => chat(body(s, 'Show the steps', { history: walk.history, extra: { directive: 'show_steps' } })));
    assert.equal(one(m.result, 'coach').status, 'none');
    assert.deepEqual([m.calls, m.counted], [1, 1]);
  });

  let item = null;
  test('"Practice this" / "Try one on your own": 1 helper call and, for a question code can check, 1 for its explanation; 1 counted helper turn', async () => {
    const m = await measure(s, 2, () => post('/api/practice/items', { sessionId: s, skill: offerSkill || CHEM_SKILL, count: 1, source: { q: CHEM_FOLLOWUP.question } }));
    assert.equal(m.result.status, 200, JSON.stringify(m.result.json));
    assert.deepEqual([m.calls, m.counted], [2, 1]);
    assert.deepEqual(m.rows.map((r) => [r.route, r.call_type]), [['/api/practice/items', 'practice_item'], ['/api/practice/items', 'practice_explain']]);
    item = m.result.json.items[0];
  });

  test('grading: 0 calls; a miss\'s automatic question: 1 follow-up call, 0 turns; the worked explanation: 0', async () => {
    const response = { text: '5' };
    const g = await measure(s, 0, () => post('/api/practice/grade', { sessionId: s, submissions: [{ itemToken: item.itemToken, submissionId: rid(), response }] }));
    assert.equal(g.result.status, 200);
    assert.equal(g.result.json.results[0].correct, false, 'a miss (synthetic item, key 6 mol H₂O)');
    assert.deepEqual([g.calls, g.counted], [0, 0]);

    const f = await measure(s, 1, () => post('/api/practice/feedback', { sessionId: s, itemToken: item.itemToken, response, turn: 0 }));
    assert.equal(f.result.status, 200, JSON.stringify(f.result.json));
    assert.deepEqual([f.calls, f.counted], [1, 0], 'the opening is automatic: dollars, no turn');
    assert.equal(f.result.json.status, 'open', JSON.stringify(f.result.json));

    const reply = await measure(s, 1, () => post('/api/practice/feedback', {
      sessionId: s, itemToken: item.itemToken, response, turn: f.result.json.turn, token: f.result.json.token, text: 'I used all of the hydrogen',
    }));
    assert.equal(reply.result.status, 200, JSON.stringify(reply.result.json));
    assert.deepEqual([reply.calls, reply.counted], [1, 1], 'a student reply is a counted helper turn');

    const x = await measure(s, 0, () => post('/api/practice/feedback', { sessionId: s, itemToken: item.itemToken, response, turn: 0, explain: true }));
    assert.equal(x.result.status, 200, JSON.stringify(x.result.json));
    assert.deepEqual([x.calls, x.counted], [0, 0]);
  });

  test('five-question review (plan 3/1/1): 5 helper calls, one per question, plus one for each checked explanation, 1 counted turn; grading all five: 0', async () => {
    const m = await measure(s, 6, () => post('/api/practice/items', { sessionId: s, plan: [{ skill: CHEM_SKILL, count: 3 }, { skill: CALC_SKILL, count: 1 }, { skill: MATH_SKILL, count: 1 }], basis: 'saved' }));
    assert.equal(m.result.status, 200, JSON.stringify(m.result.json));
    assert.equal(m.result.json.items.length, 5);
    const of = (type) => m.rows.filter((r) => r.call_type === type).length;
    assert.deepEqual([of('practice_item'), of('practice_explain'), m.calls, m.counted], [5, 1, 6, 1], 'one of the mock\'s chemistry questions is left for this session, the others are counting ones');
    const g = await measure(s, 0, () => post('/api/practice/grade', {
      sessionId: s,
      submissions: m.result.json.items.map((i) => ({ itemToken: i.itemToken, submissionId: rid(), response: i.choices ? { choiceId: i.choices[0].id } : { text: '1' } })),
    }));
    assert.equal(g.result.json.results.length, 5);
    assert.deepEqual([g.calls, g.counted], [0, 0]);
  });

  test('a card that fails twice: 3 calls, 1 turn; an older app\'s "Retry question": 1 more, 0 turns', async () => {
    const r = sid();
    const first = await measure(r, 3, () => chat(body(r, `${MALFORMED.question} MOCK_SAY_B64:${b64(MALFORMED.model)}`)));
    const coach = one(first.result, 'coach');
    assert.deepEqual([coach.status, coach.reason, coach.retryToken], ['none', 'dropped', undefined]);
    assert.deepEqual([first.calls, first.counted], [3, 1]);
    const old = retryToken({ sessionId: r, messageId: coach.messageId, question: MALFORMED.question, answer: one(first.result, 'complete').reply });
    const m = await measure(r, 1, () => post('/api/coach/retry', { sessionId: r, messageId: coach.messageId, retryToken: old }));
    assert.equal(m.result.status, 200, JSON.stringify(m.result.json));
    assert.equal(m.result.json.status, 'open');
    assert.deepEqual([m.calls, m.counted], [1, 0]);
    assert.deepEqual(m.rows.map((x) => x.route), ['/api/coach/retry']);
  });

  test('metrics: cards, replies and retries are separate series; card readiness is timed', async () => {
    const after = await scrape();
    const delta = (name, labels) => metricValue(after, name, labels) - metricValue(before, name, labels);
    // Cards that opened: chemistry + calculus (the retry is not a card frame).
    assert.equal(delta('coach_card_total', { status: 'open' }), 2);
    assert.equal(delta('coach_card_total', { status: 'none', reason: 'dropped' }), 1);
    assert.equal(delta('coach_card_total', { status: 'none', reason: 'not_asked' }), 1, '"Show steps" wanted no card');
    // The two replies: open (smaller question) then finished.
    assert.equal(delta('coach_reply_total', { status: 'open' }), 1);
    assert.equal(delta('coach_reply_total', { status: 'finished' }), 1);
    assert.equal(delta('coach_retry_total', { status: 'open' }), 1);
    // One readiness observation per answer's coach frame (2 open + 2 none).
    const count = (t) => ['open', 'none'].reduce((n, st) => n + metricValue(t, 'coach_card_ready_seconds_count', { status: st }), 0);
    assert.equal(count(after) - count(before), 4);
    assert.ok(!/Chemistry|Limiting|Stoichiometry|chain rule/i.test(after.split('\n').filter((l) => l.startsWith('coach_')).join('\n')), 'no subject text in the coach series');
  });
});

describe('frameMetricLabels (pure)', () => {
  const { frameMetricLabels } = require('../lib/coach/frames');
  test('a coach frame is a card; a coach_state is a reply, never a card', () => {
    assert.deepEqual(frameMetricLabels({ type: 'coach', status: 'open' }, { card: { status: 'open' } }), { series: 'card', status: 'open', reason: 'none' });
    assert.deepEqual(frameMetricLabels({ type: 'coach_state', status: 'open' }), { series: 'reply', status: 'open' });
    assert.deepEqual(frameMetricLabels({ type: 'coach_state', status: 'finished', invalidated: true }), { series: 'reply', status: 'invalidated' });
  });
  test('"none" says why: no card was due, the model said none fits, or two tries failed', () => {
    const none = { type: 'coach', status: 'none' };
    for (const reason of ['not_asked', 'safety', 'cut_off', 'model']) assert.equal(frameMetricLabels(none, { card: { status: 'none', reason } }).reason, reason);
    assert.equal(frameMetricLabels(none, { card: { status: 'none' } }).reason, 'model');
    assert.equal(frameMetricLabels({ ...none, reason: 'dropped' }, { card: { status: 'dropped', rule: 'shape' } }).reason, 'dropped');
  });
  test('anything else is not counted', () => {
    assert.equal(frameMetricLabels(null), null);
    assert.equal(frameMetricLabels({ type: 'complete' }), null);
  });
});
