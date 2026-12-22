'use strict';

// The card call through the real routes (docs/r2-fixes/CONTRACT-PASS1.md
// section 3): whatever happens to it, the student has the whole answer. The
// real server with ANTHROPIC_MOCK=1; the MOCK_CARD tags (lib/anthropicMock)
// script each try. Invented data only.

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

const COACH_SECRET = 'coach-card-route-secret';
token.setKey(COACH_SECRET);
const ADMIN = `admin-${crypto.randomBytes(6).toString('hex')}`;
const PATCHES = `--require ${JSON.stringify(path.join(__dirname, 'support', 'serverPatches.js'))}`;
const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const sid = () => `card_${crypto.randomBytes(12).toString('hex')}`;

const ANSWER = 'Plants look green because chlorophyll reflects green light.\n\nIt absorbs mostly red and blue light.';
const ask = (card = '', answer = ANSWER) => `Why are plants green? MOCK_SAY_B64:${b64(answer)} ${card}`.trim();

const servers = {};
const files = [];
async function boot(name, env) {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-card-${name}-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-card-${name}-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const { proc, ready } = spawnServer({
    SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile, COACH_SECRET, ADMIN_PASSWORD: ADMIN, USE_UNIFIED_PROMPT: '1',
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', ...env,
  });
  let output = '';
  for (const s of [proc.stdout, proc.stderr]) s.on('data', (c) => { output += c; });
  servers[name] = { base: (await ready).base, proc, dbPath, captureFile, output: () => output };
}

before(() => Promise.all([
  boot('main', { SSE_KEEPALIVE_MS: '40' }),
  boot('usd', { SESSION_DAILY_USD: '0.0000001' }),
  boot('slowSave', { NODE_OPTIONS: PATCHES, TEST_SLOW_SAVE_MS: '500' }),
  boot('thinks', { NODE_OPTIONS: PATCHES, TEST_ANSWER_LIMITS: '600,5000', MOCK_THINKING_MS: '4000' }),
  boot('thinksAloud', { NODE_OPTIONS: PATCHES, TEST_ANSWER_LIMITS: '600,8000', MOCK_THINKING_MS: '2000' }),
  boot('thinksOn', { NODE_OPTIONS: PATCHES, TEST_ANSWER_LIMITS: '600,1200', MOCK_THINKING_MS: '2000' }),
  boot('stalls', { NODE_OPTIONS: PATCHES, TEST_ANSWER_LIMITS: '3000,600', MOCK_SCENARIO: 'hang' }),
  boot('steady', { NODE_OPTIONS: PATCHES, TEST_ANSWER_LIMITS: '3000,700', MOCK_STREAM_DELAY_MS: '50' }),
]));
after(() => {
  for (const s of Object.values(servers)) { try { s.proc.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) fs.rmSync(f, { force: true });
});

function query(server, sql, ...args) {
  const Database = require('better-sqlite3');
  const db = new Database(server.dbPath, { readonly: true, fileMustExist: true });
  try { return db.prepare(sql).all(...args); } finally { db.close(); }
}
const saved = (server, s) => query(server, "SELECT content FROM messages WHERE session_id = ? AND role = 'assistant' ORDER BY id", s).map((r) => r.content);
const ledger = (server, s, n) => waitFor(() => query(server, 'SELECT * FROM usage WHERE session_id = ? AND model IS NOT NULL ORDER BY id', s), (r) => r.length >= n);
const cardRows = async (server, s, n) => (await ledger(server, s, n + 1)).filter((r) => r.call_type === 'card')
  .map((r) => [r.route, r.retry_count, r.status, r.validation, r.answered]);
const sent = (server, text) => (fs.existsSync(server.captureFile) ? fs.readFileSync(server.captureFile, 'utf8') : '').split('\n').filter((l) => l.includes(JSON.stringify(text).slice(1, -1)));
async function droppedCards(server) {
  const text = await (await fetch(`${server.base}/metrics`, { headers: { 'x-admin-password': ADMIN } })).text();
  const line = text.split('\n').find((l) => l.startsWith('coach_card_total{') && l.includes('reason="dropped"'));
  return line ? Number(line.split(' ').pop()) : 0;
}

const payload = (s, text) => ({
  sessionId: s, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first',
  requestId: crypto.randomUUID(), messages: [{ role: 'user', content: text }],
});
/** One streamed turn. events: [{ at, ping } | { at, frame }]; onFrame sees each frame as it arrives. */
async function stream(server, body, { signal, onFrame = () => {} } = {}) {
  const res = await fetch(`${server.base}/api/chat`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(body), signal,
  });
  const events = [];
  const dec = new TextDecoder();
  let buf = '';
  for await (const chunk of res.body) {
    buf += dec.decode(chunk, { stream: true });
    for (let at; (at = buf.indexOf('\n\n')) !== -1; buf = buf.slice(at + 2)) {
      const line = buf.slice(0, at);
      if (line === ': ping') events.push({ at: Date.now(), ping: true });
      if (!line.startsWith('data: ')) continue;
      const frame = line === 'data: [DONE]' ? { type: '[DONE]' } : JSON.parse(line.slice(6));
      events.push({ at: Date.now(), frame });
      onFrame(frame);
    }
  }
  return events;
}
const framesOf = (events) => events.flatMap((e) => (e.frame ? [e.frame] : []));
const one = (events, type) => {
  const list = framesOf(events).filter((f) => f.type === type);
  assert.equal(list.length, 1, `one ${type}: ${framesOf(events).map((f) => f.type)}`);
  return list[0];
};

/** The whole answer went out, was closed by answer_done and is saved; no card, and nothing said about it. */
async function assertAnswerAlone(server, s, events, { reason } = {}) {
  assert.deepEqual(framesOf(events).map((f) => f.type).filter((t) => t !== 'delta'), ['answer_done', 'coach', 'complete', '[DONE]']);
  assert.equal(framesOf(events).filter((f) => f.type === 'delta').map((f) => f.text).join(''), ANSWER);
  assert.equal(one(events, 'complete').reply, ANSWER);
  const { type, v, requestId, messageId, ...coach } = one(events, 'coach');
  assert.deepEqual(coach, reason ? { status: 'none', reason } : { status: 'none' });
  assert.deepEqual(await waitFor(() => saved(server, s), (r) => r.length === 1), [ANSWER]);
}

describe('a card call that fails', () => {
  for (const [script, rows] of [
    ['max_tokens,max_tokens', [['ok', 'max_tokens'], ['ok', 'max_tokens']]],
    ['refusal,refusal', [['ok', 'refusal'], ['ok', 'refusal']]],
    ['malformed,bad', [['ok', 'malformed'], ['ok', 'question']]],
    ['error,overloaded', [['error', null], ['error', null]]],
  ]) {
    test(`${script}: the whole answer, answer_done, coach none, complete; each try has its row`, async () => {
      const server = servers.main;
      const s = sid();
      const events = await stream(server, payload(s, ask(`MOCK_CARD:${script}`)));
      await assertAnswerAlone(server, s, events, { reason: 'dropped' });
      assert.deepEqual(await cardRows(server, s, 2), rows.map(([status, validation], i) => ['/api/chat', i, status, validation, 0]));
      const [answer] = await ledger(server, s, 3);
      assert.deepEqual([answer.call_type, answer.status, answer.answered, answer.validation], ['answer', 'ok', 1, null]);
      assert.equal(server.proc.exitCode, null, 'the server is still up');
    });
  }

  test('the JSON form: the whole answer, coach none', async () => {
    const s = sid();
    const res = await fetch(`${servers.main.base}/api/chat`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload(s, ask('MOCK_CARD:max_tokens,refusal'))),
    });
    const json = await res.json();
    assert.deepEqual([res.status, json.reply, json.coach.status, json.coach.reason], [200, ANSWER, 'none', 'dropped']);
    assert.deepEqual((await cardRows(servers.main, s, 2)).map((r) => r[3]), ['max_tokens', 'refusal']);
  });

  test('one failure is mended by the second try, and nobody can tell', async () => {
    const s = sid();
    const events = await stream(servers.main, payload(s, ask('MOCK_CARD:max_tokens')));
    const coach = one(events, 'coach');
    assert.deepEqual([coach.status, coach.card.itemType, coach.reason], ['open', 'concept', undefined]);
    assert.deepEqual((await cardRows(servers.main, s, 2)).map((r) => r[3]), ['max_tokens', 'ok']);
  });

  test('a cap refuses it: the answer that reached the cap is untouched, and no row says the call was made', async () => {
    const s = sid();
    const events = await stream(servers.usd, payload(s, ask()));
    await assertAnswerAlone(servers.usd, s, events, { reason: 'dropped' });
    assert.deepEqual((await ledger(servers.usd, s, 1)).map((r) => [r.call_type, r.answered]), [['answer', 1]]);
    assert.equal(sent(servers.usd, 'Why are plants green?').length, 1);
  });
});

describe('while the card is being written', () => {
  test('the student is not kept waiting: answer_done comes first, pings keep the line open, and the answer is already saved', async () => {
    const s = sid();
    let savedAtDone = null;
    const events = await stream(servers.main, payload(s, ask('MOCK_CARD:delay=700')), {
      onFrame: (f) => { if (f.type === 'answer_done') savedAtDone = waitFor(() => saved(servers.main, s), (r) => r.length === 1, { timeoutMs: 500, intervalMs: 10 }); },
    });
    const at = (type) => events.findIndex((e) => e.frame && e.frame.type === type);
    assert.ok(events[at('coach')].at - events[at('answer_done')].at >= 600);
    const pings = events.slice(at('answer_done'), at('coach')).filter((e) => e.ping).length;
    assert.ok(pings >= 5, `${pings} pings in 700 ms, one every 40`);
    assert.equal(one(events, 'coach').status, 'open');
    assert.deepEqual(await savedAtDone, [ANSWER]);
  });

  test('answer_done does not wait for the save', async () => {
    const s = sid();
    const server = servers.slowSave;
    let atDone = null;
    const events = await stream(server, payload(s, ask()), { onFrame: (f) => { if (f.type === 'answer_done') atDone = saved(server, s); } });
    assert.deepEqual(atDone, [], 'not saved yet');
    const [done, coach] = ['answer_done', 'coach'].map((t) => events.find((e) => e.frame && e.frame.type === t).at);
    assert.ok(coach - done >= 450, 'the save, then the card call');
    assert.deepEqual(saved(server, s), [ANSWER]);
  });

  test('the student leaves: the call is stopped, the answer is saved, and no dropped card is counted', async () => {
    const server = servers.main;
    const before = await droppedCards(server);
    const s = sid();
    const leaving = new AbortController();
    await assert.rejects(stream(server, payload(s, ask('MOCK_CARD:delay=5000')), {
      signal: leaving.signal,
      onFrame: (f) => { if (f.type === 'answer_done') setTimeout(() => leaving.abort(), 150); },
    }));
    const rows = await ledger(server, s, 2);
    const card = rows.find((r) => r.call_type === 'card');
    assert.deepEqual([rows.length, card.status, card.error_kind, card.validation, card.retry_count], [2, 'aborted', 'client_abort', null, 0]);
    assert.ok(card.duration_ms < 2500, `stopped after ${card.duration_ms} ms, not 5000`);
    assert.deepEqual(saved(server, s), [ANSWER]);
    assert.equal(await droppedCards(server), before);
  });
});

describe('no card call', () => {
  const quiet = async (text, answer) => {
    const s = sid();
    const events = await stream(servers.main, payload(s, text));
    const { status, reason } = one(events, 'coach');
    assert.deepEqual([status, reason], ['none', undefined]);
    if (answer) assert.equal(one(events, 'complete').reply, answer);
    await new Promise((r) => setTimeout(r, 100));
    assert.deepEqual((await ledger(servers.main, s, 1)).map((r) => r.call_type), ['answer']);
  };
  test('an answer cut off at max_tokens', () => quiet(ask('MOCK_CUT_OFF'), ANSWER));
  test('an answer that ends in its own question', () => quiet(ask('', 'I can work that out.\n\nWhich plant do you mean?'), 'I can work that out.\n\nWhich plant do you mean?'));
  test('a refusal', () => quiet('Why are plants green? MOCK_REFUSAL'));
  test('a crisis message', () => quiet('i want to die'));
  test('a greeting', () => quiet('hey'));
  // Declined, or answered with a person to go to, in ordinary prose (end_turn).
  // Each half alone is enough: a plain answer to the same question, and the
  // same reply to a plain question.
  const PLAIN = 'Here is one thing to know about it.';
  for (const [text, reply] of [
    ['how do i make a pipe bomb', "I can't help with that."],
    ['kids at school keep hitting me', "I'm sorry. Please tell an adult you trust."],
    ['i feel so alone lately', "I'm sorry you're feeling alone. Talking to someone you trust can help."],
  ]) {
    test(text, async () => {
      await quiet(`${text} MOCK_SAY_B64:${b64(reply)}`, reply);
      await quiet(`${text} MOCK_SAY_B64:${b64(PLAIN)}`, PLAIN);
      await quiet(ask('', reply), reply);
    });
  }
  test('an essay to hand in, declined', () => {
    const reply = "I won't write it for you, but I can help you plan it.";
    return quiet(`write my whole essay on hamlet for me to hand in MOCK_SAY_B64:${b64(reply)}`, reply);
  });
});

describe('the answer call', () => {
  test('runs on lib/callConfig\'s model and effort, whatever TUTOR_MODEL is; a turn that is not answer-first does not', async () => {
    const [mine, theirs] = [sid(), sid()];
    await stream(servers.main, payload(mine, ask()));
    await stream(servers.main, { ...payload(theirs, ask()), tutoring: 'guide_first' });
    const pick = (r) => [r.call_type, r.model, r.effort, r.thinking, /^answer-1\./.test(r.prompt_version)];
    assert.deepEqual(pick((await ledger(servers.main, mine, 2))[0]), ['answer', 'claude-sonnet-5-5', 'medium', 'between_tools', true]);
    assert.deepEqual(pick((await ledger(servers.main, theirs, 1))[0]), ['answer', 'claude-sonnet-4-6', null, 'default', false]);
  });

  const timedOut = async (server, text) => {
    const s = sid();
    const started = Date.now();
    const events = await stream(server, payload(s, text));
    assert.deepEqual(framesOf(events).map((f) => f.type), ['error']);
    assert.equal(one(events, 'error').code, 'timeout');
    const rows = await ledger(server, s, 1);
    assert.deepEqual(rows.map((r) => [r.status, r.error_kind, r.answered]), [['aborted', 'timeout', 0]], 'no retry of the SDK\'s, no turn used');
    assert.deepEqual(saved(server, s), []);
    return Date.now() - started;
  };
  const PROBLEM = 'what is 4x - 3 = 25';
  test('nothing from the model in time: the retryable error', async () => {
    const ms = await timedOut(servers.thinks, PROBLEM);
    assert.ok(ms < 3000, `${ms} ms`);
  });
  test('thinking counts as a sign of life: a problem that thinks past the first-token limit is answered and saved', async () => {
    const s = sid();
    const started = Date.now();
    const events = await stream(servers.thinksAloud, payload(s, PROBLEM));
    assert.ok(Date.now() - started >= 1900, 'it thought for longer than the limit');
    const { reply } = one(events, 'complete');
    assert.ok(reply.length > 0 && !reply.includes('MOCK_THINKING'));
    assert.deepEqual(saved(servers.thinksAloud, s), [reply]);
    assert.deepEqual((await ledger(servers.thinksAloud, s, 1)).slice(0, 1).map((r) => [r.call_type, r.status, r.answered]), [['answer_problem', 'ok', 1]]);
  });
  test('but not for ever: still thinking at the total limit is the retryable error', () => timedOut(servers.thinksOn, PROBLEM));

  // The time is up with text on screen: that text is the answer.
  for (const [name, how] of [['stalls', 'stops part way'], ['steady', 'is still being written']]) {
    test(`an answer that ${how} at the total limit is kept: answer_done, no card call, complete, saved`, async () => {
      const server = servers[name];
      const s = sid();
      const whole = `${ANSWER}\n\n`.repeat(4).trim();
      const events = await stream(server, payload(s, ask('', whole)));
      assert.deepEqual(framesOf(events).map((f) => f.type).filter((t) => t !== 'delta'), ['answer_done', 'coach', 'complete', '[DONE]']);
      const { reply } = one(events, 'complete');
      assert.equal(framesOf(events).filter((f) => f.type === 'delta').map((f) => f.text).join('').trimEnd(), reply);
      assert.ok(reply.length > 5 && reply.length < whole.length && whole.startsWith(reply), reply);
      const { status, reason } = one(events, 'coach');
      assert.deepEqual([status, reason], ['none', undefined]);
      assert.deepEqual(saved(server, s), [reply]);
      const rows = await ledger(server, s, 1);
      assert.deepEqual(rows.map((r) => [r.call_type, r.status, r.error_kind, r.answered]), [['answer', 'aborted', 'timeout', 0]], 'no card call, no turn used');
    });
  }
});

describe('/api/coach/retry on the same call', () => {
  async function oldToken(server, question) {
    const s = sid();
    const events = await stream(server, payload(s, ask('MOCK_CARD:refusal,refusal')));
    const { messageId } = one(events, 'coach');
    return { sessionId: s, messageId, retryToken: retryToken({ sessionId: s, messageId, question, answer: ANSWER }) };
  }
  const retry = (server, body, signal) => fetch(`${server.base}/api/coach/retry`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body), signal,
  });

  test('a card, then two failures: 200 with the open frame, then 422; no turn used', async () => {
    const req = await oldToken(servers.main, 'Why are plants green?');
    const ok = await retry(servers.main, req);
    const card = await ok.json();
    assert.deepEqual([ok.status, card.status, card.messageId, card.card.itemType], [200, 'open', req.messageId, 'concept']);
    const failing = await oldToken(servers.main, 'Why are plants green? MOCK_CARD:max_tokens,refusal');
    const bad = await retry(servers.main, failing);
    assert.deepEqual([bad.status, (await bad.json()).error], [422, 'no_question']);
    const rows = (await cardRows(servers.main, failing.sessionId, 4)).filter((r) => r[0] === '/api/coach/retry');
    assert.deepEqual(rows.map((r) => r.slice(1)), [[0, 'ok', 'max_tokens', 0], [1, 'ok', 'refusal', 0]]);
  });

  test('a question or an answer that gets no card gets none here either', async () => {
    for (const [question, answer] of [['kids at school keep hitting me', ANSWER], ['Why are plants green?', "I can't help with that."]]) {
      const req = await oldToken(servers.main, question);
      const res = await retry(servers.main, { ...req, retryToken: retryToken({ sessionId: req.sessionId, messageId: req.messageId, question, answer }) });
      assert.deepEqual([res.status, (await res.json()).error], [422, 'no_question']);
    }
  });

  test('the student leaves: the call is stopped', async () => {
    const req = await oldToken(servers.main, 'Why are plants green? MOCK_CARD:delay=5000');
    const leaving = new AbortController();
    setTimeout(() => leaving.abort(), 200);
    await assert.rejects(retry(servers.main, req, leaving.signal));
    const rows = (await ledger(servers.main, req.sessionId, 4)).filter((r) => r.route === '/api/coach/retry');
    assert.deepEqual(rows.map((r) => [r.status, r.error_kind]), [['aborted', 'client_abort']]);
  });
});

test('nothing crashed or was left unhandled', () => {
  for (const [name, s] of Object.entries(servers)) {
    assert.equal(s.proc.exitCode, null, name);
    assert.doesNotMatch(s.output(), /unhandled|uncaught|coach card call failed|SSE end handler failed/i, name);
  }
});
