'use strict';

/**
 * In-memory submission dedupe (docs/spec-r2/DESIGN.md §4): a card reply's
 * `submissionId` is accepted once; a repeat (double tap, network retry of a
 * request the server already took) is refused as `duplicate_submission`
 * without touching the coaching state. Also counts "Retry question" uses per
 * message. One replica (railway.toml), so a process-local LRU is enough.
 * A restart, or the 10-minute TTL, forgets it: a card token for an earlier
 * turn (valid 7 days) is then accepted again, so a card can be forked back
 * to an older state (final review F8, deferred: each such reply is still a
 * counted chat turn). "Retry question" tokens live only as long as this TTL
 * (server.js COACH_RETRY_MAX_AGE_SEC), so their per-answer cap holds for the
 * token's whole life.
 *
 * Bounded: TTL_MS per entry, at most MAX_ENTRIES (oldest evicted first).
 * forgetSession(sessionTag) drops a session's entries (DELETE /api/session).
 */

const TTL_MS = 10 * 60 * 1000;
const MAX_ENTRIES = 5000;

const entries = new Map(); // key → { at, sid, count }

function sweep(now) {
  for (const [k, e] of entries) {
    if (now - e.at <= TTL_MS && entries.size <= MAX_ENTRIES) break;
    entries.delete(k);
  }
}

/** True the first time (sid, id) is seen within the TTL; false for a repeat. */
function firstSeen(sid, id, now = Date.now()) {
  sweep(now);
  const k = `${sid}:${id}`;
  const e = entries.get(k);
  if (e && now - e.at <= TTL_MS) return false;
  entries.delete(k);
  entries.set(k, { at: now, sid, count: 1 });
  return true;
}

/** Increments and returns the count for (sid, id) within the TTL. */
function bump(sid, id, now = Date.now()) {
  sweep(now);
  const k = `${sid}:${id}`;
  const e = entries.get(k);
  const count = e && now - e.at <= TTL_MS ? e.count + 1 : 1;
  entries.delete(k);
  entries.set(k, { at: e && count > 1 ? e.at : now, sid, count });
  return count;
}

/** The current count for (sid, id) within the TTL, without changing it. */
function count(sid, id, now = Date.now()) {
  const e = entries.get(`${sid}:${id}`);
  return e && now - e.at <= TTL_MS ? e.count : 0;
}

/** Drops one (sid, id): a submission refused before it reached the model. */
function forget(sid, id) {
  entries.delete(`${sid}:${id}`);
}

function forgetSession(sid) {
  for (const [k, e] of entries) if (e.sid === sid) entries.delete(k);
}

function size() { return entries.size; }
function _resetForTest() { entries.clear(); }

module.exports = Object.freeze({ firstSeen, bump, count, forget, forgetSession, size, TTL_MS, MAX_ENTRIES, _resetForTest });
