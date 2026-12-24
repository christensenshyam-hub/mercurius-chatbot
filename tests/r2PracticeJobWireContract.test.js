'use strict';

// R2 fixes, pass 1: the practice job routes (docs/r2-fixes/CONTRACT-PASS1.md
// section 4) as one recorded transcript that BOTH sides test, made the way
// the Spec R2 ones are (tests/specR2Pass3WireContract.test.js).
//
// This suite drives the real server (ANTHROPIC_MOCK=1) with requests shaped
// exactly as the app builds them and compares every answer and every event
// with tests/fixtures/r2-fixes/wire/practice-job-transcript.json. The Swift
// side (StudyFeature/Tests/PracticeJobWireReplayTests.swift) reads the same
// file through the app's real job client and its set model.
//
// Re-record with
//   SPEC_R2_WIRE_RECORD=1 node --test tests/r2PracticeJobWireContract.test.js
// and then run the Swift tests.
//
// What it walks: a five-question review over three topics whose questions
// arrive out of order; a graded answer; a set that comes out one short;
// "Practice this" (one question); a set the student leaves (cancel); a set
// whose server process is KILLED while it is being written, and the next
// process on the same database; a job asked for by another session (404).
//
// Ids and sealed tokens become placeholders. A job id's placeholder has a
// job id's letters, because the app puts it in a path. Heartbeats come by the
// clock: one is kept where any came before the first question.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { spawnServer } = require('./support/spawnServer');

const TRANSCRIPT = path.join(__dirname, 'fixtures', 'r2-fixes', 'wire', 'practice-job-transcript.json');
const RECORD = process.env.SPEC_R2_WIRE_RECORD === '1';

const uuid = () => crypto.randomUUID().toUpperCase();
const pause = (ms) => new Promise((r) => { setTimeout(r, ms); });

// A topic, and how the mock answers for it. A chemistry question is slow, so
// the arrivals come in one fixed order and there is time to leave or be killed.
const topic = (subject, name, skill, objective, script) => ({ version: 1, subject, topic: name, skill, objective: `${objective} MOCK_ITEM:${script}` });
const CHEM = topic('Chemistry', 'Stoichiometry', 'Limiting reactants', 'Find the product yield.', 'ok+delay=500');
const CALC = topic('Math', 'Derivatives', 'Chain rule', 'Differentiate a composite function.', 'ok');
const MULT = topic('Math', 'Arithmetic', 'Multiplication', 'Multiply two whole numbers.', 'ok');
const BROKEN = topic('Math', 'Arithmetic', 'Long division', 'Divide two whole numbers.', 'bad,bad');

const plan = (entries, basis = 'saved') => ({
  requestId: '{{rid}}',
  plan: entries.map(([skill, count]) => ({ skill, count })),
  mode: 'practice',
  basis,
});

const files = [];
const procs = [];
let server;

async function boot(dbPath) {
  const s = spawnServer({
    SQLITE_PATH: dbPath, COACH_ENABLED: '1', SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
    MOCK_STREAM_DELAY_MS: '1', PRACTICE_JOB_HEARTBEAT_MS: '100', PRACTICE_JOB_LEASE_MS: '2500', PRACTICE_JOB_SWEEP_MS: '200',
  });
  procs.push(s.proc);
  const { base } = await s.ready;
  return { base, proc: s.proc };
}
const killed = (proc) => new Promise((r) => { proc.once('exit', r); proc.kill('SIGKILL'); });

/** Placeholder <-> value, both ways, for one walk. */
function makeVault() {
  const values = new Map([['{{sid}}', uuid()], ['{{sid:2}}', uuid()]]);
  const names = new Map([...values].map(([k, v]) => [v, k]));
  const counters = {};
  const remember = (value, name) => {
    if (names.has(value)) return names.get(value);
    counters[name] = (counters[name] || 0) + 1;
    const ph = name === 'job' ? `job-placeholder-${counters[name]}` : `{{${name}:${counters[name]}}}`;
    values.set(ph, value);
    names.set(value, ph);
    return ph;
  };
  const resolve = (template) => JSON.parse(JSON.stringify(template), (_k, v) => {
    if (v === '{{rid}}' || v === '{{sub}}') return uuid();
    return typeof v === 'string' && values.has(v) ? values.get(v) : v;
  });
  const KIND = { jobId: 'job', itemToken: 'itok', itemId: 'iid' };
  const normalize = (value) => {
    if (Array.isArray(value)) return value.map(normalize);
    if (!value || typeof value !== 'object') return value;
    return Object.fromEntries(Object.entries(value).map(([k, v]) => {
      if (typeof v === 'string' && KIND[k]) return [k, remember(v, KIND[k])];
      if (k === 'submissionId') return [k, '{{sub}}'];
      return [k, normalize(v)];
    }));
  };
  const resolvePath = (p) => p.replace(/job-placeholder-\d+/, (ph) => values.get(ph));
  return { resolve, resolvePath, normalize };
}

const firstItem = (frames) => frames.find((f) => f.type === 'item').item;

/** One heartbeat before the first question if any came there; none after it. */
function settleHeartbeats(frames) {
  const first = frames.findIndex((f) => f.type === 'item');
  return frames.filter((f, i) => f.type !== 'heartbeat' || (i < first && frames[i - 1].type !== 'heartbeat'));
}

async function walk() {
  const vault = makeVault();
  const steps = [];
  const send = async (name, client, method, route, { request, session = '{{sid}}', until, then } = {}) => {
    const stop = new AbortController();
    const res = await fetch(`${server.base}${vault.resolvePath(route)}`, {
      method,
      signal: stop.signal,
      headers: { 'X-Session-Id': vault.resolve(session), ...(request ? { 'Content-Type': 'application/json' } : {}) },
      ...(request ? { body: JSON.stringify(vault.resolve(request)) } : {}),
    });
    const entry = { name, client, method, path: route, session, ...(request ? { request } : {}), status: res.status };
    steps.push(entry);
    if (!(res.headers.get('content-type') || '').includes('text/event-stream')) {
      entry.body = vault.normalize(await res.json());
      return entry;
    }
    const frames = [];
    let text = '';
    let ended = null; // how the connection ended, when not by the server
    const decoder = new TextDecoder();
    try {
      for await (const chunk of res.body) {
        text += decoder.decode(chunk, { stream: true });
        for (let i = text.indexOf('\n\n'); i !== -1; i = text.indexOf('\n\n')) {
          const data = text.slice(0, i).replace(/^data: /, '');
          text = text.slice(i + 2);
          frames.push(data === '[DONE]' ? data : JSON.parse(data));
        }
        if (until && ended === null && until(frames)) ended = await then(stop);
      }
    } catch (err) {
      if (ended === null) throw err;
    }
    entry.frames = vault.normalize(settleHeartbeats(frames));
    if (ended) entry.ended = ended;
    return entry;
  };
  const create = (name, client, request, session) => send(name, client, 'POST', '/api/practice/jobs', { request, session });
  const events = (name, job, opts) => send(name, { action: 'automatic' }, 'GET', `/api/practice/jobs/${job}/events`, opts);
  const read = (name, client, job, session) => send(name, client, 'GET', `/api/practice/jobs/${job}`, { session });
  const answerFirst = (name, { frames }, text) => send(name, { action: 'answer', text }, 'POST', '/api/practice/grade', {
    request: { sessionId: '{{sid}}', submissions: [{ itemToken: firstItem(frames).itemToken, submissionId: '{{sub}}', response: { text }, hintsSeen: false, revealed: false }] },
  });
  const oneItem = (frames) => frames.some((f) => f.type === 'item');

  // 1. A review: slots CHEM CALC MULT CHEM CALC, grouped by topic in the
  // request. The second chemistry question is slow and arrives last.
  let job = (await create('review-create', { action: 'start', slots: ['CHEM', 'CALC', 'MULT', 'CHEM', 'CALC'] },
    plan([[CHEM, 2], [CALC, 2], [MULT, 1]]))).body.jobId;
  const review = await events('review-events', job);
  await read('review-read', { action: 'read' }, job);
  // 2. The first question answered and graded.
  await answerFirst('review-grade', review, '6 mol H2O');

  // 3. One topic's question fails twice: a shorter set.
  job = (await create('short-create', { action: 'start', slots: ['CHEM', 'CHEM', 'BROKEN'] }, plan([[CHEM, 2], [BROKEN, 1]]))).body.jobId;
  await events('short-events', job);

  // 4. "Practice this": one question.
  job = (await create('one-create', { action: 'practiceThis' }, {
    requestId: '{{rid}}', skill: CHEM, count: 1, source: { q: 'If 5 mol H2 react with 2 mol O2, how much water forms?' }, mode: 'practice',
  })).body.jobId;
  await events('one-events', job);

  // 5. The student leaves on question 1.
  const left = (await create('left-create', { action: 'start', slots: Array(5).fill('CHEM') }, plan([[CHEM, 5]], 'topic'))).body.jobId;
  await events('left-events', left, { until: oneItem, then: (stop) => { stop.abort(); return 'left'; } });
  await send('left-cancel', { action: 'leave' }, 'POST', `/api/practice/jobs/${left}/cancel`, { request: {} });
  await read('left-read', { action: 'resume' }, left);

  // 6. The server process is killed with question 1 out and two being
  // written; the next one, on the same database, writes the rest.
  job = (await create('killed-create', { action: 'start', slots: Array(5).fill('CHEM') }, plan([[CHEM, 5]], 'topic'))).body.jobId;
  const cut = await events('killed-events', job, { until: oneItem, then: async () => { await pause(150); await killed(server.proc); return 'killed'; } });
  server = await boot(files[0]);
  await read('killed-read', { action: 'automatic' }, job);
  await events('killed-events-after', job);
  // Its first question, answered: the mock's rows of seats, beds of tulips.
  await answerFirst('killed-grade', cut, String(firstItem(cut.frames).question.match(/\d+/g).reduce((a, b) => a * b)));

  // 7. The app has another session by now: the job isn't its own.
  await read('gone-read', { action: 'resume' }, left, '{{sid:2}}');
  await events('gone-events', left, { session: '{{sid:2}}' });
  await send('gone-cancel', { action: 'leave' }, 'POST', `/api/practice/jobs/${left}/cancel`, { request: {}, session: '{{sid:2}}' });

  return {
    description: 'R2 fixes pass 1 wire transcript (practice as a job): requests shaped as the app builds them, and what the server sent back (mock model, invented topics). Recorded by tests/r2PracticeJobWireContract.test.js; replayed by StudyFeature/Tests/PracticeJobWireReplayTests.swift. Never production data.',
    placeholders: {
      '{{sid}}, {{sid:2}}': 'the session id in X-Session-Id (client)',
      '{{rid}}': 'a client-minted requestId (UUID), a new one for every job',
      '{{sub}}': 'a client-minted submissionId (UUID), echoed on its result',
      'job-placeholder-N': 'a server-minted job id',
      '{{itok:N}}': 'a server-sealed practice item token (opaque to the app)',
      '{{iid:N}}': 'a server-minted practice item id',
    },
    ended: "how an event stream ended when the server didn't end it: 'left' (the app closed it), 'killed' (the server process died)",
    steps,
  };
}

describe('R2 fixes: the practice job wire transcript (server side of the app contract)', () => {
  let recorded;
  before(async () => {
    const dbPath = path.join(os.tmpdir(), `merc-wire-job-${crypto.randomBytes(4).toString('hex')}.db`);
    files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`);
    server = await boot(dbPath);
    recorded = await walk();
  });
  after(() => {
    for (const p of procs) { try { p.kill('SIGKILL'); } catch { /* gone */ } }
    for (const f of files) fs.rmSync(f, { force: true });
  });

  test(RECORD ? 'records the transcript' : 'the server sends exactly the recorded transcript', () => {
    if (RECORD) {
      fs.mkdirSync(path.dirname(TRANSCRIPT), { recursive: true });
      fs.writeFileSync(TRANSCRIPT, `${JSON.stringify(recorded, null, 2)}\n`);
      return;
    }
    const committed = JSON.parse(fs.readFileSync(TRANSCRIPT, 'utf8'));
    assert.deepEqual(recorded.steps.map((s) => s.name), committed.steps.map((s) => s.name));
    for (const [i, want] of committed.steps.entries()) {
      assert.deepEqual(recorded.steps[i], want, `step ${want.name} differs from the transcript (re-record with SPEC_R2_WIRE_RECORD=1, then run the Swift tests)`);
    }
  });

  const step = (name) => recorded.steps.find((s) => s.name === name);
  const kinds = (name) => step(name).frames.map((f) => (f === '[DONE]' ? f : f.type));
  const arrivals = (name) => step(name).frames.filter((f) => f.type === 'item').map((f) => f.index);
  const last = (name) => step(name).frames.find((f) => f.type === 'done');

  test('a job id at once; question 1 first, the others as they are ready, the whole set at the end', () => {
    assert.deepEqual([step('review-create').status, step('review-create').body.status], [202, 'running']);
    // 'checking' only while an explanation is really being checked, after its question is out.
    const checks = ['checking', 'checking_done'];
    assert.deepEqual(kinds('review-events'), ['snapshot', 'heartbeat', 'item', ...checks, 'item', 'item', 'item', 'item', ...checks, 'done', '[DONE]']);
    assert.deepEqual(arrivals('review-events'), [0, 2, 3, 4, 1], 'out of order');
    assert.deepEqual(last('review-events').items.map((i) => [i.index, i.planIndex]), [[0, 0], [1, 0], [2, 1], [3, 1], [4, 2]]);
    assert.deepEqual({ type: 'done', ...step('review-read').body }, last('review-events'));
    assert.deepEqual([step('review-grade').body.results[0].correct, step('review-grade').body.results[0].eligible], [true, true]);
  });

  test('a question that fails twice is a shorter set; one question is a job too', () => {
    const end = last('short-events');
    assert.deepEqual([end.status, end.short, end.requested, end.items.length, end.error], ['done', true, 3, 2, null]);
    assert.deepEqual([last('one-events').items.length, last('one-events').short], [1, false]);
  });

  test('left: cancelled, with the question that was made', () => {
    assert.deepEqual([step('left-cancel').status, step('left-cancel').body], [200, { status: 'cancelled' }]);
    assert.deepEqual([step('left-read').body.status, step('left-read').body.items.length], ['cancelled', 1]);
  });

  test('killed mid-set: the next process has question 1 as it was, and writes the rest', () => {
    assert.equal(step('killed-events').ended, 'killed');
    assert.deepEqual(kinds('killed-events'), ['snapshot', 'heartbeat', 'item']);
    const one = firstItem(step('killed-events').frames);
    const now = step('killed-read').body;
    assert.deepEqual([now.status, now.items], ['running', [one]]);
    const end = last('killed-events-after');
    assert.deepEqual([end.status, end.short, end.items.map((i) => i.index)], ['done', false, [0, 1, 2, 3, 4]]);
    assert.deepEqual(end.items[0], one);
    assert.equal(new Set(end.items.map((i) => i.question)).size, 5);
    const [graded] = step('killed-grade').body.results;
    assert.deepEqual([graded.correct, graded.eligible], [true, true], 'a question made before the restart is graded after it');
  });

  test("another session's job is 404 everywhere", () => {
    for (const name of ['gone-read', 'gone-events', 'gone-cancel']) assert.deepEqual([step(name).status, step(name).body.error], [404, 'job_not_found'], name);
  });

  test('nothing in it shows a key, and no session id is in a path or a body of a job', () => {
    for (const s of recorded.steps.filter((x) => x.path.startsWith('/api/practice/jobs'))) {
      assert.ok(!/correctId|"answer"|"key"|explanation|"hint"|\{\{sid/.test(JSON.stringify([s.path, s.request, s.body, s.frames])), s.name);
    }
  });
});
