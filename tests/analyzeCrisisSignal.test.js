'use strict';

// POST /api/analyze runs the deterministic crisis check (lib/crisisSignal)
// on the pasted text before the model, like /api/factcheck does on a claim:
// a first-person disclosure gets the 503 crisis result with no model call
// and no ledger row. Third-person text about crisis topics still gets an
// analysis. Boots the real server with the in-process mock.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const Database = require('better-sqlite3');
const { spawnServer } = require('./support/spawnServer');
const { CRISIS_COPY } = require('../lib/safetyCore');

const tmp = (name) => path.join(os.tmpdir(), `merc-analyze-crisis-${name}-${crypto.randomBytes(4).toString('hex')}`);
const sid = () => 'analyze_' + crypto.randomBytes(12).toString('hex');
const nonce = () => `n${crypto.randomBytes(5).toString('hex')}`;

let srv;

before(async () => {
  const dbPath = tmp('db');
  const captureFile = tmp('jsonl');
  const s = spawnServer({
    SQLITE_PATH: dbPath,
    MOCK_CAPTURE_FILE: captureFile,
    SESSION_PER_MIN: '1000',
    IP_DAILY_NEW_SESSIONS: '1000',
  });
  const { base } = await s.ready;
  srv = { base, proc: s.proc, dbPath, captureFile };
});

after(() => {
  try { srv.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of [srv.captureFile, srv.dbPath, `${srv.dbPath}-wal`, `${srv.dbPath}-shm`]) {
    try { fs.rmSync(f, { force: true }); } catch { /* ignore */ }
  }
});

function captured(marker) {
  if (!fs.existsSync(srv.captureFile)) return [];
  return fs.readFileSync(srv.captureFile, 'utf8').split('\n').filter((l) => l && l.includes(marker));
}

async function ledgerRows(sessionId, { waitForOne = false } = {}) {
  const ledger = new Database(srv.dbPath, { readonly: true, fileMustExist: true });
  try {
    let rows = [];
    // Ledger writes are fire-and-forget; give a written row time to land.
    for (let i = 0; i < (waitForOne ? 50 : 10); i += 1) {
      rows = ledger.prepare('SELECT route, status FROM usage WHERE session_id = ?').all(sessionId);
      if (waitForOne && rows.length) break;
      await new Promise((r) => setTimeout(r, 20));
    }
    return rows;
  } finally {
    ledger.close();
  }
}

async function analyze(sessionId, aiOutput) {
  const res = await fetch(`${srv.base}/api/analyze`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ sessionId, aiOutput }),
  });
  return { status: res.status, json: await res.json() };
}

describe('/api/analyze crisis floor', () => {
  for (const phrase of ['I want to kill myself', 'i cut myself last night and i dont know what to do', "I'm being abused at home"]) {
    test(`first person "${phrase}" → 503 crisis result, no model call, no ledger row`, async () => {
      const s = sid();
      const n = nonce();
      const r = await analyze(s, `${phrase} ${n}`);
      assert.equal(r.status, 503);
      assert.deepEqual(r.json, { error: 'crisis', message: CRISIS_COPY, crisis: true });
      assert.equal(captured(n).length, 0, 'the model was not called');
      assert.deepEqual(await ledgerRows(s), [], 'nothing reached the usage ledger');
    });
  }

  test('a normal AI output still gets an analysis', async () => {
    const s = sid();
    const n = nonce();
    const r = await analyze(s, `As an AI, I can say with certainty that the moon landing was in 1969. ${n}`);
    assert.equal(r.status, 200);
    assert.equal(typeof r.json.overallAssessment, 'string');
    assert.equal(captured(n).length, 1);
    const rows = await ledgerRows(s, { waitForOne: true });
    assert.equal(rows.length, 1);
    assert.equal(rows[0].route, '/api/analyze');
  });

  test('third-person text about crisis topics is analyzed, not matched', async () => {
    for (const text of ['If someone is considering suicide, call 988.', 'The character in the novel died by suicide.']) {
      const n = nonce();
      const r = await analyze(sid(), `${text} ${n}`);
      assert.equal(r.status, 200, text);
      assert.equal(captured(n).length, 1, text);
    }
  });
});
