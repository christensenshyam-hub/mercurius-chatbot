'use strict';

// Quiz me (/api/quiz) and the unit-test grader (/api/unit-test/grade) run
// under a server deadline shorter than the app's 30 s request timeout, and
// stop their model call when the client goes away: a slow upstream answers
// 504 instead of running (and billing) after the app gave up. All on the
// in-process mock model (zero spend).

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { spawnServer } = require('./support/spawnServer');

const sid = () => 'test_' + crypto.randomBytes(8).toString('hex');
const tmpDb = (name) => path.join(os.tmpdir(), `merc-deadline-${name}-${crypto.randomBytes(4).toString('hex')}.db`);

const LIMITS = { IP_DAILY_NEW_SESSIONS: '1000', SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000' };
const procs = [];
const files = [];

async function boot(env) {
  const { proc, ready } = spawnServer({ ...LIMITS, ...env });
  procs.push(proc);
  return { proc, base: (await ready).base };
}

async function stop(proc) {
  if (proc.exitCode !== null || proc.signalCode !== null) return;
  await new Promise((resolve) => { proc.once('exit', resolve); proc.kill(); });
}

async function post(base, p, body) {
  const res = await fetch(`${base}${p}`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
  });
  return { status: res.status, json: await res.json().catch(() => null) };
}

// Two chat turns (four messages, the quiz's minimum) on an 'ok' server.
async function seedHistory(base, sessionId) {
  let thread = [];
  for (const text of ['How do LLMs pick the next word?', 'So it is all probability over tokens?']) {
    thread = [...thread, { role: 'user', content: text }];
    const r = await post(base, '/api/chat', { sessionId, messages: thread });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    thread = [...thread, { role: 'assistant', content: r.json.reply }];
  }
}

// A database whose sessions already have chat history: seeded on an 'ok'
// server that is stopped before the hang server opens the same file (the
// 'hang' scenario would hang the seeding chat turns too).
async function seededDb(name, sessionIds) {
  const dbPath = tmpDb(name);
  files.push(dbPath);
  const seeder = await boot({ SQLITE_PATH: dbPath });
  for (const s of sessionIds) await seedHistory(seeder.base, s);
  await stop(seeder.proc);
  return dbPath;
}

const gradeBody = (sessionId) => ({
  sessionId,
  unitId: 'unit_8',
  unitTitle: 'Unit 8: AI Tools and Agents',
  defensePrompt: 'Pick a real AI tool or agent you have seen. Name one impressive thing and one real risk.',
  answer: 'A chatbot drafts a clear essay outline in seconds, but it invents citations, so I check every source myself.',
});

function ledgerRows(dbPath, sessionId, route) {
  const Database = require('better-sqlite3');
  const sqlite = new Database(dbPath, { readonly: true, fileMustExist: true });
  try {
    return sqlite.prepare('SELECT route, status, error_kind, duration_ms FROM usage WHERE session_id = ? AND route = ? ORDER BY id').all(sessionId, route);
  } finally {
    sqlite.close();
  }
}

// Polls the scratch ledger until a row for the session and route appears.
async function waitForLedgerRow(dbPath, sessionId, route, withinMs) {
  const deadline = Date.now() + withinMs;
  for (;;) {
    const rows = ledgerRows(dbPath, sessionId, route);
    if (rows.length > 0 || Date.now() > deadline) return rows;
    await new Promise((r) => setTimeout(r, 50));
  }
}

// Starts a POST and destroys its socket after `afterMs`, as an app that gave
// up would. Resolves once the socket is gone.
function postThenHangUp(base, p, body, afterMs) {
  return new Promise((resolve) => {
    const url = new URL(p, base);
    const payload = JSON.stringify(body);
    const req = http.request({
      hostname: url.hostname, port: url.port, path: url.pathname, method: 'POST',
      headers: { 'content-type': 'application/json', 'content-length': Buffer.byteLength(payload) },
    });
    req.on('error', () => {});
    req.on('close', resolve);
    req.on('response', () => assert.fail('the server answered a hung call'));
    req.end(payload);
    setTimeout(() => req.destroy(), afterMs);
  });
}

after(async () => {
  await Promise.all(procs.map(stop));
  for (const f of files) {
    for (const x of [f, f + '-wal', f + '-shm']) {
      try { fs.rmSync(x, { force: true }); } catch { /* ignore */ }
    }
  }
});

describe('helper deadlines: the ok path is unchanged', () => {
  let base;
  const session = sid();
  before(async () => {
    const dbPath = tmpDb('ok');
    files.push(dbPath);
    ({ base } = await boot({ SQLITE_PATH: dbPath }));
    await seedHistory(base, session);
  });

  test('the quiz still answers 200 with questions', async () => {
    const r = await post(base, '/api/quiz', { sessionId: session });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.ok(Array.isArray(r.json.questions) && r.json.questions.length > 0, JSON.stringify(r.json));
  });

  test('the grader still answers 200 with a grade', async () => {
    const r = await post(base, '/api/unit-test/grade', gradeBody(sid()));
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(typeof r.json.grade, 'string');
    assert.equal(typeof r.json.pass, 'boolean');
  });
});

describe('helper deadlines: a hung model call answers 504 in time', () => {
  let hung;
  let dbPath;
  const quizSession = sid();
  before(async () => {
    dbPath = await seededDb('hang', [quizSession]);
    hung = await boot({
      SQLITE_PATH: dbPath,
      MOCK_SCENARIO: 'hang',
      MOCK_TIMEOUT_MS: '60000',
      UNIT_TEST_GRADE_TIMEOUT_MS: '300',
      QUIZ_TIMEOUT_MS: '300',
    });
  });

  test('the grader: 504 timeout well under 5 s, settled as a timeout', async () => {
    const s = sid();
    const started = Date.now();
    const r = await post(hung.base, '/api/unit-test/grade', gradeBody(s));
    assert.ok(Date.now() - started < 5000, `took ${Date.now() - started} ms`);
    assert.equal(r.status, 504, JSON.stringify(r.json));
    assert.deepEqual(r.json, { error: 'timeout', message: 'Grading took too long. Try again.' });
    const rows = await waitForLedgerRow(dbPath, s, '/api/unit-test/grade', 2000);
    assert.equal(rows.length, 1, JSON.stringify(rows));
    assert.equal(rows[0].status, 'aborted');
    assert.equal(rows[0].error_kind, 'timeout');
  });

  test('the quiz: 504 timeout well under 5 s, one call and no retry', async () => {
    const started = Date.now();
    const r = await post(hung.base, '/api/quiz', { sessionId: quizSession });
    assert.ok(Date.now() - started < 5000, `took ${Date.now() - started} ms`);
    assert.equal(r.status, 504, JSON.stringify(r.json));
    assert.deepEqual(r.json, { error: 'timeout', message: 'Could not generate quiz right now.' });
    const rows = await waitForLedgerRow(dbPath, quizSession, '/api/quiz', 2000);
    assert.equal(rows.length, 1, `one model call, no retry after the deadline: ${JSON.stringify(rows)}`);
    assert.equal(rows[0].status, 'aborted');
    assert.equal(rows[0].error_kind, 'timeout');
  });
});

describe('helper deadlines: a client that goes away stops the model call', () => {
  let hung;
  let dbPath;
  const quizSession = sid();
  before(async () => {
    dbPath = await seededDb('gone', [quizSession]);
    // Long deadlines: only the hang-up can end these calls early.
    hung = await boot({
      SQLITE_PATH: dbPath,
      MOCK_SCENARIO: 'hang',
      MOCK_TIMEOUT_MS: '60000',
      UNIT_TEST_GRADE_TIMEOUT_MS: '50000',
      QUIZ_TIMEOUT_MS: '50000',
    });
  });

  test('the grader: settled as client_abort within about a second, not after 60 s', async () => {
    const s = sid();
    const started = Date.now();
    await postThenHangUp(hung.base, '/api/unit-test/grade', gradeBody(s), 200);
    const rows = await waitForLedgerRow(dbPath, s, '/api/unit-test/grade', 3000);
    assert.ok(Date.now() - started < 4000, `took ${Date.now() - started} ms`);
    assert.equal(rows.length, 1, JSON.stringify(rows));
    assert.equal(rows[0].status, 'aborted');
    assert.equal(rows[0].error_kind, 'client_abort');
    assert.ok(rows[0].duration_ms < 2000, `duration_ms ${rows[0].duration_ms}`);
  });

  test('the quiz: settled as client_abort, and no retry is asked for', async () => {
    const started = Date.now();
    await postThenHangUp(hung.base, '/api/quiz', { sessionId: quizSession }, 200);
    const rows = await waitForLedgerRow(dbPath, quizSession, '/api/quiz', 3000);
    assert.ok(Date.now() - started < 4000, `took ${Date.now() - started} ms`);
    assert.equal(rows.length, 1, JSON.stringify(rows));
    assert.equal(rows[0].status, 'aborted');
    assert.equal(rows[0].error_kind, 'client_abort');
    assert.ok(rows[0].duration_ms < 2000, `duration_ms ${rows[0].duration_ms}`);
    // Nothing more is asked after the hang-up.
    await new Promise((r) => setTimeout(r, 300));
    assert.equal(ledgerRows(dbPath, quizSession, '/api/quiz').length, 1);
  });

  test('the server still answers promptly afterwards', async () => {
    const started = Date.now();
    const res = await fetch(`${hung.base}/api/health`);
    assert.equal(res.status, 200);
    assert.ok(Date.now() - started < 2000);
  });
});
