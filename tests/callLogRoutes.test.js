'use strict';

// The call log end to end (docs/r2-fixes/CALL_LOG.md): the real server with
// ANTHROPIC_MOCK=1, then its SQLite ledger. Each route labels its call and
// reports what it made of the reply. Invented data only.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');
const token = require('../lib/coach/token');
const { retryToken } = require('../lib/coach/frames');

const fixture = (name) => JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'spec-r2', name), 'utf8'));
const CHEM = fixture('chemistry-limiting.json');
const MALFORMED = fixture('malformed-card.json');
const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const sid = () => `log_${crypto.randomBytes(12).toString('hex')}`;
const rid = () => crypto.randomUUID();

// The token key, so a test can mint a "Retry question" token as an older
// server did.
const COACH_SECRET = 'call-log-routes-secret';
token.setKey(COACH_SECRET);

// Never the club site.
const NO_FEEDS = { CLUB_EVENTS_URL: 'http://127.0.0.1:1/events-data.json', CLUB_BLOG_URL: 'http://127.0.0.1:1/blog-content.json' };
const dbPath = path.join(os.tmpdir(), `merc-calllog-routes-${crypto.randomBytes(4).toString('hex')}.db`);
let proc;
let base;
let ledger;
let stdout = '';

before(async () => {
  const server = spawnServer({ SQLITE_PATH: dbPath, COACH_SECRET, LOG_LEVEL: 'info', SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', TUTOR_MODEL: 'claude-sonnet-5-5', ...NO_FEEDS });
  proc = server.proc;
  proc.stdout.on('data', (c) => { stdout += c; });
  ({ base } = await server.ready);
  const Database = require('better-sqlite3');
  ledger = new Database(dbPath, { readonly: true });
});
after(() => {
  if (ledger) ledger.close();
  if (proc) proc.kill('SIGKILL');
  for (const s of ['', '-wal', '-shm']) fs.rmSync(dbPath + s, { force: true });
});

const post = async (route, payload, accept = 'application/json') => {
  const res = await fetch(`${base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: accept }, body: JSON.stringify(payload) });
  return { status: res.status, text: await res.text() };
};
const chat = (sessionId, content, { capabilities = ['blocks_v1', 'platform_ios', 'coach_v1'], accept = 'text/event-stream', history = [] } = {}) => post('/api/chat', {
  sessionId, responseMode: 'concise', capabilities, tutoring: 'answer_first', requestId: rid(), messages: [...history, { role: 'user', content }],
}, accept);
const say = (f) => `${f.question} MOCK_SAY_B64:${b64(f.model)}`;
const rows = (sessionId, n) => waitFor(
  () => ledger.prepare('SELECT * FROM usage WHERE session_id = ? AND model IS NOT NULL ORDER BY id').all(sessionId),
  (list) => list.length >= n,
);
const MATH = { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply two whole numbers.' };
const item = (a, b, o = {}) => ({ responseType: 'numeric', question: `What is ${a} times ${b}?`, answer: { value: a * b, unit: '' }, explanation: `${a} × ${b} = ${a * b}.`, ...o });
const played = (v) => (typeof v === 'string' ? v : JSON.stringify(v));
const practice = (sessionId, count, first, repair) => post('/api/practice/items', {
  sessionId, skill: MATH, count,
  source: { q: [`MOCK_PRACTICE_B64:${b64(played(first))}`, repair ? `MOCK_PRACTICE_REPAIR_B64:${b64(played(repair))}` : ''].join(' ') },
});

describe('what each route writes', () => {
  test('a chat answer and its card: settings, first text, stop reason, each with its own check', async () => {
    const s = sid();
    assert.equal((await chat(s, say(CHEM))).status, 200);
    const [row, card] = await rows(s, 2);
    assert.deepEqual([row.call_type, row.validation, row.stop_reason, row.effort, row.thinking, row.retry_count], ['answer_problem', null, 'end_turn', 'medium', 'adaptive', 0], 'a problem turn thinks; nothing in an answer is checked');
    assert.deepEqual([card.call_type, card.route, card.kind, card.validation, card.stop_reason, card.effort, card.answered], ['card', '/api/chat', 'helper', 'ok', 'end_turn', 'low', 0]);
    assert.deepEqual([row.model, card.model], ['claude-sonnet-5-5', 'claude-haiku-5-5']);
    assert.equal(card.trace_id, row.trace_id);
    assert.ok(row.max_tokens > 0 && row.ttft_ms >= 0 && row.first_event_ms <= row.ttft_ms);
    assert.ok(row.first_token_ms != null, 'the student-side time is still there');
    assert.match(row.prompt_version, /^answer-1\.[0-9a-f]{8}$/);
    assert.match(card.prompt_version, /^card-5\.[0-9a-f]{8}$/);
    assert.match(row.device_hash, /^[0-9a-f]{16}$/);
  });

  test('a card that failed, and its "Retry question"', async () => {
    const s = sid();
    const r = await chat(s, say(MALFORMED));
    const frame = r.text.split('\n').filter((l) => l.startsWith('data: {')).map((l) => JSON.parse(l.slice(6))).find((f) => f.type === 'coach');
    assert.deepEqual([frame.status, frame.reason], ['none', 'dropped']);
    const old = retryToken({ sessionId: s, messageId: frame.messageId, question: MALFORMED.question, answer: '100 °C' });
    assert.equal((await post('/api/coach/retry', { sessionId: s, messageId: frame.messageId, retryToken: old, requestId: rid() })).status, 200);
    const list = await rows(s, 4);
    assert.deepEqual(list.map((x) => [x.call_type, x.route, x.retry_count, x.validation]), [
      ['answer', '/api/chat', 0, null], ['card', '/api/chat', 0, 'malformed'], ['card', '/api/chat', 1, 'malformed'], ['card', '/api/coach/retry', 0, 'ok'],
    ]);
  });

  test('a card reply reports its outcome block, streamed and in the JSON form', async () => {
    for (const accept of ['text/event-stream', 'application/json']) {
      const s = sid();
      const opened = await chat(s, say(CHEM), { accept });
      const frame = accept === 'application/json' ? JSON.parse(opened.text).coach
        : opened.text.split('\n').filter((l) => l.startsWith('data: {')).map((l) => JSON.parse(l.slice(6))).find((f) => f.type === 'coach');
      const text = `I would guess. MOCK_SAY_B64:${b64('Not quite.\n\n<merc_outcome>{bad</merc_outcome>')}`;
      const r = await post('/api/chat', {
        sessionId: s, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first', requestId: rid(),
        messages: [{ role: 'user', content: CHEM.question }, { role: 'assistant', content: 'An answer.' }, { role: 'user', content: text }],
        coach: { messageId: frame.messageId, cardId: frame.card.cardId, turn: 0, submissionId: rid(), token: frame.token, text },
      }, accept);
      assert.equal(r.status, 200, r.text);
      assert.match(r.text, /"type":"coach_state"/);
      assert.doesNotMatch(r.text, /outcome_|failedCheck/);
      assert.deepEqual((await rows(s, 3)).map((x) => [x.call_type, x.validation]), [['answer_problem', null], ['card', 'ok'], ['answer_problem', 'outcome_malformed']], accept);
    }
  });

  test('fact-check and analyze: ok, malformed (no JSON, or JSON that breaks) and crisis', async () => {
    const CRISIS = 'MOCK_REPLY:I am glad you told me. Call or text 988, or text HOME to 741741.';
    for (const [route, type, field] of [['/api/factcheck', 'factcheck', 'claim'], ['/api/analyze', 'analyze', 'aiOutput']]) {
      const s = sid();
      const status = [];
      for (const text of ['Computers can add.', 'MOCK_REPLY:just words', 'MOCK_REPLY:{bad}', CRISIS]) {
        const r = await post(route, { sessionId: s, [field]: text });
        status.push([r.status, JSON.parse(r.text).error]);
      }
      assert.deepEqual(status.slice(0, 3), [[200, undefined], [500, 'parse_error'], [500, 'api_error']], route);
      const list = await rows(s, 4);
      assert.deepEqual(list.map((x) => [x.call_type, x.status, x.validation]), ['ok', 'malformed', 'malformed', 'crisis'].map((v) => [type, 'ok', v]));
    }
  });

  test('the briefing: ok, and a reply with no JSON', async () => {
    const briefing = (at, s) => fetch(`${at}/api/pre-briefing`, { headers: { 'X-Session-Id': s } });
    const s = sid();
    assert.equal((await briefing(base, s)).status, 200);
    assert.deepEqual((await rows(s, 1)).map((x) => [x.call_type, x.validation]), [['briefing', 'ok']]);
    // Its request holds no student text to script, so a server whose model
    // answers nothing.
    const other = spawnServer({ SQLITE_PATH: dbPath, MOCK_SCENARIO: 'refusal', IP_DAILY_NEW_SESSIONS: '1000', LOG_LEVEL: 'info', ...NO_FEEDS });
    other.proc.stdout.on('data', (c) => { stdout += c; });
    try {
      const bad = sid();
      const r = await briefing((await other.ready).base, bad);
      assert.deepEqual([r.status, (await r.json()).error], [500, 'parse_error']);
      assert.deepEqual((await rows(bad, 1)).map((x) => [x.call_type, x.status, x.validation]), [['briefing', 'ok', 'malformed']]);
      // Its log line comes after the row: let it arrive before the server goes.
      const trace = ledger.prepare('SELECT trace_id FROM usage WHERE session_id = ?').get(bad).trace_id;
      await waitFor(() => stdout.split('\n').some((l) => l.includes('"msg":"model call"') && l.includes(trace)), Boolean);
    } finally {
      other.proc.kill('SIGKILL');
    }
  });

  test('the JSON form reports the same; a client with no card reports nothing', async () => {
    const s = sid();
    await chat(s, say(CHEM), { accept: 'application/json' });
    await chat(s, 'What is a token?', { capabilities: ['blocks_v1', 'platform_ios'] });
    assert.deepEqual((await rows(s, 3)).map((x) => [x.call_type, x.validation]), [['answer_problem', null], ['card', 'ok'], ['answer', null]]);
  });

  test('practice questions: the failed rule, then the second try as a retry', async () => {
    const s = sid();
    const r = await practice(s, 1, { items: [item(7, 8, { explanation: '7 × 8 = 54.' })] }, { items: [item(7, 8)] });
    assert.equal(r.status, 200, r.text);
    const list = await rows(s, 2);
    assert.deepEqual(list.map((x) => [x.call_type, x.validation, x.retry_count, x.max_tokens]), [
      ['practice_item', 'false_math', 0, 2000], ['practice_item', 'ok', 1, 2000],
    ]);
    assert.deepEqual([list[0].model, list[0].effort, list[0].thinking], ['claude-haiku-5-5', 'low', 'disabled']);
    assert.match(list[0].prompt_version, /^practice-item-5\./);
  });

  test('practice questions: a row for each, and a reply that is not JSON', async () => {
    const s = sid();
    await practice(s, 2, { items: [item(7, 8), item(6, 9, { explanation: 'Because it is so.' })] }, { items: [item(6, 9)] });
    assert.deepEqual((await rows(s, 3)).map((x) => x.validation).sort(), ['explanation', 'ok', 'ok']);
    const bad = sid();
    const r = await practice(bad, 1, 'just words', 'more words');
    assert.equal(r.status, 422);
    assert.deepEqual((await rows(bad, 2)).map((x) => x.validation), ['malformed', 'malformed']);
  });

  test('practice feedback: its own model and settings', async () => {
    const s = sid();
    const [it] = JSON.parse((await practice(s, 1, { items: [item(7, 8)] })).text).items;
    const r = await post('/api/practice/feedback', { sessionId: s, itemToken: it.itemToken, response: { text: '54' }, turn: 0 });
    assert.equal(r.status, 200, r.text);
    const row = (await rows(s, 2)).find((x) => x.call_type === 'practice_feedback');
    assert.deepEqual([row.model, row.effort, row.thinking, row.max_tokens, row.validation], ['claude-haiku-5-5', 'low', 'adaptive', 1200, 'ok']);
    assert.match(row.prompt_version, /^practice-feedback-1\./);
  });

  test('a quiz', async () => {
    const s = sid();
    const first = await chat(s, 'What is a token?', { capabilities: [] });
    assert.equal(first.status, 200);
    await chat(s, 'And what is a model?', { capabilities: [] });
    const r = await post('/api/quiz', { sessionId: s });
    assert.equal(r.status, 200, r.text);
    const quiz = (await rows(s, 3)).find((x) => x.call_type === 'quiz');
    assert.deepEqual([quiz.validation, quiz.stop_reason, quiz.retry_count], ['ok', 'end_turn', 0]);
  });
});

test('one "model call" log line per row, with no session id, device hash or message text', async () => {
  const all = ledger.prepare('SELECT session_id, device_hash FROM usage WHERE model IS NOT NULL').all();
  const lines = await waitFor(
    () => stdout.split('\n').filter((l) => l.includes('"msg":"model call"')).map((l) => JSON.parse(l)),
    (list) => list.length >= all.length,
  );
  assert.equal(lines.length, all.length);
  assert.ok(lines.every((l) => l.call_type && l.call_type !== 'other'), 'every call site is labelled');
  const text = JSON.stringify(lines);
  for (const { session_id: s, device_hash: d } of all) {
    if (s) assert.ok(!text.includes(s));
    if (d) assert.ok(!text.includes(d));
  }
  for (const words of ['MOCK_', CHEM.question.slice(0, 20), 'What is a token', '7 × 8']) assert.ok(!text.includes(words), words);
});

test("the stats script reads the server's ledger", async () => {
  const stats = await import('../scripts/call-stats.mjs');
  const summary = stats.summarize(stats.readSqlite(dbPath, 0));
  const answers = summary.types.find((t) => t.type === 'answer');
  const items = summary.types.find((t) => t.type === 'practice_item');
  assert.ok(answers.ttftMs.p50 !== null && answers.totalMs.p95 !== null);
  assert.ok(items.ttftMs.p50 !== null);
  assert.equal(items.retried, 3);
  assert.equal(items.failures, 4, 'explanation twice, malformed twice');
  assert.ok(!summary.types.some((t) => t.type === 'other' || t.type === '(unlabelled)'));
});
