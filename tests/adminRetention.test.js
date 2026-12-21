'use strict';

// Retention measurement (server-only, 2026-12): db.getAdminStats and the
// daily snapshot rows.
//
//   1. getAdminStats on a hand-computed fixture: DAU / WAU from the usage
//      ledger ∪ lesson_events (refused turns excluded), install cohorts by
//      FIRST activity (a refused first message doesn't start one; history
//      before the 30-day lookback keeps a returning student out), D1 / D7 /
//      D30, refusals by code, TTFT p50 / p90 split by held_back, cost, errors.
//   2. Product-day bucketing in STREAK_TZ (America/New_York), not UTC.
//   3. writeDailySnapshot / listDailySnapshots / purgeDailyStatsBefore:
//      one row per product day, idempotent upsert.
//   4. Refused rows never feed a quota read-back.
//
// Runs on a temp SQLite (the local driver). Each section lives in its own
// fixed past era so their windows never overlap.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const tag = crypto.randomBytes(4).toString('hex');
const dbPath = path.join(os.tmpdir(), `merc-retention-${tag}.db`);
process.env.SQLITE_PATH = dbPath;         // must be set BEFORE db.js is required
delete process.env.DATABASE_URL;          // force the SQLite driver
if (!process.env.LOG_LEVEL) process.env.LOG_LEVEL = 'silent';
const db = require('../db');

const DAY = 86_400_000;
const HOUR = 3_600_000;
const savedTz = process.env.STREAK_TZ;
function setTz(tz) {
  if (tz === undefined) delete process.env.STREAK_TZ;
  else process.env.STREAK_TZ = tz;
}
function sid(prefix) { return `${prefix}_${crypto.randomBytes(6).toString('hex')}`; }
function isoDay(dayIndex) { return new Date(dayIndex * DAY).toISOString().slice(0, 10); }
function close(a, b, msg) { assert.ok(Math.abs(a - b) < 1e-9, `${msg}: ${a} ≠ ${b}`); }

before(async () => { await db.initSchema(); });
after(() => {
  setTz(savedTz);
  for (const suffix of ['', '-wal', '-shm']) {
    try { fs.rmSync(dbPath + suffix, { force: true }); } catch { /* ignore */ }
  }
});

// ---------------------------------------------------------------------------
// 1. The fixture (UTC product days, so day = UTC day; era 2020-08)
// ---------------------------------------------------------------------------
describe('getAdminStats: activity, cohorts, refusals, TTFT', () => {
  const T = 18500; // 2020-08-26
  const NOW = T * DAY + 12 * HOUR;
  const at = (dayOffset, hours = 0) => (T + dayOffset) * DAY + Math.round(hours * HOUR);
  const S = {};
  for (const k of ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'L', 'M']) S[k] = sid(`ret${k}`);

  const use = (ts, sessionId, extra = {}) => db.recordUsage({ ts, sessionId, route: '/api/chat', kind: 'chat', status: 'ok', costUsd: 0, ...extra });
  const refuse = (ts, sessionId, code) => db.recordUsage({ ts, sessionId, route: '/api/chat', kind: 'chat', status: 'refused', costUsd: 0, errorKind: code, answered: false });
  const ev = (ts, sessionId, lessonId, event) => db.recordLessonEvent({ ts, sessionId, lessonId, event, turnIndex: 0 });

  before(async () => {
    setTz('UTC');
    // sessions rows (first contact) → newSessions only.
    const sess = (id, createdAt) => db.queryRaw('INSERT INTO sessions (session_id, created_at, last_active) VALUES (?, ?, ?)', [id, createdAt, createdAt]);
    await sess(S.A, at(-6, 0.5));
    await sess(S.B, at(-5, 0.5));
    await sess(S.G, at(0, 1));
    await sess(S.H, at(-3, 1));          // first contact refused
    await sess(S.C, at(-8, 1));          // outside the window

    // A: first active T-6, back T-5 (d1), lessons T-6 and T-1, active T, refused T after.
    await use(at(-6, 1), S.A, { route: '/api/lesson', kind: 'lesson', costUsd: 0.02 });
    await use(at(-6, 2), S.A, { costUsd: 0.10, firstTokenMs: 100, heldBack: false });
    await ev(at(-6, 1), S.A, 'u1_l1', 'start');
    await ev(at(-6, 1.33), S.A, 'u1_l1', 'complete');
    await use(at(-5, 3), S.A, { kind: 'helper', route: '/api/quiz' });    // a helper call is activity
    await ev(at(-1, 1), S.A, 'u1_l2', 'start');
    await ev(at(-1, 1.5), S.A, 'u1_l2', 'turn');
    await use(at(0, 1), S.A, { costUsd: 0.01, firstTokenMs: 1000, heldBack: true });
    await refuse(at(0, 2), S.A, 'rate_limited');
    // B: first active T-5 with a failed call (still activity), not back T-4.
    await use(at(-5, 1), S.B, { status: 'error', errorKind: 'upstream_500' });
    await ev(at(-5, 2), S.B, 'u1_l1', 'start');                           // abandoned
    // C: first active T-8, back T-1 = D+7.
    await use(at(-8, 2), S.C);
    await use(at(-1, 2), S.C, { route: '/api/lesson', kind: 'lesson', costUsd: 0.30 });
    // D: first active T-10, back T-4 = D+6 only.
    await use(at(-10, 2), S.D);
    await use(at(-4, 2), S.D, { costUsd: 0.01, firstTokenMs: 300, heldBack: false });
    // E: first active T-9; on T-2 (D+7) only REFUSED → not retained.
    await use(at(-9, 2), S.E);
    await refuse(at(-2, 3), S.E, 'service_disabled');
    // F: first T-14, back T-7 (outside the 7-day window).
    await use(at(-14, 2), S.F);
    await use(at(-7, 2), S.F, { costUsd: 5.00 });
    // G: first active today.
    await use(at(0, 2), S.G, { costUsd: 0.01, firstTokenMs: 3000, heldBack: true });
    // H: refused on the first message T-3, first served T-2, back T-1.
    await refuse(at(-3, 1), S.H, 'spend_cap');
    await use(at(-2, 1), S.H, { costUsd: 0.03, firstTokenMs: 400, heldBack: false });
    await use(at(-1, 3), S.H, { costUsd: 0.01, firstTokenMs: 500, heldBack: false });
    // I: lesson events only: T-7 start, T-6 turn.
    await ev(at(-7, 3), S.I, 'u2_l1', 'start');
    await ev(at(-6, 2), S.I, 'u2_l1', 'turn');
    // J: active T-40 (before the lookback), then T-5: not a new student.
    await use(at(-40, 1), S.J);
    await use(at(-5, 4), S.J, { costUsd: 0.05, firstTokenMs: 200, heldBack: false });
    // L: first T-33, back T-3 = D+30. M: first T-35, never back.
    await use(at(-33, 1), S.L);
    await use(at(-3, 2), S.L);
    await use(at(-35, 1), S.M);
    // A new device refused at its network's cap: no session id.
    await refuse(at(-3, 4), null, 'daily_limit:new_sessions');
    // A network's new-session marker (no session id) is never activity.
    await db.recordUsage({ ts: at(-2, 0), route: 'new-session', kind: 'session', status: 'ok', ipHash: 'net1', answered: false });
    // Boundary: exactly at the window end → outside.
    await use(at(1, 0), S.A, { costUsd: 9.00 });
    // One user message (informational column).
    await db.queryRaw('INSERT INTO messages (session_id, role, content, timestamp, kind) VALUES (?, ?, ?, ?, ?)', [S.A, 'user', 'hi', at(-6, 2), 'chat']);
    await db.queryRaw('INSERT INTO messages (session_id, role, content, timestamp, kind) VALUES (?, ?, ?, ?, ?)', [S.A, 'assistant', 'hello', at(-6, 2.1), 'chat']);
  });
  after(() => setTz(savedTz));

  test('per product day: DAU from the ledger ∪ lesson events, refusals beside it, zero-filled', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    assert.equal(stats.timeZone, 'UTC');
    assert.deepEqual(stats.perDay.map((d) => d.day), [-6, -5, -4, -3, -2, -1, 0].map((o) => isoDay(T + o)));
    const rows = stats.perDay.map((d) => [d.dau, d.refusals, d.errors, d.lessonsStarted, d.lessonsCompleted, d.userMessages]);
    assert.deepEqual(rows, [
      [2, 0, 0, 1, 1, 1], // T-6: A, I (lesson turn only)
      [3, 0, 1, 1, 0, 0], // T-5: A (helper), B (failed call), J
      [1, 0, 0, 0, 0, 0], // T-4: D
      [1, 2, 0, 0, 0, 0], // T-3: L; H and an unseen device refused
      [1, 1, 0, 0, 0, 0], // T-2: H (E only refused)
      [3, 0, 0, 1, 0, 0], // T-1: A (lesson events), C, H
      [2, 1, 0, 0, 0, 0], // T: A, G; A's later refusal
    ]);
    close(stats.perDay[0].costUsd, 0.12, 'T-6 cost');
    close(stats.costUsdWindow, 0.54, 'window cost');
    assert.equal(stats.wau, 9, 'A B C D G H I J L');
    close(stats.costPerWau, 0.54 / 9, 'cost per WAU');
  });

  test('install cohorts by first activity: D1, D7, D30', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    // d1: return day ∈ [T-6, T-1] ⇒ cohort day ∈ [T-7, T-2]:
    //   I (T-7 → T-6 ✓), A (T-6 → T-5 ✓), B (T-5 → T-4 ✗), H (T-2 → T-1 ✓;
    //   its T-3 refusal started nothing). J (active T-40) is not new.
    assert.deepEqual(stats.retention.d1, { cohortSize: 4, retained: 3, rate: 3 / 4 });
    // d7: cohort day ∈ [T-13, T-8]: C (→ T-1 ✓), E (→ T-2 refused only ✗),
    //   D (→ T-3 ✗). F (T-14) is outside.
    assert.deepEqual(stats.retention.d7, { cohortSize: 3, retained: 1, rate: 1 / 3 });
    // d30: cohort day ∈ [T-36, T-31]: L (T-33 → T-3 ✓), M (T-35 ✗).
    assert.deepEqual(stats.retention.d30, { cohortSize: 2, retained: 1, rate: 1 / 2 });
    assert.equal(stats.newStudents, 4, 'first active in the window: A B H G');
    assert.equal(stats.newSessions, 4, 'sessions rows created in the window (first contact): A B G and H, refused or not');
  });

  test('D1 split by day 0 partitions the d1 cohort; d1 / d7 / d30 are unchanged', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    // Day 0: A T-6 start + complete (+ chat) → completed ✓; I T-7 start only
    // → started ✓; B T-5 failed chat + start → started ✗; H T-2 chat → chat
    // only ✓ (its refused T-3 is no day 0).
    assert.deepEqual(stats.retention.d1BySession0, {
      completed: { cohortSize: 1, retained: 1, rate: 1 },
      started: { cohortSize: 2, retained: 1, rate: 1 / 2 },
      chatOnly: { cohortSize: 1, retained: 1, rate: 1 },
    });
    assert.deepEqual(stats.retention.d1, { cohortSize: 4, retained: 3, rate: 3 / 4 });
    assert.deepEqual(stats.retention.d7, { cohortSize: 3, retained: 1, rate: 1 / 3 });
    assert.deepEqual(stats.retention.d30, { cohortSize: 2, retained: 1, rate: 1 / 2 });
    assert.deepEqual(Object.keys(stats.retention), ['d1', 'd7', 'd30', 'd1BySession0']);

    // 14 days: F (T-14), D (T-10), E (T-9), C (T-8) join as chat only, none
    // back the next day.
    const two = await db.getAdminStats({ days: 14, now: NOW });
    assert.deepEqual(two.retention.d1BySession0, {
      completed: { cohortSize: 1, retained: 1, rate: 1 },
      started: { cohortSize: 2, retained: 1, rate: 1 / 2 },
      chatOnly: { cohortSize: 5, retained: 1, rate: 1 / 5 },
    });
    assert.deepEqual(two.retention.d1, { cohortSize: 8, retained: 3, rate: 3 / 8 });

    const one = await db.getAdminStats({ days: 1, now: at(-6, 23) });
    const empty = { cohortSize: 0, retained: 0, rate: null };
    assert.deepEqual(one.retention.d1BySession0, { completed: empty, started: empty, chatOnly: empty }, 'no complete return day');
  });

  test('refusals by code; the ones before a first served turn', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    assert.deepEqual(stats.refusals.byCode, [
      { code: 'daily_limit:new_sessions', count: 1 },
      { code: 'rate_limited', count: 1 },
      { code: 'service_disabled', count: 1 },
      { code: 'spend_cap', count: 1 },
    ]);
    assert.equal(stats.refusals.total, 4);
    assert.equal(stats.refusals.beforeFirstActivity, 2, "H's spend_cap and the unseen device");
  });

  test('errors and top lists leave refusals out', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    assert.deepEqual(stats.topErrors.map((e) => [e.route, e.error_kind, e.count]), [['/api/chat', 'upstream_500', 1]]);
    assert.equal(stats.topRoutesByCost[0].route, '/api/lesson');
    assert.equal(stats.topRoutesByCost[0].calls, 2);
    const chat = stats.topRoutesByCost.find((r) => r.route === '/api/chat');
    // A B(error) D H H J L, A and G today; none of the four refusals.
    assert.equal(chat.calls, 9, 'model calls only: no refused rows');
  });

  test('time to first token: nearest-rank p50 / p90, all and split by held_back', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    // streamed (held_back 0): 100 200 300 400 500; held back: 1000 3000.
    assert.deepEqual(stats.ttft.streamed, { n: 5, p50: 300, p90: 500 });
    assert.deepEqual(stats.ttft.heldBack, { n: 2, p50: 1000, p90: 3000 });
    assert.deepEqual(stats.ttft.all, { n: 7, p50: 400, p90: 3000 });
    const one = await db.getAdminStats({ days: 1, now: at(-3, 12) });
    assert.deepEqual(one.ttft.all, { n: 0, p50: null, p90: null }, 'no streamed turns that day');
  });

  test('lessons abandoned, and the window moving with `now` / `days`', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    assert.equal(stats.lessonsStarted, 3);
    assert.equal(stats.lessonsCompleted, 1);
    assert.equal(stats.lessonsAbandoned, 1, "B's silent start");

    const one = await db.getAdminStats({ days: 1, now: at(-6, 23) });
    assert.equal(one.perDay.length, 1);
    assert.equal(one.perDay[0].day, isoDay(T - 6));
    assert.equal(one.wau, 2);
    assert.deepEqual(one.retention.d1, { cohortSize: 0, retained: 0, rate: null }, 'no complete return day');

    const two = await db.getAdminStats({ days: 14, now: NOW });
    assert.equal(two.wau, 11, 'F (T-7), D (T-10) and E (T-9) join');
    // d1 cohort days ∈ [T-14, T-2]: I A B H as before, plus F (T-14), D
    // (T-10), E (T-9) and C (T-8), none back the next day.
    assert.deepEqual(two.retention.d1, { cohortSize: 8, retained: 3, rate: 3 / 8 });
    // d7 cohort days ∈ [T-20, T-8]: C ✓, D ✗, E ✗, F (T-14 → T-7 ✓).
    assert.deepEqual(two.retention.d7, { cohortSize: 4, retained: 2, rate: 2 / 4 });

    const empty = await db.getAdminStats({ days: 3, now: 1_000_000_000_000 });
    assert.ok(empty.perDay.every((d) => d.dau === 0 && d.refusals === 0));
    assert.equal(empty.wau, 0);
    assert.equal(empty.costPerWau, null);
    assert.deepEqual(empty.refusals, { total: 0, byCode: [], beforeFirstActivity: 0 });
  });

  test('defaults and clamping never produce a broken window', async () => {
    const d = await db.getAdminStats();
    assert.equal(d.windowDays, 7);
    assert.equal(d.perDay.length, 7);
    assert.equal(d.perDay[6].day, new Date().toISOString().slice(0, 10), 'ends on today (the product day; UTC here)');
    assert.equal((await db.getAdminStats({ days: 0 })).windowDays, 1);
    assert.equal((await db.getAdminStats({ days: 'nope' })).windowDays, 7);
    const big = await db.getAdminStats({ days: 1000, now: NOW });
    assert.equal(big.windowDays, 366);
    assert.equal(big.perDay.length, 366);
  });

  test("a student's Stop (client_abort) is billed and active but not an error; a watchdog timeout is an error", async () => {
    await use(at(-4, 5), S.L, { status: 'aborted', errorKind: 'client_abort', costUsd: 0.03 });
    await use(at(-4, 6), S.L, { status: 'aborted', errorKind: 'timeout', costUsd: 0.01 });
    try {
      const stats = await db.getAdminStats({ days: 7, now: NOW });
      const day = stats.perDay.find((d) => d.day === isoDay(T - 4));
      assert.equal(day.errors, 1, 'only the timeout');
      assert.equal(day.dau, 2, 'D and L');
      close(day.costUsd, 0.05, 'both billed, plus D');
    } finally {
      await db.runRaw("DELETE FROM usage WHERE error_kind IN ('client_abort', 'timeout')");
    }
  });
});

// ---------------------------------------------------------------------------
// 2. Product days in STREAK_TZ, not UTC (era 2017)
// ---------------------------------------------------------------------------
describe('getAdminStats buckets by the product day (America/New_York)', () => {
  const P = sid('tzP');
  const Q = sid('tzQ');
  // 2017-08-26 12:00 EDT = 16:00 UTC.
  const NOW = Date.UTC(2017, 7, 26, 16, 0, 0);
  before(async () => {
    setTz('America/New_York');
    // P: 2017-08-24 23:30 EDT (08-25 03:30 UTC), back 08-25 20:00 EDT
    // (08-26 00:00 UTC). In UTC both are 08-25 (same day: no D1); in New
    // York they are 08-24 and 08-25: D1 retained.
    await db.recordUsage({ ts: Date.UTC(2017, 7, 25, 3, 30), sessionId: P, route: '/api/chat', kind: 'chat', status: 'ok' });
    await db.recordUsage({ ts: Date.UTC(2017, 7, 26, 0, 0), sessionId: P, route: '/api/chat', kind: 'chat', status: 'ok' });
    // Q: 08-26 01:00 EDT (05:00 UTC).
    await db.recordLessonEvent({ ts: Date.UTC(2017, 7, 26, 5, 0), sessionId: Q, lessonId: 'b1_l1', event: 'start' });
  });
  after(() => setTz(savedTz));

  test('days, DAU and D1 follow the New York midnight', async () => {
    const stats = await db.getAdminStats({ days: 2, now: NOW });
    assert.equal(stats.timeZone, 'America/New_York');
    assert.deepEqual(stats.perDay.map((d) => [d.day, d.dau]), [['2017-08-25', 1], ['2017-08-26', 1]]);
    assert.deepEqual(stats.retention.d1, { cohortSize: 1, retained: 1, rate: 1 });
    assert.equal(stats.newStudents, 1, 'Q; P was first active on 08-24');
  });
});

describe('day bucketing is exact across DST changes (America/New_York)', () => {
  // 2019-11-03 (25 h) and 2020-03-08 (23 h) both fall inside the window.
  // Each row is its own session, so a day's DAU is its row count.
  const productDay = require('../lib/productDay');
  const NOW = Date.UTC(2020, 2, 25, 16, 0, 0);
  const expected = new Map();
  before(async () => {
    setTz('America/New_York');
    const days = productDay.daysEndingAt(NOW, 170);
    let n = 0;
    for (const d of days.slice(1)) {
      // The last ms of the day before, the first ms of this day, and late
      // on this day (an hour before the next midnight, 23 h or 25 h away).
      for (const ts of [d.start - 1, d.start, d.end - HOUR, d.end - 1]) {
        n += 1;
        await db.recordUsage({ ts, sessionId: `dst_${n}`, route: '/api/chat', kind: 'chat', status: 'ok' });
        const key = productDay.dayKey(ts);
        expected.set(key, (expected.get(key) || 0) + 1);
      }
    }
  });
  after(() => setTz(savedTz));

  test('every row lands on the product day JS computes for it', async () => {
    const stats = await db.getAdminStats({ days: 160, now: NOW });
    assert.equal(stats.perDay.length, 160);
    let checked = 0;
    for (const d of stats.perDay) {
      assert.equal(d.dau, expected.get(d.day) || 0, `${d.day}`);
      checked += d.dau;
    }
    assert.ok(checked > 600, `checked ${checked} rows`);
    const spring = stats.perDay.find((d) => d.day === '2020-03-08');
    const fall = stats.perDay.find((d) => d.day === '2019-11-03');
    assert.equal(spring.dau, 4, 'the 23 h day');
    assert.equal(fall.dau, 4, 'the 25 h day');
  });
});

// ---------------------------------------------------------------------------
// 1b. D1 split by day 0 (era 2012-02, UTC): one session per day-0 pattern,
// each with and without a D+1 return.
// ---------------------------------------------------------------------------
describe('retention.d1BySession0: D1 by what the student did on day 0', () => {
  const T = 15400; // 2012-02-29
  const NOW = T * DAY + 12 * HOUR;
  const at = (dayOffset, hours = 0) => (T + dayOffset) * DAY + Math.round(hours * HOUR);
  const S = {};
  for (const k of ['chatBack', 'chatGone', 'startBack', 'startGone', 'doneBack', 'doneGone', 'mixBack', 'mixGone', 'refused', 'refusedThenChat', 'chatThenLesson', 'old']) S[k] = sid(`d0${k}`);
  const use = (ts, sessionId, extra = {}) => db.recordUsage({ ts, sessionId, route: '/api/chat', kind: 'chat', status: 'ok', costUsd: 0, ...extra });
  const lessonTurn = (ts, sessionId) => use(ts, sessionId, { route: '/api/lesson', kind: 'lesson' });
  const refuse = (ts, sessionId) => db.recordUsage({ ts, sessionId, route: '/api/chat', kind: 'chat', status: 'refused', costUsd: 0, errorKind: 'spend_cap', answered: false });
  const ev = (ts, sessionId, event, lessonId = 'u1_l1') => db.recordLessonEvent({ ts, sessionId, lessonId, event, turnIndex: 0 });

  before(async () => {
    setTz('UTC');
    // Chat only on day 0.
    await use(at(-5, 1), S.chatBack); await use(at(-4, 1), S.chatBack);
    await use(at(-5, 2), S.chatGone);
    // A lesson started (the opener turn), not finished.
    await lessonTurn(at(-5, 3), S.startBack); await ev(at(-5, 3), S.startBack, 'start');
    await use(at(-4, 3), S.startBack);
    await lessonTurn(at(-4, 4), S.startGone); await ev(at(-4, 4), S.startGone, 'start');
    await ev(at(-4, 4.2), S.startGone, 'turn');
    // A lesson finished.
    await ev(at(-5, 5), S.doneBack, 'start'); await ev(at(-5, 5.5), S.doneBack, 'complete');
    await ev(at(-4, 5), S.doneBack, 'start', 'u1_l2');
    await ev(at(-3, 5), S.doneGone, 'start'); await ev(at(-3, 5.5), S.doneGone, 'complete');
    // A chat and a lesson start the same day: in a lesson.
    await use(at(-3, 6), S.mixBack); await ev(at(-3, 7), S.mixBack, 'start');
    await ev(at(-2, 7), S.mixBack, 'turn');
    await ev(at(-2, 8), S.mixGone, 'start'); await use(at(-2, 9), S.mixGone);
    // Refused every turn: never served, so in no bucket.
    await refuse(at(-5, 9), S.refused); await refuse(at(-4, 9), S.refused);
    // Refused T-5, first served T-4 (chat only), back T-3.
    await refuse(at(-5, 10), S.refusedThenChat);
    await use(at(-4, 10), S.refusedThenChat); await use(at(-3, 10), S.refusedThenChat);
    // Chat only on day 0, finishes a lesson on day 1: still "chat only".
    await use(at(-5, 11), S.chatThenLesson);
    await ev(at(-4, 11), S.chatThenLesson, 'start'); await ev(at(-4, 11.5), S.chatThenLesson, 'complete');
    // Active before the lookback: not new, in no bucket.
    await use(at(-40, 1), S.old);
    await ev(at(-5, 12), S.old, 'start'); await ev(at(-5, 12.5), S.old, 'complete');
    await use(at(-4, 12), S.old);
  });
  after(() => setTz(savedTz));

  const sum = (split, k) => Object.values(split).reduce((a, b) => a + b[k], 0);

  test('bucket sizes, retained counts and rates; refused-only and returning students in none', async () => {
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    // d1 cohort days [T-7, T-2].
    assert.deepEqual(stats.retention.d1BySession0, {
      completed: { cohortSize: 2, retained: 1, rate: 1 / 2 },  // doneBack ✓, doneGone ✗
      started: { cohortSize: 4, retained: 2, rate: 2 / 4 },    // startBack ✓, startGone ✗, mixBack ✓, mixGone ✗
      chatOnly: { cohortSize: 4, retained: 3, rate: 3 / 4 },   // chatBack ✓, chatGone ✗, refusedThenChat ✓, chatThenLesson ✓
    });
    assert.deepEqual(stats.retention.d1, { cohortSize: 10, retained: 6, rate: 6 / 10 });
    assert.equal(sum(stats.retention.d1BySession0, 'cohortSize'), stats.retention.d1.cohortSize);
    assert.equal(sum(stats.retention.d1BySession0, 'retained'), stats.retention.d1.retained);
  });

  test('an empty bucket has rate null; the window anchors on the return day like d1', async () => {
    // days 2 ending T-1: the only complete return day is T-2, cohort day T-3.
    const stats = await db.getAdminStats({ days: 2, now: at(-1, 12) });
    assert.deepEqual(stats.retention.d1BySession0, {
      completed: { cohortSize: 1, retained: 0, rate: 0 },     // doneGone
      started: { cohortSize: 1, retained: 1, rate: 1 },       // mixBack
      chatOnly: { cohortSize: 0, retained: 0, rate: null },
    });
    assert.deepEqual(stats.retention.d1, { cohortSize: 2, retained: 1, rate: 1 / 2 });
  });

  test('the digest line from real stats', async () => {
    const { digestStatsFromAdminStats, formatDigest } = require('../lib/scheduler');
    const stats = await db.getAdminStats({ days: 7, now: NOW });
    const text = formatDigest(digestStatsFromAdminStats(stats));
    assert.match(text, /^D1 by day 0: finished a lesson 50% \(n=2\) · started a lesson 50% \(n=4\) · chat only 75% \(n=4\)$/m);
    const partial = await db.getAdminStats({ days: 2, now: at(-1, 12) });
    assert.match(formatDigest(digestStatsFromAdminStats(partial)), /^D1 by day 0: finished a lesson 0% \(n=1\) · started a lesson 100% \(n=1\)$/m);
  });
});

describe('retention.d1BySession0 buckets day 0 by the product day across DST (America/New_York)', () => {
  // 2011-03-13 springs forward (a 23 h day), 2011-11-06 falls back (25 h).
  const productDay = require('../lib/productDay');
  const NOW = Date.UTC(2011, 10, 20, 17, 0, 0);
  const X = sid('dstSpring');
  const W = sid('dstSpringEdge');
  const Y = sid('dstFall');
  const Z = sid('dstLate');
  before(async () => {
    setTz('America/New_York');
    // X: a lesson finished 2011-03-13 23:30 EDT (03-14 03:30 UTC); a chat
    // 03-14 00:30 EDT. In UTC both are 03-14 (one day, no D1); in New York
    // day 0 is 03-13 (completed) and 03-14 is the return.
    await db.recordLessonEvent({ ts: Date.UTC(2011, 2, 14, 3, 30), sessionId: X, lessonId: 'u1_l1', event: 'start' });
    await db.recordLessonEvent({ ts: Date.UTC(2011, 2, 14, 3, 40), sessionId: X, lessonId: 'u1_l1', event: 'complete' });
    await db.recordUsage({ ts: Date.UTC(2011, 2, 14, 4, 30), sessionId: X, route: '/api/chat', kind: 'chat', status: 'ok' });
    // W: a chat 2011-03-13 20:00 EDT (03-14 00:00 UTC), then a lesson
    // finished 03-14 00:30 EDT (04:30 UTC) — the first hour of 03-14, which
    // a uniform 24 h grid from the window's EST start still gives to 03-13.
    // Day 0 is 03-13 with no lesson: "chat only", back 03-14.
    await db.recordUsage({ ts: Date.UTC(2011, 2, 14, 0, 0), sessionId: W, route: '/api/chat', kind: 'chat', status: 'ok' });
    await db.recordLessonEvent({ ts: Date.UTC(2011, 2, 14, 4, 30), sessionId: W, lessonId: 'u1_l1', event: 'start' });
    await db.recordLessonEvent({ ts: Date.UTC(2011, 2, 14, 4, 40), sessionId: W, lessonId: 'u1_l1', event: 'complete' });
    // Y: a lesson started 2011-11-05 23:45 EDT (11-06 03:45 UTC); a chat
    // 11-06 23:30 EST (11-07 04:30 UTC), the 25 h day. Day 0 is 11-05
    // (started), back 11-06.
    await db.recordLessonEvent({ ts: Date.UTC(2011, 10, 6, 3, 45), sessionId: Y, lessonId: 'u1_l1', event: 'start' });
    await db.recordUsage({ ts: Date.UTC(2011, 10, 7, 4, 30), sessionId: Y, route: '/api/chat', kind: 'chat', status: 'ok' });
    // Z: a chat 2011-11-06 00:30 EDT (04:30 UTC) and a lesson finished
    // 11-06 23:59 EST (11-07 04:59 UTC): both on the 25 h day 11-06, so
    // "finished a lesson", and nothing on 11-07.
    await db.recordUsage({ ts: Date.UTC(2011, 10, 6, 4, 30), sessionId: Z, route: '/api/chat', kind: 'chat', status: 'ok' });
    await db.recordLessonEvent({ ts: Date.UTC(2011, 10, 7, 4, 50), sessionId: Z, lessonId: 'b1_l1', event: 'start' });
    await db.recordLessonEvent({ ts: Date.UTC(2011, 10, 7, 4, 59), sessionId: Z, lessonId: 'b1_l1', event: 'complete' });
  });
  after(() => setTz(savedTz));

  test('the rows land on the product days JS computes for them', async () => {
    assert.equal(productDay.dayKey(Date.UTC(2011, 2, 14, 3, 30)), '2011-03-13');
    assert.equal(productDay.dayKey(Date.UTC(2011, 2, 14, 4, 30)), '2011-03-14');
    assert.equal(productDay.dayKey(Date.UTC(2011, 2, 14, 0, 0)), '2011-03-13');
    assert.equal(productDay.dayKey(Date.UTC(2011, 10, 6, 3, 45)), '2011-11-05');
    assert.equal(productDay.dayKey(Date.UTC(2011, 10, 7, 4, 30)), '2011-11-06');
    assert.equal(productDay.dayKey(Date.UTC(2011, 10, 7, 4, 59)), '2011-11-06');

    const stats = await db.getAdminStats({ days: 260, now: NOW });
    assert.deepEqual(stats.retention.d1BySession0, {
      completed: { cohortSize: 2, retained: 1, rate: 1 / 2 },  // X ✓, Z ✗
      started: { cohortSize: 1, retained: 1, rate: 1 },        // Y ✓
      chatOnly: { cohortSize: 1, retained: 1, rate: 1 },       // W ✓
    });
    assert.deepEqual(stats.retention.d1, { cohortSize: 4, retained: 3, rate: 3 / 4 });
  });
});

// ---------------------------------------------------------------------------
// 2b. A photo upload is not activity (era 2014-05, UTC). /api/images is not
// behind the kill switch, the spend cap or the turn limits, so a student who
// attaches a photo and is then refused was not served.
// ---------------------------------------------------------------------------
describe('a stored photo upload is not activity', () => {
  const T = 16200; // 2014-05-10
  const NOW = T * DAY + 12 * HOUR;
  const P = sid('retPhoto');
  const Q = sid('retPhotoServed');
  before(async () => {
    setTz('UTC');
    // P: a photo, then every turn refused (the spend cap).
    await db.recordUsage({ ts: T * DAY + 1 * HOUR, sessionId: P, route: '/api/images', kind: 'image', status: 'ok', costUsd: 0, bytes: 1234, answered: true });
    await db.recordUsage({ ts: T * DAY + 2 * HOUR, sessionId: P, route: '/api/chat', kind: 'chat', status: 'refused', costUsd: 0, errorKind: 'spend_cap', answered: false });
    // Q: a photo, then a served turn about it.
    await db.recordUsage({ ts: T * DAY + 3 * HOUR, sessionId: Q, route: '/api/images', kind: 'image', status: 'ok', costUsd: 0, bytes: 1234, answered: true });
    await db.recordUsage({ ts: T * DAY + 4 * HOUR, sessionId: Q, route: '/api/chat', kind: 'chat', status: 'ok', costUsd: 0.01 });
  });
  after(() => setTz(savedTz));

  test('upload then refused: not active, no cohort, the refusal is before first activity', async () => {
    const stats = await db.getAdminStats({ days: 1, now: NOW });
    assert.equal(stats.perDay[0].day, isoDay(T));
    assert.equal(stats.perDay[0].dau, 1, 'only the served student');
    assert.equal(stats.perDay[0].refusals, 1);
    assert.equal(stats.newStudents, 1);
    assert.equal(stats.refusals.beforeFirstActivity, 1);
  });
});

// ---------------------------------------------------------------------------
// 3. The daily snapshot table (reuses the 2020 fixture's era, UTC)
// ---------------------------------------------------------------------------
describe('daily snapshot rows', () => {
  const T = 18500;
  const at = (dayOffset, hours = 0) => (T + dayOffset) * DAY + Math.round(hours * HOUR);
  before(() => setTz('UTC'));
  after(() => setTz(savedTz));

  test('the snapshot of one product day matches the stats definitions', async () => {
    const snap = await db.writeDailySnapshot(at(-1, 10));
    assert.equal(snap.day, isoDay(T - 1));
    assert.equal(snap.dayStart, at(-1));
    assert.equal(snap.timeZone, 'UTC');
    assert.equal(snap.dau, 3, 'A C H');
    assert.equal(snap.wau, 9, 'T-7…T-1: A B C D F H I J L');
    assert.equal(snap.newStudents, 0);
    assert.deepEqual(snap.retention.d1, { cohortSize: 1, retained: 1, rate: 1 }, 'H: T-2 → T-1');
    assert.deepEqual(snap.retention.d7, { cohortSize: 1, retained: 1, rate: 1 }, 'C: T-8 → T-1');
    assert.deepEqual(snap.retention.d30, { cohortSize: 0, retained: 0, rate: null });
    assert.equal(snap.refusals, 0);
    assert.deepEqual(snap.ttft, { n: 1, p50: 500, p90: 500, streamed: { p50: 500, p90: 500 }, heldBack: { p50: null, p90: null } });
    assert.equal(snap.lessonsStarted, 1);
    close(snap.costUsd, 0.31, 'C 0.30 + H 0.01');

    const t3 = await db.writeDailySnapshot(at(-3, 1));
    assert.equal(t3.refusals, 2);
    assert.deepEqual(t3.refusalsByCode, { 'daily_limit:new_sessions': 1, spend_cap: 1 });
    assert.deepEqual(t3.retention.d30, { cohortSize: 1, retained: 1, rate: 1 }, 'L: T-33 → T-3');
  });

  test('idempotent: one row per day, rewritten with the current numbers; newest first; purged by day start', async () => {
    await db.writeDailySnapshot(at(-1, 10));
    await db.writeDailySnapshot(at(-1, 23));
    const before1 = (await db.queryRaw('SELECT COUNT(*) AS n FROM daily_stats WHERE day = ?', [isoDay(T - 1)]))[0].n;
    assert.equal(before1, 1);

    const late = sid('late');
    await db.recordUsage({ ts: at(-1, 20), sessionId: late, route: '/api/chat', kind: 'chat', status: 'ok' });
    try {
      await db.writeDailySnapshot(at(-1, 12));
      const [row] = (await db.listDailySnapshots({ limit: 400 })).filter((r) => r.day === isoDay(T - 1));
      assert.equal(row.dau, 4, 'rewritten in place');
      assert.equal(row.newStudents, 1);
    } finally {
      await db.runRaw(`DELETE FROM usage WHERE session_id = '${late}'`);
    }

    const list = await db.listDailySnapshots({ limit: 2 });
    assert.deepEqual(list.map((r) => r.day), [isoDay(T - 1), isoDay(T - 3)]);
    assert.equal(await db.purgeDailyStatsBefore(at(-2)), 1, 'T-3 goes');
    assert.deepEqual((await db.listDailySnapshots()).map((r) => r.day), [isoDay(T - 1)]);
  });
});

// ---------------------------------------------------------------------------
// 4. Refused rows never feed a quota read-back (era: now)
// ---------------------------------------------------------------------------
describe('refused rows and the quota read-backs', () => {
  test('sessionUsageSince / networkUsageSince / sumCostSince ignore them, even with answered unset', async () => {
    const s = sid('quota');
    const t0 = Date.now();
    await db.recordUsage({ ts: t0 + 1, sessionId: s, ipHash: 'netQ', route: '/api/chat', kind: 'chat', status: 'refused', errorKind: 'spend_cap' });
    await db.recordUsage({ ts: t0 + 2, sessionId: s, ipHash: 'netQ', route: '/api/chat', kind: 'lesson', status: 'refused', errorKind: 'daily_limit:lesson_turns', costUsd: 0 });
    assert.deepEqual(await db.sessionUsageSince(s, t0), [], 'no turns, no dollars, no kinds');
    assert.deepEqual(await db.networkUsageSince('netQ', t0), { usd: 0, images: 0, imageBytes: 0, newSessions: 0, reports: 0, debateUsd: 0, webDebateStarts: 0 });
    assert.equal(await db.sumCostSince(t0), 0);
    const summary = await db.usageSummarySince(t0);
    assert.equal(summary.calls, 0);
    assert.deepEqual(summary.errors, []);
  });

  test('first_token_ms / held_back round-trip; junk becomes NULL', async () => {
    const s = sid('ttft');
    await db.recordUsage({ sessionId: s, route: '/api/chat', kind: 'chat', status: 'ok', firstTokenMs: 1234.4, heldBack: true });
    await db.recordUsage({ sessionId: s, route: '/api/chat', kind: 'chat', status: 'ok', first_token_ms: -5, held_back: 'yes' });
    await db.recordUsage({ sessionId: s, route: '/api/chat', kind: 'chat', status: 'ok' });
    const rows = await db.queryRaw('SELECT first_token_ms, held_back FROM usage WHERE session_id = ? ORDER BY id', [s]);
    assert.deepEqual(rows.map((r) => [r.first_token_ms, r.held_back]), [[1234, 1], [null, null], [null, null]]);
  });

  test('an older SQLite usage table gains the columns on boot; the old INSERT still works (rollback-safe)', () => {
    const { execFileSync } = require('node:child_process');
    const Database = require('better-sqlite3');
    const oldPath = path.join(os.tmpdir(), `merc-retention-old-${tag}.db`);
    const resultPath = `${oldPath}.json`;
    try {
      // The usage table exactly as the current production build creates it.
      const old = new Database(oldPath);
      old.exec(`CREATE TABLE usage (
        id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL, session_id TEXT, ip_hash TEXT,
        route TEXT NOT NULL, kind TEXT NOT NULL, model TEXT, input_tokens INTEGER DEFAULT 0,
        output_tokens INTEGER DEFAULT 0, cache_read_tokens INTEGER DEFAULT 0, cache_write_tokens INTEGER DEFAULT 0,
        cost_usd REAL DEFAULT 0, status TEXT NOT NULL, error_kind TEXT, duration_ms INTEGER, trace_id TEXT,
        answered INTEGER DEFAULT NULL, bytes INTEGER DEFAULT NULL)`);
      old.prepare("INSERT INTO usage (ts, session_id, route, kind, status, cost_usd) VALUES (?, 'legacy', '/api/chat', 'chat', 'ok', 0.5)").run(Date.now() - 1000);
      old.close();
      const script = `
        const fs = require('node:fs');
        const db = require(${JSON.stringify(path.join(__dirname, '..', 'db.js'))});
        (async () => {
          await db.initSchema();
          await db.initSchema();
          const cols = (await db.queryRaw('PRAGMA table_info(usage)')).map((c) => c.name);
          const tables = (await db.queryRaw("SELECT name FROM sqlite_master WHERE type = 'table'")).map((r) => r.name);
          // The previous build's INSERT (no new columns) after the migration:
          await db.runRaw("INSERT INTO usage (ts, session_id, ip_hash, route, kind, model, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, cost_usd, status, error_kind, duration_ms, trace_id, answered, bytes) VALUES (1, 'rollback', NULL, '/api/chat', 'chat', NULL, 0, 0, 0, 0, 0, 'ok', NULL, NULL, NULL, 1, NULL)");
          const rows = await db.queryRaw('SELECT session_id, first_token_ms, held_back FROM usage ORDER BY id');
          const stats = await db.getAdminStats({ days: 1 });
          fs.writeFileSync(${JSON.stringify(resultPath)}, JSON.stringify({ cols, tables, rows, dau: stats.perDay[0].dau }));
        })().catch((e) => { console.error(e && e.stack || e); process.exit(1); });
      `;
      const env = { ...process.env, SQLITE_PATH: oldPath, LOG_LEVEL: 'silent' };
      delete env.DATABASE_URL;
      try {
        execFileSync(process.execPath, ['-e', script], { env, cwd: path.join(__dirname, '..'), stdio: ['ignore', 'pipe', 'pipe'] });
      } catch (e) {
        assert.fail(`child initSchema failed:\n${String(e.stderr || e.message)}`);
      }
      const r = JSON.parse(fs.readFileSync(resultPath, 'utf8'));
      for (const c of ['first_token_ms', 'held_back']) assert.equal(r.cols.filter((n) => n === c).length, 1, `exactly one ${c}`);
      assert.ok(r.tables.includes('daily_stats'));
      assert.deepEqual(r.rows, [
        { session_id: 'legacy', first_token_ms: null, held_back: null },
        { session_id: 'rollback', first_token_ms: null, held_back: null },
      ]);
      assert.equal(r.dau, 1, 'the legacy row is activity today');
    } finally {
      for (const f of [oldPath, `${oldPath}-wal`, `${oldPath}-shm`, resultPath]) {
        try { fs.rmSync(f, { force: true }); } catch { /* ignore */ }
      }
    }
  });
});
