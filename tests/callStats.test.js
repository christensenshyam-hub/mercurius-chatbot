'use strict';

// scripts/call-stats.mjs: percentiles, grouping, what counts as a failure and
// cost per session, on a fixture ledger with invented rows.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { execFileSync, spawnSync } = require('node:child_process');

const dbPath = path.join(os.tmpdir(), `merc-callstats-${crypto.randomBytes(4).toString('hex')}.db`);
process.env.SQLITE_PATH = dbPath; // before db.js is required
delete process.env.DATABASE_URL;
const db = require('../db');
const SCRIPT = path.join(__dirname, '..', 'scripts', 'call-stats.mjs');
const NOW = Date.now();

let stats;
const cleanUp = (file) => { for (const s of ['', '-wal', '-shm']) fs.rmSync(file + s, { force: true }); };

before(async () => {
  stats = await import('../scripts/call-stats.mjs');
  await db.initSchema();
  const add = (row) => db.recordUsage({ ts: NOW - 1000, route: '/x', kind: 'chat', status: 'ok', model: 'claude-sonnet-5-5', ...row });
  // Answers: 20 good ones (100..2000 ms), one Stop, one timeout, one refusal, one dropped card.
  for (let i = 1; i <= 20; i++) {
    await add({ session_id: 'inv-a', device_hash: 'aa', call_type: 'answer', duration_ms: i * 100, ttft_ms: i * 10, output_tokens: i, thinking_tokens: 0, stop_reason: 'end_turn', cost_usd: 0.01, ...(i <= 5 ? { validation: 'ok' } : {}) });
  }
  await add({ session_id: 'inv-a', device_hash: 'aa', call_type: 'answer', status: 'aborted', error_kind: 'client_abort', duration_ms: 99999 });
  await add({ session_id: 'inv-b', device_hash: 'bb', call_type: 'answer', status: 'aborted', error_kind: 'timeout', duration_ms: 30000, cost_usd: 0.03 });
  await add({ session_id: 'inv-b', device_hash: 'bb', call_type: 'answer', stop_reason: 'refusal', duration_ms: 500 });
  await add({ session_id: 'inv-b', device_hash: 'bb', call_type: 'answer', stop_reason: 'end_turn', validation: 'missing', duration_ms: 500 });
  await add({ session_id: 'inv-b', device_hash: 'bb', call_type: 'answer', kind: 'lesson', stop_reason: 'end_turn', duration_ms: 700, cost_usd: 0.02 });
  // Practice: short is not a failure, max_tokens and a failed rule are.
  await add({ session_id: 'inv-c', device_hash: 'cc', kind: 'helper', call_type: 'practice_items', stop_reason: 'end_turn', validation: 'short', duration_ms: 9000 });
  await add({ session_id: 'inv-c', device_hash: 'cc', kind: 'helper', call_type: 'practice_items', stop_reason: 'max_tokens', validation: 'short', duration_ms: 9000 });
  await add({ session_id: 'inv-c', device_hash: 'cc', kind: 'helper', call_type: 'practice_items', stop_reason: 'end_turn', validation: 'unit', retry_count: 1, sdk_retries: 2, duration_ms: 4000, cost_usd: 0.1 });
  // No session: a prewarm (max_tokens by design) counts only in the totals.
  await add({ kind: 'helper', call_type: 'prewarm', stop_reason: 'max_tokens', cost_usd: 0.5 });
  // From before the columns, out of the window, and rows that are not calls.
  await add({ session_id: 'inv-a', cost_usd: 0.04 });
  await add({ ts: NOW - 40 * 86_400_000, session_id: 'inv-old', call_type: 'answer', cost_usd: 9 });
  await add({ session_id: 'inv-a', status: 'refused', error_kind: 'spend_cap', model: null });
  for (const kind of ['image', 'session', 'report', 'erased', 'debate_web_start']) await add({ kind, model: null });
});
after(() => cleanUp(dbPath));

describe('percentile (nearest rank)', () => {
  test('picks a value that is in the list', () => {
    const v = Array.from({ length: 20 }, (_, i) => 20 - i); // 20..1, unsorted for the function
    assert.equal(stats.percentile(v, 0.5), 10);
    assert.equal(stats.percentile(v, 0.95), 19);
    assert.equal(stats.percentile([7], 0.95), 7);
    assert.equal(stats.percentile([1, 2], 0.5), 1);
  });
  test('skips missing values, reads Postgres number strings, and is null on nothing', () => {
    assert.equal(stats.percentile([null, undefined, '', '30', 9], 0.95), 30);
    assert.equal(stats.percentile([0, null, 0], 0.5), 0, 'a zero is a value');
    assert.equal(stats.percentile([null], 0.5), null);
  });
});

describe('summarize on the fixture ledger', () => {
  let summary;
  const type = (name) => summary.types.find((t) => t.type === name);
  before(() => { summary = stats.summarize(stats.readSqlite(dbPath, NOW - 7 * 86_400_000)); });

  test('groups by call type; lessons and unlabelled rows apart; only model calls', () => {
    assert.deepEqual(summary.types.map((t) => [t.type, t.calls]), [
      ['answer', 24], ['practice_items', 3], ['(unlabelled)', 1], ['answer (lesson)', 1], ['prewarm', 1],
    ]);
    assert.equal(summary.calls, 30);
  });

  test('failure rate: timeout, refusal, max_tokens and a failed check; not a Stop, not a short set', () => {
    const a = type('answer');
    assert.deepEqual([a.clientAborts, a.failures], [1, 3]);
    assert.ok(Math.abs(a.failureRate - 3 / 23) < 1e-12, 'the Stop is out of the total');
    assert.equal(type('practice_items').failures, 2);
    assert.equal(type('prewarm').failures, 0, 'one token on purpose');
    assert.equal(type('(unlabelled)').failures, 0);
  });

  test('times, tokens, stop reasons, checks and retries', () => {
    const a = type('answer');
    assert.deepEqual(a.totalMs, { n: 23, p50: 1000, p95: 2000 }, 'the Stop has no say in the total time');
    assert.deepEqual(a.ttftMs, { n: 20, p50: 100, p95: 190 });
    assert.deepEqual(a.thinkingTokens, { n: 20, p50: 0, p95: 0 });
    assert.deepEqual(a.stopReasons, { end_turn: 21, '(none)': 2, refusal: 1 });
    assert.deepEqual(a.validation, { ok: 5, missing: 1 });
    assert.deepEqual(a.errors, { client_abort: 1, timeout: 1 });
    assert.equal(type('practice_items').retried, 1);
    assert.deepEqual([type('practice_items').sdkRetried, a.sdkRetried], [1, 0]);
    assert.equal(type('practice_items').ttftMs.p50, null);
  });

  test('cost per session and in total', () => {
    // inv-a 0.24, inv-b 0.05, inv-c 0.10; the prewarm has no session.
    assert.equal(summary.sessions.n, 3);
    assert.ok(Math.abs(summary.sessions.usdP50 - 0.1) < 1e-9);
    assert.ok(Math.abs(summary.sessions.usdP95 - 0.24) < 1e-9);
    assert.ok(Math.abs(summary.usd - 0.89) < 1e-9);
  });

  test('a session is its id, else its device hash', () => {
    const s = stats.summarize([
      { kind: 'chat', status: 'ok', session_id: null, device_hash: 'dd', cost_usd: 1 },
      { kind: 'chat', status: 'ok', session_id: null, device_hash: 'dd', cost_usd: 2 },
      { kind: 'chat', status: 'ok', session_id: null, device_hash: null, cost_usd: 4 },
    ]);
    assert.deepEqual([s.sessions.n, s.sessions.usdP50, s.usd], [1, 3, 7]);
  });

  test('no rows', () => {
    const empty = stats.summarize([]);
    assert.deepEqual([empty.calls, empty.sessions.n, empty.sessions.usdP50], [0, 0, null]);
    assert.match(stats.format(empty, { since: 0 }), /0 calls/);
  });
});

test('a card reply whose outcome block failed is a failure; the states are not', () => {
  const answer = (validation) => ({ kind: 'chat', call_type: 'answer', status: 'ok', stop_reason: 'end_turn', validation });
  assert.deepEqual(['outcome_malformed', 'outcome_missing', 'reply_finished', 'reply_open'].map((v) => stats.isFailure(answer(v))), [true, true, false, false]);
});

describe('the command', () => {
  const run = (args, env = {}) => execFileSync(process.execPath, [SCRIPT, ...args], { env: { ...process.env, SQLITE_PATH: dbPath, ...env }, encoding: 'utf8' });

  test('prints the table, and never an id or a hash', () => {
    const out = run([]);
    assert.match(out, /^answer +24 +3 \(13\.0%\) +1\.0s \/ 2\.0s +100ms \/ 190ms/m);
    assert.match(out, /Cost per session \(3 sessions\): p50 \$0\.1000, p95 \$0\.2400/);
    assert.match(out, /Total: 30 calls, \$0\.8900/);
    assert.doesNotMatch(out + run(['--json']), /inv-|"aa"|session_id|device_hash/);
  });

  test('--json and --since; DATABASE_URL alone is ignored', () => {
    const all = JSON.parse(run(['--since', 'all', '--json'], { DATABASE_URL: 'postgres://nobody@127.0.0.1:1/none' }));
    assert.equal(all.calls, 31);
    assert.equal(all.types[0].type, 'answer');
    assert.equal(all.types[0].calls, 25);
  });

  test('bad input is refused; --postgres needs its URL; a missing file is not created', () => {
    const fail = (args, env = {}) => {
      const r = spawnSync(process.execPath, [SCRIPT, ...args], { env: { ...process.env, SQLITE_PATH: dbPath, ...env }, encoding: 'utf8' });
      assert.equal(r.status, 1);
      return r.stderr;
    };
    assert.match(fail(['--since', 'yesterday']), /--since yesterday/);
    assert.match(fail(['--nope']), /unknown option/);
    assert.match(fail(['--postgres'], { DATABASE_URL: '' }), /needs DATABASE_URL/);
    const missing = `${dbPath}.missing`;
    fail([], { SQLITE_PATH: missing });
    assert.equal(fs.existsSync(missing), false);
  });

  test('a ledger from before the columns still reads', () => {
    const Database = require('better-sqlite3');
    const oldPath = `${dbPath}.old`;
    const old = new Database(oldPath);
    old.exec('CREATE TABLE usage (id INTEGER PRIMARY KEY, ts INTEGER, session_id TEXT, kind TEXT, model TEXT, status TEXT, error_kind TEXT, duration_ms INTEGER, output_tokens INTEGER, cost_usd REAL)');
    old.prepare("INSERT INTO usage (ts, session_id, kind, model, status, duration_ms, output_tokens, cost_usd) VALUES (?, 'inv-x', 'chat', 'm', 'ok', 50, 5, 0.5)").run(NOW);
    old.close();
    try {
      const s = stats.summarize(stats.readSqlite(oldPath, 0));
      assert.deepEqual([s.types[0].type, s.types[0].totalMs.p50, s.usd], ['(unlabelled)', 50, 0.5]);
    } finally {
      cleanUp(oldPath);
    }
  });
});

test('parseSince', () => {
  const now = Date.UTC(2026, 11, 22);
  assert.equal(stats.parseSince('30m', now), now - 30 * 60_000);
  assert.equal(stats.parseSince('24h', now), now - 86_400_000);
  assert.equal(stats.parseSince('2026-12-22', 0), now);
  assert.equal(stats.parseSince('all', now), 0);
  assert.throws(() => stats.parseSince('1', now));
});
