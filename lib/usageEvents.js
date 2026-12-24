'use strict';

/**
 * lib/usageEvents.js: POST /api/events and what it keeps
 * (docs/r2-fixes/EVENTS.md). Pure parsing, then one database write.
 *
 * What is stored is a number per day, event and detail ("2026-12-22,
 * question_sent, input=typed mode=ask: 41"). No row belongs to a student, so
 * there is no id, hash, address or time to store, and the route never reads
 * the session header.
 *
 *   usageEventsOn(env)        USAGE_EVENTS_ENABLED=1. Off by default: nothing
 *                             is kept until an adult has approved the privacy
 *                             wording and set it.
 *   countEvents(body)         → [{ event, detail, n }] (unknown events, fields
 *                             and values are left out), or null: not this shape.
 *   usageEventsRouter(deps)   the route. deps = { store(day, counts), limiter,
 *                             express, now, env, logger }
 *   cohortTable(rows)         → the weekly table (scripts/cohorts.mjs).
 */

const MAX_EVENTS = 50;
const MAX_BODY_BYTES = 8 * 1024;

// Weeks since the week of first_open, as the app counts them.
const LAST_WEEK = 12;
const SINCE = Object.freeze([...Array.from({ length: LAST_WEEK + 1 }, (_, i) => String(i)), 'over_12', 'before_events']);

// tests/usageEvents.test.js checks this against the block in EVENTS.md.
const VOCABULARY = Object.freeze({
  first_open: {},
  active_week: { since: SINCE },
  onboarding_step: { step: ['agreed', 'finished'] },
  question_sent: { input: ['typed', 'photo'], mode: ['ask', 'guide', 'debate', 'discussion'] },
  answer_shown: { latency: ['under_2s', '2_5s', '5_10s', '10_20s', '20_45s', 'over_45s'] },
  card_shown: {},
  card_answered: { result: ['right', 'wrong', 'not_sure'] },
  card_failed: {},
  commit: { choice: ['shown', 'have_answer', 'quick_guess', 'no_idea', 'abandoned'] },
  practice_started: {},
  practice_finished: {},
  practice_failed: {},
  skill_saved: {},
  test_date_set: {},
  review_shown: {},
  review_done: {},
  reminder: { choice: ['allowed', 'declined'] },
});

function usageEventsOn(env = process.env) {
  return ['1', 'true', 'on', 'yes'].includes(String(env.USAGE_EVENTS_ENABLED || '').trim().toLowerCase());
}

const isPlain = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k);

/** 'input=typed mode=ask' for a listed event, '' when it has no fields, null when it isn't one. */
function detailOf(event) {
  if (!isPlain(event) || typeof event.e !== 'string' || !own(VOCABULARY, event.e)) return null;
  const fields = VOCABULARY[event.e];
  const names = Object.keys(fields);
  if (Object.keys(event).length !== names.length + 1) return null;
  if (!names.every((name) => own(event, name) && fields[name].includes(event[name]))) return null;
  return names.map((name) => `${name}=${event[name]}`).join(' ');
}

function countEvents(body) {
  if (!isPlain(body) || Object.keys(body).length !== 2 || body.v !== 1) return null;
  if (!Array.isArray(body.events) || !body.events.length || body.events.length > MAX_EVENTS) return null;
  const counts = new Map();
  for (const event of body.events) {
    const detail = detailOf(event);
    if (detail === null) continue;
    const key = `${event.e}|${detail}`;
    const row = counts.get(key) || { event: event.e, detail, n: 0 };
    row.n += 1;
    counts.set(key, row);
  }
  return [...counts.values()];
}

const DAY_MS = 86_400_000;
const utcDay = (ms) => new Date(ms).toISOString().slice(0, 10);

function usageEventsRouter({ store, limiter, express, now = Date.now, env = process.env, logger }) {
  const router = express.Router();
  const bad = (res) => res.status(400).json({ error: 'invalid_events', message: 'That is not a list of events.' });
  // Off: the app is told it was handled, and the body is never parsed.
  const stopWhenOff = (_req, res, next) => (usageEventsOn(env) ? next() : res.status(204).end());
  router.post('/', limiter, stopWhenOff, express.json({ limit: MAX_BODY_BYTES }), async (req, res) => {
    const counts = countEvents(req.body);
    if (!counts) return bad(res);
    try {
      if (counts.length) await store(utcDay(now()), counts);
    } catch (err) {
      logger.warn({ code: err && err.code }, 'usage events not stored');
      return res.status(503).json({ error: 'unavailable', message: 'Not stored. Try again later.' });
    }
    return res.status(204).end();
  });
  // A body that isn't JSON, or is too big. The parser's message quotes the
  // body, so it is neither logged nor sent back.
  // eslint-disable-next-line no-unused-vars
  router.use((err, _req, res, _next) => bad(res));
  return router;
}

// ─── The weekly table ───

/** The Monday (UTC) of a 'YYYY-MM-DD' day. */
function weekOf(day) {
  const ms = Date.parse(`${day}T00:00:00Z`);
  return utcDay(ms - ((new Date(ms).getUTCDay() + 6) % 7) * DAY_MS);
}

/**
 * rows: [{ day, event, detail, n }]. A cohort is the installs whose
 * first_open came in one week. The app sends active_week once a week, with
 * the weeks since then, so its arrival week minus `since` names the cohort.
 * → { cohorts: [{ week, installs (null: not on record), active: [n per week since] }],
 *     older: [{ week, over12, beforeEvents }] }
 * keptFrom ('YYYY-MM-DD'): the oldest day the purge leaves. A week that began
 * before it has lost some first opens, so its installs are null.
 */
function cohortTable(rows, { keptFrom = null } = {}) {
  const cohorts = new Map();
  const older = new Map();
  const cohort = (week) => cohorts.get(week) || cohorts.set(week, { week, installs: null, active: [] }).get(week);
  for (const row of rows) {
    const n = Number(row.n) || 0;
    const week = weekOf(row.day);
    if (row.event === 'first_open') {
      const c = cohort(week);
      c.installs = (c.installs || 0) + n;
    } else if (row.event === 'active_week') {
      const since = String(row.detail).replace(/^since=/, '');
      if (/^\d+$/.test(since)) {
        const weeks = Number(since);
        const c = cohort(utcDay(Date.parse(`${week}T00:00:00Z`) - weeks * 7 * DAY_MS));
        while (c.active.length <= weeks) c.active.push(0);
        c.active[weeks] += n;
      } else {
        const o = older.get(week) || older.set(week, { week, over12: 0, beforeEvents: 0 }).get(week);
        if (since === 'over_12') o.over12 += n; else o.beforeEvents += n;
      }
    }
  }
  if (keptFrom) for (const c of cohorts.values()) if (c.week < keptFrom) c.installs = null;
  const byWeek = (a, b) => a.week.localeCompare(b.week);
  return { cohorts: [...cohorts.values()].sort(byWeek), older: [...older.values()].sort(byWeek) };
}

module.exports = Object.freeze({
  MAX_EVENTS, MAX_BODY_BYTES, VOCABULARY, usageEventsOn, countEvents, usageEventsRouter, weekOf, cohortTable,
});
