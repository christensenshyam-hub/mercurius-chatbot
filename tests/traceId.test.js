'use strict';

// A client's x-trace-id is echoed back, put on every log line and written to
// the usage ledger, so server.js keeps it only when it looks like an id
// (1-64 of [A-Za-z0-9._:-]) and mints a UUID otherwise. db.recordUsage caps
// the column at 64 characters as well, for any caller that skips the check.
//
// Boots the real server (mock model) and reads its SQLite ledger directly.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const Database = require('better-sqlite3');
const { spawnServer } = require('./support/spawnServer');

const UUID_RE = /^[0-9a-f-]{36}$/;
const tmp = (name) => path.join(os.tmpdir(), `merc-trace-${name}-${crypto.randomBytes(4).toString('hex')}`);
const sid = () => 'trace_' + crypto.randomBytes(12).toString('hex');

let srv;

before(async () => {
  const dbPath = tmp('db');
  const s = spawnServer({
    SQLITE_PATH: dbPath,
    SESSION_PER_MIN: '1000',
    IP_DAILY_NEW_SESSIONS: '1000',
  });
  const { base } = await s.ready;
  srv = { base, proc: s.proc, dbPath };
});

after(() => {
  try { srv.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const suffix of ['', '-wal', '-shm']) {
    try { fs.rmSync(srv.dbPath + suffix, { force: true }); } catch { /* ignore */ }
  }
});

async function traceIdFor(headerValue) {
  const res = await fetch(`${srv.base}/api/health`, { headers: { 'x-trace-id': headerValue } });
  await res.arrayBuffer();
  return res.headers.get('x-trace-id');
}

describe('x-trace-id from the client', () => {
  test('a 5000-character header is replaced by a UUID', async () => {
    const got = await traceIdFor('a'.repeat(5000));
    assert.match(got, UUID_RE);
  });

  test('a 65-character header is replaced; 64 characters is kept', async () => {
    assert.match(await traceIdFor('b'.repeat(65)), UUID_RE);
    assert.equal(await traceIdFor('c'.repeat(64)), 'c'.repeat(64));
  });

  test('disallowed characters are replaced by a UUID', async () => {
    for (const bad of ['<script>', 'abc 123', 'a,b', 'id;drop', 'trace/1']) {
      assert.match(await traceIdFor(bad), UUID_RE, bad);
    }
  });

  test('a short id and a UUID are echoed back unchanged', async () => {
    assert.equal(await traceIdFor('abc-123'), 'abc-123');
    assert.equal(await traceIdFor('ios:2.3.3_req.42'), 'ios:2.3.3_req.42');
    const uuid = crypto.randomUUID();
    assert.equal(await traceIdFor(uuid), uuid);
  });

  test('no header gets a UUID', async () => {
    const res = await fetch(`${srv.base}/api/health`);
    await res.arrayBuffer();
    assert.match(res.headers.get('x-trace-id'), UUID_RE);
  });

  test('the ledger row carries the replacement, not the client value', async () => {
    const s = sid();
    const res = await fetch(`${srv.base}/api/analyze`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-trace-id': 'x'.repeat(5000) },
      body: JSON.stringify({ sessionId: s, aiOutput: 'The Great Wall is visible from space with the naked eye.' }),
    });
    assert.equal(res.status, 200);
    await res.json();
    const echoed = res.headers.get('x-trace-id');
    assert.match(echoed, UUID_RE);

    const ledger = new Database(srv.dbPath, { readonly: true, fileMustExist: true });
    try {
      let row;
      for (let i = 0; i < 50 && !row; i += 1) {
        row = ledger.prepare('SELECT trace_id FROM usage WHERE session_id = ?').get(s);
        if (!row) await new Promise((r) => setTimeout(r, 20));
      }
      assert.ok(row, 'the analyze call wrote a ledger row');
      assert.equal(row.trace_id, echoed);
    } finally {
      ledger.close();
    }
  });
});

describe('db.recordUsage trace_id cap', () => {
  test('a long trace id is stored as its first 64 characters', () => {
    const dbPath = tmp('direct-db');
    const script = `
      const db = require(${JSON.stringify(path.join(__dirname, '..', 'db'))});
      (async () => {
        await db.initSchema();
        const ok = await db.recordUsage({ sessionId: 's1', route: '/api/analyze', kind: 'helper', status: 'ok', traceId: 'z'.repeat(5000) });
        const short = await db.recordUsage({ sessionId: 's2', route: '/api/analyze', kind: 'helper', status: 'ok', traceId: 'abc-123' });
        const none = await db.recordUsage({ sessionId: 's3', route: '/api/analyze', kind: 'helper', status: 'ok' });
        const rows = await db.queryRaw('SELECT session_id, trace_id FROM usage ORDER BY session_id');
        process.stdout.write(JSON.stringify({ ok, short, none, rows }));
      })().catch((e) => { console.error(e); process.exit(1); });
    `;
    const { spawnSync } = require('node:child_process');
    const out = spawnSync(process.execPath, ['-e', script], {
      env: { ...process.env, SQLITE_PATH: dbPath, DATABASE_URL: '', NODE_ENV: 'test', LOG_LEVEL: 'silent' },
      encoding: 'utf8',
    });
    try {
      assert.equal(out.status, 0, out.stderr);
      const json = JSON.parse(out.stdout.slice(out.stdout.indexOf('{"ok"')));
      assert.equal(json.ok, true);
      assert.deepEqual(json.rows, [
        { session_id: 's1', trace_id: 'z'.repeat(64) },
        { session_id: 's2', trace_id: 'abc-123' },
        { session_id: 's3', trace_id: null },
      ]);
    } finally {
      for (const suffix of ['', '-wal', '-shm']) {
        try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
      }
    }
  });
});
