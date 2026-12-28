'use strict';

// Spec R2 Pass 4 (launch): the server <-> iOS contract for the §13 demo and
// the measurements the launch kit relies on, as one recorded transcript
// (tests/fixtures/spec-r2/wire/pass4-transcript.json) that BOTH sides test,
// like Passes 1–3.
//
// It drives the real server (ANTHROPIC_MOCK=1, synthetic §5.6 fixtures; no
// model, no real student data) with requests shaped exactly as the iOS app
// builds them through its REAL APIClient:
//   GET  /api/coach/config   the onboarding's bounded wait (Ask or Your path)
//   POST /api/images         `APIClient.uploadImage` (no fileName: the
//                            ChatViewModel attaches none)
//   POST /api/chat           `buildChatRequest` (imageId on the photo turn)
//   POST /api/practice/*     `PracticeItemsRequest` / `PracticeGradeBody`
//
// Two paths (spec §13 item 3):
//   demo    photo → answer + automatic card → a wrong tap → the smaller
//           question → the right tap → "Try one on your own" → one graded,
//           independent attempt;
//   ignore  a question whose card is never touched → the next question at
//           once (its own card; nothing generated while idle; no miss).
// Plus the config probe with coaching on and off (two servers).
//
// It also records what the launch kit measures (docs/spec-r2/launch/
// measurement.md, pilot-plan.md): model calls and counted turns per path
// (API.md "the 30-second chemistry demo"), and the /metrics deltas. The Swift
// replay (ChatFeature/Tests/DemoWireReplayTests.swift) drives a ChatViewModel,
// a PracticeSessionModel and the local pilot recorder (CoachTelemetry) over
// the same recording and checks the device's counts agree with these server
// deltas (coverage numerator and denominator, replies, closes).
// Config decoding cases for old/new/malformed bodies:
// tests/fixtures/spec-r2/wire/pass4-config-cases.json (checked here against
// the real server, decoded by AppFeature/Tests/CoachConfigFixtureTests.swift).
//
// Re-record with
//   SPEC_R2_WIRE_RECORD=1 node --test tests/specR2Pass4WireContract.test.js
// then run the Swift tests.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { canonicalSubject } = require('../lib/coach/subjects');
const { waitFor } = require('./support/waitFor');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const TRANSCRIPT = path.join(FIX, 'wire', 'pass4-transcript.json');
const CONFIG_CASES = path.join(FIX, 'wire', 'pass4-config-cases.json');
const RECORD = process.env.SPEC_R2_WIRE_RECORD === '1';
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

const CHEM = fixture('followup-chemistry.json');
const CHEM_PLAIN = fixture('chemistry-limiting.json');
const CALC = fixture('calculus-sinx2.json');
const CHEM_ITEM = fixture('practice-chem-6h2-5o2.json');

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
// The smaller question a missed tap gets; first, so it is inside the 600 bytes a token quotes.
const stepTwo = (f) => (f.stepTwo ? ` MOCK_STEP2_B64:${b64(JSON.stringify(f.stepTwo))}` : '');
const scriptedCard = (f) => `${f.question}${stepTwo(f)} MOCK_SAY_B64:${b64(f.card)}`;
const scriptedModel = (f) => `${f.question} MOCK_SAY_B64:${b64(f.model)}`;
const cardSkill = (f) => {
  const block = JSON.parse(/<merc_asks>([\s\S]*?)<\/merc_asks>/.exec(f.card)[1]);
  const { subject, topic, skill, objective } = block.skill;
  // On a card the subject is always one of the server's own names.
  return { version: 1, subject: canonicalSubject(subject), topic, skill, objective };
};
// PracticeItemsRequest caps the source question at 600 characters (ASCII here).
const sourceQ = (text) => text.trim().slice(0, 600);

const IOS_COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
const uuid = () => crypto.randomUUID().toUpperCase();
const ADMIN = `admin-${crypto.randomBytes(6).toString('hex')}`;

// A synthetic, deterministic "photo": JPEG magic bytes and filler, no pixels
// of anything (the mock never looks at it). The Swift replay uploads the
// same bytes through its image preparer.
const PHOTO_B64 = Buffer.concat([
  Buffer.from('ffd8ffe000104a46494600010100000100010000', 'hex'),
  Buffer.alloc(40, 0x2a),
  Buffer.from('ffd9', 'hex'),
]).toString('base64');

const CHEM_SKILL = cardSkill(CHEM);
const DEMO_Q = scriptedCard(CHEM);
const IGNORE_Q1 = scriptedModel(CHEM_PLAIN);
const IGNORE_Q2 = scriptedModel(CALC);

/** `client` says what the app does to send the request (the Swift replay follows it). */
const STEPS = [
  { name: 'config', path: '/api/coach/config', method: 'GET', client: { action: 'coachConfig' } },
  {
    name: 'demo-photo-upload',
    path: '/api/images',
    client: { action: 'attachPhoto' },
    request: { sessionId: '{{sid}}', contentType: 'image/jpeg', data: PHOTO_B64 },
  },
  {
    name: 'demo-chemistry',
    client: { action: 'send', path: 'demo', photo: true },
    request: chat([user(DEMO_Q)], { imageId: '{{img:1}}' }),
  },
  {
    name: 'demo-reply-wrong',
    client: { action: 'answerCard', card: 'demo-chemistry', choiceId: 'a' },
    request: chat([user(DEMO_Q), assistant('{{reply:demo-chemistry}}'), user('Increase')], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 0, submissionId: '{{sub:1}}', token: '{{tok:1}}', choiceId: 'a' },
    }),
  },
  {
    name: 'demo-reply-right',
    client: { action: 'answerCard', card: 'demo-chemistry', choiceId: 'a' },
    request: chat([
      user(DEMO_Q), assistant('{{reply:demo-chemistry}}'),
      user('Increase'), assistant('{{reply:demo-reply-wrong}}'),
      user('Oxygen'),
    ], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 1, submissionId: '{{sub:2}}', token: '{{tok:2}}', choiceId: 'a' },
    }),
  },
  {
    name: 'demo-try-one',
    path: '/api/practice/items',
    client: { action: 'practiceLaunch', card: 'demo-chemistry', source: 'try_on_your_own' },
    request: { sessionId: '{{sid}}', skill: CHEM_SKILL, mode: 'practice', count: 1, source: { q: sourceQ(DEMO_Q) } },
  },
  {
    name: 'demo-grade',
    path: '/api/practice/grade',
    client: { action: 'submit', text: '6 mol H2O' },
    request: grade('{{itok:1}}', '{{sub:3}}', { text: '6 mol H2O' }),
  },
  {
    name: 'ignore-chemistry',
    client: { action: 'send', path: 'ignore', newThread: true },
    request: chat([user(IGNORE_Q1)]),
  },
  {
    name: 'ignore-next-question',
    client: { action: 'send', path: 'ignore', idleFirstMs: 400 },
    request: chat([user(IGNORE_Q1), assistant('{{reply:ignore-chemistry}}'), user(IGNORE_Q2)]),
  },
];

const PATHS = {
  demo: ['demo-photo-upload', 'demo-chemistry', 'demo-reply-wrong', 'demo-reply-right', 'demo-try-one', 'demo-grade'],
  ignore: ['ignore-chemistry', 'ignore-next-question'],
};

// NetworkingKit's chat body (APIClient+Chat.swift buildChatRequest).
function chat(messages, { coach, imageId } = {}) {
  return {
    messages,
    sessionId: '{{sid}}',
    responseMode: coach ? 'balanced' : 'concise',
    ...(imageId ? { imageId } : {}),
    capabilities: IOS_COACH,
    requestId: '{{rid}}',
    tutoring: 'answer_first',
    ...(coach ? { coach } : {}),
  };
}
function user(content) { return { role: 'user', content }; }
function assistant(content) { return { role: 'assistant', content }; }
function grade(itemToken, submissionId, response) {
  return { sessionId: '{{sid}}', submissions: [{ itemToken, submissionId, response, hintsSeen: false, revealed: false }] };
}

// ---------------------------------------------------------------------------

let on;
let off;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbOn = path.join(os.tmpdir(), `merc-wire4-${tag}.db`);
  const dbOff = path.join(os.tmpdir(), `merc-wire4-off-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-wire4-${tag}.jsonl`);
  files.push(dbOn, `${dbOn}-wal`, `${dbOn}-shm`, dbOff, `${dbOff}-wal`, `${dbOff}-shm`, captureFile);
  const limits = { SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000' };
  const a = spawnServer({ SQLITE_PATH: dbOn, MOCK_CAPTURE_FILE: captureFile, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '1', ADMIN_PASSWORD: ADMIN, ...limits });
  const b = spawnServer({ SQLITE_PATH: dbOff, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '0', ...limits });
  const [ra, rb] = await Promise.all([a.ready, b.ready]);
  on = { base: ra.base, proc: a.proc, dbPath: dbOn, captureFile };
  off = { base: rb.base, proc: b.proc };
});

after(() => {
  for (const s of [on, off]) { try { s.proc.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

/** Placeholder <-> value, both ways, for one walk (as Pass 2's). */
function makeVault(sessionId) {
  const byPlaceholder = new Map([['{{sid}}', sessionId]]);
  const byValue = new Map([[sessionId, '{{sid}}']]);
  const counters = { mid: 0, cid: 0, tok: 0, itok: 0, iid: 0, img: 0 };
  const replies = new Map();
  const remember = (kind, value) => {
    if (byValue.has(value)) return byValue.get(value);
    counters[kind] += 1;
    const ph = `{{${kind}:${counters[kind]}}}`;
    byPlaceholder.set(ph, value);
    byValue.set(value, ph);
    return ph;
  };
  const resolve = (template, rid) => JSON.parse(JSON.stringify(template), (_k, v) => {
    if (typeof v !== 'string') return v;
    if (v === '{{rid}}') return rid;
    const reply = /^\{\{reply:([a-z0-9-]+)\}\}$/.exec(v);
    if (reply) {
      assert.ok(replies.has(reply[1]), `no reply recorded for ${reply[1]}`);
      return replies.get(reply[1]);
    }
    if (/^\{\{sub:\d+\}\}$/.test(v) && !byPlaceholder.has(v)) {
      const id = uuid();
      byPlaceholder.set(v, id);
      byValue.set(id, v);
    }
    if (/^\{\{[a-z]+:\d+\}\}$|^\{\{sid\}\}$/.test(v)) {
      assert.ok(byPlaceholder.has(v), `placeholder ${v} used before the server sent it`);
      return byPlaceholder.get(v);
    }
    return v;
  });
  const KIND = { messageId: 'mid', replyMessageId: 'mid', cardId: 'cid', token: 'tok', retryToken: 'tok', itemToken: 'itok', itemId: 'iid' };
  const normalize = (value, rid) => {
    if (Array.isArray(value)) return value.map((v) => normalize(v, rid));
    if (!value || typeof value !== 'object') return value;
    const out = {};
    for (const [k, v] of Object.entries(value)) {
      if (typeof v === 'string' && KIND[k]) out[k] = remember(KIND[k], v);
      else if (k === 'requestId' && typeof v === 'string') {
        assert.equal(v, rid, "every frame echoes this request's own id");
        out[k] = '{{rid}}';
      } else if ((k === 'sessionId' || k === 'submissionId') && typeof v === 'string') out[k] = byValue.get(v) || v;
      else out[k] = normalize(v, rid);
    }
    return out;
  };
  // POST /api/images: the id is an opaque server capability, the time is the clock's.
  const normalizeUpload = (body) => {
    const ph = remember('img', body.id);
    assert.equal(body.url, `/api/images/${body.id}`);
    assert.ok(!Number.isNaN(Date.parse(body.createdAt)));
    return { ...body, id: ph, url: `/api/images/${ph}`, createdAt: '{{time}}' };
  };
  return { resolve, normalize, normalizeUpload, replies };
}

async function readSse(res) {
  const text = await res.text();
  const frames = [];
  for (const block of text.split('\n\n')) {
    const line = block.trim();
    if (!line.startsWith('data: ')) continue;
    frames.push(line === 'data: [DONE]' ? '[DONE]' : JSON.parse(line.slice(6)));
  }
  const merged = [];
  for (const f of frames) {
    const last = merged[merged.length - 1];
    if (f && f.type === 'delta' && last && last.type === 'delta') last.text += f.text;
    else merged.push(f && f.type === 'delta' ? { ...f } : f);
  }
  return merged;
}

/** Model calls so far (one capture line per call). */
const calls = () => (fs.existsSync(on.captureFile) ? fs.readFileSync(on.captureFile, 'utf8').split('\n').filter(Boolean).length : 0);

/**
 * Usage rows for one session (route, kind, answered), oldest first. A kind
 * 'image' row is the photo upload (the session's photo allowance, its own
 * count), never a chat or helper turn.
 */
function usage(sessionId) {
  const Database = require('better-sqlite3');
  const sqlite = new Database(on.dbPath, { readonly: true });
  try {
    return sqlite.prepare("SELECT route, kind, answered FROM usage WHERE session_id = ? AND kind <> 'session' ORDER BY ts, id").all(sessionId);
  } finally {
    sqlite.close();
  }
}

async function scrape() {
  const res = await fetch(`${on.base}/metrics`, { headers: { 'x-admin-password': ADMIN } });
  assert.equal(res.status, 200);
  return res.text();
}
function metricValue(text, name, labels) {
  const want = Object.entries(labels).map(([k, v]) => `${k}="${v}"`);
  const line = text.split('\n').find((l) => l.startsWith(`${name}{`) && want.every((w) => l.includes(w)));
  return line ? Number(line.trim().split(/\s+/).pop()) : 0;
}
const SERIES = [
  ['coach_card_total', { status: 'open', reason: 'none' }, 'card_open'],
  ['coach_card_total', { status: 'unavailable' }, 'card_unavailable'],
  ['coach_card_total', { status: 'none', reason: 'dropped' }, 'card_none_dropped'],
  ['coach_card_total', { status: 'none', reason: 'model' }, 'card_none_model'],
  ['coach_card_total', { status: 'none', reason: 'not_asked' }, 'card_none_not_asked'],
  ['coach_reply_total', { status: 'open' }, 'reply_open'],
  ['coach_reply_total', { status: 'finished' }, 'reply_finished'],
  ['coach_reply_total', { status: 'explained' }, 'reply_explained'],
  ['coach_retry_total', { status: 'open' }, 'retry_open'],
];
const snapshot = (text) => Object.fromEntries(SERIES.map(([name, labels, key]) => [key, metricValue(text, name, labels)]));

async function send(step, vault, base) {
  const rid = uuid();
  const route = step.path || '/api/chat';
  const method = step.method || 'POST';
  const init = { method, headers: { Accept: route === '/api/chat' ? 'text/event-stream' : 'application/json' } };
  if (method === 'POST') {
    init.headers['Content-Type'] = 'application/json';
    init.body = JSON.stringify(vault.resolve(step.request, rid));
  }
  const res = await fetch(`${base}${route}`, init);
  const entry = { name: step.name, method, path: route, client: step.client, ...(step.request ? { request: step.request } : {}), status: res.status };
  if ((res.headers.get('content-type') || '').includes('text/event-stream')) {
    const frames = await readSse(res);
    entry.frames = vault.normalize(frames, rid);
    const complete = frames.find((f) => f && f.type === 'complete');
    if (complete) vault.replies.set(step.name, complete.reply);
  } else if (route === '/api/images') {
    entry.body = vault.normalizeUpload(await res.json());
  } else {
    entry.body = vault.normalize(await res.json(), null);
  }
  return entry;
}

async function walk() {
  const sessionId = uuid();
  const vault = makeVault(sessionId);
  const out = [];
  const counts = {};
  const metricsBefore = snapshot(await scrape());
  for (const [pathName, names] of Object.entries(PATHS)) {
    const c0 = calls();
    const u0 = usage(sessionId).length;
    for (const name of names) {
      const step = STEPS.find((s) => s.name === name);
      if (step.client.idleFirstMs) {
        // The card sits untouched: nothing is generated while it waits.
        const idle0 = calls();
        await new Promise((r) => setTimeout(r, step.client.idleFirstMs));
        assert.equal(calls() - idle0, 0, 'no model call while a card waits');
      }
      out.push(await send(step, vault, on.base));
    }
    const expectedRows = pathName === 'demo' ? 6 : 4;
    await waitFor(() => usage(sessionId).length - u0, (n) => n >= expectedRows, { timeoutMs: 5000 });
    await new Promise((r) => setTimeout(r, 150));
    const rows = usage(sessionId).slice(u0);
    counts[pathName] = {
      modelCalls: calls() - c0,
      countedTurns: rows.filter((r) => r.answered === 1 && r.kind !== 'image').length,
      photoUploads: rows.filter((r) => r.kind === 'image').length,
    };
  }
  const metricsAfter = snapshot(await scrape());
  const metrics = Object.fromEntries(Object.keys(metricsAfter).map((k) => [k, metricsAfter[k] - metricsBefore[k]]));
  out.unshift(await send(STEPS[0], vault, on.base));
  const offStep = { ...STEPS[0], name: 'config-off', client: { action: 'coachConfig', server: 'COACH_ENABLED=0' } };
  out.splice(1, 0, await send(offStep, vault, off.base));
  return {
    description: 'Spec R2 Pass 4 wire transcript (launch): the §13 demo (photo → answer + automatic card → wrong tap → smaller question → right tap → "Try one on your own" → one independent attempt) and the ignore path (a card never touched, the next question at once), with requests shaped as the iOS app builds them, what the server sent back (mock model, synthetic §5.6 fixtures), the model calls / counted turns per path and the /metrics deltas over both paths. Recorded by tests/specR2Pass4WireContract.test.js; replayed by ChatFeature/Tests/DemoWireReplayTests.swift. Never production data.',
    placeholders: {
      '{{sid}}': 'the session id (client)',
      '{{rid}}': "this step's requestId (client-minted UUID, echoed on every frame)",
      '{{reply:<step>}}': "that step's complete.reply (the client's own copy of the answer)",
      '{{sub:N}}': 'a client-minted submissionId (UUID)',
      '{{img:N}}': 'a server-minted image id (also inside its url)',
      '{{time}}': 'a server timestamp',
      '{{mid:N}}': 'a server-minted messageId',
      '{{cid:N}}': 'a server-minted cardId',
      '{{tok:N}}': 'a server-sealed card token',
      '{{itok:N}}': 'a server-sealed practice item token',
      '{{iid:N}}': 'a server-minted practice item id',
    },
    paths: PATHS,
    counts,
    metrics,
    steps: out,
  };
}

// ---------------------------------------------------------------------------

describe('Spec R2 Pass 4 wire transcript: the §13 demo and the ignore path', () => {
  let recorded;
  before(async () => { recorded = await walk(); });

  test(RECORD ? 'records the transcript' : 'the server sends exactly the recorded transcript', () => {
    if (RECORD) {
      fs.mkdirSync(path.dirname(TRANSCRIPT), { recursive: true });
      fs.writeFileSync(TRANSCRIPT, `${JSON.stringify(recorded, null, 2)}\n`);
      return;
    }
    const committed = JSON.parse(fs.readFileSync(TRANSCRIPT, 'utf8'));
    assert.deepEqual(recorded.counts, committed.counts, 'calls / counted turns per path');
    assert.deepEqual(recorded.metrics, committed.metrics, '/metrics deltas');
    assert.equal(recorded.steps.length, committed.steps.length);
    for (let i = 0; i < committed.steps.length; i += 1) {
      assert.deepEqual(recorded.steps[i], committed.steps[i], `step ${committed.steps[i].name} differs from the transcript (re-record with SPEC_R2_WIRE_RECORD=1, then run the Swift tests)`);
    }
  });

  const step = (name) => recorded.steps.find((s) => s.name === name);
  const frame = (s, type) => s.frames.find((f) => f && f.type === type);
  const types = (s) => s.frames.map((f) => (f === '[DONE]' ? f : f.type));

  test('config: the onboarding wait reads {enabled} — on lands on Ask, off keeps Your path; both bodies are the decoding fixture\'s', () => {
    const cases = JSON.parse(fs.readFileSync(CONFIG_CASES, 'utf8')).cases;
    const byName = Object.fromEntries(cases.map((c) => [c.name, c]));
    assert.deepEqual([step('config').status, step('config').body], [200, byName['server-on'].body]);
    assert.deepEqual([step('config-off').status, step('config-off').body], [200, byName['server-off'].body]);
    assert.equal(byName['server-on'].status, 200);
    assert.equal(byName['server-off'].status, 200);
  });

  test('demo: the photo is uploaded first; the answer (4 mol H₂O) streams before exactly one automatic card', () => {
    const up = step('demo-photo-upload');
    assert.equal(up.status, 201);
    assert.deepEqual([up.body.id, up.body.contentType, up.body.fileName], ['{{img:1}}', 'image/jpeg', null]);
    const s = step('demo-chemistry');
    const t = types(s);
    assert.ok(t.indexOf('delta') < t.indexOf('answer_done') && t.indexOf('answer_done') < t.indexOf('coach'), t.join(','));
    assert.match(frame(s, 'delta').text, /4 mol H₂O/);
    assert.equal(s.frames.filter((f) => f && f.type === 'coach').length, 1);
    assert.equal(frame(s, 'coach').status, 'open');
    assert.ok(!JSON.stringify(s.frames).includes('<merc_asks'), 'no block markup reaches the app');
  });

  test('demo: a wrong tap gets the smaller question on the SAME card; the right tap finishes it with "Try one on your own"', () => {
    const card = frame(step('demo-chemistry'), 'coach').card;
    const wrong = frame(step('demo-reply-wrong'), 'coach_state');
    assert.deepEqual([wrong.cardId, wrong.turn, wrong.status, wrong.choices.length], [card.cardId, 1, 'open', 3]);
    assert.ok(!frame(step('demo-reply-wrong'), 'coach'), 'never a second card');
    const right = frame(step('demo-reply-right'), 'coach_state');
    assert.deepEqual([right.turn, right.status], [2, 'finished']);
    assert.deepEqual(right.practiceOffer, { skill: CHEM_SKILL });
  });

  test('demo: one fresh item with no answer shown, graded once as an independent first attempt', () => {
    const item = step('demo-try-one').body.items[0];
    assert.deepEqual([item.question, item.unit, item.origin], [CHEM_ITEM.item.question, 'mol H₂O', 'practice']);
    assert.ok(!/correctId|explanation|"value"/.test(JSON.stringify(step('demo-try-one').body)), 'no key before grading');
    const r = step('demo-grade').body.results[0];
    assert.deepEqual([r.status, r.correct, r.eligible, r.firstAttempt], ['graded', true, true, true]);
  });

  test('ignore: the next question is answered at once with its own card; the untouched card costs nothing and records no miss', () => {
    const first = frame(step('ignore-chemistry'), 'coach');
    const next = frame(step('ignore-next-question'), 'coach');
    assert.deepEqual([first.status, next.status], ['open', 'open']);
    assert.notEqual(first.messageId, next.messageId);
    assert.notEqual(first.card.cardId, next.card.cardId);
    assert.ok(!step('ignore-next-question').request.coach, 'the next question is not a card reply');
    assert.equal(frame(step('ignore-next-question'), 'complete').streak, frame(step('ignore-chemistry'), 'complete').streak);
  });

  test('requests (API.md "the 30-second chemistry demo"): demo = 5 model calls (the card, the smaller question and the checked explanation are their own; the right tap makes none), 2 counted turns (+ the photo upload, no model call); ignore = 2 calls and 1 turn per question', () => {
    assert.deepEqual(recorded.counts, {
      demo: { modelCalls: 5, countedTurns: 2, photoUploads: 1 },
      ignore: { modelCalls: 4, countedTurns: 2, photoUploads: 0 },
    });
  });

  test('metrics over both paths: three cards opened, one smaller question, one close; nothing else', () => {
    assert.deepEqual(recorded.metrics, {
      card_open: 3, card_unavailable: 0, card_none_dropped: 0, card_none_model: 0, card_none_not_asked: 0,
      reply_open: 1, reply_finished: 1, reply_explained: 0, retry_open: 0,
    });
  });
});

describe('Spec R2 Pass 4 config decoding fixture (pass4-config-cases.json)', () => {
  test('every case is well formed and says what the app does with it', () => {
    const { cases } = JSON.parse(fs.readFileSync(CONFIG_CASES, 'utf8'));
    const names = new Set();
    for (const c of cases) {
      assert.ok(!names.has(c.name), `duplicate ${c.name}`);
      names.add(c.name);
      assert.equal(typeof c.status, 'number', c.name);
      assert.ok(typeof c.raw === 'string' || 'body' in c, `${c.name}: a body or raw text`);
      assert.ok(c.expect && ['on', 'off', 'keep'].includes(c.expect.refresh), `${c.name}: expect.refresh`);
      assert.ok(c.expect.decodes === null || typeof c.expect.decodes === 'boolean', `${c.name}: expect.decodes`);
    }
    for (const n of ['server-on', 'server-off', 'old-server-404', 'unknown-fields', 'malformed-enabled-string']) assert.ok(names.has(n), n);
  });
});
