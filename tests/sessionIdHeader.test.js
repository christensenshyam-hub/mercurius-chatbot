'use strict';

// Retention audit 2026-12-16, finding 16: session ids travelled in URLs
// (/api/session/:id, /api/progress/:id, ?sessionId=), where an edge or proxy
// access log could keep them next to the caller's IP. Current clients send
// the id in the X-Session-Id header instead. Shipped clients (iOS 2.3.x and
// earlier, cached widgets) still use the URL forms, so both must keep
// working, and must agree. And no server log line may print the id.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { spawnServer } = require('./support/spawnServer');

const dbPath = path.join(os.tmpdir(), `merc-sid-header-${crypto.randomBytes(4).toString('hex')}.db`);
function sid() { return 'merc_' + crypto.randomBytes(16).toString('hex'); }

describe('session id in the X-Session-Id header (and the legacy URL forms)', () => {
  let BASE;
  let proc;
  let logs = '';
  const seenIds = [];

  async function call(method, p, { body, id, headers = {} } = {}) {
    if (id) seenIds.push(id);
    const res = await fetch(`${BASE}${p}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        ...(id ? { 'X-Session-Id': id } : {}),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    return { status: res.status, headers: res.headers, json: await res.json().catch(() => null) };
  }

  // A route that creates the session row, so later reads have something.
  async function seed(id) {
    seenIds.push(id);
    const res = await call('POST', '/api/mode', { body: { sessionId: id, mode: 'socratic' } });
    assert.equal(res.status, 200);
  }

  before(async () => {
    const server = spawnServer({
      SQLITE_PATH: dbPath,
      GAMIFICATION_ENABLED: '1',
      // Every log line the server writes, so the last test can look for ids.
      LOG_LEVEL: 'debug',
    });
    proc = server.proc;
    proc.stdout.on('data', (chunk) => { logs += chunk; });
    proc.stderr.on('data', (chunk) => { logs += chunk; });
    ({ base: BASE } = await server.ready);
  });

  after(() => {
    if (proc) proc.kill('SIGKILL');
    for (const suffix of ['', '-wal', '-shm']) {
      try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
    }
  });

  test('GET /api/session reads the header; GET /api/session/:id (shipped apps) answers the same', async () => {
    const s = sid();
    await seed(s);
    const viaHeader = await call('GET', '/api/session', { id: s });
    assert.equal(viaHeader.status, 200, JSON.stringify(viaHeader.json));
    assert.ok(viaHeader.json.stats.session, 'the seeded session is found');
    const viaPath = await call('GET', `/api/session/${s}`);
    assert.equal(viaPath.status, 200);
    assert.deepEqual(viaHeader.json, viaPath.json);
  });

  test('GET /api/session with no id, or a bad one in the header, is a 400', async () => {
    let res = await call('GET', '/api/session');
    assert.equal(res.status, 400);
    assert.equal(res.json.error, 'invalid_session');
    res = await call('GET', '/api/session', { headers: { 'X-Session-Id': 'has.dot' } });
    assert.equal(res.status, 400);
  });

  test('PUT and GET /api/progress by header; the path form sees the same progress', async () => {
    const s = sid();
    let res = await call('GET', '/api/progress', { id: s });
    assert.equal(res.status, 200);
    assert.deepEqual(res.json, { curriculumVersion: null, lessons: [], units: [] });

    res = await call('PUT', '/api/progress', {
      id: s, body: { curriculumVersion: 2, items: [{ id: 'u1_l1', type: 'lesson', status: 'completed' }] },
    });
    assert.equal(res.status, 200, JSON.stringify(res.json));
    assert.deepEqual(res.json.lessons.map((l) => l.id), ['u1_l1']);

    // A shipped app pushes by path; both forms read one store.
    res = await call('PUT', `/api/progress/${s}`, {
      body: { curriculumVersion: 2, items: [{ id: 'u1_l2', type: 'lesson', status: 'completed' }] },
    });
    assert.equal(res.status, 200);
    const viaHeader = await call('GET', '/api/progress', { id: s });
    const viaPath = await call('GET', `/api/progress/${s}`);
    assert.deepEqual(viaHeader.json.lessons.map((l) => l.id), ['u1_l1', 'u1_l2']);
    assert.deepEqual(viaHeader.json, viaPath.json);
  });

  test('GET / PUT /api/progress with no id is a 400, and the body is still validated', async () => {
    let res = await call('GET', '/api/progress');
    assert.equal(res.status, 400);
    assert.equal(res.json.error, 'invalid_session');
    res = await call('PUT', '/api/progress', { body: { curriculumVersion: 1, items: [] } });
    assert.equal(res.status, 400);
    assert.equal(res.json.error, 'invalid_session');
    res = await call('PUT', '/api/progress', { id: sid(), body: { curriculumVersion: 0, items: [] } });
    assert.equal(res.status, 400);
    assert.equal(res.json.error, 'invalid_request');
  });

  test('DELETE /api/session erases by header; the path form still erases too', async () => {
    const a = sid();
    await seed(a);
    let res = await call('DELETE', '/api/session', { id: a });
    assert.equal(res.status, 200, JSON.stringify(res.json));
    assert.equal(res.json.ok, true);
    assert.equal(res.json.deleted.sessions, 1);
    res = await call('GET', '/api/session', { id: a });
    assert.equal(res.json.stats.session, null, 'gone');

    const b = sid();
    await seed(b);
    res = await call('DELETE', `/api/session/${b}`);
    assert.equal(res.status, 200);
    assert.equal(res.json.deleted.sessions, 1);
  });

  test('DELETE /api/session refuses a missing or short header id', async () => {
    let res = await call('DELETE', '/api/session');
    assert.equal(res.status, 400);
    res = await call('DELETE', '/api/session', { headers: { 'X-Session-Id': 'abc123' } });
    assert.equal(res.status, 400);
  });

  test('GET /api/progression/me takes the header or, from shipped apps, ?sessionId=', async () => {
    const s = sid();
    const viaHeader = await call('GET', '/api/progression/me', { id: s });
    assert.equal(viaHeader.status, 200, JSON.stringify(viaHeader.json));
    assert.equal(viaHeader.json.enabled, true);
    const viaQuery = await call('GET', `/api/progression/me?sessionId=${s}`);
    assert.equal(viaQuery.status, 200);
    assert.deepEqual(viaHeader.json, viaQuery.json);
    const none = await call('GET', '/api/progression/me');
    assert.equal(none.status, 400);
  });

  test('GET /api/pre-briefing takes the header (older widgets: ?sessionId=)', async () => {
    const none = await call('GET', '/api/pre-briefing');
    assert.equal(none.status, 400);
    assert.match(none.json.message, /Session ID/);
    // With an id the request gets past the id check, either way.
    const viaHeader = await call('GET', '/api/pre-briefing', { id: sid() });
    assert.notEqual(viaHeader.status, 400, JSON.stringify(viaHeader.json));
    const viaQuery = await call('GET', `/api/pre-briefing?sessionId=${sid()}`);
    assert.notEqual(viaQuery.status, 400, JSON.stringify(viaQuery.json));
  });

  test('a cross-origin preflight may send X-Session-Id (the web widget)', async () => {
    const res = await fetch(`${BASE}/api/session`, {
      method: 'OPTIONS',
      headers: {
        Origin: 'http://localhost:3000',
        'Access-Control-Request-Method': 'DELETE',
        'Access-Control-Request-Headers': 'x-session-id',
      },
    });
    assert.ok(res.status === 204 || res.status === 200, `status ${res.status}`);
    assert.match(res.headers.get('access-control-allow-headers') || '', /x-session-id/i);
  });

  test('no log line printed any session id used above', async () => {
    // Give the last fire-and-forget writes a moment to log.
    await new Promise((r) => setTimeout(r, 200));
    assert.ok(seenIds.length > 5);
    assert.ok(logs.length > 0, 'the server wrote its output where this test reads it');
    for (const id of seenIds) {
      assert.ok(!logs.includes(id), `server output carried a session id: ${id}`);
    }
  });
});

// The clients this repo ships put the id in the header, never a URL.
describe('clients send the session id in a header, not the URL', () => {
  const ROOT = path.join(__dirname, '..');
  const read = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8');

  test('the web widget', () => {
    const widget = read('public/widget.js');
    assert.ok(!/[?&]sessionId=/.test(widget), 'no ?sessionId= query');
    assert.ok(!/SESSION_ENDPOINT\s*\+/.test(widget), 'no id appended to the session endpoint');
    assert.ok(widget.includes("var SESSION_ID_HEADER = 'X-Session-Id';"));
  });

  test('the iOS app (NetworkingKit)', () => {
    const dir = 'ios/Packages/NetworkingKit/Sources';
    const swift = fs.readdirSync(path.join(ROOT, dir))
      .filter((f) => f.endsWith('.swift'))
      .map((f) => read(path.join(dir, f)))
      .join('\n');
    assert.ok(!/path:\s*"[^"]*\\\(sessionId\)/.test(swift), 'no session id interpolated into a path');
    assert.ok(!/[?&]sessionId=/.test(swift), 'no ?sessionId= query');
    assert.ok(swift.includes('"X-Session-Id"'));
  });
});
