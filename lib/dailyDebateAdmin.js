'use strict';

// Daily Debate admin numbers (plan §10, decision 16; PR F).
//
//   GET /api/admin/daily-debate/stats?days=N   (server.js, admin password)
//
// getStats({ db, days, now, env, flags }) reads db.ddAdminRaw (counts and
// sums only) and buildStats turns them into the founder's view: players per
// puzzle, the app / web split, completion, average score, tile mix, fallback
// rate, how far players get, day-2 and day-7 return of each puzzle's new
// players, the anonymous viewed / shared / opted-in totals, debate DAU and
// debate-only DAU, debate spend and outage (resting) days.
//
// Definitions
//   day       a product day (STREAK_TZ, New York), like every other admin
//             number. Its puzzle is the one live on that date
//             (puzzleNumberForDay). Puzzle numbers are per player zone, so a
//             puzzle's plays straddle two New York days; puzzle-keyed
//             figures (players, tiles, score, returns) follow the puzzle,
//             day-keyed ones (DAU, spend, tallies) follow the New York day.
//   players   attempts on the puzzle (one per session per puzzle, so the
//             same as sessions). A session is one device's anonymous id, so
//             an iPhone + a Mac are two players (plan §2).
//   completion  status 'complete' ÷ attempts.
//   averageScore  mean server score of completed attempts (null with none).
//   tiles     every round played (completed or not); a fallback round is a
//             yellow and also counts in fallbackRate = fallback rounds ÷
//             rounds played.
//   reached   attempts with at least k rounds played, k = 1..5.
//   returns   cohort = sessions whose FIRST attempt is puzzle N. day 2 =
//             share with an attempt on N + 1; day 7 = on N + 7 (plan §10;
//             the existing admin's "dN = cohort day + N"). A cohort's return
//             is final only once its return puzzle can no longer be started
//             anywhere (the westernmost zone, UTC−12, has moved past it);
//             until then its rate is null and `pending` is true. The window
//             totals use the cohorts whose return puzzle falls in the window
//             (as getAdminStats anchors retention on the return day), so
//             day 7 is filled even for a 7-day window.
//   debateActive  sessions with a debate model call that day (they count
//             in DAU, decision 16); debateOnly = those whose ONLY activity
//             that day was debate calls (no lesson, chat or helper turn).
//             debateActiveWeb / debateOnlyWeb = the ones among them with a
//             website call (kind 'debate_web'); the app's share is the rest.
//             Website players count in DAU and D1/D7 like app players
//             (an open founder question, API.md §13).
//             Decision 16's "debate only" bucket in #112's D1-by-day-0
//             split is DEFERRED until #112 merges; until then debateOnly is
//             the stand-in for how much of DAU the game adds.
//   tallies   the anonymous totals (no session id): viewed, shared,
//             notification_opted_in, by surface 'app' | 'web'.
//   surface   ios | mac | web (an attempt's starting surface); app = ios +
//             mac.

const productDay = require('./productDay');
const dailyDebate = require('./dailyDebate');

const DEFAULT_DAYS = 14;
const MAX_DAYS = 90;
const SURFACES = Object.freeze(['ios', 'mac', 'web']);
const TALLY_EVENTS = Object.freeze(['viewed', 'shared', 'notification_opted_in']);
// The last zone to reach a date: a puzzle is closed to new starts once this
// zone's puzzle is past it.
const LATEST_ZONE = 'Etc/GMT+12';
const DAY_MS = 86_400_000;

function clampDays(days) {
  const n = Math.round(Number(days));
  if (!Number.isFinite(n) || n < 1) return DEFAULT_DAYS;
  return Math.min(n, MAX_DAYS);
}

const rate = (part, whole) => (whole > 0 ? part / whole : null);

// The date a puzzle is live (its local date), from the launch day.
function dayForPuzzle(n, env = process.env) {
  const [y, m, d] = dailyDebate.launchDay(env).split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d) + (n - 1) * DAY_MS).toISOString().slice(0, 10);
}

// The window: `days` product days ending today (New York), their puzzles,
// tomorrow's puzzle (already live in far-east zones), and the highest
// puzzle no zone can still start (returns on it are final).
function windowFor({ days, now = Date.now(), env = process.env } = {}) {
  const windowDays = clampDays(days);
  const dayList = productDay.daysEndingAt(now, windowDays);
  const todayN = dailyDebate.puzzleNumberForDay(dayList[dayList.length - 1].key, env);
  const fromN = dailyDebate.puzzleNumberForDay(dayList[0].key, env);
  const closedThroughN = dailyDebate.puzzleToday(LATEST_ZONE, now, env).number - 1;
  return {
    days: windowDays,
    dayList,
    fromN,
    todayN,
    toN: todayN + 1,
    // Cohorts whose day-7 return puzzle can fall in the window start 7
    // puzzles earlier.
    cohortFromN: fromN - 7,
    closedThroughN,
  };
}

function emptySurfaceTotals() {
  return { started: 0, completed: 0, closed: 0, scoreSum: 0, rounds: 0, green: 0, yellow: 0, gray: 0, fallbackRounds: 0, reached: [0, 0, 0, 0, 0] };
}
function addInto(t, r) {
  for (const k of ['started', 'completed', 'closed', 'scoreSum', 'rounds', 'green', 'yellow', 'gray', 'fallbackRounds']) t[k] += r[k] || 0;
  for (let i = 0; i < 5; i++) t.reached[i] += (r.reached && r.reached[i]) || 0;
  return t;
}
// Counts → the shape the page shows.
function summarize(t) {
  const tilesPlayed = t.green + t.yellow + t.gray;
  return {
    players: t.started,
    completed: t.completed,
    closedUnfinished: t.closed,
    completionRate: rate(t.completed, t.started),
    averageScore: t.completed > 0 ? Math.round((t.scoreSum / t.completed) * 10) / 10 : null,
    rounds: t.rounds,
    tiles: { green: t.green, yellow: t.yellow, gray: t.gray },
    tileMix: {
      green: rate(t.green, tilesPlayed),
      yellow: rate(t.yellow, tilesPlayed),
      gray: rate(t.gray, tilesPlayed),
    },
    fallbackRounds: t.fallbackRounds,
    fallbackRate: rate(t.fallbackRounds, t.rounds),
    reached: t.reached.slice(),
  };
}

function returnShape(cohort, returned, final) {
  return { cohort, returned, rate: final ? rate(returned, cohort) : null, pending: !final && cohort > 0 };
}

// raw: db.ddAdminRaw's result. win: windowFor's. flags: { enabled, webEnabled }.
function buildStats(raw, win, { flags = {}, env = process.env } = {}) {
  const puzzles = Array.isArray(raw && raw.puzzles) ? raw.puzzles : [];
  const cohorts = Array.isArray(raw && raw.cohorts) ? raw.cohorts : [];
  const activity = Array.isArray(raw && raw.activity) ? raw.activity : [];
  const tallies = Array.isArray(raw && raw.tallies) ? raw.tallies : [];
  const outages = Array.isArray(raw && raw.outages) ? raw.outages : [];

  // Per puzzle: totals and per surface.
  const byPuzzle = new Map();
  const puzzleSlot = (n) => {
    if (!byPuzzle.has(n)) byPuzzle.set(n, { all: emptySurfaceTotals(), ios: emptySurfaceTotals(), mac: emptySurfaceTotals(), web: emptySurfaceTotals() });
    return byPuzzle.get(n);
  };
  const windowAll = emptySurfaceTotals();
  const windowBy = { ios: emptySurfaceTotals(), mac: emptySurfaceTotals(), web: emptySurfaceTotals() };
  for (const r of puzzles) {
    const surface = SURFACES.includes(r.client) ? r.client : 'ios';
    const s = puzzleSlot(r.n);
    addInto(s.all, r);
    addInto(s[surface], r);
    addInto(windowAll, r);
    addInto(windowBy[surface], r);
  }

  // Cohorts by first puzzle: totals and per surface.
  const byCohort = new Map();
  for (const c of cohorts) {
    if (!byCohort.has(c.n)) byCohort.set(c.n, { cohort: 0, back2: 0, back7: 0, app: { cohort: 0, back2: 0, back7: 0 }, web: { cohort: 0, back2: 0, back7: 0 } });
    const s = byCohort.get(c.n);
    const side = c.client === 'web' ? s.web : s.app;
    for (const k of ['cohort', 'back2', 'back7']) { s[k] += c[k] || 0; side[k] += c[k] || 0; }
  }
  // Window totals: cohorts whose return puzzle (N + 1, N + 7) is in the
  // window and already closed.
  const windowReturns = (offset, key, pick) => {
    let cohort = 0;
    let returned = 0;
    for (const [n, s] of byCohort) {
      const back = n + offset;
      if (back < win.fromN || back > win.closedThroughN) continue;
      const src = pick(s);
      cohort += src.cohort;
      returned += src[key];
    }
    return { cohort, returned, rate: rate(returned, cohort) };
  };

  // Tallies by day → event → surface.
  const tallyByDay = new Map();
  const tallyTotals = Object.fromEntries(TALLY_EVENTS.map((e) => [e, { app: 0, web: 0 }]));
  for (const t of tallies) {
    if (!TALLY_EVENTS.includes(t.event)) continue;
    const surface = t.client === 'web' ? 'web' : 'app';
    if (!tallyByDay.has(t.day)) tallyByDay.set(t.day, Object.fromEntries(TALLY_EVENTS.map((e) => [e, { app: 0, web: 0 }])));
    tallyByDay.get(t.day)[t.event][surface] += t.count || 0;
    tallyTotals[t.event][surface] += t.count || 0;
  }
  const emptyTallies = () => Object.fromEntries(TALLY_EVENTS.map((e) => [e, { app: 0, web: 0 }]));

  const activityByIdx = new Map(activity.map((a) => [a.idx, a]));
  const outageByN = new Map(outages.map((o) => [o.n, o.reason]));

  const puzzleRow = (n) => {
    const s = byPuzzle.get(n);
    const all = summarize(s ? s.all : emptySurfaceTotals());
    const c = byCohort.get(n) || { cohort: 0, back2: 0, back7: 0 };
    return {
      puzzle: n,
      puzzleDay: dayForPuzzle(n, env),
      ...all,
      bySurface: Object.fromEntries(SURFACES.map((k) => [k, s ? s[k].started : 0])),
      newPlayers: c.cohort,
      dayTwo: returnShape(c.cohort, c.back2, n + 1 <= win.closedThroughN),
      daySeven: returnShape(c.cohort, c.back7, n + 7 <= win.closedThroughN),
      outage: outageByN.get(n) || null,
    };
  };

  const perDay = win.dayList.map((d, idx) => {
    const n = dailyDebate.puzzleNumberForDay(d.key, env);
    const a = activityByIdx.get(idx) || { debateActive: 0, debateOnly: 0, debateActiveWeb: 0, debateOnlyWeb: 0, usd: 0, webUsd: 0, calls: 0 };
    return {
      day: d.key,
      ...(n >= 1 ? puzzleRow(n) : { puzzle: null }),
      debateActive: a.debateActive,
      debateOnly: a.debateOnly,
      debateActiveWeb: a.debateActiveWeb || 0,
      debateOnlyWeb: a.debateOnlyWeb || 0,
      modelCalls: a.calls,
      spendUsd: a.usd,
      webSpendUsd: a.webUsd,
      tallies: tallyByDay.get(d.key) || emptyTallies(),
    };
  });
  // Tomorrow's puzzle: only when far-east zones already played it.
  const early = byPuzzle.get(win.toN);
  const earlyPuzzle = early && early.all.started > 0 && win.toN >= 1 ? puzzleRow(win.toN) : null;

  const appTotals = addInto(addInto(emptySurfaceTotals(), windowBy.ios), windowBy.mac);
  const spend = activity.reduce((acc, a) => ({ usd: acc.usd + (a.usd || 0), webUsd: acc.webUsd + (a.webUsd || 0), calls: acc.calls + (a.calls || 0) }), { usd: 0, webUsd: 0, calls: 0 });

  return {
    enabled: Boolean(flags.enabled),
    webEnabled: Boolean(flags.webEnabled),
    // The raw DAILY_DEBATE_WEB_ENABLED switch: webEnabled is it AND the
    // master DAILY_DEBATE_ENABLED, so "set, waiting on the master" shows.
    webSwitch: Boolean(flags.webSwitch),
    launchDay: dailyDebate.launchDay(env),
    notStarted: win.todayN < 1,
    todayPuzzle: win.todayN >= 1 ? win.todayN : null,
    days: win.days,
    window: { fromDay: win.dayList[0].key, toDay: win.dayList[win.dayList.length - 1].key, fromPuzzle: Math.max(1, win.fromN), toPuzzle: win.toN, returnsFinalThrough: win.closedThroughN },
    timeZone: productDay.timeZone(),
    totals: {
      distinctPlayers: (raw && raw.players) || 0,
      ...summarize(windowAll),
      bySurface: {
        app: summarize(appTotals),
        web: summarize(windowBy.web),
        ios: windowBy.ios.started,
        mac: windowBy.mac.started,
      },
      dayTwo: windowReturns(1, 'back2', (s) => s),
      daySeven: windowReturns(7, 'back7', (s) => s),
      dayTwoBySurface: { app: windowReturns(1, 'back2', (s) => s.app), web: windowReturns(1, 'back2', (s) => s.web) },
      daySevenBySurface: { app: windowReturns(7, 'back7', (s) => s.app), web: windowReturns(7, 'back7', (s) => s.web) },
      tallies: tallyTotals,
      spendUsd: spend.usd,
      webSpendUsd: spend.webUsd,
      modelCalls: spend.calls,
      outageDays: outages.length,
    },
    perDay,
    earlyPuzzle,
    outages: outages.map((o) => ({ puzzle: o.n, reason: o.reason, firstSeenAt: o.firstSeenAt })),
  };
}

async function getStats({ db, days, now = Date.now(), env = process.env, flags = {} } = {}) {
  const win = windowFor({ days, now, env });
  const raw = await db.ddAdminRaw({
    fromN: win.fromN,
    toN: win.toN,
    cohortFromN: win.cohortFromN,
    days: win.dayList,
    fromDay: win.dayList[0].key,
    toDay: win.dayList[win.dayList.length - 1].key,
  });
  return buildStats(raw, win, { flags, env });
}

module.exports = { getStats, buildStats, windowFor, clampDays, dayForPuzzle, DEFAULT_DAYS, MAX_DAYS, LATEST_ZONE };
