'use strict';

/**
 * The product's calendar day (AUD-30).
 *
 * Mercurius is a US classroom app, so every "day" the server keeps runs
 * midnight to midnight in one product time zone, STREAK_TZ (default
 * America/New_York, the same default the streaks have always used). That
 * covers a streak day, a session's daily turns, a network's daily allowance
 * and the global DAILY_BUDGET_USD.
 *
 * The quotas and the budget used to roll at UTC midnight, which is 7 or 8 PM
 * in the Americas. A student who hit a limit in the afternoon was told
 * "tomorrow" and was back that evening, and one who hit it after 7 PM was
 * still locked out at the next morning's meeting.
 *
 *   timeZone()                 → the zone in use: STREAK_TZ, or the default
 *                                when it is unset or not a zone this Node
 *                                knows (warned once; never throws)
 *   dayKey(nowMs)              → 'YYYY-MM-DD' of that instant in the zone
 *   startOfDayMs(nowMs)        → the first instant of that day
 *   nextDayStartMs(nowMs)      → the first instant of the next day
 *   secondsUntilNextDay(nowMs) → whole seconds until then, rounded up, ≥ 1
 *   daysEndingAt(nowMs, count) → the `count` product days ending with the one
 *                                holding nowMs, oldest first: [{ key, start,
 *                                end }] (end = the next day's start). For
 *                                the admin stats and the daily snapshot,
 *                                which bucket rows by these edges.
 *   monthKey(nowMs), startOfMonthMs(nowMs), secondsUntilNextMonth(nowMs)
 *                              → the same for the calendar month in the zone
 *                                (MONTHLY_BUDGET_USD, lib/spendCap)
 *
 * Day edges are found by bisecting on dayKey, not by assuming 24 h days or a
 * 00:00 that exists, so a 23 h or 25 h DST day and a zone whose clocks skip
 * midnight (America/Santiago, America/Havana) are both right with no
 * time-zone library. The edges are cached per zone and day.
 */

const DEFAULT_TZ = 'America/New_York';
const HOUR_S = 3600;
// Wider than any real day (25 h) plus any offset change, so the far end of
// a search is always on another date.
const SEARCH_S = 27 * HOUR_S;

const formatters = new Map(); // zone → Intl.DateTimeFormat | null (invalid)
const edges = new Map();      // `${zone}|${day}` → { start, next }
let warnedZone = null;

function formatterFor(zone) {
  if (!formatters.has(zone)) {
    let f = null;
    try {
      f = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
    } catch {
      f = null;
    }
    formatters.set(zone, f);
  }
  return formatters.get(zone);
}

function timeZone() {
  const raw = String(process.env.STREAK_TZ || '').trim();
  if (!raw) return DEFAULT_TZ;
  if (formatterFor(raw)) return raw;
  if (warnedZone !== raw) {
    warnedZone = raw;
    try {
      require('./logger').warn({ STREAK_TZ: raw, using: DEFAULT_TZ }, 'STREAK_TZ is not a known time zone; using the default');
    } catch { /* logging must never break the day */ }
  }
  return DEFAULT_TZ;
}

function keyIn(zone, ms) {
  const parts = formatterFor(zone).formatToParts(new Date(ms));
  const get = (type) => (parts.find((p) => p.type === type) || {}).value;
  return `${get('year')}-${get('month')}-${get('day')}`;
}

// The first whole second in (lo, hi] where pred holds, given pred(lo) is
// false and pred(hi) is true. Day edges fall on whole seconds.
function firstTrue(loS, hiS, pred) {
  let lo = loS;
  let hi = hiS;
  while (hi - lo > 1) {
    const mid = Math.floor((lo + hi) / 2);
    if (pred(mid * 1000)) hi = mid;
    else lo = mid;
  }
  return hi * 1000;
}

function edgesFor(nowMs) {
  const zone = timeZone();
  const nowS = Math.floor(nowMs / 1000);
  const day = keyIn(zone, nowS * 1000);
  const cacheKey = `${zone}|${day}`;
  let e = edges.get(cacheKey);
  if (!e) {
    e = {
      start: firstTrue(nowS - SEARCH_S, nowS, (ms) => keyIn(zone, ms) === day),
      next: firstTrue(nowS, nowS + SEARCH_S, (ms) => keyIn(zone, ms) !== day),
    };
    if (edges.size > 64) edges.clear();
    edges.set(cacheKey, e);
  }
  return e;
}

function asMs(nowMs) {
  const n = Number(nowMs);
  return Number.isFinite(n) ? n : Date.now();
}

function dayKey(nowMs = Date.now()) {
  return keyIn(timeZone(), asMs(nowMs));
}

function startOfDayMs(nowMs = Date.now()) {
  return edgesFor(asMs(nowMs)).start;
}

function nextDayStartMs(nowMs = Date.now()) {
  return edgesFor(asMs(nowMs)).next;
}

function secondsUntilNextDay(nowMs = Date.now()) {
  const now = asMs(nowMs);
  return Math.max(1, Math.ceil((nextDayStartMs(now) - now) / 1000));
}

const monthKey = (nowMs = Date.now()) => dayKey(nowMs).slice(0, 7);

/** The first instant of the month holding nowMs: its days, walked back. */
function startOfMonthMs(nowMs = Date.now()) {
  let start = startOfDayMs(nowMs);
  while (!dayKey(start).endsWith('-01')) start = startOfDayMs(start - 1);
  return start;
}

function secondsUntilNextMonth(nowMs = Date.now()) {
  const now = asMs(nowMs);
  let next = nextDayStartMs(now);
  while (!dayKey(next).endsWith('-01')) next = nextDayStartMs(next);
  return Math.max(1, Math.ceil((next - now) / 1000));
}

function daysEndingAt(nowMs = Date.now(), count = 1) {
  const n = Math.max(1, Math.floor(Number(count)) || 1);
  const out = [];
  let start = startOfDayMs(asMs(nowMs));
  for (let i = 0; i < n; i++) {
    out.unshift({ key: dayKey(start), start, end: nextDayStartMs(start) });
    start = startOfDayMs(start - 1);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Days in a CLIENT's zone (Daily Debate: the puzzle unlocks at the player's
// own midnight, worked out from the server's clock and the zone name the
// device sends, never from the device's clock).
//
// The product-day caches above are keyed by any string they are handed and
// keep a null for a bad one, forever: fine for one STREAK_TZ, a memory leak
// for raw client strings. So a client zone goes through canonicalZone first:
// a name this Node knows (Intl.supportedValuesOf, built once) or one of its
// aliases (Asia/Kolkata, UTC, GMT…: whatever Intl resolves it to, a name
// from ICU's own fixed zone table) comes back canonical; anything else is
// null and is NEVER cached. Only canonical names reach the caches below, so they hold at most
// one formatter per real zone (~420) and are cleared when the edge map
// passes a fixed size.
//
//   canonicalZone(raw)            → canonical zone name, or null
//   dayKeyIn(zone, nowMs)         → 'YYYY-MM-DD' in that (canonical) zone
//   nextDayStartIn(zone, nowMs)   → first instant of the next day there
//   secondsUntilNextDayIn(zone, nowMs) → whole seconds until then, ≥ 1
// ---------------------------------------------------------------------------

const MAX_ZONE_CHARS = 64;
const ZONE_SHAPE_RE = /^[A-Za-z][A-Za-z0-9_+\-]*(?:\/[A-Za-z0-9_+\-]+){0,2}$/;
let knownZones = null;
function knownZoneSet() {
  if (!knownZones) {
    let list = [];
    try { list = Intl.supportedValuesOf('timeZone'); } catch { list = []; }
    knownZones = new Set(list);
    knownZones.add('UTC');
  }
  return knownZones;
}

const zoneFormatters = new Map(); // canonical zone → Intl.DateTimeFormat
const zoneEdges = new Map();      // `${zone}|${day}` → { start, next }
const ZONE_EDGES_MAX = 2048;

function canonicalZone(raw) {
  if (typeof raw !== 'string') return null;
  const s = raw.trim();
  if (!s || s.length > MAX_ZONE_CHARS || !ZONE_SHAPE_RE.test(s)) return null;
  const known = knownZoneSet();
  if (known.has(s)) return s;
  let resolved = null;
  try {
    resolved = new Intl.DateTimeFormat('en-US', { timeZone: s }).resolvedOptions().timeZone;
  } catch {
    return null;
  }
  // Intl's resolved name comes from ICU's own zone table (a fixed list a few
  // hundred long, Etc/GMT+12 included), so caching by it stays bounded
  // whatever strings clients send.
  if (typeof resolved !== 'string' || !ZONE_SHAPE_RE.test(resolved)) return null;
  known.add(resolved);
  return resolved;
}

function zoneFormatter(zone) {
  let f = zoneFormatters.get(zone);
  if (!f) {
    f = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
    zoneFormatters.set(zone, f);
  }
  return f;
}

// A zone that isn't canonical falls back to the product zone: these helpers
// are only ever handed canonicalZone's output, so this is a guard, not a path.
function safeZone(zone) {
  if (typeof zone === 'string' && knownZoneSet().has(zone)) return zone;
  return canonicalZone(zone) || timeZone();
}

function keyInZone(zone, ms) {
  const parts = zoneFormatter(zone).formatToParts(new Date(ms));
  const get = (type) => (parts.find((p) => p.type === type) || {}).value;
  return `${get('year')}-${get('month')}-${get('day')}`;
}

function zoneEdgesFor(zone, nowMs) {
  const nowS = Math.floor(nowMs / 1000);
  const day = keyInZone(zone, nowS * 1000);
  const cacheKey = `${zone}|${day}`;
  let e = zoneEdges.get(cacheKey);
  if (!e) {
    e = {
      start: firstTrue(nowS - SEARCH_S, nowS, (ms) => keyInZone(zone, ms) === day),
      next: firstTrue(nowS, nowS + SEARCH_S, (ms) => keyInZone(zone, ms) !== day),
    };
    if (zoneEdges.size >= ZONE_EDGES_MAX) zoneEdges.clear();
    zoneEdges.set(cacheKey, e);
  }
  return e;
}

function dayKeyIn(zone, nowMs = Date.now()) {
  return keyInZone(safeZone(zone), asMs(nowMs));
}

function nextDayStartIn(zone, nowMs = Date.now()) {
  return zoneEdgesFor(safeZone(zone), asMs(nowMs)).next;
}

function secondsUntilNextDayIn(zone, nowMs = Date.now()) {
  const now = asMs(nowMs);
  return Math.max(1, Math.ceil((nextDayStartIn(zone, now) - now) / 1000));
}

// Test-only: how many entries the client-zone caches hold.
function __zoneCacheSizes() {
  return { formatters: zoneFormatters.size, edges: zoneEdges.size, productFormatters: formatters.size, productEdges: edges.size };
}

// Test-only: forget cached edges and the invalid-zone warning.
function __resetForTest() {
  edges.clear();
  zoneEdges.clear();
  warnedZone = null;
}

module.exports = {
  DEFAULT_TZ,
  timeZone,
  dayKey,
  startOfDayMs,
  nextDayStartMs,
  secondsUntilNextDay,
  monthKey, startOfMonthMs, secondsUntilNextMonth, daysEndingAt,
  canonicalZone,
  dayKeyIn,
  nextDayStartIn,
  secondsUntilNextDayIn,
  __zoneCacheSizes,
  __resetForTest,
};
