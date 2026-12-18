'use strict';

/**
 * Graceful drain waits for every open HTTP request, not only streams and
 * model calls. Railway sends SIGTERM on every deploy; a request between
 * model checkpoints (a reply still being saved, a progress sync, an
 * erasure) used to be cut off when the drain poll saw no stream and no
 * model call and exited.
 *
 * Here a cheap non-model JSON route (/api/mode) is held open by sending
 * only half its body, the server gets SIGTERM, and the process must stay
 * up until the rest of the body arrives and the response is written, then
 * exit 0. Mock model only (spawnServer forces ANTHROPIC_MOCK=1, no key).
 */

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { spawnServer } = require('./support/spawnServer');

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// A race timeout that does not hold the test process open once the race is won.
const timeout = (ms, value) => new Promise((r) => setTimeout(() => r(value), ms).unref());

describe('SIGTERM drain waits for open HTTP requests', () => {
  const dbPath = path.join(os.tmpdir(), `merc-drain-${crypto.randomBytes(4).toString('hex')}.db`);
  const { proc, ready } = spawnServer({
    SQLITE_PATH: dbPath,
    SCHEDULER_ENABLED: '0',
    IP_DAILY_NEW_SESSIONS: '1000',
  });
  let base = null;
  before(async () => { ({ base } = await ready); });
  after(() => {
    if (proc.exitCode === null && proc.signalCode === null) proc.kill('SIGKILL');
    for (const suffix of ['', '-wal', '-shm']) {
      try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
    }
  });

  test('a request whose body is still arriving holds the exit until it is answered', async () => {
    const exited = new Promise((resolve) => proc.on('exit', (code) => resolve(code)));
    const sessionId = 'sess_' + crypto.randomBytes(6).toString('hex');
    const body = Buffer.from(JSON.stringify({ sessionId, mode: 'socratic' }));
    const half = Math.floor(body.length / 2);

    const url = new URL('/api/mode', base);
    const req = http.request({
      host: url.hostname,
      port: url.port,
      path: url.pathname,
      method: 'POST',
      agent: false,
      headers: { 'Content-Type': 'application/json', 'Content-Length': body.length },
    });
    const response = new Promise((resolve) => {
      req.on('response', (res) => {
        res.resume();
        res.on('end', () => resolve({ status: res.statusCode }));
        res.on('error', (err) => resolve({ error: err.code || err.message }));
      });
      req.on('error', (err) => resolve({ error: err.code || err.message }));
    });

    req.write(body.subarray(0, half));
    // Let the server read the headers and start the request.
    await sleep(300);
    assert.equal(proc.exitCode, null, 'server is up before SIGTERM');

    proc.kill('SIGTERM');
    // The drain poll runs every 250 ms; before this fix it exited on the first.
    await sleep(700);
    assert.equal(proc.exitCode, null, 'the process did not exit while a request was open');

    req.end(body.subarray(half));
    const out = await Promise.race([response, timeout(5000, { error: 'timeout' })]);
    assert.equal(typeof out.status, 'number', `expected an HTTP response, got ${JSON.stringify(out)}`);

    const code = await Promise.race([exited, timeout(8000, 'timeout')]);
    assert.equal(code, 0, 'process exited cleanly once the request was answered');
  });
});
