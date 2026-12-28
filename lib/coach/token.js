'use strict';

/**
 * Signed coaching state (docs/spec-r2/DESIGN.md §4). The server keeps no card
 * table: a card's identity, its turn and limits, its choice ids and the
 * context a follow-up needs travel in a token the server signed, and every
 * reply is checked against it. The device stores the token with the message;
 * it can't forge or edit one.
 *
 *   token = base64url(JSON payload) + '.' + base64url(HMAC-SHA256(key, that))
 *
 * Payload fields (compact): v, typ ('card' | 'retry'), sid (first 16 hex of
 * sha256(sessionId): a token is bound to its session without carrying the
 * bearer id), mid (server message id), cid (card id), turn, replies, misses,
 * status, choices (ids), card {prompt, labels}, src {q, a}, iat (seconds), and
 * on a new card bt: BOOT_ID, the process that made it. What became of a card is
 * only in memory (lib/coach/dedupe), so another process's card is never
 * counted as a first try.
 *
 * The key: COACH_SECRET, or a value generated once and kept in the settings
 * table (server boot; the ip_hash_salt pattern). setKey() installs it.
 * Tokens older than MAX_AGE_SEC are stale.
 */

const crypto = require('crypto');

const MAX_AGE_SEC = 7 * 24 * 3600;
const BOOT_ID = crypto.randomBytes(6).toString('base64url');
const MAX_TOKEN_CHARS = 8000;
const SRC_Q_MAX = 600;
const SRC_A_MAX = 1200;

let key = null;
// Spec R2 Pass 2: AES-256-GCM keys for SEALED payloads (a practice item's
// grading key, explanation and hint; a card's keyed choice), derived from the
// same secret with HKDF, one key per purpose. Sealed means the device can
// carry the value but never read it (signed tokens are readable).
let sealRoot = null;
const sealKeys = new Map();

function setKey(secret) {
  if (typeof secret !== 'string' || secret.length < 16) throw new TypeError('coach token key: at least 16 chars');
  key = crypto.createHash('sha256').update(`coach-token:${secret}`).digest();
  sealRoot = Buffer.from(secret, 'utf8');
  sealKeys.clear();
}

function hasKey() {
  return key !== null;
}

/** A per-boot key so a server whose settings write failed still works. */
function ensureKey() {
  if (!key) setKey(crypto.randomBytes(32).toString('hex'));
}

const b64u = (buf) => Buffer.from(buf).toString('base64url');
const sessionTag = (sessionId) => crypto.createHash('sha256').update(String(sessionId)).digest('hex').slice(0, 16);
const mac = (body) => crypto.createHmac('sha256', key).update(body).digest();

/** Server-minted ids: 16 random bytes for a message, 12 for a card. */
const newMessageId = () => b64u(crypto.randomBytes(16));
const newCardId = () => b64u(crypto.randomBytes(12));

function clip(text, max) {
  const s = String(text || '');
  if (s.length <= max) return s;
  const last = s.charCodeAt(max - 1);
  return s.slice(0, last >= 0xd800 && last <= 0xdbff ? max - 1 : max);
}

/**
 * Clips to at most `maxBytes` UTF-8 bytes (never splitting a character).
 * The token is base64 of UTF-8 JSON, so a context cap counted in UTF-16
 * units let a non-Latin question and answer overflow MAX_TOKEN_CHARS
 * (final review F10): ASCII text is unchanged by this.
 */
function clipBytes(text, maxBytes) {
  const s = clip(text, maxBytes);
  if (Buffer.byteLength(s, 'utf8') <= maxBytes) return s;
  let bytes = 0;
  let out = '';
  for (const ch of s) {
    const n = Buffer.byteLength(ch, 'utf8');
    if (bytes + n > maxBytes) break;
    bytes += n;
    out += ch;
  }
  return out;
}

function sign(payload, { sessionId, now = Date.now() } = {}) {
  ensureKey();
  const body = { ...payload, v: 1, sid: sessionTag(sessionId), iat: Math.floor(now / 1000) };
  if (body.src) body.src = { q: clipBytes(body.src.q, SRC_Q_MAX), a: clipBytes(body.src.a, SRC_A_MAX) };
  const encoded = b64u(JSON.stringify(body));
  return `${encoded}.${b64u(mac(encoded))}`;
}

/**
 * → { ok: true, payload } | { ok: false, error: 'coach_invalid' | 'stale_token' }
 * Checks the signature (constant time), the session binding, the token type
 * when `typ` is given, and the age (at most `maxAgeSec`, never past MAX_AGE_SEC).
 */
function verify(token, { sessionId, typ = null, maxAgeSec = MAX_AGE_SEC, now = Date.now() } = {}) {
  if (typeof token !== 'string' || token.length > MAX_TOKEN_CHARS) return { ok: false, error: 'coach_invalid' };
  const dot = token.indexOf('.');
  if (dot <= 0 || dot !== token.lastIndexOf('.')) return { ok: false, error: 'coach_invalid' };
  if (!key) return { ok: false, error: 'coach_invalid' };
  const encoded = token.slice(0, dot);
  let given;
  try { given = Buffer.from(token.slice(dot + 1), 'base64url'); } catch { return { ok: false, error: 'coach_invalid' }; }
  const want = mac(encoded);
  if (given.length !== want.length || !crypto.timingSafeEqual(given, want)) return { ok: false, error: 'coach_invalid' };
  let payload;
  try { payload = JSON.parse(Buffer.from(encoded, 'base64url').toString('utf8')); } catch { return { ok: false, error: 'coach_invalid' }; }
  if (!payload || typeof payload !== 'object' || payload.v !== 1) return { ok: false, error: 'coach_invalid' };
  if (payload.sid !== sessionTag(sessionId)) return { ok: false, error: 'coach_invalid' };
  if (typ && payload.typ !== typ) return { ok: false, error: 'coach_invalid' };
  const age = Math.floor(now / 1000) - Number(payload.iat);
  if (!Number.isFinite(age) || age < -300 || age > Math.min(maxAgeSec, MAX_AGE_SEC)) return { ok: false, error: 'stale_token' };
  return { ok: true, payload };
}

// --- Sealed payloads (Pass 2) -------------------------------------------------
//
//   sealed = 's1.' + base64url(iv(12) | tag(16) | ciphertext)
//
// AES-256-GCM with the purpose as additional data, so a value sealed for one
// purpose (a card key) never opens as another (a practice item). The payload
// carries v, sid (session binding) and iat like a signed token.

const SEAL_PREFIX = 's1.';
const SEAL_MAX_CHARS = 16000;

function sealKeyFor(purpose) {
  ensureKey();
  let k = sealKeys.get(purpose);
  if (!k) {
    k = Buffer.from(crypto.hkdfSync('sha256', sealRoot, Buffer.from('mercurius-spec-r2'), Buffer.from(String(purpose)), 32));
    sealKeys.set(purpose, k);
  }
  return k;
}

/** Seals `payload` (any JSON value) for `purpose`, bound to `sessionId`. */
function seal(payload, { sessionId, purpose, now = Date.now() } = {}) {
  if (!purpose) throw new TypeError('seal: purpose required');
  const body = JSON.stringify({ v: 1, sid: sessionTag(sessionId), iat: Math.floor(now / 1000), p: payload });
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', sealKeyFor(purpose), iv);
  cipher.setAAD(Buffer.from(String(purpose)));
  const ct = Buffer.concat([cipher.update(body, 'utf8'), cipher.final()]);
  return SEAL_PREFIX + b64u(Buffer.concat([iv, cipher.getAuthTag(), ct]));
}

/**
 * → { ok: true, payload } | { ok: false, error: 'coach_invalid' | 'stale_token' }
 * Wrong purpose, wrong session, tampering and garbage are all 'coach_invalid'.
 */
function unseal(sealed, { sessionId, purpose, maxAgeSec = MAX_AGE_SEC, now = Date.now() } = {}) {
  if (typeof sealed !== 'string' || !sealed.startsWith(SEAL_PREFIX) || sealed.length > SEAL_MAX_CHARS) return { ok: false, error: 'coach_invalid' };
  let raw;
  try { raw = Buffer.from(sealed.slice(SEAL_PREFIX.length), 'base64url'); } catch { return { ok: false, error: 'coach_invalid' }; }
  if (raw.length < 12 + 16 + 2 || !key) return { ok: false, error: 'coach_invalid' };
  let body;
  try {
    const decipher = crypto.createDecipheriv('aes-256-gcm', sealKeyFor(purpose), raw.subarray(0, 12));
    decipher.setAAD(Buffer.from(String(purpose)));
    decipher.setAuthTag(raw.subarray(12, 28));
    body = JSON.parse(Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString('utf8'));
  } catch {
    return { ok: false, error: 'coach_invalid' };
  }
  if (!body || body.v !== 1 || body.sid !== sessionTag(sessionId)) return { ok: false, error: 'coach_invalid' };
  const age = Math.floor(now / 1000) - Number(body.iat);
  if (!Number.isFinite(age) || age < -300 || age > maxAgeSec) return { ok: false, error: 'stale_token' };
  return { ok: true, payload: body.p };
}

function _resetForTest() { key = null; sealRoot = null; sealKeys.clear(); }

module.exports = Object.freeze({
  setKey, hasKey, ensureKey, sign, verify, seal, unseal, newMessageId, newCardId, sessionTag, clipBytes,
  BOOT_ID, MAX_AGE_SEC, MAX_TOKEN_CHARS, SRC_Q_MAX, SRC_A_MAX, SEAL_MAX_CHARS, _resetForTest,
});
