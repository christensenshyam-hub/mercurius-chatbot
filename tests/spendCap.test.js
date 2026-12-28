'use strict';

// Tests for the global daily and monthly spend caps (audit finding P0-A),
// denominated in US dollars.
//
//   1. Unit — the in-memory USD accumulator (lib/spendCap): pricing by model,
//      the cache weighting (read 0.1×, write 1.25×), the estimate fallback for
//      calls that never yield a usage object, both recordUsage shapes, hydrate
//      only ever raising, the product-day rollover (midnight in STREAK_TZ,
//      AUD-30), and DAILY_BUDGET_USD=0 as the "closed" lever.
//   2. Integration — with the budget forced to zero (DAILY_BUDGET_USD=0),
//      POST /api/chat returns 503 and makes ZERO Anthropic calls. "Zero calls"
//      is proven by the response body: the only code path that emits
//      error==='spend_cap' is the pre-call gate, so a real attempt (which
//      would surface a different 5xx under the placeholder key) never
//      produces it.

const { describe, test, before, after, beforeEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const { spawnServer } = require('./support/spawnServer');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const spendCap = require('../lib/spendCap');
const productDay = require('../lib/productDay');
const { PRICES } = require('../lib/pricing');

const SONNET = PRICES['claude-sonnet-4-6'];
const HAIKU = PRICES['claude-haiku-4-5'];
const M = 1_000_000;

function close(actual, expected, msg) {
  assert.ok(Math.abs(actual - expected) < 1e-9, msg || `expected ${expected}, got ${actual}`);
}

// ---------------------------------------------------------------------------
// Unit — the in-memory daily USD accumulator
// ---------------------------------------------------------------------------
describe('spendCap USD accumulator', () => {
  const savedBudget = process.env.DAILY_BUDGET_USD;
  beforeEach(() => spendCap.__resetForTest());
  after(() => {
    if (savedBudget === undefined) delete process.env.DAILY_BUDGET_USD;
    else process.env.DAILY_BUDGET_USD = savedBudget;
    spendCap.__resetForTest();
  });

  // --- budget env -----------------------------------------------------------

  test('unset budget uses the $15 default (open)', () => {
    delete process.env.DAILY_BUDGET_USD;
    assert.equal(spendCap.budgetUsd(), 15);
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: M, output_tokens: 100_000 } }); // $4.50
    assert.equal(spendCap.isCeilingExceeded(), false);
  });

  test('invalid budget values fall back to the default', () => {
    for (const bad of ['abc', '-3', 'Infinity', '']) {
      process.env.DAILY_BUDGET_USD = bad;
      assert.equal(spendCap.budgetUsd(), 15, `DAILY_BUDGET_USD=${JSON.stringify(bad)}`);
    }
  });

  test('DAILY_BUDGET_USD=0 refuses immediately with nothing recorded', () => {
    process.env.DAILY_BUDGET_USD = '0';
    assert.equal(spendCap.budgetUsd(), 0);
    assert.equal(spendCap.currentUsd(), 0);
    assert.equal(spendCap.isCeilingExceeded(), true);
    assert.equal(spendCap.fraction(), 1, 'budget 0 → fraction 1');
  });

  // --- pricing --------------------------------------------------------------

  test('under the budget → not exceeded; dollars match the Sonnet card', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: M, output_tokens: 100_000 } });
    close(spendCap.currentUsd(), 3 + 1.5);
    close(spendCap.fraction(), 0.45);
    assert.equal(spendCap.isCeilingExceeded(), false);
  });

  test('recording past the budget flips isCeilingExceeded()', () => {
    process.env.DAILY_BUDGET_USD = '4';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: M, output_tokens: 100_000 } }); // $4.50 >= $4
    assert.equal(spendCap.isCeilingExceeded(), true);
    assert.ok(spendCap.fraction() > 1, 'fraction is not clamped');
  });

  test('Haiku calls are priced at Haiku rates', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-haiku-4-5-20251001', usage: { input_tokens: M, output_tokens: M } });
    close(spendCap.currentUsd(), HAIKU.in + HAIKU.out); // $6, not Sonnet's $18
  });

  test('cache reads are weighted at 0.1× the input rate', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { cache_read_input_tokens: M } });
    close(spendCap.currentUsd(), SONNET.in * 0.1); // $0.30
    assert.deepEqual(spendCap.state().tokens, { input: 0, output: 0, cacheRead: M, cacheWrite: 0 });
  });

  test('cache writes are weighted at 1.25× the input rate', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { cache_creation_input_tokens: M } });
    close(spendCap.currentUsd(), SONNET.in * 1.25); // $3.75
    assert.deepEqual(spendCap.state().tokens, { input: 0, output: 0, cacheRead: 0, cacheWrite: M });
  });

  test('a cached prefix costs a tenth of the same prefix uncached', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: 50_000 } });
    const uncached = spendCap.currentUsd();
    spendCap.__resetForTest();
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { cache_read_input_tokens: 50_000 } });
    close(spendCap.currentUsd(), uncached / 10);
  });

  test('accumulates across calls and mixed models', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: 1000, output_tokens: 500 } });
    spendCap.recordUsage({ model: 'claude-haiku-4-5', usage: { input_tokens: 1000, output_tokens: 500 } });
    const expected = (1000 * 3 + 500 * 15 + 1000 * 1 + 500 * 5) / 1e6;
    close(spendCap.currentUsd(), expected);
    assert.equal(spendCap.currentTokens(), 3000);
  });

  // --- estimate fallback ----------------------------------------------------

  test('new shape: missing usage falls back to the OUTPUT-token estimate at the model rate', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-haiku-4-5', usage: undefined, estimatedOutputTokens: 200_000 });
    close(spendCap.currentUsd(), 200_000 * HAIKU.out / 1e6); // $1.00
    assert.deepEqual(spendCap.state().tokens, { input: 0, output: 200_000, cacheRead: 0, cacheWrite: 0 });
  });

  test('new shape: an empty usage object also triggers the estimate', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: {}, estimatedOutputTokens: 100 });
    close(spendCap.currentUsd(), 100 * SONNET.out / 1e6);
  });

  test('new shape: a real usage object wins over the estimate', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({
      model: 'claude-sonnet-4-6',
      usage: { input_tokens: 100, output_tokens: 10 },
      estimatedOutputTokens: 999_999,
    });
    close(spendCap.currentUsd(), (100 * 3 + 10 * 15) / 1e6);
    assert.equal(spendCap.currentTokens(), 110);
  });

  test('estimate fallback can close the gate on its own', () => {
    process.env.DAILY_BUDGET_USD = '1';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', estimatedOutputTokens: 100_000 }); // $1.50
    assert.equal(spendCap.isCeilingExceeded(), true);
  });

  // --- legacy shape (what server.js calls today) ----------------------------

  test('legacy shape: recordUsage(usage) prices at Sonnet rates', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ input_tokens: M, output_tokens: M });
    close(spendCap.currentUsd(), SONNET.in + SONNET.out); // $18
    assert.equal(spendCap.currentTokens(), 2 * M);
  });

  test('legacy shape: cache classes on the SDK usage object are weighted too', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ input_tokens: 0, output_tokens: 0, cache_read_input_tokens: M, cache_creation_input_tokens: M });
    close(spendCap.currentUsd(), SONNET.cacheRead + SONNET.cacheWrite);
  });

  test('legacy shape: missing usage falls back to fallbackTokens as INPUT tokens at Sonnet rates', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage(undefined, M);
    close(spendCap.currentUsd(), SONNET.in); // $3
    assert.deepEqual(spendCap.state().tokens, { input: M, output: 0, cacheRead: 0, cacheWrite: 0 });
    assert.equal(spendCap.currentTokens(), M);
  });

  test('legacy shape: a real usage object wins over fallbackTokens', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage({ input_tokens: 10, output_tokens: 10 }, M);
    close(spendCap.currentUsd(), (10 * 3 + 10 * 15) / 1e6);
    assert.equal(spendCap.currentTokens(), 20);
  });

  test('legacy shape: nothing at all records nothing', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.recordUsage(undefined);
    spendCap.recordUsage(null, 0);
    spendCap.recordUsage({});
    assert.equal(spendCap.currentUsd(), 0);
    assert.equal(spendCap.currentTokens(), 0);
  });

  // --- hydrate --------------------------------------------------------------

  test('hydrate() only ever raises the in-memory total', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.hydrate(5);
    assert.equal(spendCap.currentUsd(), 5);
    spendCap.hydrate(2); // lower → ignored
    assert.equal(spendCap.currentUsd(), 5);
    spendCap.hydrate(7);
    assert.equal(spendCap.currentUsd(), 7);
    spendCap.hydrate(NaN);
    spendCap.hydrate('junk');
    spendCap.hydrate(undefined);
    assert.equal(spendCap.currentUsd(), 7);
  });

  test('hydrate() does not fabricate a token breakdown', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.hydrate(3);
    assert.equal(spendCap.currentTokens(), 0);
    assert.deepEqual(spendCap.state().tokens, { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 });
  });

  test('hydrate() past the budget closes the gate at boot', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.hydrate(10);
    assert.equal(spendCap.isCeilingExceeded(), true);
  });

  test('recordUsage() adds on top of a hydrated total', () => {
    process.env.DAILY_BUDGET_USD = '10';
    spendCap.hydrate(1);
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: M } });
    close(spendCap.currentUsd(), 4);
  });

  // --- state() --------------------------------------------------------------

  test('state() reports day, usd, budget, fraction and the token breakdown', () => {
    process.env.DAILY_BUDGET_USD = '20';
    spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: M, output_tokens: 100_000 } });
    const s = spendCap.state();
    assert.match(s.day, /^\d{4}-\d{2}-\d{2}$/);
    assert.equal(s.day, productDay.dayKey(), 'the product day, not the UTC date');
    assert.equal(s.timeZone, productDay.timeZone());
    close(s.usd, 4.5);
    assert.equal(s.budgetUsd, 20);
    close(s.fraction, 0.225);
    assert.deepEqual(s.tokens, { input: M, output: 100_000, cacheRead: 0, cacheWrite: 0 });
  });

  test('state().tokens is a copy — mutating it does not touch the accumulator', () => {
    process.env.DAILY_BUDGET_USD = '20';
    spendCap.state().tokens.input = 999;
    assert.equal(spendCap.currentTokens(), 0);
  });

  // --- product-day rollover (AUD-30) ----------------------------------------

  test('the accumulator zeroes itself at the product-day midnight, not at UTC midnight', () => {
    process.env.DAILY_BUDGET_USD = '1';
    const savedTz = process.env.STREAK_TZ;
    process.env.STREAK_TZ = 'America/Chicago';
    mock.timers.enable({ apis: ['Date'], now: new Date('2026-09-23T23:59:00Z') }); // 6:59 PM CDT
    try {
      spendCap.__resetForTest();
      spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: M } }); // $3 >= $1
      spendCap.hydrate(2.5); // lower than $3 → no-op, but proves hydrate is day-scoped too
      assert.equal(spendCap.state().day, '2026-09-23');
      assert.equal(spendCap.state().timeZone, 'America/Chicago');
      assert.equal(spendCap.isCeilingExceeded(), true);
      assert.equal(spendCap.secondsUntilReset(), 5 * 3600 + 60, 'until 05:00Z, midnight in Chicago');

      // UTC midnight is 7 PM in Chicago: still the same budget day, so the
      // "please try again tomorrow" refusal stays true.
      mock.timers.setTime(new Date('2026-09-24T00:01:00Z').getTime());
      assert.equal(spendCap.isCeilingExceeded(), true, 'UTC midnight no longer reopens the gate');
      assert.equal(spendCap.state().day, '2026-09-23');

      mock.timers.setTime(new Date('2026-09-24T04:59:59Z').getTime());
      assert.equal(spendCap.isCeilingExceeded(), true);
      assert.equal(spendCap.secondsUntilReset(), 1);

      mock.timers.setTime(new Date('2026-09-24T05:00:00Z').getTime());

      assert.equal(spendCap.isCeilingExceeded(), false, 'new day → gate reopens');
      assert.equal(spendCap.currentUsd(), 0);
      assert.equal(spendCap.currentTokens(), 0);
      const s = spendCap.state();
      assert.equal(s.day, '2026-09-24');
      assert.equal(s.fraction, 0);
      assert.deepEqual(s.tokens, { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 });
    } finally {
      mock.timers.reset();
      if (savedTz === undefined) delete process.env.STREAK_TZ;
      else process.env.STREAK_TZ = savedTz;
    }
  });
});

describe('the monthly budget (MONTHLY_BUDGET_USD)', () => {
  const VARS = ['DAILY_BUDGET_USD', 'MONTHLY_BUDGET_USD', 'STREAK_TZ'];
  const saved = VARS.map((v) => process.env[v]);
  const restore = () => VARS.forEach((v, i) => { if (saved[i] === undefined) delete process.env[v]; else process.env[v] = saved[i]; });
  const at = (iso, fn) => {
    process.env.STREAK_TZ = 'America/Chicago';
    mock.timers.enable({ apis: ['Date'], now: new Date(iso) });
    try { spendCap.__resetForTest(); fn(); } finally { mock.timers.reset(); }
  };
  const spend = (usd) => spendCap.recordUsage({ model: 'claude-sonnet-4-6', usage: { input_tokens: (usd / SONNET.in) * M } });
  beforeEach(() => { restore(); delete process.env.MONTHLY_BUDGET_USD; process.env.DAILY_BUDGET_USD = '1000'; spendCap.__resetForTest(); });
  after(() => { restore(); spendCap.__resetForTest(); });

  test('unset or invalid: $150; 0 refuses at once', () => {
    for (const v of [undefined, '', 'abc', '-3', 'Infinity']) {
      if (v === undefined) delete process.env.MONTHLY_BUDGET_USD; else process.env.MONTHLY_BUDGET_USD = v;
      assert.equal(spendCap.monthlyBudgetUsd(), 150, JSON.stringify(v));
    }
    assert.equal(spendCap.isCeilingExceeded(), false);
    process.env.MONTHLY_BUDGET_USD = '0';
    assert.deepEqual([spendCap.isCeilingExceeded(), spendCap.monthSpent(), spendCap.state().month.fraction], [true, true, 1]);
  });

  test('adds up over the days, closes the gate, and opens on the first of the month in the product zone', () => at('2026-11-29T18:00:00Z', () => {
    process.env.MONTHLY_BUDGET_USD = '10';
    spend(6);
    mock.timers.setTime(Date.parse('2026-11-30T18:00:00Z'));
    assert.equal(spendCap.currentUsd(), 0, 'a new day');
    assert.equal(spendCap.isCeilingExceeded(), false);
    spend(5);
    const { month } = spendCap.state();
    assert.equal(month.key, '2026-11');
    close(month.usd, 11);
    assert.deepEqual([spendCap.isCeilingExceeded(), spendCap.monthSpent()], [true, true]);
    assert.equal(spendCap.secondsUntilReset(), 12 * 3600, 'midnight in Chicago, December 1');
    mock.timers.setTime(Date.parse('2026-12-01T05:59:59Z'));
    assert.equal(spendCap.isCeilingExceeded(), true, 'December in UTC, still November here');
    mock.timers.setTime(Date.parse('2026-12-01T06:00:00Z'));
    assert.equal(spendCap.isCeilingExceeded(), false);
    assert.deepEqual(spendCap.state().month, { key: '2026-12', usd: 0, budgetUsd: 10, fraction: 0 });
  }));

  test('a spent day in an open month still opens tomorrow', () => at('2026-11-10T18:00:00Z', () => {
    process.env.DAILY_BUDGET_USD = '1';
    spend(2);
    assert.deepEqual([spendCap.isCeilingExceeded(), spendCap.monthSpent(), spendCap.secondsUntilReset()], [true, false, 12 * 3600]);
  }));

  test('hydrateMonth() only raises, and the day never exceeds the month', () => {
    spendCap.hydrate(4);
    close(spendCap.state().month.usd, 4);
    spendCap.hydrateMonth(3);
    close(spendCap.state().month.usd, 4);
    spendCap.hydrateMonth(40);
    spendCap.hydrateMonth('junk');
    spend(1);
    close(spendCap.state().month.usd, 41);
    close(spendCap.currentUsd(), 5);
  });
});

// ---------------------------------------------------------------------------
// Integration — the chat handler 503s and makes zero Anthropic calls
// ---------------------------------------------------------------------------
describe('spend cap closes the chat handler', () => {
  let BASE;
  const dbPath = path.join(os.tmpdir(), `merc-spendcap-${crypto.randomBytes(4).toString('hex')}.db`);
  let proc;

  before(async () => {
    const server = spawnServer({
      DAILY_BUDGET_USD: '0', // budget closed → the first call is refused
      SQLITE_PATH: dbPath, // throwaway db — never touch the real mercurius.db
    });
    proc = server.proc;
    ({ base: BASE } = await server.ready);
  });

  after(() => {
    if (proc) proc.kill('SIGKILL');
    for (const suffix of ['', '-wal', '-shm']) {
      try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
    }
  });

  test('POST /api/chat → 503 spend_cap, never invoking Anthropic', async () => {
    const res = await fetch(`${BASE}/api/chat`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        sessionId: 'test_' + crypto.randomBytes(6).toString('hex'),
        messages: [{ role: 'user', content: 'hello' }],
      }),
    });
    const json = await res.json().catch(() => null);
    assert.equal(res.status, 503, 'handler must 503 when the budget is closed');
    assert.ok(
      json && json.error === 'spend_cap',
      `expected {error:'spend_cap'} (proves the pre-call gate fired, no Anthropic call), got ${JSON.stringify(json)}`
    );
    // AUD-30: not retryable, and it says when the budget opens again (the
    // server's product day; the test server runs in the default zone).
    assert.equal(json.retryable, false);
    assert.equal(json.scope, 'global');
    const expected = Math.ceil((productDay.nextDayStartMs() - Date.now()) / 1000);
    assert.ok(Math.abs(json.retryAfterSec - expected) <= 5, `retryAfterSec ${json.retryAfterSec} vs ${expected}`);
    assert.equal(res.headers.get('retry-after'), String(json.retryAfterSec));
    // The copy every client shows (2.3.0 and the widget read `message`) is
    // the one that says the limit is Mercurius's, not the student's.
    assert.equal(json.message, "Mercurius has reached today's usage limit and is resting. Please try again tomorrow.");
    assert.equal(json.reply, json.message);
  });

  test('the streamed refusal frame carries the same fields (AUD-30)', async () => {
    const res = await fetch(`${BASE}/api/chat`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
      body: JSON.stringify({
        sessionId: 'test_' + crypto.randomBytes(6).toString('hex'),
        messages: [{ role: 'user', content: 'hello' }],
      }),
    });
    assert.equal(res.status, 200);
    const raw = await res.text();
    const frames = raw.split('\n').filter((l) => l.startsWith('data: ')).map((l) => l.slice(6));
    assert.equal(frames.at(-1), '[DONE]');
    const frame = JSON.parse(frames[0]);
    assert.equal(frame.type, 'error');
    assert.equal(frame.code, 'spend_cap');
    // Mercurius's limit, for everyone: the student's own reads "You've
    // reached today's usage limit." Shipped iOS shows this text as written.
    assert.equal(frame.error, "Mercurius has reached today's usage limit and is resting. Please try again tomorrow.");
    assert.equal(frame.scope, 'global');
    assert.equal(frame.retryable, false);
    assert.ok(Number.isInteger(frame.retryAfterSec) && frame.retryAfterSec > 0 && frame.retryAfterSec <= 25 * 3600);
  });
});

describe('the month so far is read back from the usage table at boot', () => {
  const dbPath = path.join(os.tmpdir(), `merc-spendmonth-${crypto.randomBytes(4).toString('hex')}.db`);
  const env = { SQLITE_PATH: dbPath, DAILY_BUDGET_USD: '1000', MONTHLY_BUDGET_USD: '5' };
  let proc;
  after(() => {
    if (proc) proc.kill('SIGKILL');
    for (const suffix of ['', '-wal', '-shm']) fs.rmSync(dbPath + suffix, { force: true });
  });

  test('spent before the restart: refused with the month\'s own words and wait', async () => {
    const chat = async (base) => {
      const res = await fetch(`${base}/api/chat`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ sessionId: `test_${crypto.randomBytes(6).toString('hex')}`, messages: [{ role: 'user', content: 'hello' }] }),
      });
      return { status: res.status, json: await res.json() };
    };
    let server = spawnServer({ ...env, ANTHROPIC_MOCK: '1' });
    proc = server.proc;
    assert.equal((await chat((await server.ready).base)).status, 200, 'open while the month has room');
    proc.kill('SIGKILL');
    // $4 at the first instant of the month, $1.50 now; last month's $50 is another month's.
    const Database = require('better-sqlite3');
    const sqlite = new Database(dbPath);
    const add = sqlite.prepare("INSERT INTO usage (ts, route, kind, model, status, cost_usd) VALUES (?, '/api/chat', 'chat', 'claude-sonnet-5-5', 'ok', ?)");
    const first = productDay.startOfMonthMs();
    for (const [ts, usd] of [[first - 1, 50], [first, 4], [Date.now(), 1.5]]) add.run(ts, usd);
    sqlite.close();

    server = spawnServer({ ...env, ANTHROPIC_MOCK: '1' });
    proc = server.proc;
    const { status, json } = await chat((await server.ready).base);
    assert.deepEqual([status, json.error, json.scope, json.retryable], [503, 'spend_cap', 'global', false]);
    assert.equal(json.message, "Mercurius has reached this month's usage limit and is resting. Please try again next month.");
    assert.ok(Math.abs(json.retryAfterSec - productDay.secondsUntilNextMonth()) <= 5);
    proc.kill('SIGKILL');

    server = spawnServer({ ...env, MONTHLY_BUDGET_USD: '20', ANTHROPIC_MOCK: '1' });
    proc = server.proc;
    assert.equal((await chat((await server.ready).base)).status, 200, 'raising the budget opens it; last month is not counted');
  });
});

describe('a practice job that meets the monthly budget', () => {
  const dbPath = path.join(os.tmpdir(), `merc-spendjob-${crypto.randomBytes(4).toString('hex')}.db`);
  let server;
  after(() => {
    try { server.proc.kill('SIGKILL'); } catch { /* gone */ }
    for (const f of [dbPath, `${dbPath}-wal`, `${dbPath}-shm`]) fs.rmSync(f, { force: true });
  });

  test('says "next month", like every other refusal', async () => {
    // Admitted with nothing spent; its first call, cut off, spends the month.
    server = spawnServer({ SQLITE_PATH: dbPath, DAILY_BUDGET_USD: '1000', MONTHLY_BUDGET_USD: '0.000001', COACH_ENABLED: '1', USE_UNIFIED_PROMPT: '1', ANTHROPIC_MOCK: '1' });
    const { base } = await server.ready;
    const headers = { 'Content-Type': 'application/json', 'X-Session-Id': `spendjob_${crypto.randomBytes(8).toString('hex')}` };
    const made = await (await fetch(`${base}/api/practice/jobs`, {
      method: 'POST', headers,
      body: JSON.stringify({
        requestId: crypto.randomUUID(), mode: 'practice', count: 1, source: { q: 'Invented problem. MOCK_ITEM:max_tokens' },
        skill: { version: 1, subject: 'Math', topic: 'Algebra', skill: 'Linear equations', objective: 'Solve for x' },
      }),
    })).json();
    const frames = await (await fetch(`${base}/api/practice/jobs/${made.jobId}/events`, { headers })).text();
    const last = JSON.parse(frames.split('\n\n').filter((l) => l.startsWith('data: {')).at(-1).slice(6));
    assert.deepEqual([last.type, last.status, last.items, last.error], ['done', 'failed', [], {
      code: 'spend_cap', message: "Mercurius has reached this month's usage limit and is resting. Please try again next month.",
    }]);
  });
});
