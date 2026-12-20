'use strict';

/**
 * Spec R2 Pass 2: the practice routes' short memory (docs/spec-r2/DESIGN.md §6).
 * Practice items are stateless sealed tokens; this process-local memory only
 * makes repeats harmless and keeps the first graded submission first:
 *
 *   result(sid, submissionId)   the result already sent for a submission
 *                               (a double tap or a network retry gets the
 *                               same answer, never a second attempt)
 *   graded(sid, itemId)         { correct } once an item had a graded
 *                               submission (a later one is not its first)
 *   assisted(sid, itemId)       feedback was given before any grade (that
 *                               item can no longer be an independent result)
 *   bump(sid, key)              a bounded counter (feedback openings)
 *
 * One replica (railway.toml), TTL_MS per entry, at most MAX_ENTRIES (oldest
 * first). A restart forgets it: the device's own record (first graded
 * submission per item, Pass 3) stays the source of truth for scores, and the
 * server's `firstAttempt` can only be MORE generous after a restart, never
 * count a duplicate twice on a device that dedupes by submission id.
 * forgetSession(sid) drops a session's entries (DELETE /api/session).
 *
 * Spec R2 Pass 3 (spec §6 "protect against in-flight requests restoring
 * deleted data"): forgetSession also bumps the session's generation, and
 * guard(sid) hands a request a view whose WRITES are dropped once the session
 * was forgotten after the view was taken. A grade or feedback request that
 * was already in flight when "Delete my data" ran can't put the session's
 * graded items, results or feedback turns back.
 */

const TTL_MS = 24 * 3600 * 1000;
// Final review (server-security F5, F7): what decides an item's independence
// or bounds its free follow-up calls (graded, assisted, feedback openings)
// lives as long as the item token can be used (lib/practice/grade
// ITEM_MAX_AGE_SEC), not one day. Still bounded by MAX_ENTRIES.
const LONG_TTL_MS = 30 * 24 * 3600 * 1000;
const MAX_ENTRIES = 20000;

const entries = new Map(); // key → { at, sid, value, ttl }

const alive = (e, now) => now - e.at <= (e.ttl || TTL_MS);

function sweep(now) {
  for (const [k, e] of entries) {
    if (alive(e, now) && entries.size <= MAX_ENTRIES) break;
    entries.delete(k);
  }
}

function get(sid, key, now = Date.now()) {
  const e = entries.get(`${sid}:${key}`);
  return e && alive(e, now) ? e.value : undefined;
}

function set(sid, key, value, now = Date.now(), ttl = TTL_MS) {
  sweep(now);
  const k = `${sid}:${key}`;
  entries.delete(k);
  entries.set(k, { at: now, sid, value, ttl });
}

const result = (sid, submissionId) => get(sid, `sub:${submissionId}`);
const rememberResult = (sid, submissionId, value) => set(sid, `sub:${submissionId}`, value);
const graded = (sid, itemId, now = Date.now()) => get(sid, `graded:${itemId}`, now);
const markGraded = (sid, itemId, correct, now = Date.now()) => {
  if (!graded(sid, itemId, now)) set(sid, `graded:${itemId}`, { correct: Boolean(correct) }, now, LONG_TTL_MS);
};
const assisted = (sid, itemId, now = Date.now()) => get(sid, `assisted:${itemId}`, now) === true;
const markAssisted = (sid, itemId, now = Date.now()) => set(sid, `assisted:${itemId}`, true, now, LONG_TTL_MS);

function bump(sid, key, ttl = TTL_MS, now = Date.now()) {
  const n = (get(sid, `n:${key}`, now) || 0) + 1;
  set(sid, `n:${key}`, n, now, ttl);
  return n;
}
const count = (sid, key, now = Date.now()) => get(sid, `n:${key}`, now) || 0;
const unbump = (sid, key) => {
  const k = `${sid}:n:${key}`;
  const e = entries.get(k);
  const n = count(sid, key);
  if (n > 0) set(sid, `n:${key}`, n - 1, Date.now(), (e && e.ttl) || TTL_MS);
};

const del = (sid, key) => { entries.delete(`${sid}:${key}`); };

// sid → how many times it was forgotten. Bounded; a generation that falls out
// reads as 0, which can only make an older view look stale (writes dropped),
// never make a view taken before a forget look current again unless 20,000
// other sessions were deleted while one request was in flight.
const generations = new Map();
const MAX_GENERATIONS = 20000;
const generation = (sid) => generations.get(sid) || 0;

function forgetSession(sid) {
  for (const [k, e] of entries) if (e.sid === sid) entries.delete(k);
  const next = generation(sid) + 1;
  generations.delete(sid);
  generations.set(sid, next);
  while (generations.size > MAX_GENERATIONS) generations.delete(generations.keys().next().value);
}

/**
 * The memory as one request sees it: the same functions (same arguments),
 * but writes are dropped once `sid` was forgotten after this call.
 */
function guard(sid) {
  const gen = generation(sid);
  const live = () => generation(sid) === gen;
  const write = (fn) => (...args) => (live() ? fn(...args) : undefined);
  return Object.freeze({
    live,
    get, result, graded, assisted, count,
    set: write(set),
    del: write(del),
    rememberResult: write(rememberResult),
    markGraded: write(markGraded),
    markAssisted: write(markAssisted),
    bump: (sid, key, ttl) => (live() ? bump(sid, key, ttl) : count(sid, key) + 1),
    unbump: write(unbump),
  });
}

const size = () => entries.size;
function _resetForTest() { entries.clear(); generations.clear(); }

module.exports = Object.freeze({
  get, set, del, result, rememberResult, graded, markGraded, assisted, markAssisted, bump, count, unbump,
  forgetSession, guard, generation, size, TTL_MS, LONG_TTL_MS, MAX_ENTRIES, _resetForTest,
});
