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
 */

const TTL_MS = 24 * 3600 * 1000;
const MAX_ENTRIES = 20000;

const entries = new Map(); // key → { at, sid, value }

function sweep(now) {
  for (const [k, e] of entries) {
    if (now - e.at <= TTL_MS && entries.size <= MAX_ENTRIES) break;
    entries.delete(k);
  }
}

function get(sid, key, now = Date.now()) {
  const e = entries.get(`${sid}:${key}`);
  return e && now - e.at <= TTL_MS ? e.value : undefined;
}

function set(sid, key, value, now = Date.now()) {
  sweep(now);
  const k = `${sid}:${key}`;
  entries.delete(k);
  entries.set(k, { at: now, sid, value });
}

const result = (sid, submissionId) => get(sid, `sub:${submissionId}`);
const rememberResult = (sid, submissionId, value) => set(sid, `sub:${submissionId}`, value);
const graded = (sid, itemId) => get(sid, `graded:${itemId}`);
const markGraded = (sid, itemId, correct) => { if (!graded(sid, itemId)) set(sid, `graded:${itemId}`, { correct: Boolean(correct) }); };
const assisted = (sid, itemId) => get(sid, `assisted:${itemId}`) === true;
const markAssisted = (sid, itemId) => set(sid, `assisted:${itemId}`, true);

function bump(sid, key) {
  const n = (get(sid, `n:${key}`) || 0) + 1;
  set(sid, `n:${key}`, n);
  return n;
}
const count = (sid, key) => get(sid, `n:${key}`) || 0;
const unbump = (sid, key) => { const n = count(sid, key); if (n > 0) set(sid, `n:${key}`, n - 1); };

const del = (sid, key) => { entries.delete(`${sid}:${key}`); };

function forgetSession(sid) {
  for (const [k, e] of entries) if (e.sid === sid) entries.delete(k);
}

const size = () => entries.size;
function _resetForTest() { entries.clear(); }

module.exports = Object.freeze({
  get, set, del, result, rememberResult, graded, markGraded, assisted, markAssisted, bump, count, unbump,
  forgetSession, size, TTL_MS, MAX_ENTRIES, _resetForTest,
});
