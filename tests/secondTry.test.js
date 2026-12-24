'use strict';

// lib/secondTry through the real server and the real SDK, against a stand-in
// for the API on 127.0.0.1 (tests/support/serverPatches TEST_MODEL_STUB): one
// failure that passes by itself never costs the student the answer. Invented
// data only.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');
const token = require('../lib/coach/token');
const grade = require('../lib/practice/grade');

const COACH_SECRET = 'second-try-secret';
token.setKey(COACH_SECRET);
const PATCHES = `--require ${JSON.stringify(path.join(__dirname, 'support', 'serverPatches.js'))}`;
const ANSWER = 'Plants look green because chlorophyll reflects green light.';
const sid = () => `again_${crypto.randomBytes(12).toString('hex')}`;

// What the stand-in does with each call of one scripted turn, in order. The
// message carries the script's name: "Why are plants green? (t1)".
const scripts = new Map(); // name → steps
const calls = new Map(); // name → [time of each call]
const OVERLOADED = { type: 'error', error: { type: 'overloaded_error', message: 'Overloaded' } };
const status = (code, headers = {}) => (res) => {
  res.writeHead(code, { 'content-type': 'application/json', ...headers });
  res.end(JSON.stringify(code === 529 ? OVERLOADED : { type: 'error', error: { type: 'api_error', message: 'Invented' } }));
};
const drop = (res) => res.destroy();
const usage = { input_tokens: 9, output_tokens: 1 };
const says = (text, { end = (send, res) => {
  send({ type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { output_tokens: 20 } });
  send({ type: 'message_stop' });
  res.end();
} } = {}) => (res, body) => {
  const message = { id: 'm', type: 'message', role: 'assistant', model: body.model, content: [], stop_reason: null, stop_sequence: null, usage };
  if (!body.stream) {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ...message, content: [{ type: 'text', text }], stop_reason: 'end_turn' }));
    return;
  }
  res.writeHead(200, { 'content-type': 'text/event-stream' });
  const send = (ev) => res.write(`event: ${ev.type}\ndata: ${JSON.stringify(ev)}\n\n`);
  send({ type: 'message_start', message });
  if (text) {
    send({ type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } });
    send({ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text } });
  }
  end(send, res);
};
const overloadedMidStream = (send, res) => { send(OVERLOADED); res.end(); };
const ok = says(ANSWER);

const api = http.createServer((req, res) => {
  let raw = '';
  req.on('data', (d) => { raw += d; });
  req.on('end', () => {
    const body = JSON.parse(raw);
    // Not under test: the card call after an answer.
    if (body.output_config?.format) { says('not json')(res, body); return; }
    const name = (JSON.stringify(body.messages).match(/\((t\d+)\)/) || [])[1];
    const steps = scripts.get(name);
    if (!steps) { ok(res, body); return; } // the server warming its cache
    const mine = calls.get(name);
    mine.push(Date.now());
    (steps[mine.length - 1] || status(418))(res, body);
  });
});

let server;
const dbPath = path.join(os.tmpdir(), `merc-again-${crypto.randomBytes(4).toString('hex')}.db`);
before(async () => {
  await new Promise((r) => { api.listen(0, '127.0.0.1', r); });
  const { proc, ready } = spawnServer({
    SQLITE_PATH: dbPath, COACH_SECRET, USE_UNIFIED_PROMPT: '1', NODE_OPTIONS: PATCHES, TEST_MODEL_STUB: `http://127.0.0.1:${api.address().port}`,
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
  });
  server = { proc, base: (await ready).base };
});
after(() => {
  server?.proc.kill('SIGKILL');
  api.closeAllConnections();
  api.close();
  for (const f of [dbPath, `${dbPath}-wal`, `${dbPath}-shm`]) fs.rmSync(f, { force: true });
});

let n = 0;
function scripted(...steps) {
  n += 1;
  scripts.set(`t${n}`, steps);
  calls.set(`t${n}`, []);
  return `t${n}`;
}
async function turn(name, { streamed = true, signal, ...o } = {}) {
  const s = sid();
  const res = await fetch(`${server.base}/api/chat`, {
    method: 'POST', signal,
    headers: { 'Content-Type': 'application/json', ...(streamed ? { Accept: 'text/event-stream' } : {}) },
    body: JSON.stringify({
      sessionId: s, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first',
      requestId: crypto.randomUUID(), messages: [{ role: 'user', content: `Why are plants green? (${name})` }], ...o,
    }),
  });
  if (!streamed) return { s, status: res.status, json: await res.json() };
  const frames = (await res.text()).split('\n').filter((l) => l.startsWith('data: {')).map((l) => JSON.parse(l.slice(6)));
  return { s, frames, types: frames.map((f) => f.type).filter((t) => t !== 'delta') };
}
function rows(s, type = 'answer') {
  const Database = require('better-sqlite3');
  const db = new Database(dbPath, { readonly: true, fileMustExist: true });
  try {
    return db.prepare('SELECT status, error_kind, retry_count, sdk_retries, answered FROM usage WHERE session_id = ? AND call_type = ? ORDER BY id').all(s, type).map((r) => Object.values(r));
  } finally { db.close(); }
}
const ledger = (s, count, type) => waitFor(() => rows(s, type), (r) => r.length >= count);

async function answered(name, kind) {
  const { s, frames, types } = await turn(name);
  assert.deepEqual(types, ['answer_done', 'coach', 'complete']);
  assert.equal(frames.filter((f) => f.type === 'delta').map((f) => f.text).join(''), ANSWER);
  assert.equal(frames.at(-1).reply, ANSWER);
  assert.equal(calls.get(name).length, 2);
  assert.deepEqual(await ledger(s, 2), [['error', kind, 0, 0, 0], ['ok', null, 1, 0, 1]], 'both on the ledger, one turn used');
}
async function failed(name, count) {
  const { s, frames, types } = await turn(name);
  assert.deepEqual(types, ['error']);
  assert.equal(frames.at(-1).code, 'upstream_error');
  assert.equal(calls.get(name).length, count);
  assert.deepEqual((await ledger(s, count)).map((r) => [r[0], r[2], r[4]]), Array.from({ length: count }, (_, i) => ['error', i, 0]), 'no turn used');
}

describe('an answer-first turn: one failure, then the whole answer', () => {
  test('overloaded (529)', () => answered(scripted(status(529), ok), 'overloaded'));
  test('a server error (500)', () => answered(scripted(status(500), ok), 'http_500'));
  test('overloaded inside the stream, before any text', () => answered(scripted(says('', { end: overloadedMidStream }), ok), 'overloaded'));
  test('a dropped connection', async () => {
    const name = scripted(drop, ok);
    const { types, frames } = await turn(name);
    assert.deepEqual([types, frames.at(-1).reply, calls.get(name).length], [['answer_done', 'coach', 'complete'], ANSWER, 2]);
  });
  test('a rate limit (429) waits as long as it says', async () => {
    const name = scripted(status(429, { 'retry-after': '1' }), ok);
    await answered(name, 'rate_limited');
    const [first, second] = calls.get(name);
    assert.ok(second - first >= 990, `${second - first} ms`);
  });
  test('the JSON form', async () => {
    const name = scripted(status(529), ok);
    const r = await turn(name, { streamed: false });
    assert.deepEqual([r.status, r.json.reply, calls.get(name).length], [200, ANSWER, 2]);
    assert.deepEqual(await ledger(r.s, 2), [['error', 'overloaded', 0, 0, 0], ['ok', null, 1, 0, 1]]);
  });
});

describe('no second try', () => {
  test('a third: two failures are the error the student sees', () => failed(scripted(status(529), status(529), ok), 2));
  test('a wait that does not fit the time limit', () => failed(scripted(status(429, { 'retry-after': '60' }), ok), 1));
  test('a request that would fail again (400)', () => failed(scripted(status(400), ok), 1));
  test('text is on the screen: an answer never starts twice', async () => {
    const name = scripted(says('Plants look green. Because', { end: overloadedMidStream }), ok);
    const { types } = await turn(name);
    assert.equal(types.at(-1), 'error');
    assert.equal(calls.get(name).length, 1);
  });
  test('the student left while it waited', async () => {
    const name = scripted(status(529, { 'retry-after': '1' }), ok);
    const left = new AbortController();
    const gone = turn(name, { signal: left.signal });
    await waitFor(() => calls.get(name).length, (c) => c === 1);
    left.abort();
    await assert.rejects(gone);
    await new Promise((r) => { setTimeout(r, 1300); });
    assert.equal(calls.get(name).length, 1);
  });
});

test('a turn that is not answer-first is retried by the SDK, as before', async () => {
  const name = scripted(status(529), ok);
  const { s, types } = await turn(name, { tutoring: 'guide_first' });
  assert.deepEqual([types.at(-1), calls.get(name).length], ['complete', 2]);
  assert.deepEqual(await ledger(s, 1), [['ok', null, 0, 1, 1]]);
});

test('practice feedback', async () => {
  const { s } = await turn(scripted(ok)); // a session the server knows
  const said = { v: 1, assessment: 'incorrect', outcome: 'continue', verdict: 'Look at the step again.', question: 'What do you do with equal groups?', choices: [{ id: 'a', label: 'Multiply' }, { id: 'b', label: 'Add once' }], key: 'a' };
  const name = scripted(status(529), says(JSON.stringify(said)));
  const item = { responseType: 'numeric', question: `Seven rows hold eight seats each. How many seats? (${name})`, answer: { value: 56, unit: '', tolerance: {} }, explanation: '7 × 8 = 56.', hint: null };
  const itemToken = grade.sealItem({ item, itemId: grade.newItemId(), origin: 'practice', skill: { subject: 'Math', topic: '', skill: 'Products', objective: 'Multiply.' }, sessionId: s });
  const post = async (route, body) => (await fetch(`${server.base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ sessionId: s, ...body }) })).json();
  await post('/api/practice/grade', { submissions: [{ itemToken, submissionId: crypto.randomUUID(), response: { text: '54' } }] });
  const r = await post('/api/practice/feedback', { itemToken, response: { text: '54' }, turn: 0 });
  assert.deepEqual([r.status, r.verdict, calls.get(name).length], ['open', said.verdict, 2], JSON.stringify(r));
  assert.deepEqual((await ledger(s, 2, 'practice_feedback')).map((x) => [x[0], x[2]]), [['error', 0], ['ok', 1]]);
});
