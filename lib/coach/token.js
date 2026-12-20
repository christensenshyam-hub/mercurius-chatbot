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
 * status, choices (ids), card {prompt, labels}, src {q, a}, iat (seconds).
 *
 * The key: COACH_SECRET, or a value generated once and kept in the settings
 * table (server boot; the ip_hash_salt pattern). setKey() installs it.
 * Tokens older than MAX_AGE_SEC are stale.
 */

const crypto = require('crypto');

const MAX_AGE_SEC = 7 * 24 * 3600;
const MAX_TOKEN_CHARS = 8000;
const SRC_Q_MAX = 600;
const SRC_A_MAX = 1200;

let key = null;

function setKey(secret) {
  if (typeof secret !== 'string' || secret.length < 16) throw new TypeError('coach token key: at least 16 chars');
  key = crypto.createHash('sha256').update(`coach-token:${secret}`).digest();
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

function sign(payload, { sessionId, now = Date.now() } = {}) {
  ensureKey();
  const body = { ...payload, v: 1, sid: sessionTag(sessionId), iat: Math.floor(now / 1000) };
  if (body.src) body.src = { q: clip(body.src.q, SRC_Q_MAX), a: clip(body.src.a, SRC_A_MAX) };
  const encoded = b64u(JSON.stringify(body));
  return `${encoded}.${b64u(mac(encoded))}`;
}

/**
 * → { ok: true, payload } | { ok: false, error: 'coach_invalid' | 'stale_token' }
 * Checks the signature (constant time), the session binding, the token type
 * when `typ` is given, and the age.
 */
function verify(token, { sessionId, typ = null, now = Date.now() } = {}) {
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
  if (!Number.isFinite(age) || age < -300 || age > MAX_AGE_SEC) return { ok: false, error: 'stale_token' };
  return { ok: true, payload };
}

function _resetForTest() { key = null; }

module.exports = Object.freeze({
  setKey, hasKey, ensureKey, sign, verify, newMessageId, newCardId, sessionTag,
  MAX_AGE_SEC, MAX_TOKEN_CHARS, SRC_Q_MAX, SRC_A_MAX, _resetForTest,
});
