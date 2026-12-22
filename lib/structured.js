'use strict';

/**
 * lib/structured.js — one model call that must come back as JSON of a known
 * shape: a card, a practice question (docs/r2-fixes/CONTRACT-PASS1.md
 * section 2).
 *
 *   structuredCall({ type, system, messages, validate, signal, deadlineAt,
 *                    regenerate, …accounting })
 *     → { status: 'ok', value, attempts }
 *     → { status: 'failed', rule, attempts }
 *
 *   type        a lib/callConfig type that has a schema
 *   validate    (parsed) → { ok: true, value } | { ok: false, rule }: the call
 *               type's own rules, run on JSON that already has the schema's
 *               shape. `rule` is a short code (lib/callLog.validationCode).
 *               A good reply may name what the call log says instead of 'ok':
 *               { ok: true, value, code: 'none' }.
 *               With `final: true` the reply is not a mistake to fix ("this
 *               can't be made into a question"), so there is no second try.
 *   signal      AbortSignal: the student left or stopped
 *   deadlineAt  epoch ms, over both tries. Default: now + the type's totalMs.
 *   regenerate  false → one try only (the safety checks closed the turn).
 *               A function (rule, value) → what to tell the model about the
 *               failed try, in plain words, or null for the usual sentence;
 *               `value` is the parsed reply, null when there was none.
 *   onAnswered  called (no arguments) when a try used the daily turn: a
 *               caller with several calls on one turn makes the next ones
 *               follow-ups.
 *   blocked     () → why no call may be made now (a code), or null. Asked
 *               before the second try; the first is the caller's to check.
 *               The code is then the rule.
 *   accounting  route, kind (default 'helper'), sessionId, ip, traceId,
 *               followUp: as in lib/claudeCall. A second try is always a
 *               follow-up when the first used the turn.
 *
 * What it does with a reply, in this order: stop_reason (only 'end_turn' is
 * ever parsed), JSON.parse, enum values put back to the schema's spelling
 * (the API can change their case), the schema's shape, then `validate`.
 *
 * Rules it can return itself:
 *   max_tokens, refusal, stop_<reason>   the reply did not end normally
 *   malformed                            not JSON
 *   shape                                not the schema's shape
 *   timeout                              the deadline passed
 *   aborted                              `signal` fired
 *   quota                                refused before it was sent
 *   anything else lib/claudeCall.classifyError says about an upstream error
 *
 * One silent second try after any failure it could fix. Not after an abort,
 * a quota refusal or an error that will be the same again (a rejected key, no
 * credit, a bad request), nor with less than MIN_RETRY_MS left.
 *
 * It resolves for every model, quota and timeout problem. A bug (a type
 * without a schema, a `validate` that throws or returns something else) is
 * thrown.
 *
 * Why a stream, when nothing is shown until the reply is whole: the ledger
 * then has the time to first token (that is what the deadlines are tuned
 * from), and a call cut off by the deadline is billed by what the API counted
 * and what had arrived, not by an estimate.
 */

const claudeCall = require('./claudeCall');
const callLog = require('./callLog');
const { callConfig, callParams, RETRY_MARK } = require('./callConfig');

const MAX_TRIES = 2;
// A second try that can't finish only costs money: a card takes 2.6 s and up.
const MIN_RETRY_MS = 2500;
// Before a second try after an upstream error (overloaded, rate limited, 5xx).
const UPSTREAM_PAUSE_MS = 400;
// The same request gets the same answer.
const PERMANENT_ERRORS = Object.freeze(['auth', 'credit', 'http_400', 'http_404', 'http_413', 'http_422']);

const RULE_WORDS = Object.freeze({
  max_tokens: 'it was cut off because it was too long. Write a shorter one.',
  refusal: 'it was declined. Write about the school subject only.',
  malformed: 'it was not one complete JSON object.',
  shape: 'a field was missing or had the wrong kind of value.',
});

// ---------------------------------------------------------------------------
// The reply against the schema (the keywords lib/callConfig's schemas use)
// ---------------------------------------------------------------------------
const typeOf = (v) => (v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v);
const typesIn = (schema) => (Array.isArray(schema.type) ? schema.type : [schema.type]);

/** `value` with every enum string in the schema's own spelling. */
function foldEnums(schema, value) {
  if (schema.anyOf) {
    const fits = schema.anyOf.map((s) => [s, foldEnums(s, value)]).find(([s, v]) => hasShape(s, v));
    return fits ? fits[1] : value;
  }
  if (schema.enum && typeof value === 'string') {
    const wanted = value.trim().toLowerCase();
    const hit = schema.enum.find((e) => typeof e === 'string' && e.toLowerCase() === wanted);
    return hit === undefined ? value : hit;
  }
  if (typeOf(value) === 'array' && schema.items) return value.map((v) => foldEnums(schema.items, v));
  if (typeOf(value) === 'object' && schema.properties) {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => (
      [k, Object.hasOwn(schema.properties, k) ? foldEnums(schema.properties[k], v) : v]
    )));
  }
  return value;
}

function hasShape(schema, value) {
  if (schema.anyOf) return schema.anyOf.some((s) => hasShape(s, value));
  const type = typeOf(value);
  if (!typesIn(schema).some((t) => t === type || (t === 'integer' && Number.isInteger(value)))) return false;
  if (schema.enum && !schema.enum.includes(value)) return false;
  if (type === 'array') return !schema.items || value.every((v) => hasShape(schema.items, v));
  if (type !== 'object') return true;
  const properties = schema.properties || {};
  return (schema.required || []).every((k) => Object.hasOwn(value, k))
    && Object.entries(value).every(([k, v]) => Object.hasOwn(properties, k) && hasShape(properties[k], v));
}

// ---------------------------------------------------------------------------
// One try
// ---------------------------------------------------------------------------

/** Reads a finished message. → { ok, value } | { ok: false, rule, parsed } */
async function read(message, schema, validate) {
  const stop = message && message.stop_reason;
  if (stop !== 'end_turn') {
    const rule = stop === 'max_tokens' || stop === 'refusal' ? stop : `stop_${stop || 'none'}`;
    return { ok: false, rule, parsed: null };
  }
  const text = message.content.map((b) => (b && b.type === 'text' ? b.text : '')).join('');
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch {
    return { ok: false, rule: 'malformed', parsed: null };
  }
  parsed = foldEnums(schema, parsed);
  if (!hasShape(schema, parsed)) return { ok: false, rule: 'shape', parsed };
  const verdict = await validate(parsed);
  if (verdict && verdict.ok === true) return { ok: true, value: verdict.value, code: verdict.code || 'ok' };
  if (verdict && verdict.ok === false && typeof verdict.rule === 'string' && verdict.rule) {
    return { ok: false, rule: callLog.validationCode(verdict.rule), parsed, permanent: verdict.final === true };
  }
  throw new TypeError('structuredCall: validate must return { ok: true, value } or { ok: false, rule }');
}

/** The finished message (null if the stream just stopped). Rejects when it errors or is aborted. */
function finished(stream) {
  return new Promise((resolve, reject) => {
    let message = null;
    stream.on('message', (m) => { message = m; });
    stream.on('error', reject);
    stream.on('abort', reject);
    // 'end' follows 'error' and 'abort' too; by then this is settled.
    stream.on('end', () => resolve(message));
  });
}

/**
 * → { ok, value } | { ok: false, rule, parsed, permanent?, upstream? }, plus
 * `answered`: whether the call used the turn.
 */
async function attemptOnce({ params, cfg, attempt, validate, signal, deadline, call }) {
  let stream;
  try {
    stream = claudeCall.streamMessage({
      ...call,
      params,
      callType: cfg.callType,
      promptVersion: cfg.promptVersion,
      attempt,
      validates: true,
      maxRetries: cfg.maxRetries,
      signal: deadline,
    });
  } catch (err) {
    if (err instanceof claudeCall.QuotaError) return { ok: false, rule: 'quota', permanent: true };
    throw err;
  }
  // The deadline is the call's own signal (the ledger says 'timeout'); the
  // student leaving is an abort of the stream ('client_abort').
  const leave = () => stream.abort();
  signal?.addEventListener('abort', leave, { once: true });
  let code = null; // nothing to check unless a whole reply came back
  try {
    const message = await finished(stream);
    code = 'other'; // what the row says if validate throws
    const result = await read(message, cfg.schema, validate);
    code = result.ok ? result.code : result.rule;
    return { ...result, answered: stream.accounting().answered };
  } catch (err) {
    if (code !== null) throw err; // validate's, not the call's
    const answered = Boolean(stream.accounting()?.answered);
    if (signal?.aborted) return { ok: false, rule: 'aborted', permanent: true, answered };
    if (deadline.aborted) return { ok: false, rule: 'timeout', permanent: true, answered };
    if (!claudeCall.isUpstreamError(err)) throw err;
    const rule = callLog.validationCode(claudeCall.classifyError(err));
    return { ok: false, rule, permanent: PERMANENT_ERRORS.includes(rule), upstream: true, answered };
  } finally {
    signal?.removeEventListener('abort', leave);
    stream.reportValidation(code);
  }
}

// ---------------------------------------------------------------------------
// The call
// ---------------------------------------------------------------------------

/** `messages` with the note at the end of the last user message. */
function withNote(messages, note) {
  const last = messages[messages.length - 1];
  const blocks = typeof last.content === 'string' ? [{ type: 'text', text: last.content }] : last.content;
  return [...messages.slice(0, -1), { ...last, content: [...blocks, { type: 'text', text: note }] }];
}

function retryNote(regenerate, failure) {
  const own = typeof regenerate === 'function' ? regenerate(failure.rule, failure.parsed ?? null) : null;
  const words = own || RULE_WORDS[failure.rule] || `it broke the rule "${failure.rule.replace(/_/g, ' ')}".`;
  return `${RETRY_MARK} ${words} Write a new one that follows every rule above.`;
}

/** Waits `ms`, or until one of the signals fires. */
function pause(ms, ...signals) {
  return new Promise((resolve) => {
    const live = signals.filter(Boolean);
    const done = () => {
      clearTimeout(timer);
      for (const s of live) s.removeEventListener('abort', done);
      resolve();
    };
    const timer = setTimeout(done, ms);
    for (const s of live) s.addEventListener('abort', done, { once: true });
  });
}

async function structuredCall({
  type, system, messages, validate, signal = null, deadlineAt = null, regenerate = true, onAnswered = null, blocked = () => null,
  route, kind = 'helper', sessionId = null, ip = null, traceId = null, followUp = false,
}) {
  const cfg = callConfig(type);
  if (!cfg.schema) throw new TypeError(`structuredCall: '${type}' has no schema`);
  if (typeof validate !== 'function') throw new TypeError('structuredCall: validate is required');
  const last = Array.isArray(messages) ? messages[messages.length - 1] : null;
  if (!last || last.role !== 'user') throw new TypeError('structuredCall: messages must end with a user message');

  const until = deadlineAt ?? Date.now() + cfg.timeouts.totalMs;
  const left = () => until - Date.now();
  if (signal?.aborted) return { status: 'failed', rule: 'aborted', attempts: 0 };
  if (left() <= 0) return { status: 'failed', rule: 'timeout', attempts: 0 };

  const deadline = new AbortController();
  const timer = setTimeout(() => deadline.abort(new DOMException('The deadline passed.', 'TimeoutError')), left());
  let failure = null;
  let turnUsed = Boolean(followUp);
  try {
    for (let attempt = 0; attempt < MAX_TRIES; attempt += 1) {
      const sent = failure && !failure.upstream ? withNote(messages, retryNote(regenerate, failure)) : messages;
      const result = await attemptOnce({
        params: callParams(type, { system, messages: sent }),
        cfg,
        attempt,
        validate,
        signal,
        deadline: deadline.signal,
        call: { route, kind, sessionId, ip, traceId, followUp: turnUsed },
      });
      if (result.answered && onAnswered) onAnswered();
      if (result.ok) return { status: 'ok', value: result.value, attempts: attempt + 1 };
      failure = result;
      turnUsed = turnUsed || Boolean(result.answered);
      const over = { status: 'failed', rule: failure.rule, attempts: attempt + 1 };
      if (attempt + 1 === MAX_TRIES || regenerate === false || failure.permanent || left() < MIN_RETRY_MS) return over;
      if (failure.upstream) await pause(UPSTREAM_PAUSE_MS, signal, deadline.signal);
      if (signal?.aborted) return { ...over, rule: 'aborted' };
      const stop = blocked();
      if (stop) return { ...over, rule: stop };
    }
    /* c8 ignore next */
    throw new Error('unreachable');
  } finally {
    clearTimeout(timer);
  }
}

module.exports = Object.freeze({ structuredCall, MIN_RETRY_MS });
