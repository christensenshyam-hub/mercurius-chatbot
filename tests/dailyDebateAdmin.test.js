'use strict';

// Daily Debate admin numbers (PR F): db.ddAdminRaw + lib/dailyDebateAdmin on
// a hand-computed fixture, the window rules (returns final only once the
// westernmost zone moved past the return puzzle; tomorrow's early plays),
// before launch, and GET /api/admin/daily-debate/stats end to end on the
// mock model (password, clamping, a real game counted, counts only).

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const tag = crypto.randomBytes(4).toString('hex');
const dbPath = path.join(os.tmpdir(), `merc-dd-admin-${tag}.db`);
process.env.SQLITE_PATH = dbPath;         // must be set BEFORE db.js is required
delete process.env.DATABASE_URL;          // force the SQLite driver
if (!process.env.LOG_LEVEL) process.env.LOG_LEVEL = 'silent';
const savedTz = process.env.STREAK_TZ;
delete process.env.STREAK_TZ;             // New York product days
const db = require('../db');
const admin = require('../lib/dailyDebateAdmin');
const { spawnServer } = require('./support/spawnServer');

const ENV = { DAILY_DEBATE_LAUNCH_DAY: '2026-01-01' };
// 2026-03-01 17:00 UTC = noon in New York (EST): puzzle #60 there. UTC−12
// is at 05:00 on Mar 1, so #59 is the last puzzle no zone can still start.
const NOW = Date.UTC(2026, 2, 1, 17, 0);
const NY_MAR1 = Date.UTC(2026, 2, 1, 15, 0); // 10:00 New York, Mar 1
const sid = (p) => `dda${p}_${crypto.randomBytes(8).toString('hex')}`;
const close = (a, b, msg) => assert.ok(a !== null && Math.abs(a - b) < 1e-9, `${msg}: ${a} ≠ ${b}`);

const procs = [];
after(() => {
  for (const p of procs) if (p.exitCode === null) p.kill('SIGKILL');
  if (savedTz === undefined) delete process.env.STREAK_TZ; else process.env.STREAK_TZ = savedTz;
  for (const s of ['', '-wal', '-shm']) fs.rmSync(dbPath + s, { force: true });
});

// One attempt in its final state.
async function play(sessionId, n, client, tiles, status, fallbackRounds = 0) {
  await db.ensureSession(sessionId);
  const score = status === 'complete' ? require('../lib/dailyDebate').scoreFor(tiles.split('').map((c) => ({ G: 'green', Y: 'yellow', X: 'gray' })[c])) : null;
  assert.equal(await db.ddInsertAttempt({ sessionId, puzzleNumber: n, topicId: `t${n}`, side: 'for', client, productDay: '2026-01-01', startedAt: NOW - 1000 }), true);
  if (tiles || status !== 'in_progress') {
    assert.equal(await db.ddUpdateAttempt(sessionId, n, '', { tiles, fallbackRounds, status, score, completedAt: status === 'complete' ? NOW : null }), true);
  }
}

describe('Daily Debate admin numbers on a fixture', () => {
  const S = {};
  let s;
  before(async () => {
    await db.initSchema();
    for (const k of ['A', 'B', 'C', 'D', 'E', 'F', 'H']) S[k] = sid(k);
    // A (iPhone): first #50, back on #51 (day 2) and #57 (day 7).
    await play(S.A, 50, 'ios', 'GGGGG', 'complete');
    await play(S.A, 51, 'ios', 'GYGXG', 'complete', 0b00010); // round 2 was a fallback
    await play(S.A, 57, 'ios', 'GY', 'in_progress');
    // B (Mac): first #50 (every round a fallback), then #52 left unfinished.
    await play(S.B, 50, 'mac', 'YYYYY', 'complete', 0b11111);
    await play(S.B, 52, 'mac', 'G', 'closed');
    // C (web): #50 left unfinished (closed), back on #51.
    await play(S.C, 50, 'web', 'XX', 'closed');
    await play(S.C, 51, 'web', 'GGGGX', 'complete');
    // D: first #40 (before the window), back on #47 (its day 7, in the window).
    await play(S.D, 40, 'ios', 'GGGGG', 'complete');
    await play(S.D, 47, 'ios', 'XXXXG', 'complete');
    // E (web): new on #59 (day 2 not final yet), playing today's #60.
    await play(S.E, 59, 'web', 'GGGGG', 'complete');
    await play(S.E, 60, 'web', '', 'in_progress');
    // F: tomorrow's #61, already live in far-east zones. A NULL surface counts as iOS.
    await play(S.F, 61, null, 'G', 'in_progress');

    // Ledger, Mar 1 (New York): A chats and debates, E only debates (web),
    // F debates and has a lesson event, H's debate call was refused.
    const use = (sessionId, kind, costUsd, status = 'ok') => db.recordUsage({ ts: NY_MAR1, sessionId, route: '/x', kind, costUsd, status });
    await use(S.A, 'chat', 0.05);
    await use(S.A, 'debate', 0.01);
    await use(S.E, 'debate_web', 0.02);
    await use(S.F, 'debate', 0.01);
    await use(S.H, 'debate', 0.5, 'refused');
    await db.recordUsage({ ts: NY_MAR1, ipHash: 'net', route: '/api/daily-debate/start', kind: 'debate_web_start', costUsd: 0, status: 'ok', answered: false });
    await db.recordLessonEvent({ ts: NY_MAR1, sessionId: S.F, lessonId: 'u1_l1', event: 'start' });

    await db.ddTally('2026-03-01', 'viewed', 'app');
    await db.ddTally('2026-03-01', 'viewed', 'app');
    await db.ddTally('2026-03-01', 'shared', 'web');
    await db.ddTally('2026-02-20', 'notification_opted_in', 'app');
    await db.ddTally('2026-02-01', 'viewed', 'web'); // outside a 14-day window
    await db.ddRecordOutage(55, 'kill_switch', NOW);
    await db.ddRecordOutage(30, 'spend_cap', NOW); // outside

    s = await admin.getStats({ db, days: 14, now: NOW, env: ENV, flags: { enabled: false, webEnabled: false } });
  });

  test('the window: 14 New York days, puzzles #47-#60, returns final through #59', () => {
    assert.equal(s.todayPuzzle, 60);
    assert.equal(s.notStarted, false);
    assert.deepEqual(s.window, { fromDay: '2026-02-16', toDay: '2026-03-01', fromPuzzle: 47, toPuzzle: 61, returnsFinalThrough: 59 });
    assert.equal(s.perDay.length, 14);
    assert.deepEqual(s.perDay.map((d) => d.puzzle), [47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60]);
    assert.equal(s.perDay[3].day, '2026-02-19');
    assert.equal(s.perDay[3].puzzleDay, '2026-02-19');
    assert.deepEqual([s.enabled, s.webEnabled, s.webSwitch, s.launchDay], [false, false, false, '2026-01-01']);
  });

  test('a web session that also had a lesson is debate-active on the web, not debate-only', async () => {
    const W = sid('W');
    await db.ensureSession(W);
    await db.recordUsage({ ts: NY_MAR1, sessionId: W, route: '/x', kind: 'debate_web', costUsd: 0.01, status: 'ok' });
    await db.recordLessonEvent({ ts: NY_MAR1, sessionId: W, lessonId: 'u1_l1', event: 'start' });
    const s2 = await admin.getStats({ db, days: 1, now: NOW, env: ENV, flags: { enabled: false, webEnabled: false, webSwitch: true } });
    const d = s2.perDay[0];
    assert.deepEqual([d.debateActive, d.debateActiveWeb, d.debateOnly, d.debateOnlyWeb], [4, 2, 1, 1]);
    // The raw web switch is reported apart from the effective (master-gated) flag.
    assert.deepEqual([s2.enabled, s2.webEnabled, s2.webSwitch], [false, false, true]);
  });

  test('puzzle #50: players, surfaces, completion, score, tiles, fallbacks, reach', () => {
    const d = s.perDay.find((r) => r.puzzle === 50);
    assert.equal(d.players, 3);
    assert.deepEqual(d.bySurface, { ios: 1, mac: 1, web: 1 });
    assert.equal(d.completed, 2);
    assert.equal(d.closedUnfinished, 1);
    close(d.completionRate, 2 / 3, 'completion');
    assert.equal(d.averageScore, 75); // (100 + 50) / 2
    assert.deepEqual(d.tiles, { green: 5, yellow: 5, gray: 2 });
    close(d.tileMix.gray, 2 / 12, 'gray share');
    assert.equal(d.rounds, 12);
    assert.equal(d.fallbackRounds, 5);
    close(d.fallbackRate, 5 / 12, 'fallback rate');
    assert.deepEqual(d.reached, [3, 3, 2, 2, 2]);
  });

  test('returns: day 2 and day 7 of each puzzle\'s new players, pending until final', () => {
    const d50 = s.perDay.find((r) => r.puzzle === 50);
    assert.equal(d50.newPlayers, 3);
    assert.deepEqual([d50.dayTwo.cohort, d50.dayTwo.returned, d50.dayTwo.pending], [3, 2, false]);
    close(d50.dayTwo.rate, 2 / 3, 'day 2');
    assert.deepEqual([d50.daySeven.returned, d50.daySeven.pending], [1, false]);
    close(d50.daySeven.rate, 1 / 3, 'day 7');
    // #51's players all started earlier: no new players, no rate.
    const d51 = s.perDay.find((r) => r.puzzle === 51);
    assert.deepEqual([d51.newPlayers, d51.dayTwo.rate, d51.dayTwo.pending], [0, null, false]);
    assert.equal(d51.averageScore, 72.5);
    close(d51.fallbackRate, 1 / 10, '#51 fallback');
    // #59: E came back on #60, but #60 is still open somewhere: pending.
    const d59 = s.perDay.find((r) => r.puzzle === 59);
    assert.deepEqual([d59.newPlayers, d59.dayTwo.returned, d59.dayTwo.rate, d59.dayTwo.pending], [1, 1, null, true]);
    assert.equal(s.perDay.find((r) => r.puzzle === 55).outage, 'kill_switch');
  });

  test('window totals: players, surfaces, returns anchored on the return puzzle', () => {
    const t = s.totals;
    assert.equal(t.distinctPlayers, 6);
    assert.equal(t.players, 11); // attempts on #47-#61
    assert.deepEqual([t.bySurface.ios, t.bySurface.mac, t.bySurface.app.players, t.bySurface.web.players], [5, 2, 7, 4]);
    assert.equal(t.bySurface.web.completed, 2);
    assert.equal(t.bySurface.web.averageScore, 86); // (72 + 100) / 2
    // Day 2: only cohort #50 has its return puzzle in #47-#59.
    assert.deepEqual([t.dayTwo.cohort, t.dayTwo.returned], [3, 2]);
    // Day 7: cohort #40 (returned on #47) and cohort #50.
    assert.deepEqual([t.daySeven.cohort, t.daySeven.returned], [4, 2]);
    close(t.daySeven.rate, 0.5, 'day 7 total');
    assert.deepEqual([t.dayTwoBySurface.app.cohort, t.dayTwoBySurface.app.returned, t.dayTwoBySurface.web.cohort, t.dayTwoBySurface.web.returned], [2, 1, 1, 1]);
    assert.equal(t.outageDays, 1);
    assert.deepEqual(s.outages.map((o) => o.puzzle), [55]);
  });

  test('tomorrow\'s early plays get their own row, not a day\'s', () => {
    assert.equal(s.earlyPuzzle.puzzle, 61);
    assert.equal(s.earlyPuzzle.players, 1);
    assert.deepEqual(s.earlyPuzzle.bySurface, { ios: 1, mac: 0, web: 0 });
  });

  test('anonymous tallies by day and surface, the window only', () => {
    const mar1 = s.perDay.find((d) => d.day === '2026-03-01');
    assert.deepEqual(mar1.tallies, { viewed: { app: 2, web: 0 }, shared: { app: 0, web: 1 }, notification_opted_in: { app: 0, web: 0 } });
    assert.deepEqual(s.totals.tallies, { viewed: { app: 2, web: 0 }, shared: { app: 0, web: 1 }, notification_opted_in: { app: 1, web: 0 } });
  });

  test('debate DAU, debate-only DAU and spend (refused calls and network rows excluded)', () => {
    const mar1 = s.perDay.find((d) => d.day === '2026-03-01');
    assert.equal(mar1.debateActive, 3); // A, E, F
    assert.equal(mar1.debateOnly, 1);   // E: A chatted, F had a lesson
    // The web split: E is the only website ('debate_web') player.
    assert.equal(mar1.debateActiveWeb, 1);
    assert.equal(mar1.debateOnlyWeb, 1);
    assert.equal(mar1.modelCalls, 3);
    close(mar1.spendUsd, 0.04, 'spend');
    close(mar1.webSpendUsd, 0.02, 'web spend');
    close(s.totals.spendUsd, 0.04, 'window spend');
    assert.equal(s.perDay[0].debateActive, 0);
    assert.deepEqual([s.perDay[0].debateActiveWeb, s.perDay[0].debateOnlyWeb], [0, 0]);
  });

  test('counts only: no session id, side, topic or text anywhere in the answer', () => {
    const text = JSON.stringify(s);
    for (const k of Object.keys(S)) assert.ok(!text.includes(S[k]), `session ${k} leaked`);
    assert.ok(!/"side"|topicId|argument|rebuttal|"t5\d"/.test(text));
  });

  test('a returns rate becomes final the moment UTC−12 passes the return puzzle', () => {
    // 11:00 UTC: UTC−12 is still on Feb 28 (#59), so #59 is open there.
    assert.equal(admin.windowFor({ days: 7, now: Date.UTC(2026, 2, 1, 11), env: ENV }).closedThroughN, 58);
    assert.equal(admin.windowFor({ days: 7, now: Date.UTC(2026, 2, 1, 12), env: ENV }).closedThroughN, 59);
  });

  test('before launch: no puzzles, every day row has puzzle null', async () => {
    const pre = await admin.getStats({ db, days: 3, now: NOW, env: { DAILY_DEBATE_LAUNCH_DAY: '2026-06-01' } });
    assert.equal(pre.notStarted, true);
    assert.equal(pre.todayPuzzle, null);
    assert.deepEqual(pre.perDay.map((d) => d.puzzle), [null, null, null]);
    assert.equal(pre.totals.players, 0);
    assert.equal(pre.earlyPuzzle, null);
  });

  test('flag helpers: the web needs the master; webSwitchOn reads the web switch alone', () => {
    const routes = require('../lib/dailyDebateRoutes');
    const on = { DAILY_DEBATE_ENABLED: '0', DAILY_DEBATE_WEB_ENABLED: '1' };
    assert.deepEqual([routes.debateEnabled(on), routes.webEnabled(on), routes.webSwitchOn(on)], [false, false, true]);
    const both = { DAILY_DEBATE_ENABLED: '1', DAILY_DEBATE_WEB_ENABLED: 'true' };
    assert.deepEqual([routes.webEnabled(both), routes.webSwitchOn(both)], [true, true]);
    assert.equal(routes.webSwitchOn({}), false);
  });

  test('days clamps to 1-90, default 14', () => {
    assert.deepEqual([admin.clampDays(undefined), admin.clampDays('abc'), admin.clampDays(0), admin.clampDays(500), admin.clampDays('30')], [14, 14, 14, 90, 30]);
  });
});

describe('GET /api/admin/daily-debate/stats', () => {
  const ADMIN_PASSWORD = 'test-admin-' + crypto.randomBytes(4).toString('hex');
  const serverDb = path.join(os.tmpdir(), `merc-dd-admin-route-${tag}.db`);
  let base;
  before(async () => {
    const { proc, ready } = spawnServer({
      SQLITE_PATH: serverDb,
      ADMIN_PASSWORD,
      IP_DAILY_NEW_SESSIONS: '1000',
      SESSION_PER_MIN: '1000',
      DAILY_DEBATE_ENABLED: '1',
      DAILY_DEBATE_WEB_ENABLED: '',
      DAILY_DEBATE_LAUNCH_DAY: '2026-01-01',
      SCHEDULER_ENABLED: '0',
    });
    procs.push(proc);
    ({ base } = await ready);
  });
  after(() => { for (const s of ['', '-wal', '-shm']) fs.rmSync(serverDb + s, { force: true }); });

  const get = (q = '', pw = ADMIN_PASSWORD) => fetch(`${base}/api/admin/daily-debate/stats${q}`, { headers: pw ? { 'x-admin-password': pw } : {} });

  test('password-protected like every admin route', async () => {
    assert.equal((await get('', null)).status, 401);
    assert.equal((await get('', 'wrong-' + ADMIN_PASSWORD)).status, 401);
  });

  test('a game played through the API is counted; flags and clamping are reported', async () => {
    const sessionId = sid('route');
    const headers = { 'Content-Type': 'application/json', 'X-Time-Zone': 'UTC' };
    const today = await (await fetch(`${base}/api/daily-debate/today`, { headers: { ...headers, 'X-Session-Id': sessionId } })).json();
    const n = today.puzzle.number;
    const post = (route, body) => fetch(`${base}/api/daily-debate/${route}`, { method: 'POST', headers, body: JSON.stringify(body) });
    assert.equal((await post('start', { sessionId, puzzleNumber: n, side: 'for', client: 'mac' })).status, 200);
    for (let round = 1; round <= 5; round++) {
      const r = await post('round', { sessionId, puzzleNumber: n, round, argument: 'Homework should be optional because students who need practice will still choose it.', client: 'mac' });
      assert.equal(r.status, 200, `round ${round}`);
    }
    assert.equal((await post('tally', { event: 'shared', client: 'mac' })).status, 200);

    const res = await get('?days=2');
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('cache-control'), 'no-store');
    const s = await res.json();
    assert.equal(s.ok, true);
    assert.deepEqual([s.enabled, s.webEnabled, s.webSwitch, s.days], [true, false, false, 2]);
    assert.equal(s.totals.players, 1);
    assert.equal(s.totals.completed, 1);
    assert.equal(s.totals.bySurface.mac, 1);
    assert.equal(s.totals.rounds, 5);
    assert.equal(s.totals.tallies.shared.app, 1);
    const day = s.perDay.find((d) => d.puzzle === n) || s.earlyPuzzle;
    assert.ok(day && day.players === 1, 'the puzzle row counts the player');
    assert.ok(!JSON.stringify(s).includes(sessionId), 'no session id in the answer');

    assert.equal((await (await get('?days=500')).json()).days, 90);
    assert.equal((await (await get('?days=nope')).json()).days, 14);
  });
});
