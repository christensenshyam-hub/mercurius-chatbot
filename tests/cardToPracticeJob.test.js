'use strict';

// From a card to practice, through the real server (docs/r2-fixes/
// CONTRACT-PASS1.md sections 3 and 4): an answer and its card, "Practice
// this", the card's exchange, "Try one on your own", grades. Both kinds of
// practice go through the job route. What has to agree between the two: the
// skill, the turns, the labels in the call log and the counters. The mock
// model and invented questions only.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Database = require('better-sqlite3');

const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');

const FX = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'spec-r2', 'followup-chemistry.json'), 'utf8'));
const ADMIN = `admin-${crypto.randomBytes(6).toString('hex')}`;
const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const rid = () => crypto.randomUUID();
const s = `cj_${crypto.randomBytes(12).toString('hex')}`;
const dbPath = path.join(os.tmpdir(), `merc-cardjob-${crypto.randomBytes(4).toString('hex')}.db`);

let server;
before(async () => {
  const { proc, ready } = spawnServer({
    SQLITE_PATH: dbPath, ADMIN_PASSWORD: ADMIN, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '1',
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
  });
  server = { proc, base: (await ready).base };
});
after(() => {
  try { server.proc.kill('SIGKILL'); } catch { /* gone */ }
  for (const f of [dbPath, `${dbPath}-wal`, `${dbPath}-shm`]) fs.rmSync(f, { force: true });
});

const frames = (text) => text.split('\n\n').filter((l) => l.startsWith('data: ')).map((l) => (l === 'data: [DONE]' ? { type: '[DONE]' } : JSON.parse(l.slice(6))));
const one = (list, type) => {
  const hits = list.filter((f) => f.type === type);
  assert.equal(hits.length, 1, `one ${type}: ${list.map((f) => f.type)}`);
  return hits[0];
};
async function chat(content, { history = [], coach } = {}) {
  const res = await fetch(`${server.base}/api/chat`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
    body: JSON.stringify({
      sessionId: s, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first', requestId: rid(),
      messages: [...history, { role: 'user', content }], ...(coach ? { coach } : {}),
    }),
  });
  return frames(await res.text());
}
async function post(route, body, headers = {}) {
  const res = await fetch(`${server.base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) });
  return { status: res.status, json: await res.json() };
}
/** One job, followed on its event stream to the end. → its `done` frame */
async function job(body) {
  const made = await post('/api/practice/jobs', { requestId: rid(), mode: 'practice', count: 1, ...body }, { 'X-Session-Id': s });
  assert.equal(made.status, 202, JSON.stringify(made.json));
  const res = await fetch(`${server.base}/api/practice/jobs/${made.json.jobId}/events`, { headers: { 'X-Session-Id': s } });
  const list = frames(await res.text());
  assert.equal(list[0].type, 'snapshot');
  assert.equal(list.at(-1).type, '[DONE]');
  return one(list, 'done');
}
const grade = async (item, text) => (await post('/api/practice/grade', { sessionId: s, submissions: [{ itemToken: item.itemToken, submissionId: rid(), response: { text } }] })).json.results[0];
function rows(sql, ...args) {
  const db = new Database(dbPath, { readonly: true });
  try { return db.prepare(sql).all(...args); } finally { db.close(); }
}
const calls = () => rows('SELECT * FROM usage WHERE session_id = ? AND model IS NOT NULL ORDER BY id', s);
/** The call log rows `step` added: `n` of them, and no more. */
async function logged(n, step) {
  const from = calls().length;
  const result = await step();
  await waitFor(() => calls().length - from, (k) => k >= n);
  await new Promise((r) => setTimeout(r, 150));
  return { result, log: calls().slice(from).map((u) => [u.route, u.call_type, u.retry_count, u.validation, u.answered]) };
}
async function counter(name, labels) {
  const text = await (await fetch(`${server.base}/metrics`, { headers: { 'x-admin-password': ADMIN } })).text();
  const line = text.split('\n').find((l) => l.startsWith(`${name}{`) && Object.entries(labels).every(([k, v]) => l.includes(`${k}="${v}"`)));
  return line ? Number(line.split(' ').pop()) : 0;
}

// A limiting-reactant question is one code can check: its explanation is a call
// of its own, and no turn.
const ITEM_AND_EXPLANATION = [['/api/practice/jobs', 'practice_item', 0, 'ok', 1], ['/api/practice/jobs', 'practice_explain', 0, 'ok', 0]];

describe('a card, then practice as a job', () => {
  const asked = `${FX.question} MOCK_STEP2_B64:${b64(JSON.stringify(FX.stepTwo))} MOCK_SAY_B64:${b64(FX.card)}`;
  const history = [];
  let coach;
  let first;

  test('the answer and its card: two labelled calls, one turn', async () => {
    const { result, log } = await logged(2, () => chat(asked));
    coach = one(result, 'coach');
    assert.deepEqual([coach.status, coach.bankEligible, coach.skill.skill], ['open', true, 'Limiting reactants']);
    assert.deepEqual(log, [['/api/chat', 'answer_problem', 0, null, 1], ['/api/chat', 'card', 0, 'ok', 0]]);
    history.push({ role: 'user', content: asked }, { role: 'assistant', content: one(result, 'complete').reply });
  });

  test('"Practice this": the frame\'s skill and the student\'s problem make one question on that skill', async () => {
    const { result, log } = await logged(2, () => job({ skill: coach.skill, source: { q: FX.question }, basis: 'source' }));
    assert.deepEqual([result.status, result.short, result.requested, result.items.length], ['done', false, 1, 1]);
    [first] = result.items;
    assert.deepEqual([first.index, first.origin], [0, 'practice']);
    assert.deepEqual(first.skill, coach.skill, 'the card and its practice are saved as one skill');
    assert.notEqual(first.question, FX.question);
    assert.deepEqual(log, ITEM_AND_EXPLANATION);
    assert.deepEqual(rows('SELECT request, status FROM practice_jobs WHERE session_id = ?', s), [{ request: null, status: 'done' }], 'the student\'s problem is not kept');
  });

  test('the card can still be answered after it; its offer makes another question on the same skill', async () => {
    let state = { ...coach, turn: 0, choices: coach.card.choices };
    const before = calls().length;
    for (const step of FX.steps) {
      const label = /^I picked [A-D]\) (.+)$/.exec(step.visible)[1];
      const content = step.visible;
      const fr = await chat(content, {
        history,
        coach: {
          messageId: coach.messageId, cardId: coach.card.cardId, turn: state.turn, submissionId: rid(), token: state.token,
          choiceId: state.choices.find((c) => c.label === label).id,
        },
      });
      const next = one(fr, 'coach_state');
      state = { ...next, choices: next.choices || state.choices };
      history.push({ role: 'user', content }, { role: 'assistant', content: one(fr, 'complete').reply });
    }
    assert.equal(state.status, 'finished');
    await waitFor(() => calls().length - before, (k) => k >= 1);
    assert.deepEqual(calls().slice(before).map((u) => [u.route, u.call_type, u.answered]), [['/api/chat', 'card_step2', 0]], 'two taps: no tutor call, no turn');
    assert.deepEqual(state.practiceOffer.skill, coach.skill);
    const { result, log } = await logged(2, () => job({ skill: state.practiceOffer.skill, source: { q: FX.question }, basis: 'source', avoid: [first.question] }));
    assert.equal(result.items.length, 1);
    assert.notEqual(result.items[0].question, first.question);
    assert.deepEqual(result.items[0].skill, coach.skill);
    assert.deepEqual(log, ITEM_AND_EXPLANATION);
  });

  test('its question is graded, coached and explained like any other', async () => {
    const g = await grade(first, '99');
    assert.deepEqual([g.status, g.correct, g.eligible], ['graded', false, true]);
    const { result, log } = await logged(1, () => post('/api/practice/feedback', { sessionId: s, itemToken: first.itemToken, response: { text: '99' }, turn: 0 }));
    assert.deepEqual([result.status, result.json.status], [200, 'open'], JSON.stringify(result.json));
    assert.deepEqual(log, [['/api/practice/feedback', 'practice_feedback', 0, 'ok', 0]]);
  });

  test('a question cut off once: the second try has its own row, still one turn', async () => {
    const { result, log } = await logged(2, () => job({ skill: coach.skill, source: { q: `${FX.question} MOCK_ITEM:max_tokens` } }));
    assert.equal(result.items.length, 1);
    // The brief asks for a problem code can check; this mock question isn't one, and the ledger says so.
    assert.deepEqual(log.map(([, type, tries, validation]) => [type, tries, validation]), [['practice_item', 0, 'max_tokens'], ['practice_item', 1, 'unaudited_none']]);
    assert.equal(log.filter((r) => r[4] === 1).length, 1);
  });

  test('the counters keep cards, replies and practice apart', async () => {
    assert.equal(await counter('coach_card_total', { status: 'open' }), 1);
    assert.equal(await counter('coach_reply_total', { status: 'finished' }), 1);
    assert.equal(await counter('coach_tap_total', { step: '1', result: 'incorrect' }), 1);
    assert.equal(await counter('coach_tap_total', { step: '2', result: 'correct' }), 1);
    assert.equal(await counter('coach_step_two_total', { status: 'shown' }), 1);
    assert.equal(await counter('coach_resolved_total', { by: 'student', outcome: 'correct' }), 1);
    assert.equal(await counter('practice_total', { route: 'jobs', status: 'ok' }), 3);
    assert.equal(await counter('practice_total', { route: 'items', status: 'ok' }), 0);
    assert.equal(await counter('practice_total', { route: 'grade', status: 'graded' }), 1);
    assert.equal(await counter('practice_total', { route: 'feedback', status: 'open' }), 1);
  });
});
