'use strict';

// Spec R2 Pass 4: scripts/measure-coach-latency.mjs is the founder's tool for
// "measure time to first visible answer and time to card readiness separately
// under equivalent conditions" (spec §9) against a LOCAL server with a real
// key. Here it only runs against the mock (ANTHROPIC_MOCK=1), to prove the
// script works: these timings are the mock's, never a measurement.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { execFile } = require('node:child_process');
const { pathToFileURL } = require('node:url');

const { spawnServer } = require('./support/spawnServer');

const SCRIPT = path.join(__dirname, '..', 'scripts', 'measure-coach-latency.mjs');
let server;
let mod;
const files = [];

before(async () => {
  mod = await import(pathToFileURL(SCRIPT).href);
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-latency-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-latency-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const s = spawnServer({
    SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '1',
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
  });
  const { base } = await s.ready;
  server = { base, proc: s.proc, captureFile };
});

after(() => {
  try { server.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

const calls = () => (fs.existsSync(server.captureFile) ? fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).length : 0);

function run(args) {
  return new Promise((resolve) => {
    execFile(process.execPath, [SCRIPT, ...args], { timeout: 60000 }, (err, stdout, stderr) => resolve({ code: err ? err.code || 1 : 0, stdout, stderr }));
  });
}

describe('measure-coach-latency.mjs', () => {
  test('arguments: a base is required, a remote base is refused, runs are bounded', () => {
    assert.throws(() => mod.parseArgs([]), /--base/);
    assert.throws(() => mod.parseArgs(['--base', 'https://example.com']), /non-local/);
    assert.equal(mod.parseArgs(['--base', 'https://example.com', '--allow-remote']).base, 'https://example.com');
    assert.throws(() => mod.parseArgs(['--base', 'http://localhost:1', '--runs', '0']), /runs/);
    assert.throws(() => mod.parseArgs(['--base', 'http://localhost:1', '--bogus']), /unknown/);
  });

  test('plan: same questions under both policies, order alternating per run', () => {
    const p = mod.plan({ runs: 2, photo: false });
    assert.equal(p.length, 2 * mod.QUESTIONS.length * 2);
    assert.deepEqual(p.slice(0, 2).map((r) => r.policy), ['answer_first', 'guide_first']);
    const second = p.filter((r) => r.run === 1);
    assert.deepEqual(second.slice(0, 2).map((r) => r.policy), ['guide_first', 'answer_first']);
    assert.equal(mod.plan({ runs: 1, photo: true }).length, (mod.QUESTIONS.length + 1) * 2);
  });

  test('percentile is nearest-rank and ignores missing values', () => {
    assert.equal(mod.percentile([], 50), null);
    assert.equal(mod.percentile([null, 3, 1, 2], 50), 2);
    assert.equal(mod.percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 90), 9);
  });

  test('without --yes nothing is sent', async () => {
    const c0 = calls();
    const r = await run(['--base', server.base, '--runs', '1']);
    assert.equal(r.code, 0, r.stderr);
    assert.match(r.stdout, /8 chat requests/);
    assert.match(r.stdout, /Nothing sent/);
    assert.equal(calls() - c0, 0);
  });

  test('against the mock: answer-first gets answer_done then a card; guide-first gets neither; two calls for an answer and its card, one otherwise', async () => {
    const out = path.join(os.tmpdir(), `merc-latency-out-${crypto.randomBytes(4).toString('hex')}.json`);
    files.push(out);
    const c0 = calls();
    const r = await run(['--base', server.base, '--runs', '1', '--photo', '--yes', '--delay-ms', '0', '--out', out]);
    assert.equal(r.code, 0, r.stderr);
    const data = JSON.parse(fs.readFileSync(out, 'utf8'));
    assert.equal(data.results.length, 10);
    const opened = data.results.filter((x) => x.cardStatus === 'open').length;
    assert.equal(opened, 5);
    assert.equal(calls() - c0, 10 + opened, 'one model call per request, and one per card');
    for (const x of data.results) {
      assert.equal(x.error, null, JSON.stringify(x));
      assert.ok(x.ttfaMs != null && x.completeMs >= x.ttfaMs, JSON.stringify(x));
      if (x.policy === 'answer_first') {
        assert.ok(x.answerDoneMs >= x.ttfaMs && x.cardMs >= x.answerDoneMs, JSON.stringify(x));
        assert.ok(['open', 'none'].includes(x.cardStatus));
      } else {
        assert.deepEqual([x.answerDoneMs, x.cardMs, x.cardStatus], [null, null, null]);
      }
    }
    assert.equal(data.summary.answer_first.n, 5);
    assert.deepEqual(data.summary.answer_first.cardStatuses, { open: 5 });
    assert.match(r.stdout, /answer_first/);
    assert.ok(!/mol|sin\(|Frankenstein/.test(JSON.stringify(data.results)), 'no question or reply text in the raw output');
  });
});
