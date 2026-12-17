'use strict';

/**
 * Retention measurement (server-only, 2026-12), end to end on the in-process
 * mock (no key, throwaway SQLite):
 *
 *   1. A refused chat or lesson turn leaves a $0 usage row with status
 *      'refused' and the refusal code, under the session id the server
 *      already knows (none for a device refused before its session exists).
 *      It never touches the streak, never counts as activity, and a restart
 *      does not count it against the daily allowance.
 *   2. A streamed turn's row carries first_token_ms and held_back (the
 *      homework hold-back); the admin stats report them.
 */

const { describe, test, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');

const ADMIN = 'test-admin-' + crypto.randomBytes(4).toString('hex');
const newSession = () => 'sess_' + crypto.randomBytes(6).toString('hex');
const tmpDb = () => path.join(os.tmpdir(), `merc-refusal-ledger-${crypto.randomBytes(4).toString('hex')}.db`);
const OPENER = '[CURRICULUM: Unit 1, Lesson 1] Teach me what a token is.';

function removeDb(dbPath) {
  for (const suffix of ['', '-wal', '-shm']) {
    try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
  }
}

async function boot(env) {
  const { proc, ready } = spawnServer({ MOCK_STREAM_DELAY_MS: '1', ADMIN_PASSWORD: ADMIN, ...env });
  const { base } = await ready;
  return {
    base,
    stop: () => new Promise((resolve) => {
      if (proc.exitCode !== null) return resolve();
      proc.once('exit', () => resolve());
      proc.kill('SIGKILL');
    }),
  };
}

async function sse(base, sessionId, messages) {
  const res = await fetch(`${base}/api/chat`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
    body: JSON.stringify({ sessionId, messages }),
  });
  assert.equal(res.status, 200);
  const raw = await res.text();
  const events = raw.split('\n').filter((l) => l.startsWith('data: ') && l !== 'data: [DONE]').map((l) => JSON.parse(l.slice(6)));
  return { raw, events };
}
const say = (content) => [{ role: 'user', content }];
const errorCode = (events) => (events.find((e) => e.type === 'error') || {}).code || null;
const completed = (events) => events.find((e) => e.type === 'complete') || null;

function sql(dbPath, query, ...params) {
  const Database = require('better-sqlite3');
  const sqlite = new Database(dbPath, { readonly: true });
  try {
    return sqlite.prepare(query).all(...params);
  } finally {
    sqlite.close();
  }
}
const refusedRows = (dbPath) => sql(dbPath, "SELECT session_id, ip_hash, kind, route, error_kind, cost_usd, answered FROM usage WHERE status = 'refused' ORDER BY id");

async function adminStats(base) {
  const res = await fetch(`${base}/api/admin/stats?days=1`, { headers: { 'x-admin-password': ADMIN } });
  assert.equal(res.status, 200);
  return res.json();
}

describe('refused turns on the usage ledger', () => {
  const dbs = [];
  after(() => dbs.forEach(removeDb));

  test('kill switch: chat and lesson refusals are $0 rows under the session; no streak, no activity', async () => {
    const dbPath = tmpDb();
    dbs.push(dbPath);
    const s = newSession();
    const srv = await boot({ SQLITE_PATH: dbPath, CLAUDE_DISABLED: '1' });
    try {
      assert.equal(errorCode((await sse(srv.base, s, say('What is a token?'))).events), 'service_disabled');
      const json = await fetch(`${srv.base}/api/chat`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ sessionId: s, messages: say(OPENER) }),
      });
      assert.equal(json.status, 503);
      assert.equal((await json.json()).error, 'service_disabled', 'the wire is unchanged');

      const rows = await waitFor(() => refusedRows(dbPath), (r) => r.length >= 2);
      assert.deepEqual(rows.map((r) => [r.session_id, r.kind, r.route, r.error_kind, r.cost_usd, r.answered]), [
        [s, 'chat', '/api/chat', 'service_disabled', 0, 0],
        [s, 'lesson', '/api/chat', 'service_disabled', 0, 0],
      ]);
      assert.ok(rows.every((r) => typeof r.ip_hash === 'string' && r.ip_hash.length === 16), 'the hashed address, never the address');
      const [session] = sql(dbPath, 'SELECT last_session_date FROM sessions WHERE session_id = ?', s);
      assert.equal(session.last_session_date, null, 'the streak was never touched');

      const stats = await adminStats(srv.base);
      assert.equal(stats.perDay[0].dau, 0, 'a refused student is not active');
      assert.equal(stats.perDay[0].refusals, 2);
      assert.equal(stats.newStudents, 0, 'and starts no cohort');
      assert.deepEqual(stats.refusals.byCode, [{ code: 'service_disabled', count: 2 }]);
      assert.equal(stats.refusals.beforeFirstActivity, 2);
      assert.equal(stats.newSessions, 1, 'the sessions row is still created on first contact');
    } finally {
      await srv.stop();
    }
  });

  test("a network's new-session cap: the row has no session id, and no session is created", async () => {
    const dbPath = tmpDb();
    dbs.push(dbPath);
    const s = newSession();
    const srv = await boot({ SQLITE_PATH: dbPath, IP_DAILY_NEW_SESSIONS: '0' });
    try {
      assert.equal(errorCode((await sse(srv.base, s, say('hi'))).events), 'daily_limit');
      const rows = await waitFor(() => refusedRows(dbPath), (r) => r.length >= 1);
      assert.deepEqual(rows.map((r) => [r.session_id, r.error_kind]), [[null, 'daily_limit:new_sessions']]);
      // A network row, like the network counts: the day, not the moment; no trace id.
      const [net] = sql(dbPath, "SELECT ts, trace_id FROM usage WHERE status = 'refused'");
      const { startOfDayMs } = require('../lib/productDay');
      assert.ok([startOfDayMs(), startOfDayMs(Date.now() - 60_000)].includes(net.ts), `ts=${net.ts}`);
      assert.equal(net.trace_id, null);
      assert.equal(sql(dbPath, 'SELECT COUNT(*) AS n FROM sessions')[0].n, 0);
      assert.equal(sql(dbPath, 'SELECT COUNT(*) AS n FROM usage WHERE session_id = ?', s)[0].n, 0, 'the refused id is kept nowhere');
    } finally {
      await srv.stop();
    }
  });

  test('the per-minute limiter: the row carries the known session; the answered turn carries its first token', async () => {
    const dbPath = tmpDb();
    dbs.push(dbPath);
    const s = newSession();
    const srv = await boot({ SQLITE_PATH: dbPath, SESSION_PER_MIN: '1' });
    try {
      assert.ok(completed((await sse(srv.base, s, say('What is a token?'))).events));
      assert.equal(errorCode((await sse(srv.base, s, say('And a context window?'))).events), 'rate_limited');
      const rows = await waitFor(() => refusedRows(dbPath), (r) => r.length >= 1);
      assert.deepEqual(rows.map((r) => [r.session_id, r.error_kind]), [[s, 'rate_limited']]);
      const [ok] = sql(dbPath, "SELECT first_token_ms, held_back, duration_ms FROM usage WHERE session_id = ? AND status = 'ok'", s);
      assert.equal(ok.held_back, 0);
      assert.ok(Number.isInteger(ok.first_token_ms) && ok.first_token_ms >= 0, `first_token_ms=${ok.first_token_ms}`);
    } finally {
      await srv.stop();
    }
  });

  test('a refusal at admission (the atomic quota re-check) leaves the streak alone; the served turn advances it', async () => {
    const dbPath = tmpDb();
    dbs.push(dbPath);
    const refused = 'sess_atadmit_' + crypto.randomBytes(6).toString('hex');
    const served = newSession();
    const preload = path.join(__dirname, 'fixtures', 'refuseAtAdmission.js');
    const srv = await boot({ SQLITE_PATH: dbPath, NODE_OPTIONS: `--require ${JSON.stringify(preload)}` });
    try {
      // Streamed (iOS) and JSON (widget): both pass the early gate, both are
      // refused when claudeCall admits the call.
      assert.equal(errorCode((await sse(srv.base, refused, say('What is a token?'))).events), 'daily_limit');
      const json = await fetch(`${srv.base}/api/chat`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ sessionId: refused, messages: say('And a context window?') }),
      });
      assert.equal(json.status, 429);
      assert.equal((await json.json()).error, 'daily_limit', 'the wire is unchanged');

      const rows = await waitFor(() => refusedRows(dbPath), (r) => r.length >= 2);
      assert.deepEqual(rows.map((r) => [r.session_id, r.kind, r.error_kind, r.cost_usd]), [
        [refused, 'chat', 'daily_limit:chat_turns', 0],
        [refused, 'chat', 'daily_limit:chat_turns', 0],
      ]);
      const [row] = sql(dbPath, 'SELECT streak, last_session_date FROM sessions WHERE session_id = ?', refused);
      assert.equal(row.last_session_date, null, 'a turn refused at admission is not a streak day');

      // The control: an admitted turn still advances the streak, on both paths.
      const out = await sse(srv.base, served, say('What is a token?'));
      assert.equal(completed(out.events).streak, 1, out.raw);
      const widget = await fetch(`${srv.base}/api/chat`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ sessionId: served, messages: say('And a context window?') }),
      });
      assert.equal(widget.status, 200);
      assert.equal((await widget.json()).streak, 1);
      const [ok] = sql(dbPath, 'SELECT last_session_date FROM sessions WHERE session_id = ?', served);
      assert.match(String(ok.last_session_date), /^\d{4}-\d{2}-\d{2}$/);

      // Both served turns' rows are on the ledger (the streamed one is
      // written once the route releases it) before the stats are read.
      await waitFor(() => sql(dbPath, "SELECT id FROM usage WHERE session_id = ? AND status = 'ok'", served), (r) => r.length >= 2);
      const stats = await adminStats(srv.base);
      assert.equal(stats.perDay[0].dau, 1, 'only the served student is active');
      assert.equal(stats.refusals.beforeFirstActivity, 2);
    } finally {
      await srv.stop();
    }
  });

  test('refusals never use the allowance, across a restart', async () => {
    const dbPath = tmpDb();
    dbs.push(dbPath);
    const s = newSession();
    const off = await boot({ SQLITE_PATH: dbPath, CLAUDE_DISABLED: '1', SESSION_DAILY_CHAT_TURNS: '1' });
    try {
      for (let i = 0; i < 3; i++) assert.equal(errorCode((await sse(off.base, s, say(`try ${i}`))).events), 'service_disabled');
      await waitFor(() => refusedRows(dbPath), (r) => r.length >= 3);
    } finally {
      await off.stop();
    }
    const on = await boot({ SQLITE_PATH: dbPath, SESSION_DAILY_CHAT_TURNS: '1' });
    try {
      assert.ok(completed((await sse(on.base, s, say('What is a token?'))).events), 'the one turn is still there');
      assert.equal(errorCode((await sse(on.base, s, say('Another?'))).events), 'daily_limit');
    } finally {
      await on.stop();
    }
  });

  test('a held-back homework turn is marked held_back with the guarded reply as its first token; stats split it', async () => {
    const dbPath = tmpDb();
    dbs.push(dbPath);
    const s = newSession();
    const srv = await boot({ SQLITE_PATH: dbPath });
    try {
      const out = await sse(srv.base, s, say('what is 3x+5 = 20'));
      assert.ok(completed(out.events), out.raw);
      const rows = await waitFor(
        () => sql(dbPath, "SELECT first_token_ms, held_back FROM usage WHERE session_id = ? AND held_back IS NOT NULL", s),
        (r) => r.length >= 1,
      );
      assert.equal(rows[0].held_back, 1);
      assert.ok(rows[0].first_token_ms >= 0, `first_token_ms=${rows[0].first_token_ms}`);
      const stats = await adminStats(srv.base);
      assert.equal(stats.ttft.heldBack.n, 1);
      assert.equal(stats.ttft.heldBack.p50, rows[0].first_token_ms);
      assert.equal(stats.ttft.streamed.n, 0);
      assert.equal(stats.perDay[0].dau, 1);
    } finally {
      await srv.stop();
    }
  });
});
