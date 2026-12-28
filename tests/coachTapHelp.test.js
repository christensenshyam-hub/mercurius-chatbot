'use strict';

// Taps answered by code and help inside a card, on the real server with the
// mock model (docs/r2-fixes/CONTRACT-PASS2-3.md section 1): what they cost,
// what stops them, what they count, and that a retry or a late reply is
// refused as before. The frames themselves: tests/specR2CardWireContract.test.js
// and tests/coachFollowup.test.js. Then lib/coach/help on its own, and the
// kill switch over every kind of model call.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

process.env.ANTHROPIC_MOCK = '1';
const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');
const claudeCall = require('../lib/claudeCall');
const help = require('../lib/coach/help');

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const rid = () => crypto.randomUUID();
const sid = () => `tap_${crypto.randomBytes(12).toString('hex')}`;
const ADMIN = `admin-${crypto.randomBytes(6).toString('hex')}`;

// 5 mol H2 with 3 mol O2: hydrogen is the limit.
const WHY = 'The hydrogen runs out first, and each mole of it makes one mole of water.';
const CARD = {
  fit: 'ask', item_type: 'numeric',
  question: 'With 3 mol of O2 and still 5 mol of H2, how much water forms?',
  option_a: '5 mol', option_b: '6 mol', option_c: '8 mol', option_d: null, key: 'a', why: WHY,
  misconception_a: null, misconception_b: 'Takes the oxygen as the limit', misconception_c: 'Adds the two amounts', misconception_d: null,
  answer_expression: '5 * 2 / 2', answer_unit: 'mol',
  subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find the yield when two amounts are known.',
};
const ask = (tags = '', card = CARD) => `How much water do 5 mol H2 and 2 mol O2 make? ${tags} MOCK_CARD_B64:${b64(JSON.stringify(card))}`;

const live = [];
const files = [];
async function start(env = {}) {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-tap-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-tap-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const s = spawnServer({
    SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '1', COACH_SECRET: 'tap-test-secret', ADMIN_PASSWORD: ADMIN,
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', ...env,
  });
  live.push(s.proc);
  return { base: (await s.ready).base, dbPath, captureFile };
}
after(() => {
  for (const p of live) { try { p.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

const calls = (sv) => (fs.existsSync(sv.captureFile) ? fs.readFileSync(sv.captureFile, 'utf8').split('\n').filter(Boolean).length : 0);
function rows(sv, sql, ...args) {
  const Database = require('better-sqlite3');
  const sqlite = new Database(sv.dbPath);
  try { return /^SELECT/.test(sql) ? sqlite.prepare(sql).all(...args) : sqlite.prepare(sql).run(...args); } finally { sqlite.close(); }
}
const usage = (sv, s) => rows(sv, "SELECT route, kind, call_type, answered, status FROM usage WHERE session_id = ? AND kind <> 'session' ORDER BY id", s);
const messages = (sv, s) => rows(sv, 'SELECT role, content FROM messages WHERE session_id = ? ORDER BY id', s);

async function post(sv, route, payload, { sse = false, admin = false, signal } = {}) {
  const res = await fetch(`${sv.base}${route}`, {
    method: 'POST', signal, body: JSON.stringify(payload),
    headers: { 'Content-Type': 'application/json', Accept: sse ? 'text/event-stream' : 'application/json', ...(admin ? { 'x-admin-password': ADMIN } : {}) },
  });
  const text = await res.text();
  if (!sse) return { status: res.status, json: JSON.parse(text) };
  return text.split('\n\n').filter((l) => l.startsWith('data: {')).map((l) => JSON.parse(l.slice(6)));
}
const one = (fr, type) => fr.find((f) => f.type === type);
const chatBody = (s, text, extra = {}, history = []) => ({
  sessionId: s, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first', requestId: rid(),
  messages: [...history, { role: 'user', content: text }], ...extra,
});

/** A new session with one open card. */
async function open(sv, text = ask()) {
  const s = sid();
  const fr = await post(sv, '/api/chat', chatBody(s, text), { sse: true });
  const coach = one(fr, 'coach');
  assert.equal(coach.status, 'open', JSON.stringify(coach));
  await waitFor(() => usage(sv, s).length, (n) => n >= 2);
  return {
    s, messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token, choices: coach.card.choices,
    history: [{ role: 'user', content: text }, { role: 'assistant', content: one(fr, 'complete').reply }],
  };
}
const at = (c) => ({ messageId: c.messageId, cardId: c.cardId, turn: c.turn, submissionId: rid(), token: c.token });
const tapBody = (c, label) => {
  const choiceId = label === 'unsure' ? 'unsure' : c.choices.find((x) => x.label === label).id;
  return chatBody(c.s, label === 'unsure' ? "I'm not sure." : label, { coach: { ...at(c), choiceId } }, c.history);
};
const tap = (sv, c, label) => post(sv, '/api/chat', tapBody(c, label), { sse: true });
const follow = (c, state) => Object.assign(c, { turn: state.turn, token: state.token, choices: state.choices || c.choices });
const helpBody = (c, kind) => ({ sessionId: c.s, requestId: rid(), coach: at(c), kind });
const textOf = (fr) => one(fr, 'complete').reply;

describe('taps answered by code', () => {
  let sv;
  before(async () => { sv = await start({ SESSION_DAILY_CHAT_TURNS: '1' }); });

  test('no tutor call, no turn, no streak; answered with the day\'s turns used up', async () => {
    const c = await open(sv);
    rows(sv, "UPDATE sessions SET streak = 5, last_session_date = '2000-01-01' WHERE session_id = ?", c.s);
    const refused = await post(sv, '/api/chat', chatBody(c.s, 'Another question?', {}, c.history), { sse: true });
    assert.match(one(refused, 'error').code, /limit/, 'the one turn is used');
    const [n, u] = [calls(sv), usage(sv, c.s).length];
    const fr = await tap(sv, c, '5 mol');
    assert.deepEqual([one(fr, 'coach_state').status, textOf(fr), one(fr, 'complete').streak], ['finished', WHY, 5]);
    assert.deepEqual([calls(sv) - n, usage(sv, c.s).length - u], [0, 0]);
    assert.equal(rows(sv, 'SELECT last_session_date FROM sessions WHERE session_id = ?', c.s)[0].last_session_date, '2000-01-01');
    assert.deepEqual(messages(sv, c.s).slice(-2), [{ role: 'user', content: '5 mol' }, { role: 'assistant', content: WHY }]);
  });

  test('a miss makes one follow-up call, the smaller question, and it uses no turn', async () => {
    const c = await open(sv);
    const n = usage(sv, c.s).length;
    const fr = await tap(sv, c, '6 mol');
    assert.equal(textOf(fr), 'Not quite: that option takes the oxygen as the limit.');
    assert.deepEqual([one(fr, 'coach_state').status, one(fr, 'coach_state').step], ['open', 2]);
    await waitFor(() => usage(sv, c.s).length - n, (k) => k >= 1);
    assert.deepEqual(usage(sv, c.s).slice(n).map((r) => [r.route, r.kind, r.call_type, r.answered]), [['/api/chat', 'helper', 'card_step2', 0]]);
  });

  test('the feedback and answer_done come before the smaller question is written', async () => {
    const c = await open(sv, ask('MOCK_STEP2:delay=900'));
    const res = await fetch(`${sv.base}/api/chat`, { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(tapBody(c, 'unsure')) });
    let seen = '';
    let doneAt = 0;
    for await (const chunk of res.body) {
      seen += Buffer.from(chunk).toString();
      if (!doneAt && seen.includes('"answer_done"')) { doneAt = Date.now(); assert.ok(!seen.includes('coach_state')); }
    }
    assert.ok(Date.now() - doneAt > 600, 'the composer was free that much sooner');
    assert.ok(seen.includes('"step":2'));
  });

  for (const [what, tags] of [['two bad tries', 'MOCK_STEP2:bad,bad'], ['a refusal', 'MOCK_STEP2:refusal,refusal'], ['a provider error', 'MOCK_STEP2:error,error']]) {
    test(`no smaller question (${what}): explained at once with the card's reason`, async () => {
      const c = await open(sv, ask(tags));
      const fr = await tap(sv, c, '8 mol');
      const cs = one(fr, 'coach_state');
      assert.equal(textOf(fr), `Not quite: that option adds the two amounts.\n\n${WHY}`);
      assert.deepEqual([cs.status, cs.turn, cs.step, cs.pick.result, cs.resolution.outcome, cs.resolution.why, Boolean(cs.practiceOffer)], ['explained', 1, undefined, 'incorrect', 'explained', WHY, true]);
      assert.equal(messages(sv, c.s).at(-1).content, textOf(fr), 'the saved reply is the whole one');
    });
  }

  test('another choice for a turn is stale; an old turn, a forged token and a missing option are refused', async () => {
    const c = await open(sv);
    const first = tapBody(c, '6 mol');
    const cs = one(await post(sv, '/api/chat', first, { sse: true }), 'coach_state');
    const code = async (body) => one(await post(sv, '/api/chat', body, { sse: true }), 'error').code;
    assert.equal(await code(tapBody(c, '5 mol')), 'stale_turn');
    const other = tapBody(c, '5 mol');
    other.coach.submissionId = first.coach.submissionId;
    assert.equal(await code(other), 'stale_turn', 'also under the same submission id');
    const next = follow({ ...c }, cs);
    assert.equal(await code(tapBody({ ...next, turn: 0 }, 'unsure')), 'stale_turn');
    assert.equal(await code(tapBody({ ...next, token: `${next.token.slice(0, -4)}AAAA` }, 'unsure')), 'coach_invalid');
    assert.equal(await code(tapBody({ ...next, choices: [{ id: 'd', label: 'x' }] }, 'x')), 'coach_invalid');
    const n = calls(sv);
    assert.equal(one(await tap(sv, next, 'unsure'), 'coach_state').status, 'explained');
    assert.equal(calls(sv), n, 'step two is never followed by another question');
  });

  /** Sends it and leaves after `ms`. */
  const cutOff = async (body, ms = 250) => {
    const ctrl = new AbortController();
    const cut = post(sv, '/api/chat', body, { sse: true, signal: ctrl.signal }).catch(() => null);
    setTimeout(() => ctrl.abort(), ms);
    await cut;
    await new Promise((r) => setTimeout(r, 100));
  };

  test('a tap cut off while the smaller question was written can be sent again, for one call and one saved pair', async () => {
    const c = await open(sv, ask('MOCK_STEP2:delay=900'));
    const [n, u, m] = [calls(sv), usage(sv, c.s).length, messages(sv, c.s).length];
    const body = tapBody(c, '6 mol');
    await cutOff(body);
    await cutOff(body, 100); // still being written: joins it
    await cutOff({ ...body, coach: { ...body.coach, submissionId: rid() } }, 100);
    const fr = await post(sv, '/api/chat', body, { sse: true });
    assert.deepEqual([one(fr, 'coach_state').status, one(fr, 'coach_state').step, textOf(fr)], ['open', 2, 'Not quite: that option takes the oxygen as the limit.']);
    assert.equal(calls(sv) - n, 1);
    await waitFor(() => usage(sv, c.s).length - u, (k) => k >= 1);
    assert.deepEqual(usage(sv, c.s).slice(u).map((r) => [r.call_type, r.status]), [['card_step2', 'ok']]);
    assert.equal(messages(sv, c.s).length - m, 2);
    assert.deepEqual(one(await post(sv, '/api/chat', body, { sse: true }), 'coach_state'), one(fr, 'coach_state'), 'finished: the same state again');
    assert.equal(calls(sv) - n, 1);
  });

  // The phone lost its network as the last frames went out. The app's "Try
  // again" keeps the submission id and has a request id of its own.
  const again = (body) => ({ ...body, requestId: rid() });
  const renamed = (frames, requestId) => frames.map((f) => ('requestId' in f ? { ...f, requestId } : f));
  const ends = (fr) => fr.filter((f) => f.type !== 'delta');
  const said = (fr) => fr.filter((f) => f.type === 'delta').map((f) => f.text).join('');

  test('a finished tap sent again: the same reply and frames, no call, no row, nothing saved twice', async () => {
    const c = await open(sv, ask('MOCK_STEP2:bad,bad'));
    const body = tapBody(c, '8 mol');
    const first = await post(sv, '/api/chat', body, { sse: true });
    await waitFor(() => usage(sv, c.s).length, (n) => n >= 3);
    const before = [calls(sv), usage(sv, c.s).length, messages(sv, c.s).length];
    assert.deepEqual(ends(await post(sv, '/api/chat', body, { sse: true })), ends(first));
    const retry = again(body);
    const fr = await post(sv, '/api/chat', retry, { sse: true });
    assert.deepEqual(fr.map((f) => f.type), ['delta', 'answer_done', 'coach_state', 'complete']);
    assert.deepEqual(ends(fr), renamed(ends(first), retry.requestId));
    assert.equal(said(fr), textOf(first));
    const { type, ...complete } = one(fr, 'complete');
    const { json } = await post(sv, '/api/chat', retry);
    assert.deepEqual([type, json], ['complete', { ...complete, suggestSummary: json.suggestSummary, coach: one(fr, 'coach_state') }], 'the JSON form');
    assert.deepEqual([calls(sv), usage(sv, c.s).length, messages(sv, c.s).length], before);
    // The card goes on from the state it was sent.
    assert.equal(one(await tap(sv, follow({ ...c }, one(fr, 'coach_state')), '5 mol'), 'error').code, 'coach_closed');
  });

  test('a finished typed reply sent again: the same, with the day\'s turns used up; other words are stale', async () => {
    const own = await start({ SESSION_DAILY_CHAT_TURNS: '2' });
    const c = await open(own);
    const typed = (text) => chatBody(c.s, text, { coach: { ...at(c), text } }, c.history);
    const body = typed('is it the oxygen');
    const first = await post(own, '/api/chat', body, { sse: true });
    assert.ok(one(first, 'coach_state'), JSON.stringify(first));
    await waitFor(() => usage(own, c.s).length, (n) => n >= 3);
    const before = [calls(own), usage(own, c.s).length, messages(own, c.s).length];
    const retry = again(body);
    const fr = await post(own, '/api/chat', retry, { sse: true });
    assert.deepEqual(ends(fr), renamed(ends(first), retry.requestId));
    assert.equal(said(fr), textOf(first));
    assert.deepEqual([calls(own), usage(own, c.s).length, messages(own, c.s).length], before);
    const other = typed('the hydrogen');
    other.coach.submissionId = body.coach.submissionId;
    assert.equal(one(await post(own, '/api/chat', other, { sse: true }), 'error').code, 'stale_turn');
  });

  test('while the first is still being answered the same submission is a duplicate', async () => {
    const c = await open(sv, ask('MOCK_STEP2:delay=700'));
    const body = tapBody(c, '6 mol');
    const first = post(sv, '/api/chat', body, { sse: true });
    await new Promise((r) => setTimeout(r, 250));
    assert.equal(one(await post(sv, '/api/chat', again(body), { sse: true }), 'error').code, 'duplicate_submission');
    assert.equal(one(await first, 'coach_state').step, 2);
    assert.equal(one(await post(sv, '/api/chat', again(body), { sse: true }), 'coach_state').step, 2);
  });

  test('a deleted chat keeps no reply', async () => {
    const c = await open(sv);
    const body = tapBody(c, '5 mol');
    await post(sv, '/api/chat', body, { sse: true });
    const gone = await fetch(`${sv.base}/api/session`, { method: 'DELETE', headers: { 'X-Session-Id': c.s } });
    assert.ok(gone.ok, String(gone.status));
    const n = messages(sv, c.s).length;
    const fr = await post(sv, '/api/chat', body, { sse: true });
    assert.equal(one(fr, 'coach_state').resolution.firstTry, true, 'answered as new, not from memory');
    assert.equal(messages(sv, c.s).length, n + 2);
  });

  test('once the feedback was written, another option for that turn is stale, not a first try', async () => {
    const c = await open(sv, ask('MOCK_STEP2:delay=600'));
    await cutOff(tapBody(c, '6 mol'), 200);
    assert.equal(one(await tap(sv, c, '5 mol'), 'error').code, 'stale_turn');
    assert.equal(one(await tap(sv, c, 'unsure'), 'error').code, 'stale_turn');
    assert.equal(one(await tap(sv, c, '6 mol'), 'coach_state').status, 'open');
  });

  test('a typed reply cut off after the student read some of it is help too', async () => {
    const slow = await start({ MOCK_STREAM_DELAY_MS: '60' });
    const c = await open(slow);
    const ctrl = new AbortController();
    const body = chatBody(c.s, 'is it the oxygen', { coach: { ...at(c), text: 'is it the oxygen' } }, c.history);
    const res = await fetch(`${slow.base}/api/chat`, { method: 'POST', signal: ctrl.signal, headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(body) });
    let seen = '';
    for await (const chunk of res.body) { seen += Buffer.from(chunk).toString(); if (seen.includes('"type":"delta"')) break; }
    ctrl.abort();
    assert.ok(!seen.includes('coach_state'));
    await new Promise((r) => setTimeout(r, 400));
    const cs = one(await tap(slow, c, '5 mol'), 'coach_state');
    assert.deepEqual([cs.status, cs.resolution.firstTry], ['finished', false]);
  });

  test('after a restart a card is still answered, but not as a first try', async () => {
    const c = await open(sv);
    const next = await start({ SQLITE_PATH: sv.dbPath });
    const cs = one(await tap(next, c, '5 mol'), 'coach_state');
    assert.deepEqual([cs.status, cs.resolution.outcome, cs.resolution.firstTry], ['finished', 'correct', false]);
  });

  test('the JSON form carries the same reply and state', async () => {
    const c = await open(sv);
    const { status, json } = await post(sv, '/api/chat', tapBody(c, '5 mol'));
    assert.deepEqual([status, json.reply, json.coach.status, json.coach.pick.result, json.coach.resolution.firstTry], [200, WHY, 'finished', 'correct', true]);
  });
});

describe('POST /api/coach/help', () => {
  let sv;
  before(async () => { sv = await start(); });
  const ask4 = (c, kind) => post(sv, '/api/coach/help', helpBody(c, kind));

  test('an explanation: one counted helper turn, nothing in the thread, the card still open; a right tap is no first try', async () => {
    const c = await open(sv);
    const [n, saved] = [usage(sv, c.s).length, messages(sv, c.s).length];
    const { status, json } = await ask4(c, 'explain_simply');
    assert.deepEqual([status, json.checked, json.resolved, json.coach_state.status, json.coach_state.turn], [200, false, false, 'open', 0]);
    assert.ok(json.text.length > 0 && !json.text.includes('5 mol'));
    await waitFor(() => usage(sv, c.s).length - n, (k) => k >= 1);
    assert.deepEqual(usage(sv, c.s).slice(n).map((r) => [r.route, r.kind, r.call_type, r.answered]), [['/api/coach/help', 'helper', 'card_help', 1]]);
    assert.equal(messages(sv, c.s).length, saved);
    // The phone kept the old token: the server still knows.
    const cs = one(await tap(sv, c, '5 mol'), 'coach_state');
    assert.deepEqual([cs.status, cs.resolution.by, cs.resolution.firstTry], ['finished', 'student', false]);
  });

  test('show steps resolves the card; a tap on it is then stale, and the closed card takes no more help', async () => {
    const c = await open(sv);
    const { json } = await ask4(c, 'show_steps');
    assert.deepEqual([json.resolved, json.coach_state.status, json.coach_state.resolution.by, json.coach_state.resolution.correctLabel, Boolean(json.coach_state.practiceOffer)], [true, 'explained', 'merc', '5 mol', true]);
    assert.match(json.text, /5 mol/);
    assert.equal(one(await tap(sv, c, '5 mol'), 'error').code, 'stale_turn');
    const late = await ask4(c, 'explain_more');
    assert.deepEqual([late.status, late.json.error], [409, 'stale_turn']);
    follow(c, json.coach_state);
    const closed = await ask4(c, 'explain_more');
    assert.deepEqual([closed.status, closed.json.error], [409, 'coach_closed']);
  });

  test('an explanation that twice gives the question away resolves it; once is mended', async () => {
    const leak = b64('Hydrogen is the limit, so 5 mol of water forms.');
    const c = await open(sv, ask(`MOCK_HELP_B64:${leak} MOCK_HELP_RETRY_B64:${leak}`));
    const { json } = await ask4(c, 'explain_simply');
    assert.deepEqual([json.resolved, json.coach_state.resolution.by], [true, 'merc']);
    const d = await open(sv, ask(`MOCK_HELP_B64:${leak}`));
    const mended = await ask4(d, 'explain_simply');
    assert.deepEqual([mended.json.resolved, /5 mol/.test(mended.json.text)], [false, false]);
  });

  test('the same requestId gets the same answer, with no second call', async () => {
    const c = await open(sv);
    const body = helpBody(c, 'show_steps');
    const first = await post(sv, '/api/coach/help', body);
    const n = calls(sv);
    const again = await post(sv, '/api/coach/help', body);
    assert.deepEqual(again, first);
    assert.equal(calls(sv), n);
  });

  test('sent twice at once: one call, one turn, the same answer', async () => {
    const c = await open(sv, ask('MOCK_HELP:delay=300'));
    const [n, u] = [calls(sv), usage(sv, c.s).length];
    const body = helpBody(c, 'explain_simply');
    const [a, b] = await Promise.all([post(sv, '/api/coach/help', body), post(sv, '/api/coach/help', body)]);
    assert.equal(a.status, 200);
    assert.deepEqual(b, a);
    assert.equal(calls(sv) - n, 1);
    await waitFor(() => usage(sv, c.s).length - u, (k) => k >= 1);
    assert.deepEqual(usage(sv, c.s).slice(u).map((r) => r.answered), [1]);
  });

  test('a dropped connection: the same request again gets the text already paid for; a failed one is asked again', async () => {
    const c = await open(sv, ask('MOCK_HELP:delay=500'));
    const n = calls(sv);
    const body = helpBody(c, 'show_steps');
    const ctrl = new AbortController();
    const cut = post(sv, '/api/coach/help', body, { signal: ctrl.signal }).catch(() => null);
    setTimeout(() => ctrl.abort(), 200);
    await cut;
    const { status, json } = await post(sv, '/api/coach/help', body);
    assert.deepEqual([status, json.resolved, calls(sv) - n], [200, true, 1]);

    const d = await open(sv, ask('MOCK_HELP:error,error'));
    const failing = helpBody(d, 'explain_more');
    assert.equal((await post(sv, '/api/coach/help', failing)).status, 502);
    const m = calls(sv);
    await post(sv, '/api/coach/help', failing);
    assert.ok(calls(sv) > m);
  });

  test('refused: steps for a question with nothing to work out, a stranger\'s card, a bad kind', async () => {
    const c = await open(sv, ask('', { ...CARD, item_type: 'concept', question: 'Which reactant runs out first now?', option_a: 'Hydrogen', option_b: 'Oxygen', option_c: 'Neither one', answer_expression: null, answer_unit: null }));
    const steps = await ask4(c, 'show_steps');
    assert.deepEqual([steps.status, steps.json.error], [400, 'not_for_this_card']);
    const other = await open(sv);
    const theirs = await post(sv, '/api/coach/help', { ...helpBody(c, 'explain_more'), sessionId: other.s });
    assert.deepEqual([theirs.status, theirs.json.error], [409, 'coach_invalid']);
    assert.equal((await post(sv, '/api/coach/help', helpBody(c, 'tell_me'))).status, 400);
  });

  test('a provider error: 502, the card still open, and no turn used', async () => {
    const c = await open(sv, ask('MOCK_HELP:error,error'));
    const n = usage(sv, c.s).length;
    const { status, json } = await ask4(c, 'explain_more');
    assert.deepEqual([status, json.error], [502, 'api_error']);
    await waitFor(() => usage(sv, c.s).length - n, (k) => k >= 1);
    assert.ok(usage(sv, c.s).slice(n).every((r) => !r.answered));
    assert.equal(one(await tap(sv, c, '5 mol'), 'coach_state').resolution.firstTry, true);
  });

  test('a chat turn beside the card: only a text that gives it away resolves it', async () => {
    const say = (c, text) => post(sv, '/api/chat', chatBody(c.s, `Explain it simply. MOCK_SAY_B64:${b64(text)}`, { directive: 'explain_simply', openCard: at(c) }, c.history), { sse: true });
    const c = await open(sv);
    const kept = await say(c, 'Think of a recipe: one ingredient decides how much you can make.');
    assert.equal(one(kept, 'coach_state'), undefined);
    const told = await say(c, 'With 3 mol of O2 the hydrogen is the limit, so 5 mol of water forms.');
    assert.deepEqual([one(told, 'coach_state').cardId, one(told, 'coach_state').status, one(told, 'coach_state').resolution.by], [c.cardId, 'explained', 'merc']);
    assert.equal(one(await tap(sv, c, '5 mol'), 'error').code, 'stale_turn');
    // A card this server didn't sign is left out; the turn is answered.
    const d = await open(sv);
    d.token = `${d.token.slice(0, -4)}AAAA`;
    assert.ok(one(await say(d, 'The hydrogen is the limit, so 5 mol of water forms.'), 'complete'));
  });

  test('asked for the answer to the card\'s question, also one long folded away: Merc is told to give it, no new card, and it closes as explained by Merc', async () => {
    const askIt = async (c, text, history) => {
      const fr = await post(sv, '/api/chat', chatBody(c.s, text, { openCard: at(c) }, history), { sse: true });
      const call = fs.readFileSync(sv.captureFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)).reverse()
        .find((x) => !x.output_config?.format && JSON.stringify(x.messages).includes(JSON.stringify(text).slice(1, -1)));
      return { fr, note: JSON.stringify(call.system) };
    };
    const c = await open(sv);
    const later = [...c.history, { role: 'user', content: 'What is a mole?' }, { role: 'assistant', content: 'A mole is 6.02 × 10²³ particles.' }];
    // Not about the card: today's turn.
    const bare = await askIt(c, "so what's the answer?", later);
    assert.ok(!bare.note.includes('<open_question>'), 'a bare "the answer" after another question is not about the card');
    assert.equal(one(bare.fr, 'coach_state'), undefined);
    const asked = await askIt(c, 'what was the answer to your question?', later);
    assert.ok(asked.note.includes('Its right answer: \\"5 mol\\"') && asked.note.includes(WHY.slice(0, 40)), 'told the question, its answer and why');
    assert.ok(!asked.note.includes("Don't answer it"));
    const cs = one(asked.fr, 'coach_state');
    assert.deepEqual([one(asked.fr, 'coach').status, cs.cardId, cs.status, cs.resolution.by, cs.resolution.correctLabel], ['none', c.cardId, 'explained', 'merc', '5 mol']);
    assert.equal(one(await tap(sv, c, '5 mol'), 'error').code, 'stale_turn');
    // Right under the card a bare request is about it.
    const d = await open(sv);
    assert.equal(one((await askIt(d, "i give up, what's the answer?", d.history)).fr, 'coach_state').status, 'explained');
    // A chip still may not give it away.
    const e = await open(sv);
    await post(sv, '/api/chat', chatBody(e.s, 'Explain simply.', { directive: 'explain_simply', openCard: at(e) }, e.history), { sse: true });
    assert.ok(fs.readFileSync(sv.captureFile, 'utf8').includes("Don't answer it, don't hint at its answer"));
  });

  test('beside a card, a text that names its right option by formula resolves it', async () => {
    const c = await open(sv, ask('', { ...CARD, item_type: 'concept', question: 'With 5 mol of H2 and 2 mol of O2, which gas is used up first?', option_a: 'Oxygen', option_b: 'Hydrogen', option_c: 'Neither one', why: 'The 2 mol of oxygen react with 4 of the 5 mol of hydrogen.', misconception_b: 'Looks only at the larger amount', misconception_c: 'Ignores the ratio', answer_expression: null, answer_unit: null }));
    const text = 'Two slices of bread go with one slice of cheese. The limiting reactant is O₂, so the bread is left over.';
    const fr = await post(sv, '/api/chat', chatBody(c.s, `Explain it simply. MOCK_SAY_B64:${b64(text)}`, { directive: 'explain_simply', openCard: at(c) }, c.history), { sse: true });
    assert.deepEqual([one(fr, 'coach_state').status, one(fr, 'coach_state').resolution.by], ['explained', 'merc']);
  });

  test('counted: unsure apart from incorrect, by whom a card was resolved, step two shown or dropped, help', async () => {
    const own = await start();
    const metric = async (name, labels) => {
      const text = await (await fetch(`${own.base}/metrics`, { headers: { 'x-admin-password': ADMIN } })).text();
      const line = text.split('\n').find((l) => l.startsWith(`${name}{`) && Object.entries(labels).every(([k, v]) => l.includes(`${k}="${v}"`)));
      return line ? Number(line.split(' ').pop()) : 0;
    };
    let c = await open(own);
    follow(c, one(await tap(own, c, 'unsure'), 'coach_state'));
    await tap(own, c, 'unsure');
    c = await open(own, ask('MOCK_STEP2:bad,bad'));
    await tap(own, c, '6 mol');
    c = await open(own);
    await tap(own, c, '5 mol');
    c = await open(own);
    await post(own, '/api/coach/help', helpBody(c, 'explain_more'));
    await post(own, '/api/coach/help', helpBody(c, 'show_steps'));
    assert.deepEqual(await Promise.all([
      metric('coach_tap_total', { step: '1', result: 'unsure' }), metric('coach_tap_total', { step: '2', result: 'unsure' }),
      metric('coach_tap_total', { step: '1', result: 'incorrect' }), metric('coach_tap_total', { step: '1', result: 'correct' }),
      metric('coach_step_two_total', { status: 'shown' }), metric('coach_step_two_total', { status: 'dropped' }),
      metric('coach_resolved_total', { by: 'student', outcome: 'correct' }), metric('coach_resolved_total', { by: 'student', outcome: 'explained' }),
      metric('coach_resolved_total', { by: 'merc', outcome: 'explained' }),
      metric('coach_help_total', { kind: 'explain_more', status: 'open' }), metric('coach_help_total', { kind: 'show_steps', status: 'resolved' }),
    ]), [1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1]);
  });
});

describe('the kill switch', () => {
  test('stops every kind of model call: answers, cards, help, practice jobs and feedback; a tap is still answered by code', async () => {
    const sv = await start({ PRACTICE_JOB_SWEEP_MS: '200' });
    const c = await open(sv);
    const d = await open(sv);
    const skill = { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find the yield when two amounts are known.' };
    const made = await post(sv, '/api/practice/items', { sessionId: c.s, skill, count: 1 });
    assert.equal(made.status, 200, JSON.stringify(made.json));
    const { itemToken } = made.json.items[0];
    assert.equal((await post(sv, '/api/admin/kill-switch', { disabled: true }, { admin: true })).status, 200);
    const n = calls(sv);

    const chat = await post(sv, '/api/chat', chatBody(c.s, ask(), {}, c.history), { sse: true });
    assert.equal(one(chat, 'error').code, 'service_disabled');
    const refused = async (route, body) => { const r = await post(sv, route, body); return [r.status, r.json.error]; };
    assert.deepEqual(await refused('/api/coach/help', helpBody(c, 'explain_more')), [503, 'service_disabled']);
    assert.deepEqual(await refused('/api/practice/items', { sessionId: c.s, skill, count: 1 }), [503, 'service_disabled']);
    assert.deepEqual(await refused('/api/practice/feedback', { sessionId: c.s, itemToken, response: { text: '99' }, turn: 0 }), [503, 'service_disabled']);
    const job = await fetch(`${sv.base}/api/practice/jobs`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Session-Id': c.s }, body: JSON.stringify({ requestId: rid(), mode: 'practice', count: 2, skill }),
    });
    assert.deepEqual([job.status, (await job.json()).error], [503, 'service_disabled']);
    // A right tap; and a wrong one, which would have asked for a smaller question.
    assert.equal(textOf(await tap(sv, c, '5 mol')), WHY);
    const miss = await tap(sv, d, '6 mol');
    assert.deepEqual([one(miss, 'coach_state').status, textOf(miss).endsWith(WHY)], ['explained', true]);

    await new Promise((r) => setTimeout(r, 500));
    assert.equal(calls(sv), n, 'no request reached the model');
  });
});

describe('lib/coach/help', () => {
  const openCard = {
    prompt: CARD.question, itemType: 'numeric', step: 1, key: 'b', keyLabel: '5 mol', why: WHY, misconceptions: {}, first: null, expression: '5 * 2 / 2', unit: 'mol',
    choices: [{ id: 'a', label: '6 mol' }, { id: 'b', label: '5 mol' }, { id: 'c', label: '8 mol' }],
  };
  const get = (kind, tags) => help.requestHelp({ kind, open: openCard, question: `How much water? ${tags}`, answer: 'Oxygen runs out first.', route: '/api/coach/help', sessionId: 'help-unit' });
  const say = (first, second) => `MOCK_HELP_B64:${b64(first)}${second ? ` MOCK_HELP_RETRY_B64:${b64(second)}` : ''}`;
  before(() => claudeCall.__resetForTest && claudeCall.__resetForTest());

  test('the open card\'s right option goes only into a request for its steps', () => {
    const message = (kind) => help.helpMessage({ kind, open: openCard, question: 'q', answer: 'a' });
    assert.match(message('show_steps'), /Right option: 5 mol/);
    for (const kind of ['explain_simply', 'explain_more']) assert.ok(!/Right option|hydrogen runs out/.test(message(kind)), kind);
    assert.match(help.HELP_PROMPT, /no "always", "never", "every", "all" or "impossible" unless it holds without exception/);
  });

  test('what code finds wrong with a text', () => {
    const faults = (text, kind = 'explain_simply') => help.faults(text, { kind, open: openCard });
    assert.deepEqual(faults('One ingredient decides how much you can make.'), []);
    assert.deepEqual(faults(''), ['empty']);
    assert.deepEqual(faults('It is 2 + 2 = 7 here.'), ['false_math']);
    assert.deepEqual(faults('One ingredient decides it. Does that make sense?'), ['asks']);
    assert.deepEqual(faults('More hydrogen never changes the amount of water.'), ['absolute']);
    assert.deepEqual(faults('So 5 mol of water forms.'), ['reveals']);
    assert.deepEqual(faults('Compare the two amounts first.', 'show_steps'), ['steps_wrong']);
    assert.deepEqual(faults('Hydrogen is the limit.\nThe result is 5 mol.', 'show_steps'), []);
    // The right value on the way, another option at the end.
    for (const t of ['Step 1: 5 mol H₂ is available.\nStep 2: 3 mol O₂ would need 6 mol H₂.\nThe result is 6 mol of water.', 'Start with 5 mol of H₂.\nHalf of 5 mol is 2.5 mol.\nThe answer is 8 mol.']) {
      assert.deepEqual(faults(t, 'show_steps'), ['steps_wrong'], t);
    }
  });

  test('an absolute claim is mended by the second try, or its sentence is left out', async () => {
    const [bad, good] = ['More hydrogen never changes the amount of water. The oxygen sets the limit.', 'The oxygen sets the limit here.'];
    assert.deepEqual(await get('explain_simply', say(bad, good)), { status: 'ok', text: good, resolves: false });
    assert.deepEqual(await get('explain_simply', say(bad, bad)), { status: 'ok', text: 'The oxygen sets the limit.', resolves: false });
  });

  test('steps that never reach the right option: the card\'s own reason; an explanation with no usable text fails', async () => {
    const wrong = say('Compare the amounts.', 'Compare them again.');
    assert.deepEqual(await get('show_steps', wrong), { status: 'ok', text: WHY, resolves: true });
    const asks = say('Which is it?', 'What do you think?');
    assert.deepEqual(await get('explain_more', asks), { status: 'failed', rule: 'asks' });
  });

  test('a crisis hand-off is never shown as help', async () => {
    const crisis = "I'm really glad you told me. You don't have to carry this alone: call or text 988 any time, or text HOME to 741741.";
    for (const kind of ['show_steps', 'explain_simply']) assert.deepEqual(await get(kind, say(crisis)), { status: 'failed', rule: 'crisis' });
  });
});

describe('the line after a wrong pick', () => {
  const { feedback } = require('../lib/coach/tap');
  const sources = ['How do I find the limiting reactant?', 'The balanced equation is N₂ + 3H₂ → 2NH₃.'];
  const ammonia = { prompt: 'With 5 mol N₂ and 12 mol H₂, how many moles of NH₃ can form?', choices: [{ id: 'a', label: '8 mol' }, { id: 'b', label: '10 mol' }], key: 'a', keyLabel: '8 mol' };
  const energy = { prompt: 'A 2 kg ball moves at 6 m/s. What is its kinetic energy?', choices: [{ id: 'a', label: '36 joules' }, { id: 'b', label: '12 joules' }], key: 'a', keyLabel: '36 joules' };
  const push = { prompt: "A 1200 kg car accelerates at 3 m/s² while friction and drag total 800 N. What must the engine's push be?", choices: [{ id: 'a', label: '4400 N' }, { id: 'b', label: '400 N' }], key: 'a', keyLabel: '4400 N' };
  const PLAIN = "Not quite: that isn't the one that fits here.";
  test('a false one is not said', () => {
    assert.equal(feedback('5 mol N₂ needs 9 mol H₂, which is more than you have.', ammonia, { label: '10 mol', sources }), PLAIN);
    assert.equal(feedback('5 mol N₂ needs only 10 mol H₂.', ammonia, { label: '10 mol', sources }), PLAIN);
    assert.equal(feedback('That is ½ × 2 × 6, which left the speed unsquared.', energy, { label: '12 joules' }), PLAIN);
    assert.equal(feedback('That is the resistance minus the net force.', push, { label: '400 N' }), PLAIN);
  });
  test('a true one is', () => {
    assert.match(feedback('5 mol N₂ needs 15 mol H₂, which is more than you have.', ammonia, { label: '10 mol', sources }), /15 mol/);
    assert.match(feedback('That is 2 × 6, which left the speed unsquared.', energy, { label: '12 joules' }), /unsquared/);
  });
});
