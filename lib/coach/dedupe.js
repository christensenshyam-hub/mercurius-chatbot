'use strict';

/**
 * In-memory submission dedupe (docs/spec-r2/DESIGN.md §4): a card reply's
 * `submissionId` is accepted once; a repeat (double tap, network retry of a
 * request the server already took) is refused as `duplicate_submission`
 * without touching the coaching state. Also counts "Retry question" uses per
 * message. One replica (railway.toml), so a process-local LRU is enough.
 * "Retry question" tokens live only as long as TTL_MS (server.js
 * COACH_RETRY_MAX_AGE_SEC), so their per-answer cap holds for the token's
 * whole life.
 *
 * What became of a card (ids `turn:`, `help:` and `tap:`) is kept as long as
 * its token is valid, 7 days, in a store of its own: a card can't be answered
 * again from an old token to get a second first try or another free call for a
 * smaller question. A restart forgets it, and so does a full store. knows()
 * says whether a card's history can be trusted: when not, it is still answered,
 * but never as a first try, and at most one more smaller question is written.
 *
 * `remember` / `recall` hold a help text the app may not have received
 * (POST /api/coach/help), so its Retry costs no second turn, and a tap whose
 * connection dropped (server.js answerCardTap).
 *
 * A finished card reply (id `done:`) is kept for TTL_MS in a third, smaller
 * store, so the same submission sent again gets it back (server.js keepReply).
 *
 * Bounded: a time to live per entry, at most `max` in each store (oldest
 * evicted first). forgetSession(sessionTag) drops a session's entries
 * (DELETE /api/session).
 */

const { BOOT_ID, MAX_AGE_SEC } = require('./token');

const TTL_MS = 10 * 60 * 1000;
const CARD_TTL_MS = MAX_AGE_SEC * 1000;
const MAX_ENTRIES = 5000;
const MAX_CARD_ENTRIES = 20_000;
const MAX_RESULTS = 1000; // a few KB each

// key → { at, sid, count, value? }
const requests = { entries: new Map(), ttl: TTL_MS, max: MAX_ENTRIES };
const cards = { entries: new Map(), ttl: CARD_TTL_MS, max: MAX_CARD_ENTRIES };
const results = { entries: new Map(), ttl: TTL_MS, max: MAX_RESULTS };
const storeOf = (id) => (/^(?:turn|help|tap):/.test(id) ? cards : id.startsWith('done:') ? results : requests);
let forgottenAt = 0; // when the newest card entry dropped for room was made

function sweep(store, now) {
  for (const [k, e] of store.entries) {
    const old = now - e.at > store.ttl;
    if (!old && store.entries.size <= store.max) break;
    if (!old && store === cards) forgottenAt = Math.max(forgottenAt, e.at);
    store.entries.delete(k);
  }
}

function live(sid, id, now) {
  const store = storeOf(id);
  const e = store.entries.get(`${sid}:${id}`);
  return e && now - e.at <= store.ttl ? e : null;
}
function put(sid, id, entry, now) {
  const store = storeOf(id);
  const k = `${sid}:${id}`;
  store.entries.delete(k);
  store.entries.set(k, { sid, ...entry });
  sweep(store, now);
}

/** True the first time (sid, id) is seen within its time to live; false for a repeat. */
function firstSeen(sid, id, now = Date.now()) {
  if (live(sid, id, now)) return false;
  put(sid, id, { at: now, count: 1 }, now);
  return true;
}

/** Increments and returns the count for (sid, id) within its time to live. */
function bump(sid, id, now = Date.now()) {
  const e = live(sid, id, now);
  const count = e ? e.count + 1 : 1;
  put(sid, id, { at: e ? e.at : now, count }, now);
  return count;
}

/** The current count for (sid, id), without changing it. */
function count(sid, id, now = Date.now()) {
  const e = live(sid, id, now);
  return e ? e.count : 0;
}

/** Drops one (sid, id): a submission refused before it reached the model. */
function forget(sid, id) {
  storeOf(id).entries.delete(`${sid}:${id}`);
}

/** Keeps a value for the same request sent again. */
function remember(sid, id, value, now = Date.now()) {
  put(sid, id, { at: now, count: 1, value }, now);
}

function recall(sid, id, now = Date.now()) {
  const e = live(sid, id, now);
  return e ? e.value : undefined;
}

/** Would this process remember it if the card of this token payload had been answered or helped? */
const knows = (payload) => payload.bt === BOOT_ID && payload.iat * 1000 > forgottenAt;

function forgetSession(sid) {
  for (const { entries } of [requests, cards, results]) for (const [k, e] of entries) if (e.sid === sid) entries.delete(k);
}

function size() { return requests.entries.size + cards.entries.size + results.entries.size; }
function _resetForTest() { requests.entries.clear(); cards.entries.clear(); results.entries.clear(); forgottenAt = 0; }

module.exports = Object.freeze({
  firstSeen, bump, count, forget, remember, recall, knows, forgetSession, size, TTL_MS, CARD_TTL_MS, MAX_ENTRIES, MAX_CARD_ENTRIES, MAX_RESULTS, _resetForTest,
});
