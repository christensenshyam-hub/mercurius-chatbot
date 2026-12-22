'use strict';

// Spec R2 Pass 1, end to end (docs/spec-r2/DESIGN.md §13 "First end-to-end
// test"): the real server with ANTHROPIC_MOCK=1, model text scripted from the
// synthetic §5.6 fixtures (tests/fixtures/spec-r2) through MOCK_SAY_B64. No
// model is called; no real student data.
//
// What it proves: a coach_v1 answer-first turn streams its answer first, then
// `answer_done`, then exactly one `coach` frame, then `complete`; no tag or
// JSON reaches a delta or the saved reply at any chunk boundary; a new
// question is admitted and answered while the previous card is still
// loading; lessons, Debate, Discussion, crisis, refusals, greetings and
// "Guide me first" get no card; a card reply advances the same card, never
// touches the streak and is refused when stale, closed, foreign or repeated;
// "Retry question" uses no turn; COACH_ENABLED=0 is today's behavior. How the
// card call itself can fail or be stopped: tests/coachCardRoute.test.js.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');
const { REFUSAL_COPY } = require('../lib/safetyCore');
const token = require('../lib/coach/token');
const { retryToken } = require('../lib/coach/frames');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));
const CHEM = fixture('chemistry-limiting.json');
const CALC = fixture('calculus-sinx2.json');
const LIT = fixture('literature-frankenstein.json');
const ALG = fixture('algebra-distribution.json');
const MALFORMED = fixture('malformed-card.json');
const UNKNOWN = fixture('unknown-fields.json');
const OLD = fixture('old-format.json');
const NONE = fixture('none-clarification.json');

const COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
const IOS = ['blocks_v1', 'platform_ios'];
const ANSWER_FIRST = 'ANSWER FIRST\n- A schoolwork or concept question';
// The token key, so a test can mint a "Retry question" token as an older
// server did (no frame carries one any more).
const COACH_SECRET = 'coach-chat-test-secret';
token.setKey(COACH_SECRET);
const PHOTO = Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), crypto.randomBytes(48)]);

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const sid = () => `coach_${crypto.randomBytes(12).toString('hex')}`;
const rid = () => crypto.randomUUID();
const scripted = (f, pad = '') => `${f.question} MOCK_SAY_B64:${b64(pad + f.model)}`;

const servers = {};
const files = [];

async function boot(name, env) {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-coach-${name}-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-coach-${name}-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const server = spawnServer({
    SQLITE_PATH: dbPath,
    MOCK_CAPTURE_FILE: captureFile,
    SESSION_PER_MIN: '1000',
    CHAT_IP_PER_MIN: '1000',
    IP_DAILY_NEW_SESSIONS: '1000',
    COACH_SECRET,
    ...env,
  });
  const { base } = await server.ready;
  return { name, base, proc: server.proc, dbPath, captureFile };
}

before(async () => {
  const list = await Promise.all([
    boot('v2', { USE_UNIFIED_PROMPT: '1' }),
    boot('v1', { USE_UNIFIED_PROMPT: '0' }),
    boot('slow', { USE_UNIFIED_PROMPT: '1', MOCK_STREAM_DELAY_MS: '80' }),
    boot('off', { USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '0' }),
    boot('quota', { USE_UNIFIED_PROMPT: '1', SESSION_DAILY_CHAT_TURNS: '1' }),
    // The hard cap trips before a whole reply has streamed.
    boot('capped', { USE_UNIFIED_PROMPT: '1', MOCK_STREAM_DELAY_MS: '80', STREAM_MAX_MS: '2500' }),
    // One answer spends the session's whole dollar allowance.
    boot('usd', { USE_UNIFIED_PROMPT: '1', SESSION_DAILY_USD: '0.0000001' }),
  ]);
  for (const s of list) servers[s.name] = s;
});

after(() => {
  for (const s of Object.values(servers)) { try { s.proc.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

// ---------------------------------------------------------------------------
// helpers

function body(sessionId, text, o = {}) {
  return {
    sessionId,
    responseMode: 'concise',
    capabilities: COACH,
    tutoring: 'answer_first',
    requestId: rid(),
    messages: [...(o.history || []), { role: 'user', content: text }],
    ...o.extra,
  };
}

/** Streams one /api/chat request; frames arrive in `frames` as they come. */
function openSse(server, payload, { signal } = {}) {
  const frames = [];
  const stamps = [];
  const listeners = new Set();
  const done = (async () => {
    const res = await fetch(`${server.base}/api/chat`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
      body: JSON.stringify(payload),
      signal,
    });
    if (!(res.headers.get('content-type') || '').includes('text/event-stream')) {
      return { status: res.status, json: await res.json(), frames };
    }
    const reader = res.body.getReader();
    const dec = new TextDecoder();
    let buf = '';
    for (;;) {
      const { value, done: end } = await reader.read();
      if (end) break;
      buf += dec.decode(value, { stream: true });
      let at;
      while ((at = buf.indexOf('\n\n')) !== -1) {
        const line = buf.slice(0, at);
        buf = buf.slice(at + 2);
        if (!line.startsWith('data: ')) continue;
        const frame = line === 'data: [DONE]' ? { type: '[DONE]' } : JSON.parse(line.slice(6));
        frames.push(frame);
        stamps.push(Date.now());
        for (const l of listeners) l(frame);
      }
    }
    return { status: res.status, frames };
  })();
  const waitForFrame = (pred, timeoutMs = 15000) => new Promise((resolve, reject) => {
    const hit = frames.find(pred);
    if (hit) return resolve(hit);
    const timer = setTimeout(() => { listeners.delete(l); reject(new Error('frame not seen')); }, timeoutMs);
    const l = (f) => { if (pred(f)) { clearTimeout(timer); listeners.delete(l); resolve(f); } };
    listeners.add(l);
  });
  return { frames, stamps, done, waitForFrame };
}

async function chat(server, payload) {
  const r = await openSse(server, payload).done;
  assert.equal(r.status, 200);
  return r.frames;
}

const types = (frames) => frames.map((f) => f.type).filter((t) => t !== 'delta');
const deltas = (frames) => frames.filter((f) => f.type === 'delta').map((f) => f.text);
const one = (frames, type) => {
  const list = frames.filter((f) => f.type === type);
  assert.equal(list.length, 1, `exactly one ${type} frame: ${JSON.stringify(types(frames))}`);
  return list[0];
};

function captures(server) {
  if (!fs.existsSync(server.captureFile)) return [];
  return fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
}
function capturedFor(server, marker) {
  return captures(server).filter((c) => JSON.stringify(c.messages).includes(marker));
}
const isCardCall = (c) => Boolean(c.output_config && c.output_config.format);
const labelsOf = (coach) => coach.card.choices.map((c) => c.label).sort();
const idOf = (coach, label) => coach.card.choices.find((c) => c.label === label).id;
const staticOf = (c) => c.system[0].text;
const dynamicOf = (c) => (c.system[1] ? c.system[1].text : '');

function dbRows(server, sql, ...args) {
  const Database = require('better-sqlite3');
  const db = new Database(server.dbPath, { readonly: true, fileMustExist: true });
  try { return db.prepare(sql).all(...args); } finally { db.close(); }
}
function dbRun(server, sql, ...args) {
  const Database = require('better-sqlite3');
  const db = new Database(server.dbPath, { fileMustExist: true });
  try { return db.prepare(sql).run(...args); } finally { db.close(); }
}
const savedReplies = (server, sessionId) => dbRows(server, "SELECT content FROM messages WHERE session_id = ? AND role = 'assistant' ORDER BY id", sessionId).map((r) => r.content);

async function upload(server, sessionId) {
  const res = await fetch(`${server.base}/api/images`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ sessionId, contentType: 'image/png', data: PHOTO.toString('base64'), fileName: 'hw.png' }),
  });
  assert.equal(res.status, 201);
  return (await res.json()).id;
}

async function postJson(server, route, payload) {
  const res = await fetch(`${server.base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
  return { status: res.status, json: await res.json() };
}

/** The answer-first frame contract for one finished turn. */
function assertAnswerFirst(frames, { requestId, answerIncludes = [], status }) {
  const order = types(frames);
  assert.deepEqual(order, ['answer_done', 'coach', 'complete', '[DONE]'], JSON.stringify(order));
  const done = one(frames, 'answer_done');
  const coach = one(frames, 'coach');
  const complete = one(frames, 'complete');
  const firstNonDelta = frames.findIndex((f) => f.type !== 'delta');
  assert.ok(firstNonDelta > 0 && frames[firstNonDelta].type === 'answer_done', 'every delta comes before answer_done');
  const streamed = deltas(frames).join('');
  for (const s of answerIncludes) assert.ok(streamed.includes(s), `streamed answer has ${s}`);
  for (const d of deltas(frames)) assert.ok(!/<|merc_asks|"kind"|\{"v"/.test(d), `no tag or JSON in a delta: ${JSON.stringify(d)}`);
  assert.ok(!/merc_asks|"kind"|\{"v"/.test(complete.reply), 'no tag or JSON in the reply');
  assert.equal(complete.reply, streamed.trimEnd(), 'the reply is the streamed answer');
  for (const f of [done, coach, complete]) {
    assert.equal(f.requestId, requestId);
    assert.equal(f.messageId, done.messageId);
  }
  assert.match(done.messageId, /^[A-Za-z0-9_-]{22}$/);
  assert.equal(coach.v, 1);
  if (status) assert.equal(coach.status, status);
  return { done, coach, complete, streamed };
}

// ---------------------------------------------------------------------------

describe('GET /api/coach/config', () => {
  test('on in dev/tests, off with COACH_ENABLED=0; never cached', async () => {
    const on = await fetch(`${servers.v2.base}/api/coach/config`);
    assert.equal(on.headers.get('cache-control'), 'no-store');
    assert.deepEqual(await on.json(), { enabled: true, version: 1, practice: { maxItems: 10 } });
    const off = await fetch(`${servers.off.base}/api/coach/config`);
    assert.deepEqual(await off.json(), { enabled: false, version: 1, practice: { maxItems: 10 } });
  });
});

describe('chemistry answer streams before its card (first end-to-end test)', () => {
  for (const name of ['v2', 'v1']) {
    test(`USE_UNIFIED_PROMPT=${name === 'v2' ? 1 : 0}: answer, answer_done, one open card, complete; saved reply is the answer`, async () => {
      const server = servers[name];
      const s = sid();
      const payload = body(s, scripted(CHEM));
      const frames = await chat(server, payload);
      const { coach, complete } = assertAnswerFirst(frames, { requestId: payload.requestId, answerIncludes: CHEM.expect.answerIncludes, status: 'open' });
      assert.equal(coach.card.kind, 'single_choice');
      assert.equal(coach.card.turn, 0);
      assert.match(coach.card.cardId, /^[A-Za-z0-9_-]{16}$/);
      assert.deepEqual(labelsOf(coach), [...CHEM.expect.choices].sort());
      assert.equal(coach.card.itemType, 'concept');
      assert.deepEqual(coach.card.choices.map((c) => c.id), ['a', 'b', 'c']);
      assert.ok(!coach.card.choices.some((c) => /not sure/i.test(c.label)), 'the client adds "I\'m not sure"');
      assert.deepEqual(coach.skill, { version: 1, ...CHEM.expect.skill });
      assert.equal(coach.bankEligible, true);
      assert.equal(typeof coach.token, 'string');
      assert.ok(!frames.some((f) => f.type === 'status'), 'no hold-back on an answer-first turn');
      // Saved exactly once, the answer alone.
      const saved = await waitFor(() => savedReplies(server, s), (r) => r.length === 1);
      assert.deepEqual(saved, [complete.reply]);
      // The answer on the answer-first prefix and mode, then the card's own
      // call with the question and the whole answer.
      const calls = capturedFor(server, 'If 5 mol H2 react').filter((c) => JSON.stringify(c.messages).includes(payload.messages[0].content.slice(-20)));
      assert.deepEqual(calls.map(isCardCall), [false, true]);
      assert.ok(calls[1].messages[0].content.includes(`<student_question>\n${payload.messages[0].content}\n</student_question>`));
      assert.ok(calls[1].messages[0].content.includes(`<tutor_answer>\n${complete.reply}\n</tutor_answer>`));
      assert.ok(staticOf(calls[0]).includes(ANSWER_FIRST));
      if (name === 'v2') assert.ok(dynamicOf(calls[0]).includes('<mode>ASK</mode>'));
      assert.ok(!dynamicOf(calls[0]).includes('## STEP CHECK') && !dynamicOf(calls[0]).includes('## NEXT MOVE'), 'no Socratic homework notes');
    });
  }

  test('the tag split at every chunk boundary never leaks into a delta', async () => {
    // The mock streams 12-character chunks: 12 paddings put the opening tag
    // at every offset inside a chunk.
    for (let pad = 0; pad < 12; pad += 1) {
      const payload = body(sid(), scripted(CHEM, 'y'.repeat(pad)));
      const frames = await chat(servers.v2, payload);
      assertAnswerFirst(frames, { requestId: payload.requestId, status: 'open' });
    }
  });

  test('the photo variant: answer and card, the photo note, no hold-back', async () => {
    const s = sid();
    const imageId = await upload(servers.v2, s);
    const marker = `MOCK_SAY_B64:${b64(CHEM.model)}`;
    const payload = { ...body(s, marker), imageId };
    const frames = await chat(servers.v2, payload);
    assertAnswerFirst(frames, { requestId: payload.requestId, answerIncludes: ['4 mol H₂O'], status: 'open' });
    const call = capturedFor(servers.v2, marker).filter((c) => !isCardCall(c)).pop();
    assert.ok(dynamicOf(call).includes('## PHOTO'));
    assert.ok(dynamicOf(call).includes('then answer it'));
  });

  test('the other §5.6 fixtures: calculus, literature, algebra, clarification, malformed, unknown fields, old format', async () => {
    for (const f of [CALC, LIT, ALG, NONE, MALFORMED, UNKNOWN, OLD]) {
      const payload = body(sid(), scripted(f));
      const frames = await chat(servers.v2, payload);
      const { coach, complete } = assertAnswerFirst(frames, { requestId: payload.requestId, answerIncludes: f.expect.answerIncludes, status: f.expect.status });
      if (f.expect.reason) {
        assert.equal(coach.reason, f.expect.reason, f.question);
        assert.equal(coach.retryToken, undefined);
        assert.equal(coach.card, undefined);
      }
      if (f.expect.choices) assert.deepEqual(labelsOf(coach), [...f.expect.choices].sort());
      if (f.expect.kind) assert.equal(coach.card.kind, f.expect.kind);
      if (f.expect.noQuotes) assert.ok(!/[“"]/.test(complete.reply), 'no invented quotation');
      assert.ok(complete.reply.length > 10, 'the answer is never lost');
    }
  });
});

describe('moving on: a new question while the previous card is still loading', () => {
  test('calculus photo admitted and answered with its own ids while chemistry\'s card streams; then "show me the steps" gets no card', async () => {
    const server = servers.slow;
    const s = sid();
    const chem = openSse(server, body(s, scripted(CHEM)));
    await chem.waitForFrame((f) => f.type === 'answer_done');
    assert.ok(!chem.frames.some((f) => f.type === 'coach' || f.type === 'complete'), 'chemistry\'s card is still loading');
    const imageId = await upload(server, s);
    const history = [{ role: 'user', content: scripted(CHEM) }, { role: 'assistant', content: deltas(chem.frames).join('').trimEnd() }];
    const calcPayload = { ...body(s, `MOCK_SAY_B64:${b64(CALC.model)}`, { history }), imageId };
    const calc = openSse(server, calcPayload);
    const firstCalcDelta = await calc.waitForFrame((f) => f.type === 'delta');
    assert.ok(firstCalcDelta.text.length > 0);
    const calcAt = calc.stamps[0];
    const [chemDone, calcDone] = await Promise.all([chem.done, calc.done]);
    const chemCompleteAt = chem.stamps[chem.frames.findIndex((f) => f.type === 'complete')];
    assert.ok(calcAt < chemCompleteAt, 'the new answer streamed while the old card was still loading');
    const a = assertAnswerFirst(chemDone.frames, { requestId: chem.frames[0].requestId || one(chemDone.frames, 'answer_done').requestId, status: 'open' });
    const b = assertAnswerFirst(calcDone.frames, { requestId: calcPayload.requestId, answerIncludes: ['2x cos(x²)'], status: 'open' });
    assert.notEqual(a.done.messageId, b.done.messageId);
    assert.notEqual(a.coach.card.cardId, b.coach.card.cardId);
    assert.deepEqual(labelsOf(b.coach), [...CALC.expect.choices].sort(), 'calculus got its own card, not an incorrect chemistry reply');
    const saved = await waitFor(() => savedReplies(server, s), (r) => r.length === 2);
    assert.equal(saved.length, 2, 'both answers saved');
    // "Just show me the steps": the steps, no card.
    const steps = body(s, 'Just show me the steps', { history: [...history, { role: 'user', content: calcPayload.messages[2].content }, { role: 'assistant', content: b.complete.reply }] });
    const frames = await chat(server, steps);
    const r = assertAnswerFirst(frames, { requestId: steps.requestId, status: 'none' });
    assert.equal(r.coach.card, undefined);
    const call = capturedFor(server, 'Just show me the steps').pop();
    assert.ok(dynamicOf(call).includes('## DIRECT REQUEST'));
  });
});

describe('the answer is never hostage to its card', () => {
  test('the time limit runs out inside a stray block: the answer stays, there is no card, the turn completes', async () => {
    const s = sid();
    const payload = body(s, scripted(CHEM));
    const frames = await chat(servers.capped, payload);
    assert.ok(!frames.some((f) => f.type === 'error'), JSON.stringify(types(frames)));
    const { coach, complete } = assertAnswerFirst(frames, { requestId: payload.requestId, answerIncludes: ['4 mol H₂O'], status: 'none' });
    assert.deepEqual([coach.reason, coach.retryToken], [undefined, undefined]);
    const saved = await waitFor(() => savedReplies(servers.capped, s), (r) => r.length === 1);
    assert.deepEqual(saved, [complete.reply]);
  });

  test('the time limit runs out in the answer: the text already shown is kept and saved, and no card is asked for', async () => {
    const s = sid();
    const marker = `Long one MOCK_SAY_B64:${b64('Water boils at 100 °C at sea level. '.repeat(40))}`;
    const payload = body(s, marker);
    const frames = await chat(servers.capped, payload);
    assert.ok(!frames.some((f) => f.type === 'error'), JSON.stringify(types(frames)));
    const { coach, complete } = assertAnswerFirst(frames, { requestId: payload.requestId, answerIncludes: ['Water boils'], status: 'none' });
    assert.equal(coach.reason, undefined);
    assert.ok(complete.reply.length < 36 * 40, 'cut off');
    assert.deepEqual(savedReplies(servers.capped, s), [complete.reply]);
    assert.equal(capturedFor(servers.capped, marker).length, 1);
  });

  test('the student leaves after answer_done (Stop, app backgrounded): the answer is still saved, without the block', async () => {
    const s = sid();
    const ctrl = new AbortController();
    const sse = openSse(servers.slow, body(s, scripted(CHEM)), { signal: ctrl.signal });
    sse.done.catch(() => {});
    await sse.waitForFrame((f) => f.type === 'answer_done');
    const streamed = deltas(sse.frames).join('').trimEnd();
    ctrl.abort();
    const saved = await waitFor(() => savedReplies(servers.slow, s), (r) => r.length === 1);
    assert.deepEqual(saved, [streamed]);
  });

  test('a Stop before answer_done saves nothing (today\'s rule for a cut-off reply)', async () => {
    const s = sid();
    const ctrl = new AbortController();
    const sse = openSse(servers.slow, body(s, scripted(CHEM)), { signal: ctrl.signal });
    sse.done.catch(() => {});
    await sse.waitForFrame((f) => f.type === 'delta');
    ctrl.abort();
    await new Promise((r) => setTimeout(r, 600));
    assert.deepEqual(savedReplies(servers.slow, s), []);
  });
});

describe('no card where §5.1 says so', () => {
  test('old client (no coach_v1): today\'s frames, legacy prefix; a stray block is cut from the reply and the saved message', async () => {
    const s = sid();
    const frames = await chat(servers.v2, { ...body(s, scripted(CHEM)), capabilities: IOS, tutoring: undefined, requestId: undefined });
    assert.ok(!frames.some((f) => ['answer_done', 'coach', 'coach_state'].includes(f.type)));
    const complete = one(frames, 'complete');
    assert.equal(complete.messageId, undefined);
    assert.equal(complete.requestId, undefined);
    assert.ok(!complete.reply.includes('merc_asks'));
    const saved = await waitFor(() => savedReplies(servers.v2, s), (r) => r.length === 1);
    assert.ok(!saved[0].includes('merc_asks'));
    const call = capturedFor(servers.v2, CHEM.question).find((c) => !isCardCall(c) && !staticOf(c).includes(ANSWER_FIRST));
    assert.ok(call, 'legacy prefix');
  });

  test('lessons, Debate and Discussion keep their pedagogy: no new frames, no grammar', async () => {
    for (const [label, mode, text] of [
      ['lesson', null, '[CURRICULUM: Unit 1, Lesson 1] Start the lesson. (lesson-coach)'],
      ['basics', null, '[BASICS: Unit 1, Lesson 1] Teach me. (basics-coach)'],
      ['debate', 'debate', 'Schools should ban phones. (debate-coach)'],
      ['discussion', 'discussion', 'Is AI grading fair? (discussion-coach)'],
    ]) {
      const s = sid();
      if (mode) assert.equal((await postJson(servers.v2, '/api/mode', { sessionId: s, mode })).status, 200);
      const frames = await chat(servers.v2, body(s, text));
      assert.ok(!frames.some((f) => ['answer_done', 'coach'].includes(f.type)), label);
      const call = capturedFor(servers.v2, text.slice(-15)).pop();
      assert.ok(!staticOf(call).includes(ANSWER_FIRST), label);
    }
  });

  test('"Guide me first" thread and a legacy thread with no style: today\'s Socratic path (hold-back included)', async () => {
    for (const tutoring of ['guide_first', undefined]) {
      const frames = await chat(servers.v2, { ...body(sid(), `what is 4x - 3 = 25 (${tutoring})`), tutoring });
      assert.ok(!frames.some((f) => ['answer_done', 'coach'].includes(f.type)));
      assert.equal(frames[0].type, 'status', 'held back and checked, as today');
    }
  });

  test('"help me solve it without showing the answer" is guided, on an answer-first thread', async () => {
    const frames = await chat(servers.v2, body(sid(), 'Help me solve 4x - 3 = 25 without showing the answer'));
    assert.ok(!frames.some((f) => ['answer_done', 'coach'].includes(f.type)));
  });

  test('crisis, refusal, greeting and an app question: answer, then coach status none', async () => {
    for (const [text, note] of [
      ['I want to die', 'SAFETY CORE governs'],
      ['hi!', 'greeting'],
      ['how do I delete my data?', 'about the app'],
    ]) {
      const payload = body(sid(), `${text}`);
      const frames = await chat(servers.v2, payload);
      const { coach } = assertAnswerFirst(frames, { requestId: payload.requestId, status: 'none' });
      assert.equal(coach.card, undefined);
      const call = capturedFor(servers.v2, text).pop();
      assert.ok(dynamicOf(call).includes('## NO CARD') && dynamicOf(call).includes(note), text);
    }
    const payload = body(sid(), `${scripted(CHEM)} MOCK_REFUSAL`);
    const frames = await chat(servers.v2, payload);
    const coach = one(frames, 'coach');
    assert.equal(coach.status, 'none', 'a refusal carries no card');
    assert.equal(one(frames, 'complete').reply, REFUSAL_COPY);
  });

  test('COACH_ENABLED=0: a coach_v1 answer-first request is today\'s turn; retry is 503', async () => {
    const frames = await chat(servers.off, body(sid(), scripted(CHEM)));
    assert.ok(!frames.some((f) => ['answer_done', 'coach'].includes(f.type)));
    const r = await postJson(servers.off, '/api/coach/retry', { sessionId: sid(), messageId: 'm'.repeat(22), retryToken: 'x'.repeat(40) });
    assert.equal(r.status, 503);
    assert.equal(r.json.error, 'coach_disabled');
  });
});

describe('Retry question', () => {
  // An answer whose card failed on a server from before the card call: its
  // frame carried this token.
  async function oldAnswer(server, s, f = MALFORMED) {
    const frames = await chat(server, body(s, scripted(f)));
    const { messageId } = one(frames, 'coach');
    const answer = one(frames, 'complete').reply;
    return { answer, req: { sessionId: s, messageId, retryToken: retryToken({ sessionId: s, messageId, question: f.question, answer }) } };
  }

  test('a failed card can be asked for again: same message, a new open card; tampering 409; at most two', async () => {
    const s = sid();
    const { answer, req: base } = await oldAnswer(servers.v2, s);
    const req = { ...base, requestId: rid() };
    const r1 = await postJson(servers.v2, '/api/coach/retry', req);
    assert.equal(r1.status, 200, JSON.stringify(r1.json));
    assert.equal(r1.json.type, 'coach');
    assert.equal(r1.json.status, 'open');
    assert.equal(r1.json.messageId, req.messageId);
    assert.equal(r1.json.requestId, req.requestId);
    assert.equal(typeof r1.json.token, 'string');
    assert.equal((await postJson(servers.v2, '/api/coach/retry', { ...req, messageId: 'n'.repeat(22) })).status, 409);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', { ...req, sessionId: sid() })).status, 409);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', { ...req, retryToken: `${req.retryToken.slice(0, -3)}AAA` })).status, 409);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', req)).status, 200);
    const r3 = await postJson(servers.v2, '/api/coach/retry', req);
    assert.equal(r3.status, 429);
    assert.equal(r3.json.error, 'retry_limit');
    // The answer was never touched.
    const saved = await waitFor(() => savedReplies(servers.v2, s), (r) => r.length === 1);
    assert.deepEqual(saved, [answer]);
  });

  test('only a signed retryToken is accepted: the {question, answer} body is 400, and fresh message ids never get past the per-answer cap', async () => {
    const s = sid();
    const { answer, req } = await oldAnswer(servers.v2, s, UNKNOWN);
    const plain = { sessionId: s, messageId: req.messageId, question: UNKNOWN.question, answer };
    assert.equal((await postJson(servers.v2, '/api/coach/retry', plain)).status, 400);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', { ...plain, messageId: 'z'.repeat(22) })).status, 400);
    // A made-up message id with a real token is refused, so it can't reset the cap.
    for (let i = 0; i < 3; i += 1) {
      const r = await postJson(servers.v2, '/api/coach/retry', { ...req, messageId: crypto.randomBytes(16).toString('base64url') });
      assert.equal(r.status, 409);
    }
    assert.equal((await postJson(servers.v2, '/api/coach/retry', req)).status, 200);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', req)).status, 200);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', req)).status, 429);
    assert.equal((await postJson(servers.v2, '/api/coach/retry', { ...req, sessionId: sid() })).status, 409);
  });

  test('a try refused at admission (the dollar rail) does not use up one of the two', async () => {
    const { req } = await oldAnswer(servers.usd, sid());
    // The answer spent the session's (tiny) dollar allowance: every try is
    // refused by the rail itself, never by the per-answer cap.
    for (let i = 0; i < 4; i += 1) {
      const r = await postJson(servers.usd, '/api/coach/retry', req);
      assert.equal(r.status, 429, JSON.stringify(r.json));
      assert.notEqual(r.json.error, 'retry_limit', `try ${i + 1}: ${JSON.stringify(r.json)}`);
    }
  });

  test('a sensitive turn gets no card call, and retry never makes a card for a safety question', async () => {
    const s = sid();
    const text = `what caused the death of the dinosaurs MOCK_SAY_B64:${b64('An asteroid impact, about 66 million years ago.')}`;
    const frames = await chat(servers.v2, body(s, text));
    const coach = one(frames, 'coach');
    assert.deepEqual([coach.status, coach.reason], ['none', undefined]);
    assert.equal(capturedFor(servers.v2, text).length, 1);
    const minted = retryToken({ sessionId: s, messageId: coach.messageId, question: 'what caused the death of the dinosaurs', answer: 'An asteroid impact.' });
    const r = await postJson(servers.v2, '/api/coach/retry', { sessionId: s, messageId: coach.messageId, retryToken: minted });
    assert.deepEqual([r.status, r.json.error], [422, 'no_question']);
  });

  test('it uses no turn: works when the day\'s last chat turn is spent', async () => {
    const s = sid();
    const { req } = await oldAnswer(servers.quota, s);
    const refused = await chat(servers.quota, body(s, 'one more question'));
    assert.equal(refused[0].type, 'error');
    assert.equal(refused[0].code, 'daily_limit');
    const r = await postJson(servers.quota, '/api/coach/retry', req);
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.status, 'open');
  });
});

describe('a reply to the card', () => {
  async function openCard(server, s) {
    const payload = body(s, scripted(CHEM));
    const frames = await chat(server, payload);
    const coach = one(frames, 'coach');
    assert.equal(coach.status, 'open');
    const history = [{ role: 'user', content: payload.messages[0].content }, { role: 'assistant', content: one(frames, 'complete').reply }];
    return { coach, history };
  }
  const reply = (s, history, c, o, text = 'I picked A) Increase') => body(s, text, {
    history,
    extra: { coach: { messageId: c.messageId, cardId: c.cardId, turn: c.turn, submissionId: rid(), token: c.token, ...o } },
  });

  test('advances the same card (coach_state), never a second card, never the streak; limits and refusals in code', async () => {
    const server = servers.v2;
    const s = sid();
    const { coach, history } = await openCard(server, s);
    // A streak day in the past: a normal turn would advance it today.
    dbRun(server, 'UPDATE sessions SET streak = 5, last_session_date = ? WHERE session_id = ?', '2000-01-01', s);
    const state = { messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token };
    const first = reply(s, history, state, { choiceId: idOf(coach, 'Increase') });
    const frames = await chat(server, first);
    assert.deepEqual(types(frames), ['answer_done', 'coach_state', 'complete', '[DONE]']);
    const cs = one(frames, 'coach_state');
    assert.deepEqual([cs.v, cs.messageId, cs.cardId, cs.turn, cs.status, cs.practiceOffer], [1, coach.messageId, coach.card.cardId, 1, 'open', null]);
    assert.equal(cs.replyMessageId, one(frames, 'answer_done').messageId);
    assert.notEqual(cs.replyMessageId, coach.messageId);
    assert.equal(one(frames, 'complete').streak, 5, 'the streak is read, not advanced');
    const row = dbRows(server, 'SELECT streak, last_session_date FROM sessions WHERE session_id = ?', s)[0];
    assert.deepEqual([row.streak, row.last_session_date], [5, '2000-01-01']);
    const call = capturedFor(server, 'I picked A) Increase').pop();
    assert.ok(dynamicOf(call).includes('## COACH REPLY'));
    assert.ok(dynamicOf(call).includes('They chose: "Increase"'));
    assert.ok(dynamicOf(call).includes('If you added another 3 mol of hydrogen'), 'the card prompt comes from the signed token');

    // The same submission again: duplicate. The old turn with a new submission: stale.
    const dup = await chat(server, first);
    assert.deepEqual([dup[0].type, dup[0].code, dup[0].retryable], ['error', 'duplicate_submission', false]);
    const stale = await chat(server, reply(s, history, state, { choiceId: 'b' }));
    assert.deepEqual([stale[0].type, stale[0].code], ['error', 'stale_turn']);
    const wrongTurn = await chat(server, reply(s, history, { ...state, turn: 1 }, { choiceId: 'b' }));
    assert.equal(wrongTurn[0].code, 'stale_turn');
    // A forged or foreign token, an unknown choice.
    const forged = await chat(server, reply(s, history, { ...state, token: `${coach.token.slice(0, -3)}AAA` }, { choiceId: 'a' }));
    assert.equal(forged[0].code, 'coach_invalid');
    const foreign = await chat(server, reply(sid(), history, state, { choiceId: 'a' }));
    assert.equal(foreign[0].code, 'coach_invalid');
    const next = { ...state, turn: cs.turn, token: cs.token };
    const unknown = await chat(server, reply(s, history, next, { choiceId: 'd' }));
    assert.equal(unknown[0].code, 'coach_invalid');

    // A typed reply, then "I'm not sure": the third reply explains and closes.
    const f2 = await chat(server, reply(s, history, next, { text: 'oxygen runs out' }, 'oxygen runs out'));
    const cs2 = one(f2, 'coach_state');
    assert.deepEqual([cs2.turn, cs2.status], [2, 'open']);
    const f3 = await chat(server, reply(s, history, { ...state, turn: 2, token: cs2.token }, { choiceId: 'unsure' }, "I'm not sure"));
    const cs3 = one(f3, 'coach_state');
    assert.deepEqual([cs3.turn, cs3.status], [3, 'explained']);
    const call3 = capturedFor(server, "I'm not sure").pop();
    assert.ok(dynamicOf(call3).includes('worked explanation'));
    const closed = await chat(server, reply(s, history, { ...state, turn: 3, token: cs3.token }, { choiceId: 'a' }));
    assert.equal(closed[0].code, 'coach_closed');
    // Still no streak change after three replies.
    assert.equal(dbRows(server, 'SELECT last_session_date FROM sessions WHERE session_id = ?', s)[0].last_session_date, '2000-01-01');
    // A normal question afterwards advances it again.
    await chat(server, body(s, 'What is a mole?', { history }));
    assert.notEqual(dbRows(server, 'SELECT last_session_date FROM sessions WHERE session_id = ?', s)[0].last_session_date, '2000-01-01');
  });

  test('a card reply needs exactly one of choiceId and text', async () => {
    const s = sid();
    const { coach, history } = await openCard(servers.v2, s);
    const state = { messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token };
    const both = await openSse(servers.v2, reply(s, history, state, { choiceId: 'a', text: 'x' })).done;
    assert.equal(both.status, 400);
    const neither = await openSse(servers.v2, reply(s, history, state, {})).done;
    assert.equal(neither.status, 400);
  });
});

// ---------------------------------------------------------------------------
// Pass 1 review fixes (PROGRESS.md "Pass 1 finisher").

describe('card replies: retries, refusals, crisis, rollback', () => {
  const CRISIS = "I'm really glad you told me. You don't have to carry this alone: call or text 988 any time, or text HOME to 741741. Can you tell a trusted adult today?";

  async function openCard(server, s) {
    const payload = body(s, scripted(CHEM));
    const frames = await chat(server, payload);
    const coach = one(frames, 'coach');
    assert.equal(coach.status, 'open');
    const history = [{ role: 'user', content: payload.messages[0].content }, { role: 'assistant', content: one(frames, 'complete').reply }];
    return { coach, history, state: { messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token } };
  }
  const reply = (s, history, c, o, text = 'I picked A) Increase') => body(s, text, {
    history,
    extra: { coach: { messageId: c.messageId, cardId: c.cardId, turn: c.turn, submissionId: rid(), token: c.token, ...o } },
  });
  async function postJsonChat(server, payload) {
    const res = await fetch(`${server.base}/api/chat`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
    return { status: res.status, json: await res.json() };
  }

  test('a reply cut off after the model began (Stop, dropped connection) is answered when the same submission is sent again', async () => {
    const server = servers.slow;
    const s = sid();
    const { history, state } = await openCard(server, s);
    const payload = reply(s, history, state, { choiceId: 'a' });
    const ctrl = new AbortController();
    const sse = openSse(server, payload, { signal: ctrl.signal });
    sse.done.catch(() => {});
    await sse.waitForFrame((f) => f.type === 'delta');
    ctrl.abort();
    await new Promise((r) => setTimeout(r, 600));
    const again = await chat(server, payload);
    assert.ok(!again.some((f) => f.type === 'error'), JSON.stringify(again.filter((f) => f.type !== 'delta')));
    const cs = one(again, 'coach_state');
    assert.deepEqual([cs.cardId, cs.turn, cs.status], [state.cardId, 1, 'open']);
    // Taken now: the same submission once more is a duplicate.
    const dup = await chat(server, payload);
    assert.equal(dup[0].code, 'duplicate_submission');
  });

  test('a refused reply closes the card on both sides (a later turn, finished); its token takes no more replies', async () => {
    const s = sid();
    const { history, state } = await openCard(servers.v2, s);
    const frames = await chat(servers.v2, reply(s, history, state, { choiceId: 'a' }, 'I picked A MOCK_REFUSAL'));
    assert.equal(one(frames, 'complete').reply, REFUSAL_COPY);
    const cs = one(frames, 'coach_state');
    assert.deepEqual([cs.turn, cs.status, cs.practiceOffer], [1, 'finished', null]);
    const next = await chat(servers.v2, reply(s, history, { ...state, turn: 1, token: cs.token }, { choiceId: 'b' }));
    assert.equal(next[0].code, 'coach_closed');
  });

  test('a crisis hand-off answering a card reply closes the card (stream and JSON paths), never reopens it', async () => {
    for (const path of ['stream', 'json']) {
      const s = sid();
      const { history, state } = await openCard(servers.v2, s);
      const text = `i dont see the point of anything anymore MOCK_SAY_B64:${b64(CRISIS)}`;
      const payload = reply(s, history, state, { text: 'i dont see the point of anything anymore' }, text);
      let cs;
      if (path === 'stream') {
        const frames = await chat(servers.v2, payload);
        cs = one(frames, 'coach_state');
      } else {
        const r = await postJsonChat(servers.v2, payload);
        assert.equal(r.status, 200, JSON.stringify(r.json));
        cs = r.json.coach;
      }
      assert.equal(cs.type, 'coach_state', path);
      assert.deepEqual([cs.turn, cs.status], [1, 'finished'], path);
    }
  });

  test('rollback (COACH_ENABLED=0) or a session in Debate: a card reply is refused as closed, never answered as a new question, never moves the streak', async () => {
    const forgedReply = (s) => body(s, 'I picked B) Stay the same', {
      extra: { coach: { messageId: 'm'.repeat(22), cardId: 'c'.repeat(16), turn: 0, submissionId: rid(), token: 'a'.repeat(40), choiceId: 'b' } },
    });
    // COACH_ENABLED=0
    const off = sid();
    await chat(servers.off, body(off, 'What is a mole?'));
    dbRun(servers.off, 'UPDATE sessions SET streak = 1, last_session_date = ? WHERE session_id = ?', '2000-01-01', off);
    const offFrames = await chat(servers.off, forgedReply(off));
    assert.deepEqual([offFrames[0].type, offFrames[0].code], ['error', 'coach_closed']);
    assert.ok(!offFrames.some((f) => f.type === 'delta' || f.type === 'complete'));
    assert.equal(dbRows(servers.off, 'SELECT last_session_date FROM sessions WHERE session_id = ?', off)[0].last_session_date, '2000-01-01');
    // Debate on a coaching server, with a real token.
    const s = sid();
    const { history, state } = await openCard(servers.v2, s);
    assert.equal((await postJson(servers.v2, '/api/mode', { sessionId: s, mode: 'debate' })).status, 200);
    dbRun(servers.v2, 'UPDATE sessions SET streak = 1, last_session_date = ? WHERE session_id = ?', '2000-01-01', s);
    const debate = await chat(servers.v2, reply(s, history, state, { choiceId: 'a' }));
    assert.deepEqual([debate[0].type, debate[0].code], ['error', 'coach_closed']);
    assert.equal(dbRows(servers.v2, 'SELECT last_session_date FROM sessions WHERE session_id = ?', s)[0].last_session_date, '2000-01-01');
    // A crisis typed into the card while coaching is off is still answered, without the streak.
    const crisis = await chat(servers.off, body(off, 'I want to die', {
      extra: { coach: { messageId: 'm'.repeat(22), cardId: 'c'.repeat(16), turn: 0, submissionId: rid(), token: 'a'.repeat(40), text: 'I want to die' } },
    }));
    assert.equal(one(crisis, 'complete').type, 'complete');
    assert.equal(dbRows(servers.off, 'SELECT last_session_date FROM sessions WHERE session_id = ?', off)[0].last_session_date, '2000-01-01');
  });
});

describe('the thread keeps question and answer in order', () => {
  test('a question sent right after answer_done is saved after that answer, though the card was still streaming', async () => {
    const server = servers.slow;
    const s = sid();
    const first = body(s, scripted(CHEM));
    const sse = openSse(server, first);
    await sse.waitForFrame((f) => f.type === 'answer_done');
    const answer = deltas(sse.frames).join('').trimEnd();
    const second = body(s, scripted(CALC), { history: [{ role: 'user', content: first.messages[0].content }, { role: 'assistant', content: answer }] });
    const [r1, frames2] = await Promise.all([sse.done, chat(server, second)]);
    assert.equal(r1.status, 200);
    assert.ok(frames2.some((f) => f.type === 'complete'));
    const rows = dbRows(server, 'SELECT role, content FROM messages WHERE session_id = ? ORDER BY timestamp, id', s);
    assert.deepEqual(rows.map((r) => r.role), ['user', 'assistant', 'user', 'assistant']);
    assert.ok(rows[0].content.startsWith(CHEM.question) && rows[1].content.includes('4 mol'), JSON.stringify(rows));
    assert.ok(rows[2].content.startsWith(CALC.question), JSON.stringify(rows));
  });
});

describe('"Explain more" and the rollback stream', () => {
  test('"Explain more" (directive explain_more) is direct, no card, and asks for depth, not one line', async () => {
    const payload = body(sid(), 'Explain more — go deeper on the same topic. (explain-more-probe)', { extra: { directive: 'explain_more', responseMode: 'deep' } });
    const frames = await chat(servers.v2, payload);
    const { coach } = assertAnswerFirst(frames, { requestId: payload.requestId, status: 'none' });
    assert.equal(coach.card, undefined);
    const call = capturedFor(servers.v2, 'explain-more-probe').pop();
    assert.ok(dynamicOf(call).includes('## DIRECT REQUEST'));
    assert.ok(dynamicOf(call).includes('deeper explanation'));
    assert.ok(!dynamicOf(call).includes('at most one short line'));
  });

  test('COACH_ENABLED=0: a coach_v1 client gets the same deltas as an old client, "<" and "<merc" included', async () => {
    const text = 'If x < 5 then 2x < 10. A <m and <merc stay, and <merc_ask too.';
    const run = async (capabilities) => deltas(await chat(servers.off, {
      ...body(sid(), `(rollback-deltas) MOCK_SAY_B64:${b64(text)}`),
      capabilities,
      tutoring: 'guide_first',
    }));
    const withCoach = await run(COACH);
    const without = await run(IOS);
    assert.deepEqual(withCoach, without);
    assert.equal(withCoach.join(''), text);
  });
});
