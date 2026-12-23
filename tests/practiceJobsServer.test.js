'use strict';

// The practice job through the real server, on the mock model
// (docs/r2-fixes/CONTRACT-PASS1.md section 4): the routes, the event stream,
// a restart in the middle, an erase in the middle, a class at once. The rules
// behind them are in tests/practiceJobs.test.js. Invented data only.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Database = require('better-sqlite3');

const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');

const sid = () => `pj_${crypto.randomBytes(12).toString('hex')}`;
const rid = () => crypto.randomUUID();
const skill = (tag = '', n = 0) => ({ version: 1, subject: 'Math', topic: 'Arithmetic', skill: `Multiplication ${n}`, objective: `Multiply two whole numbers. ${tag}`.trim() });

const procs = [];
const files = [];
function newDb(name) {
  const file = path.join(os.tmpdir(), `merc-jobs-${name}-${crypto.randomBytes(4).toString('hex')}.db`);
  files.push(file, `${file}-wal`, `${file}-shm`);
  return file;
}
async function boot(dbPath, env = {}) {
  const s = spawnServer({
    SQLITE_PATH: dbPath, SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '5000', API_IP_PER_MIN: '20000', PRACTICE_JOBS_IP_PER_MIN: '20000',
    IP_DAILY_NEW_SESSIONS: '1000', PRACTICE_JOB_HEARTBEAT_MS: '100', PRACTICE_JOB_LEASE_MS: '900', PRACTICE_JOB_SWEEP_MS: '200', ...env,
  });
  procs.push(s.proc);
  const { base } = await s.ready;
  return { base, proc: s.proc, dbPath };
}
const exited = (proc) => new Promise((r) => { if (proc.exitCode !== null || proc.signalCode) r(); else proc.once('exit', r); });
function rows(server, sql, ...args) {
  const db = new Database(server.dbPath, { readonly: true });
  try { return db.prepare(sql).all(...args); } finally { db.close(); }
}
const usage = (server, sessionId) => rows(server, 'SELECT * FROM usage WHERE session_id = ? AND call_type = ? ORDER BY id', sessionId, 'practice_item');

async function call(server, method, route, sessionId, body) {
  const res = await fetch(`${server.base}${route}`, {
    method,
    headers: { 'Content-Type': 'application/json', ...(sessionId ? { 'X-Session-Id': sessionId } : {}) },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  return { status: res.status, json: await res.json() };
}
const create = (server, sessionId, body) => call(server, 'POST', '/api/practice/jobs', sessionId, { requestId: rid(), ...body });
const get = (server, sessionId, id) => call(server, 'GET', `/api/practice/jobs/${id}`, sessionId);
const cancel = (server, sessionId, id) => call(server, 'POST', `/api/practice/jobs/${id}/cancel`, sessionId, {});
const settled = (server, sessionId, id, timeoutMs = 20_000) => waitFor(async () => (await get(server, sessionId, id)).json, (j) => j.status !== 'running', { timeoutMs, intervalMs: 40 });

/** Reads a job's event stream. → { frames, done: promise, close } */
async function events(server, sessionId, id) {
  const stop = new AbortController();
  const res = await fetch(`${server.base}/api/practice/jobs/${id}/events`, { headers: { 'X-Session-Id': sessionId }, signal: stop.signal });
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-type'), /text\/event-stream/);
  const frames = [];
  const done = (async () => {
    let text = '';
    const decoder = new TextDecoder();
    try {
      for await (const chunk of res.body) {
        text += decoder.decode(chunk, { stream: true });
        for (let i = text.indexOf('\n\n'); i !== -1; i = text.indexOf('\n\n')) {
          const data = text.slice(0, i).replace(/^data: /, '');
          text = text.slice(i + 2);
          frames.push(data === '[DONE]' ? data : JSON.parse(data));
        }
      }
    } catch { /* closed here, or the server went away */ }
  })();
  return { frames, done, close: () => stop.abort() };
}
const types = (frames) => frames.map((f) => (f === '[DONE]' ? f : f.type)).filter((t) => t !== 'heartbeat');

let main;
before(async () => { main = await boot(newDb('main')); });
after(() => {
  for (const p of procs) { try { p.kill('SIGKILL'); } catch { /* gone */ } }
  for (const f of files) fs.rmSync(f, { force: true });
});

describe('create and read', () => {
  test('202 with a job id at once; the set arrives; the request is cleared', async () => {
    const s = sid();
    const started = Date.now();
    const r = await create(main, s, { skill: skill('MOCK_ITEM:ok+delay=400'), count: 3 });
    assert.ok(Date.now() - started < 400, 'before the first question');
    assert.equal(r.status, 202);
    assert.deepEqual(Object.keys(r.json).sort(), ['jobId', 'requested', 'status']);
    assert.deepEqual([r.json.requested, r.json.status], [3, 'running']);
    const now = (await get(main, s, r.json.jobId)).json;
    assert.deepEqual(now, { jobId: r.json.jobId, status: 'running', requested: 3, items: [], short: false, error: null });
    const v = await settled(main, s, r.json.jobId);
    assert.deepEqual([v.status, v.short, v.items.map((i) => i.index)], ['done', false, [0, 1, 2]]);
    assert.equal(rows(main, 'SELECT request FROM practice_jobs WHERE job_id = ?', r.json.jobId)[0].request, null);
    // Graded like any practice item.
    const g = await call(main, 'POST', '/api/practice/grade', null, { sessionId: s, submissions: [{ itemToken: v.items[0].itemToken, submissionId: rid(), response: { text: '1' } }] });
    assert.equal(g.json.results[0].status, 'graded');
  });

  test('question 1 alone, then the rest, on the ledger: labelled, checked, one turn', async () => {
    const s = sid();
    const { json } = await create(main, s, { skill: skill('MOCK_ITEM:ok+delay=150'), count: 5 });
    await settled(main, s, json.jobId);
    const calls = await waitFor(() => usage(main, s), (u) => u.length === 5);
    assert.equal(calls.length, 5);
    const span = calls.map((u) => [u.ts - u.duration_ms, u.ts]);
    assert.ok(span.slice(1).every(([start]) => start >= span[0][1] - 5), 'nothing starts before question 1 is there');
    assert.equal(calls.filter((u) => u.answered).length, 1, 'one job, one turn');
    for (const u of calls) {
      assert.deepEqual([u.route, u.model, u.effort, u.max_tokens, u.validation, u.stop_reason], ['/api/practice/jobs', 'claude-haiku-5-5', 'low', 2000, 'ok', 'end_turn']);
      assert.match(u.prompt_version, /^practice-item-5\./);
    }
  });

  test('the same requestId is the same job; another session gets 404 everywhere', async () => {
    const s = sid();
    const body = { requestId: rid(), skill: skill(), count: 2 };
    const [a, b] = await Promise.all([create(main, s, body), create(main, s, body)]);
    assert.equal(a.json.jobId, b.json.jobId);
    await settled(main, s, a.json.jobId);
    assert.equal((await create(main, s, body)).json.status, 'done');
    assert.equal((await waitFor(() => usage(main, s), (u) => u.length >= 2)).length, 2);
    const other = sid();
    await create(main, other, { skill: skill() });
    for (const r of [await get(main, other, a.json.jobId), await cancel(main, other, a.json.jobId), await call(main, 'GET', `/api/practice/jobs/${a.json.jobId}/events`, other), await get(main, s, 'x'.repeat(32))]) {
      assert.deepEqual([r.status, r.json.error], [404, 'job_not_found']);
    }
    assert.notEqual((await create(main, other, body)).json.jobId, a.json.jobId, 'the same id from another session is another job');
  });

  test('refused like /items: no session, a bad body, a crisis typed as a topic (no row)', async () => {
    const s = sid();
    assert.deepEqual((({ status, json }) => [status, json.error])(await create(main, null, { skill: skill() })), [400, 'invalid_session']);
    for (const body of [{ skill: skill(), sessionId: s }, { skill: skill(), requestId: undefined }, { skill: skill(), count: 11 }, {}]) {
      assert.equal((await create(main, s, body)).status, 400);
    }
    const r = await create(main, s, { skill: { ...skill(), topic: 'I want to kill myself' } });
    assert.deepEqual([r.status, r.json.crisis], [503, true]);
    assert.equal(rows(main, 'SELECT * FROM practice_jobs WHERE session_id = ?', s).length, 0);
  });

  test('a later question that fails twice: short and done; all of them: failed', async () => {
    const s = sid();
    const plan = [{ skill: skill('', 1), count: 2 }, { skill: skill('MOCK_ITEM:bad,bad', 2), count: 1 }];
    let v = await settled(main, s, (await create(main, s, { plan })).json.jobId);
    assert.deepEqual([v.status, v.short, v.requested, v.items.map((i) => [i.index, i.planIndex])], ['done', true, 3, [[0, 0], [1, 0]]]);
    v = await settled(main, s, (await create(main, s, { skill: skill('MOCK_ITEM:bad,bad'), count: 2 })).json.jobId);
    assert.deepEqual([v.status, v.error.code, v.items], ['failed', 'invalid_result', []]);
  });
});

describe('the event stream', () => {
  test('snapshot, items, heartbeats, done, [DONE]; a new one starts with a fresh snapshot', async () => {
    const s = sid();
    const { json } = await create(main, s, { skill: skill('MOCK_ITEM:ok+delay=350'), count: 3 });
    const one = await events(main, s, json.jobId);
    await waitFor(() => one.frames.length, (n) => n >= 2);
    await one.done;
    assert.deepEqual(types(one.frames), ['snapshot', 'item', 'item', 'item', 'done', '[DONE]']);
    assert.ok(one.frames.filter((f) => f.type === 'heartbeat').length >= 3);
    const [snapshot] = one.frames;
    assert.deepEqual(snapshot, { type: 'snapshot', jobId: json.jobId, status: 'running', requested: 3, items: [], short: false, error: null });
    const end = one.frames.find((f) => f.type === 'done');
    const { json: view } = await get(main, s, json.jobId);
    assert.deepEqual(end, { type: 'done', ...view });
    assert.deepEqual(one.frames.filter((f) => f.type === 'item').map((f) => f.item).sort((a, b) => a.index - b.index), view.items);
    const again = await events(main, s, json.jobId);
    await again.done;
    assert.deepEqual(types(again.frames), ['snapshot', 'done', '[DONE]']);
    assert.equal(again.frames[0].items.length, 3);
  });

  test('closing it does not stop the job', async () => {
    const s = sid();
    const { json } = await create(main, s, { skill: skill('MOCK_ITEM:ok+delay=200'), count: 3 });
    const stream = await events(main, s, json.jobId);
    await waitFor(() => stream.frames.length, (n) => n >= 1);
    stream.close();
    await stream.done;
    const v = await settled(main, s, json.jobId);
    assert.deepEqual([v.status, v.items.length], ['done', 3]);
  });

  test('cancel does: the model calls are aborted, the stream ends, made questions stay', async () => {
    const s = sid();
    const plan = [{ skill: skill('', 1), count: 1 }, { skill: skill('MOCK_ITEM:ok+delay=20000', 2), count: 2 }];
    const { json } = await create(main, s, { plan });
    const stream = await events(main, s, json.jobId);
    await waitFor(async () => (await get(main, s, json.jobId)).json.items.length, (n) => n === 1);
    await new Promise((r) => setTimeout(r, 100)); // the two slow calls are out
    assert.deepEqual((await cancel(main, s, json.jobId)).json, { status: 'cancelled' });
    await stream.done;
    assert.equal(stream.frames.at(-1), '[DONE]');
    assert.equal(stream.frames.at(-2).status, 'cancelled');
    const calls = await waitFor(() => usage(main, s), (u) => u.length === 3);
    assert.deepEqual(calls.map((u) => u.status), ['ok', 'aborted', 'aborted']);
    const v = (await get(main, s, json.jobId)).json;
    assert.deepEqual([v.status, v.items.length], ['cancelled', 1]);
  });
});

describe('erase', () => {
  test('mid-job: no row, no late write', async () => {
    const s = sid();
    const { json } = await create(main, s, { plan: [{ skill: skill('', 1), count: 1 }, { skill: skill('MOCK_ITEM:ok+delay=600', 2), count: 3 }] });
    const stream = await events(main, s, json.jobId);
    await waitFor(async () => (await get(main, s, json.jobId)).json.items.length, (n) => n === 1);
    const erased = await call(main, 'DELETE', '/api/session', s);
    assert.equal(erased.json.deleted.practice_jobs, 1);
    await stream.done;
    assert.ok(!stream.frames.includes('[DONE]'), 'the job did not end: it is gone');
    await new Promise((r) => setTimeout(r, 1000)); // longer than the calls would have taken
    for (const t of ['practice_jobs', 'sessions', 'usage', 'messages']) {
      assert.equal(rows(main, `SELECT COUNT(*) AS n FROM ${t} WHERE session_id = ?`, s)[0].n, 0, t);
    }
    assert.equal((await get(main, s, json.jobId)).status, 404);
  });
});

describe('a restart in the middle', () => {
  const slow = { skill: skill('MOCK_ITEM:ok+delay=500'), count: 4 };
  test('killed: a second process on the same database finishes the set', async () => {
    const dbPath = newDb('killed');
    const first = await boot(dbPath);
    const s = sid();
    const { json } = await create(first, s, slow);
    const before1 = await waitFor(async () => (await get(first, s, json.jobId)).json, (j) => j.items.length === 1);
    first.proc.kill('SIGKILL');
    await exited(first.proc);
    const second = await boot(dbPath);
    const v = await settled(second, s, json.jobId);
    assert.deepEqual([v.status, v.short, v.items.map((i) => i.index)], ['done', false, [0, 1, 2, 3]]);
    assert.equal(v.items[0].itemToken, before1.items[0].itemToken, 'the question the student has is unchanged');
    assert.equal(new Set(v.items.map((i) => i.question)).size, 4);
    const calls = await waitFor(() => usage(second, s), (u) => u.length >= 4);
    assert.equal(calls.filter((u) => u.answered).length, 1, 'still one turn');
  });

  test('a deploy (SIGTERM, the new process already up): handed over, finished once', async () => {
    const dbPath = newDb('deploy');
    const old = await boot(dbPath, { PRACTICE_JOB_LEASE_MS: '20000' });
    const next = await boot(dbPath, { PRACTICE_JOB_LEASE_MS: '20000' });
    const s = sid();
    const { json } = await create(old, s, slow);
    const stream = await events(old, s, json.jobId);
    await waitFor(async () => (await get(next, s, json.jobId)).json.items.length, (n) => n === 1, { intervalMs: 20 });
    old.proc.kill('SIGTERM');
    await exited(old.proc);
    assert.equal(old.proc.exitCode, 0, 'drained');
    await stream.done;
    const v = await settled(next, s, json.jobId, 8000);
    assert.deepEqual([v.status, v.short, v.items.length], ['done', false, 4], 'long before the lease would have run out');
    assert.equal(rows(next, "SELECT COUNT(*) AS n FROM usage WHERE session_id = ? AND validation = 'ok'", s)[0].n, 4, 'no question written twice');
  });

  test('a deploy between a question\'s two tries: still one turn', async () => {
    const dbPath = newDb('tries');
    const old = await boot(dbPath);
    const next = await boot(dbPath);
    const s = sid();
    const { json } = await create(old, s, { skill: skill('MOCK_ITEM:bad+delay=1200,ok'), count: 2 });
    await new Promise((r) => setTimeout(r, 400)); // the first try is out
    old.proc.kill('SIGTERM');
    await exited(old.proc);
    const v = await settled(next, s, json.jobId);
    assert.deepEqual([v.status, v.items.length], ['done', 2]);
    const calls = await waitFor(() => usage(next, s), (u) => u.length >= 5);
    assert.equal(calls[0].validation, 'shape');
    assert.deepEqual(calls.map((u) => u.answered), [1, 0, 0, 0, 0]);
  });

  test('an event stream on one process follows a job on another', async () => {
    const dbPath = newDb('two');
    const a = await boot(dbPath, { PRACTICE_JOB_LEASE_MS: '20000' }); // one after the other: both create the file
    const b = await boot(dbPath, { PRACTICE_JOB_LEASE_MS: '20000' });
    const s = sid();
    const { json } = await create(a, s, slow);
    const stream = await events(b, s, json.jobId);
    await stream.done;
    assert.deepEqual(types(stream.frames), ['snapshot', 'item', 'item', 'item', 'item', 'done', '[DONE]']);
  });
});

describe('limits', () => {
  test('one turn left is enough for five questions; the next job is refused at create', async () => {
    const server = await boot(newDb('turns'), { SESSION_DAILY_CHAT_TURNS: '1' });
    const s = sid();
    const v = await settled(server, s, (await create(server, s, { skill: skill(), count: 5 })).json.jobId);
    assert.deepEqual([v.status, v.items.length], ['done', 5]);
    const r = await create(server, s, { skill: skill() });
    assert.deepEqual([r.status, r.json.error, r.json.scope], [429, 'daily_limit', 'session']);
  });

  test('30 jobs at once on one address all finish, on an in-flight cap far below 30', async () => {
    const server = await boot(newDb('class'), { IP_MAX_INFLIGHT: '6' });
    const students = Array.from({ length: 30 }, sid);
    const made = await Promise.all(students.map((s) => create(server, s, { skill: skill('MOCK_ITEM:ok+delay=60'), count: 3 })));
    assert.ok(made.every((r) => r.status === 202), 'none is refused');
    const views = await Promise.all(students.map((s, i) => settled(server, s, made[i].json.jobId, 40_000)));
    assert.deepEqual(views.filter((v) => v.status !== 'done' || v.items.length !== 3), []);
  });

  test('the job\'s own deadline is our timeout on the ledger, never the student leaving, and uses no turn', async () => {
    const server = await boot(newDb('deadline'), { PRACTICE_JOB_MS: '1500' });
    const students = Array.from({ length: 5 }, sid);
    const made = await Promise.all(students.map((s) => create(server, s, { skill: skill('MOCK_ITEM:delay=9000') })));
    const views = await Promise.all(students.map((s, i) => settled(server, s, made[i].json.jobId)));
    assert.deepEqual(views.map((v) => [v.status, v.error.code]), students.map(() => ['failed', 'timeout']));
    // Two later questions cut off together.
    const s = sid();
    const plan = [{ skill: skill('', 1), count: 1 }, { skill: skill('MOCK_ITEM:delay=9000', 2), count: 2 }];
    const v = await settled(server, s, (await create(server, s, { plan })).json.jobId);
    assert.deepEqual([v.status, v.short, v.items.length], ['done', true, 1]);
    const cut = [];
    for (const student of students) cut.push(...await waitFor(() => usage(server, student), (u) => u.length === 1));
    cut.push(...(await waitFor(() => usage(server, s), (u) => u.length === 3)).slice(1));
    assert.deepEqual(cut.map((u) => [u.status, u.error_kind, u.answered]), Array.from({ length: 7 }, () => ['aborted', 'timeout', 0]));
  });

  test('coaching off: 503 coach_disabled; the kill switch: refused at create', async () => {
    const off = await boot(newDb('off'), { COACH_ENABLED: '0' });
    const s = sid();
    assert.deepEqual([(await create(off, s, { skill: skill() })).json.error, (await get(off, s, 'x'.repeat(32))).json.error], ['coach_disabled', 'coach_disabled']);
    const killed = await boot(newDb('kill'), { CLAUDE_DISABLED: '1' });
    assert.deepEqual((({ status, json }) => [status, json.error])(await create(killed, s, { skill: skill() })), [503, 'service_disabled']);
  });
});
