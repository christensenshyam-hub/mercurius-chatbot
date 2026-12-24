'use strict';

/**
 * lib/claudeCall.js — the single seam in front of the Anthropic SDK.
 *
 * Every model call in the server goes through `createMessage` (non-streaming)
 * or `streamMessage` (SSE). Nothing else in the codebase touches the SDK
 * client directly, which gives us ONE place that:
 *
 *   - picks the real client or the in-process mock (ANTHROPIC_MOCK=1), so
 *     integration tests never need a key;
 *   - settles usage EXACTLY ONCE per call — including aborted and errored
 *     streams, which the old per-route `recordUsage(response.usage)` missed
 *     (input + cache tokens come from the `message_start` event, output is
 *     estimated from the text already received);
 *   - prices the call (lib/pricing), feeds the dollar budget (lib/spendCap),
 *     the per-session / per-IP quotas (lib/quotas), Prometheus, and the
 *     `usage` ledger in the database. Every call is billed, but only one
 *     that gave the student an answer uses a daily turn (AUD-31; the ledger
 *     row's `answered` column carries that across a restart). The one
 *     exception is a client Stop before `message_start`, which has nothing
 *     to bill: it uses a turn, so it stays bounded. A `followUp` call (the
 *     server asking again for a turn it already counted: the answer guard's
 *     rewrite, the quiz asked again after an ask that answered) uses none,
 *     and the turn allowance doesn't refuse it;
 *   - records what each call was and how it went (lib/callLog): the call
 *     type, prompt version, model settings, timing, stop reason and the
 *     route's validation result, on the ledger row and as one 'model call'
 *     log line. Never any text (docs/r2-fixes/CALL_LOG.md);
 *   - raises the budget and upstream-error alerts (lib/alerts).
 *
 * The pre-call refusal decisions (kill switch, budget, quotas, in-flight caps)
 * live in server.js's `gate()`; this module only ACCOUNTS. The one exception
 * is the in-flight counter: `acquire` happens here at call start so the count
 * is released on the same settle path that records usage.
 */

const crypto = require('crypto');
const { AsyncLocalStorage } = require('node:async_hooks');
const Anthropic = require('@anthropic-ai/sdk');
// The fetch the SDK uses when it is given none.
const { fetch: sdkFetch } = require('@anthropic-ai/sdk/_shims/index');
const logger = require('./logger');
const metrics = require('./metrics');
const pricing = require('./pricing');
const spendCap = require('./spendCap');
const quotas = require('./quotas');
const productDay = require('./productDay');
const alerts = require('./alerts');
const callLog = require('./callLog');
const { createMockClient, isMockEnabled } = require('./anthropicMock');

const DAY_MS = 24 * 60 * 60 * 1000;
const ERROR_BURST_WINDOW_MS = 5 * 60 * 1000;
const ERROR_BURST_THRESHOLD = 5;

let client = null;
let db = null;
let ipHashSalt = process.env.IP_HASH_SALT || '';
// Recent upstream-error timestamps for the burst alert.
let recentErrors = [];
// Ledger writes in flight — the drain waits for these before exiting.
let pendingWrites = 0;

/**
 * Thrown by beginCall when the quota re-check refuses the call. The route's
 * pre-call `gate()` is a fast filter; this is the ATOMIC decision, made in
 * the same tick as the in-flight acquire, so a burst of requests that all
 * passed the gate during their DB awaits cannot exceed the caps. `verdict`
 * is the quotas envelope (status/error/scope/message/retryAfterSec).
 */
class QuotaError extends Error {
  constructor(verdict) {
    super(verdict && verdict.message ? verdict.message : 'quota refused');
    this.name = 'QuotaError';
    this.status = (verdict && verdict.status) || 503;
    this.code = (verdict && verdict.error) || 'busy';
    this.scope = verdict && verdict.scope;
    this.verdict = verdict;
  }
}

// The call a request belongs to, so countedFetch can find it.
const currentCall = new AsyncLocalStorage();

/**
 * The SDK's own fetch, counting. The SDK retries a failed request (408, 409,
 * 429, 5xx, a dropped or timed-out connection) without telling its caller:
 * here each try is seen, so the row's `sdk_retries` counts them, and each
 * failed try that was retried gets one 'model call retry' line with its own
 * request id. The request itself is passed on untouched.
 */
async function countedFetch(url, init) {
  const ctx = currentCall.getStore();
  if (!ctx) return sdkFetch(url, init);
  if (ctx.lastTry) {
    logger.warn({ trace_id: ctx.traceId, route: ctx.route, call_type: ctx.callType, sdk_retry: ctx.sends, ...ctx.lastTry }, 'model call retry');
  }
  ctx.sends += 1;
  try {
    const res = await sdkFetch(url, init);
    ctx.lastTry = { http_status: res.status, request_id: callLog.shortString(res.headers.get('request-id')) };
    return res;
  } catch (err) {
    // An abort that is retried is the SDK's own time limit.
    const kind = classifyError(err);
    ctx.lastTry = { error_kind: kind === 'abort' ? 'timeout' : kind };
    throw err;
  }
}

/**
 * Construct the client once at boot. `db` (optional) receives the usage
 * ledger rows via `db.recordUsage(row)`.
 */
function init({ apiKey = process.env.ANTHROPIC_API_KEY, timeout = 30000, db: dbRef = null, ipHashSalt: salt } = {}) {
  db = dbRef;
  if (salt !== undefined) ipHashSalt = salt;
  if (isMockEnabled()) {
    // A misconfigured deploy must never serve canned replies to students.
    if (process.env.NODE_ENV === 'production') {
      throw new Error('ANTHROPIC_MOCK=1 is not allowed with NODE_ENV=production');
    }
    logger.warn('ANTHROPIC_MOCK=1 — model calls are served by lib/anthropicMock, not Anthropic');
    client = createMockClient();
    return client;
  }
  client = new Anthropic({ apiKey, timeout, fetch: countedFetch });
  return client;
}

function getClient() {
  if (!client) init();
  return client;
}

/** Salted, truncated hash — enough to group a day's traffic, useless to reverse. */
function hashIp(ip) {
  if (!ip) return null;
  return crypto.createHash('sha256').update(String(ip) + ipHashSalt).digest('hex').slice(0, 16);
}

/**
 * The session's hashed device id: an HMAC of the session id under the same
 * salt as hashIp, 'device:' in front so it never equals another hash of the
 * same value. db.js stores it only on a row that also carries the session
 * id, so an erasure takes both.
 */
function hashDevice(sessionId) {
  if (!sessionId) return null;
  return crypto.createHmac('sha256', ipHashSalt).update(`device:${sessionId}`).digest('hex').slice(0, 16);
}

/**
 * Map an SDK/network error to a small, bounded vocabulary for metrics and
 * the ledger. Never returns raw message text.
 */
function classifyError(err) {
  if (!err) return 'unknown';
  const status = Number(err.status || err.statusCode);
  const msg = String(err.message || '').toLowerCase();
  const name = String(err.name || '');
  if (name === 'AbortError' || /abort/i.test(name)) return 'abort';
  if (/timeout/i.test(name) || /timed out/.test(msg)) return 'timeout';
  if (status === 529 || /overloaded/.test(msg)) return 'overloaded';
  if (status === 429) return 'rate_limited';
  if (status === 400 && /credit balance/.test(msg)) return 'credit';
  if (status === 401 || status === 403) return 'auth';
  if (Number.isFinite(status) && status > 0) return `http_${status}`;
  if (/econn|enotfound|network|fetch failed/.test(msg)) return 'network';
  return name || 'unknown';
}

function normalizeUsage(usage, estimatedOutputTokens = 0) {
  const n = (v) => (Number.isFinite(Number(v)) ? Number(v) : 0);
  return {
    input_tokens: n(usage && usage.input_tokens),
    output_tokens: usage && usage.output_tokens != null ? n(usage.output_tokens) : n(estimatedOutputTokens),
    cache_read_input_tokens: n(usage && usage.cache_read_input_tokens),
    cache_creation_input_tokens: n(usage && usage.cache_creation_input_tokens),
  };
}

// A spent credit balance or a rejected key fails EVERY call until a human
// acts, so it pages on the first occurrence, not after a burst.
const PERMANENT_ERROR_ALERTS = {
  credit: '🛑 Anthropic says the credit balance is too low: every model call is failing until credits are added.',
  auth: '🛑 Anthropic rejected the API key (401/403): every model call is failing until ANTHROPIC_API_KEY is fixed.',
};

function noteUpstreamError(kind, route) {
  if (PERMANENT_ERROR_ALERTS[kind]) {
    alerts.notify(`anthropic_${kind}`, `${PERMANENT_ERROR_ALERTS[kind]} (first seen on ${route})`, { throttleMs: 30 * 60 * 1000 }).catch(() => {});
  }
  const now = Date.now();
  recentErrors = recentErrors.filter((t) => now - t < ERROR_BURST_WINDOW_MS);
  recentErrors.push(now);
  if (recentErrors.length >= ERROR_BURST_THRESHOLD) {
    alerts.notify(
      'anthropic_errors',
      `⚠️ ${recentErrors.length} upstream model errors in the last 5 min (latest: ${kind} on ${route}).`,
      { throttleMs: 30 * 60 * 1000 },
    ).catch(() => {});
  }
}

// Keyed per budget day (the product day, lib/productDay): the budget resets
// at midnight but the alert throttle is a rolling window, so a fixed key
// dropped the next day's page whenever the cap was hit earlier than the day
// before.
function checkBudgetAlerts() {
  const fraction = spendCap.fraction();
  const state = spendCap.state();
  if (fraction >= 1) {
    alerts.notify(
      `budget_100:${state.day}`,
      `🛑 Daily model budget spent: $${state.usd.toFixed(2)} of $${state.budgetUsd}. Model calls are refused until midnight ${state.timeZone}.`,
      { throttleMs: DAY_MS },
    ).catch(() => {});
  } else if (fraction >= 0.8) {
    alerts.notify(
      `budget_80:${state.day}`,
      `⚠️ 80% of today's model budget used: $${state.usd.toFixed(2)} of $${state.budgetUsd}.`,
      { throttleMs: DAY_MS },
    ).catch(() => {});
  }
  const { month } = state;
  if (month.fraction >= 0.8) {
    const spent = month.fraction >= 1;
    const sums = `$${month.usd.toFixed(2)} of $${month.budgetUsd}`;
    alerts.notify(
      `budget_month_${spent ? 100 : 80}:${month.key}`,
      spent
        ? `🛑 Monthly model budget spent: ${sums}. Model calls are refused until next month, or until MONTHLY_BUDGET_USD is raised.`
        : `⚠️ 80% of this month's model budget used: ${sums}.`,
      { throttleMs: DAY_MS },
    ).catch(() => {});
  }
}

// Whether a call gave the student an answer: some text, and not a refusal.
// Only such a call uses one of the session's daily turns (AUD-31); every
// call is billed either way. A refusal with partial text doesn't count: the
// route throws the partial away and sends the safe refusal copy.
function hasAnswer(text, stopReason) {
  return stopReason !== 'refusal' && typeof text === 'string' && text.trim() !== '';
}

function messageText(message) {
  const blocks = message && Array.isArray(message.content) ? message.content : [];
  return blocks.map((b) => (b && b.type === 'text' && typeof b.text === 'string' ? b.text : '')).join('');
}

/**
 * Record one settled call. Guarded so a stream that emits error AND end (the
 * SDK does) is counted once.
 *
 * `answered` says whether the call uses a daily turn: the student got an
 * answer (see hasAnswer), or a client Stop came before `message_start`
 * (streamMessage). It is kept on the ledger row, so a restart's hydrate
 * counts the same turns. Omitted → status === 'ok'. A follow-up call never
 * uses one: its turn was counted on the call it follows.
 */
function settle(ctx, { status, usage, error, errorKind: kindOverride = null, estimatedOutputTokens = 0, answered }) {
  if (ctx.settled) return ctx.result;
  ctx.settled = true;
  const gotAnswer = ctx.followUp ? false : typeof answered === 'boolean' ? answered : status === 'ok';
  const durationMs = Date.now() - ctx.startedAt;
  const model = ctx.params.model || 'unknown';
  const norm = normalizeUsage(usage, estimatedOutputTokens);
  // A stream that did not complete only ever saw `message_start`, whose
  // output_tokens is the API's placeholder 1 — the real count arrives in the
  // final message_delta that an aborted/errored stream never gets. Bill at
  // least what was received.
  if (status !== 'ok') {
    norm.output_tokens = Math.max(norm.output_tokens, Number(estimatedOutputTokens) || 0);
  }
  const costUsd = pricing.costUsd(model, norm);
  const errorKind = status === 'ok' ? null : kindOverride || (classifyError(error) === 'unknown' && status === 'aborted' ? 'abort' : (error ? classifyError(error) : status));

  try {
    spendCap.recordUsage({ model, usage: norm, estimatedOutputTokens });
  } catch (e) { logger.warn({ err: e.message }, 'spendCap.recordUsage failed'); }
  try {
    quotas.record({ sessionId: ctx.sessionId, ip: ctx.ip, kind: ctx.kind, usd: costUsd, counted: gotAnswer });
  } catch (e) { logger.warn({ err: e.message }, 'quotas.record failed'); }

  const labels = { route: ctx.route, model };
  metrics.anthropicTokensTotal.inc({ ...labels, kind: 'input' }, norm.input_tokens);
  metrics.anthropicTokensTotal.inc({ ...labels, kind: 'output' }, norm.output_tokens);
  metrics.anthropicTokensTotal.inc({ ...labels, kind: 'cache_read' }, norm.cache_read_input_tokens);
  metrics.anthropicTokensTotal.inc({ ...labels, kind: 'cache_write' }, norm.cache_creation_input_tokens);
  metrics.anthropicCostUsdTotal.inc(labels, costUsd);
  if (status === 'error') {
    metrics.anthropicErrorsTotal.inc({ endpoint: ctx.route, kind: errorKind || 'unknown' });
    noteUpstreamError(errorKind, ctx.route);
  }

  const requestId = callLog.shortString(ctx.requestId) || callLog.shortString(error && error.request_id);
  ctx.heldRow = {
    ts: Date.now(),
    session_id: ctx.sessionId || null,
    ip_hash: hashIp(ctx.ip),
    route: ctx.route,
    kind: ctx.kind,
    model,
    input_tokens: norm.input_tokens,
    output_tokens: norm.output_tokens,
    cache_read_tokens: norm.cache_read_input_tokens,
    cache_write_tokens: norm.cache_creation_input_tokens,
    cost_usd: costUsd,
    status,
    error_kind: errorKind,
    duration_ms: durationMs,
    trace_id: ctx.traceId || null,
    answered: gotAnswer,
    call_type: ctx.callType,
    prompt_version: callLog.promptVersion(ctx.params, ctx.promptLabel),
    effort: callLog.effortOf(ctx.params),
    thinking: callLog.thinkingMode(ctx.params),
    max_tokens: callLog.maxTokensOf(ctx.params),
    request_id: requestId,
    ttft_ms: ctx.ttftMs,
    first_event_ms: ctx.firstEventMs,
    thinking_tokens: ctx.thinkingTokens,
    stop_reason: callLog.shortString(ctx.stopReason, 40),
    retry_count: ctx.attempt,
    // Null when nothing was sent (or the mock answered).
    sdk_retries: ctx.sends ? ctx.sends - 1 : null,
    device_hash: hashDevice(ctx.sessionId),
  };
  pendingWrites += 1;
  // What the row still waits for (every cap above has already counted the
  // call). A streamed turn that ended well: the route has its first text to
  // write (a held-back turn's whole reply goes out after the answer guard),
  // so it waits for releaseLedger (see streamMessage). A call whose route
  // said `validates`: it waits for reportValidation, on a reply that came
  // back, or on a stream stopped part way (its partial text may be used).
  ctx.waitsForRelease = Boolean(ctx.timing) && status === 'ok';
  ctx.waitsForValidation = ctx.validates && !ctx.validationReported
    && (status === 'ok' || (status === 'aborted' && ctx.streaming));
  flushWhenReady(ctx);

  checkBudgetAlerts();
  ctx.result = { usage: norm, costUsd, status, errorKind, durationMs, answered: gotAnswer };
  return ctx.result;
}

// The longest a streamed turn's ledger row waits for its route to say when
// the first text went out. The route releases it as soon as the turn ends;
// this only bounds a route that never does (a bug), so a live process always
// writes the row.
//
// Accepted gap: while a row is held (normally the answer guard's rewrite and
// the reply's saveMessage, a few seconds) it exists only in memory. A clean
// drain waits for it (pendingLedgerWrites counts it), but a CRASH in that
// window loses the row, so after the restart the quota and spend-cap
// read-backs miss that one turn and its cost; during a deploy overlap the
// other instance's read-back misses it until it is written. The in-memory
// caps of the live process counted it at settle either way. Writing at
// settle and updating the two timing columns later would close the gap at
// the price of a second write per turn.
const LEDGER_HOLD_MAX_MS = 5 * 60_000;
// The same bound for a row that waits only for reportValidation: the route
// checks the reply in the same request, normally in the same tick. The gap
// above holds for these rows too.
const VALIDATION_HOLD_MAX_MS = 10_000;

// Write the row now, or hold it (bounded) for what it still waits for.
function flushWhenReady(ctx) {
  if (!ctx.heldRow) return;
  if (!ctx.waitsForRelease && !ctx.waitsForValidation) { flushLedgerRow(ctx); return; }
  if (ctx.holdTimer) clearTimeout(ctx.holdTimer);
  ctx.holdTimer = setTimeout(() => flushLedgerRow(ctx), ctx.waitsForRelease ? LEDGER_HOLD_MAX_MS : VALIDATION_HOLD_MAX_MS);
  if (typeof ctx.holdTimer.unref === 'function') ctx.holdTimer.unref();
}

function releaseLedger(ctx) {
  ctx.waitsForRelease = false;
  flushWhenReady(ctx);
}

// The route's check of the reply: a short code (lib/callLog.validationCode),
// or null for "nothing was checked". The first report counts. One that comes
// after the row was written changes nothing. True when it was recorded.
function reportValidation(ctx, code) {
  if (ctx.validationReported || (ctx.settled && !ctx.heldRow)) return false;
  ctx.validationReported = true;
  ctx.validation = callLog.validationCode(code);
  ctx.waitsForValidation = false;
  flushWhenReady(ctx);
  return true;
}

// One line per call, with the row's fields. No session id, address hash or
// device hash: "Delete my data" removes the ledger row and can't reach a log
// line. trace_id finds the row while it exists.
function logCall(row) {
  const { ts, session_id, ip_hash, device_hash, ...fields } = row;
  logger.info(fields, 'model call');
}

// Write a settled call's row once, with the route's timing (first_token_ms,
// held_back) and validation read at write time. pendingWrites was counted at
// settle.
function flushLedgerRow(ctx) {
  if (!ctx.heldRow) return;
  const row = ctx.heldRow;
  ctx.heldRow = null;
  if (ctx.holdTimer) { clearTimeout(ctx.holdTimer); ctx.holdTimer = null; }
  row.validation = ctx.validation;
  const t = ctx.timing;
  if (t && typeof t === 'object') {
    const ms = Number(t.firstTokenMs);
    row.first_token_ms = t.firstTokenMs != null && Number.isFinite(ms) && ms >= 0 ? Math.round(ms) : null;
    row.held_back = typeof t.heldBack === 'boolean' ? t.heldBack : null;
  }
  try { logCall(row); } catch { /* the ledger row matters more */ }
  if (!db || typeof db.recordUsage !== 'function') { pendingWrites -= 1; return; }
  Promise.resolve()
    .then(() => db.recordUsage(row))
    .catch((e) => logger.warn({ err: e.message }, 'usage ledger write failed'))
    .finally(() => { pendingWrites -= 1; });
}

// `followUp: true` marks a second call for a student turn that an earlier
// call already counted (the answer guard's rewrite, the quiz asked again):
// one message the student sent is one turn, however many calls it took. The
// call is still billed, and every other cap still applies to it.
//
// For the call log (none of these reach the API):
//   callType   what the call is for, from callLog.CALL_TYPES.
//   attempt    our own retries: 0 for the first ask, 1 for the next…
//              (the SDK's hidden retries are counted apart: countedFetch).
//   validates  the route will call reportValidation on the result, so the
//              row waits for it (VALIDATION_HOLD_MAX_MS at most).
//   promptVersion  lib/callConfig's name for the prompt; the row's
//              prompt_version puts it in front of the hash.
function beginCall({ route, kind = 'chat', sessionId = null, ip = null, traceId = null, params, followUp = false, timing = null, callType, attempt = 0, validates = false, promptVersion = null }) {
  if (!params || typeof params !== 'object') throw new TypeError('claudeCall: params required');
  // Check + acquire in one synchronous step (no await between them): this is
  // what actually enforces the in-flight caps and catches a quota crossed
  // while the route was doing its DB work after its early gate.
  const verdict = quotas.check({ sessionId, ip, kind, counted: !followUp });
  if (!verdict.ok) throw new QuotaError(verdict);
  quotas.acquire(ip);
  metrics.inflightStreams.inc();
  return {
    route: route || 'unknown',
    kind,
    sessionId,
    ip,
    traceId,
    params,
    followUp: Boolean(followUp),
    // streamMessage only: the route's { firstTokenMs, heldBack } (mutable;
    // read when the ledger row is written).
    timing: timing && typeof timing === 'object' ? timing : null,
    callType: callLog.callType(callType),
    promptLabel: promptVersion,
    attempt: Number.isInteger(attempt) && attempt > 0 ? attempt : 0,
    streaming: false,
    // Filled in as the call goes, so a call that fails keeps what it knew.
    requestId: null,
    sends: 0, // requests the SDK made for this call
    lastTry: null, // how the latest one went (countedFetch)
    stopReason: null,
    thinkingTokens: null,
    ttftMs: null,
    firstEventMs: null,
    validates: Boolean(validates),
    validation: null,
    validationReported: false,
    waitsForRelease: false,
    waitsForValidation: false,
    heldRow: null,
    holdTimer: null,
    startedAt: Date.now(),
    settled: false,
    released: false,
    result: null,
  };
}

function endCall(ctx) {
  if (ctx.released) return;
  ctx.released = true;
  try { quotas.release(ctx.ip); } catch { /* never let accounting throw */ }
  metrics.inflightStreams.dec();
}

// The SDK's per-request options. `maxRetries` (its hidden retries of a failed
// request; the SDK's own default is 2) and `timeoutMs` (how long it waits for
// one; init's `timeout` by default) only when the caller gives them.
function requestOptions({ signal, maxRetries, timeoutMs }) {
  const options = {};
  if (signal) options.signal = signal;
  if (Number.isInteger(timeoutMs) && timeoutMs > 0) options.timeout = timeoutMs;
  if (Number.isInteger(maxRetries) && maxRetries >= 0) options.maxRetries = maxRetries;
  return Object.keys(options).length ? options : undefined;
}

// The most an image costs after the API's resize (about 1.15 megapixels at
// width × height / 750 tokens), for the estimate below.
const IMAGE_BLOCK_TOKENS = 1600;

function contentText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content.map((b) => (b && typeof b.text === 'string' ? b.text : '')).join('');
}

/**
 * What a non-streaming call had sent when it was aborted: the API returns
 * no usage for it, so this is estimated from the request (lib/pricing's
 * characters-per-token rule). The system prompt through its first cached
 * block (the byte-stable static prefix every call shares, which the call a
 * follow-up follows read seconds before) counts as cache reads; the rest,
 * the dynamic block and the thread, as uncached input. No reply came back,
 * so no output.
 */
function estimateSentUsage(params) {
  const system = Array.isArray(params.system) ? params.system : [{ type: 'text', text: contentText(params.system) }];
  const firstCached = system.findIndex((b) => b && b.cache_control);
  const cachedText = contentText(system.slice(0, firstCached + 1));
  const messages = Array.isArray(params.messages) ? params.messages : [];
  const restText = contentText(system.slice(firstCached + 1)) + messages.map((m) => contentText(m && m.content)).join('');
  const images = messages.reduce((n, m) => n + (m && Array.isArray(m.content) ? m.content.filter((b) => b && b.type === 'image').length : 0), 0);
  return {
    input_tokens: pricing.estimateTokens(restText, params.model) + images * IMAGE_BLOCK_TOKENS,
    output_tokens: 0,
    cache_read_input_tokens: cachedText ? pricing.estimateTokens(cachedText, params.model) : 0,
    cache_creation_input_tokens: 0,
  };
}

/**
 * Non-streaming call. Resolves with the SDK message; usage is settled either
 * way. Rethrows the SDK error after accounting so routes keep their own
 * error envelopes. The message carries `accounting()` (not enumerable), the
 * settled result a stream's accounting() gives: its `answered` says whether
 * this call used the turn, for a route that may ask again. It also carries
 * `reportValidation(code)` (see beginCall's `validates`). A thrown error
 * carries the same `accounting()`, so a caller can see what a failed or
 * aborted call was billed.
 *
 * `signal` (AbortSignal) is forwarded to the SDK: the route aborts it when
 * the student goes away (the answer guard's rewrite runs after the reply's
 * stream has ended, so the stream's own abort can't reach it). An aborted
 * call settles as status 'aborted' with error_kind 'client_abort' (or
 * 'timeout' for an AbortSignal.timeout), which is billed but is not an
 * upstream error: no error metric, no burst alert, not an error in the
 * founder's stats. It uses no turn. It is billed for what it had sent
 * (estimateSentUsage), so the dollar caps still see it, and $0 when the
 * signal was aborted before the call, since the SDK then sends nothing.
 */
async function createMessage(opts) {
  const ctx = beginCall({ ...opts, timing: null });
  const { signal } = opts;
  const goneBeforeSend = Boolean(signal && signal.aborted);
  try {
    const message = await currentCall.run(ctx, () => getClient().messages.create(ctx.params, requestOptions(opts)));
    ctx.requestId = message && message._request_id;
    ctx.stopReason = message && message.stop_reason;
    ctx.thinkingTokens = callLog.thinkingTokensOf(message && message.usage);
    settle(ctx, {
      status: 'ok',
      usage: message && message.usage,
      answered: hasAnswer(messageText(message), message && message.stop_reason),
    });
    if (message && typeof message === 'object') {
      Object.defineProperty(message, 'accounting', { value: () => ctx.result, configurable: true });
      Object.defineProperty(message, 'reportValidation', { value: (code) => reportValidation(ctx, code), configurable: true });
    }
    return message;
  } catch (err) {
    if (signal && signal.aborted) {
      // The SDK's APIUserAbortError is named 'Error', so classifyError would
      // call this an upstream error.
      settle(ctx, {
        status: 'aborted',
        usage: goneBeforeSend ? null : estimateSentUsage(ctx.params),
        errorKind: signal.reason && signal.reason.name === 'TimeoutError' ? 'timeout' : 'client_abort',
        answered: false,
        error: err,
      });
    } else {
      settle(ctx, { status: classifyError(err) === 'abort' ? 'aborted' : 'error', error: err, answered: false });
    }
    // The error carries the same accounting() a message does: what the
    // ledger billed for this call (an aborted call's estimateSentUsage).
    if (err && typeof err === 'object') {
      try { Object.defineProperty(err, 'accounting', { value: () => ctx.result, configurable: true }); } catch { /* frozen error */ }
    }
    throw err;
  } finally {
    endCall(ctx);
  }
}

/**
 * Streaming call. Returns the SDK MessageStream with accounting listeners
 * already attached; callers add their own 'text' / 'end' / 'error' / 'abort'
 * listeners as before. `signal` (AbortSignal) is forwarded to the SDK.
 *
 * `timing` (optional, the chat route's streamed turns): a mutable
 * { firstTokenMs, heldBack } the route fills in as the turn goes. It lands
 * on the ledger row as first_token_ms / held_back. A stream that errors or
 * aborts is written at once (whatever the route had recorded by then); one
 * that ends well waits for `stream.releaseLedger()`, which the route calls
 * when the turn is over, because a held-back turn's text goes out only
 * after the answer guard. releaseLedger is idempotent, and the row is
 * written after LEDGER_HOLD_MAX_MS regardless. The caps count the call at
 * settle either way; only the row waits.
 *
 * `stream.reportValidation(code)` puts the route's check of the reply on the
 * row; call it before releaseLedger, or pass `validates: true` so the row
 * waits for it.
 *
 * Two different first-token times: `timing.firstTokenMs` is the route's (the
 * first text written to the student's socket); ttft_ms, measured here for
 * every stream, is the API's (from sending the request to its first text,
 * the SDK's retries and their waits included).
 */
function streamMessage(opts) {
  const ctx = beginCall(opts);
  ctx.streaming = true;
  const { signal } = opts;
  const sentAt = Date.now();
  let stream;
  try {
    stream = currentCall.run(ctx, () => getClient().messages.stream(ctx.params, requestOptions(opts)));
  } catch (err) {
    settle(ctx, { status: 'error', error: err });
    endCall(ctx);
    throw err;
  }

  let startUsage = null;
  let finalUsage = null;
  let stopReason = null;
  let received = '';

  stream.on('streamEvent', (ev) => {
    if (ctx.firstEventMs == null) {
      ctx.firstEventMs = Date.now() - sentAt;
      ctx.requestId = stream.request_id;
    }
    if (ev && ev.type === 'message_start' && ev.message && ev.message.usage) startUsage = ev.message.usage;
    // The SDK (0.39) copies only stop_reason and output_tokens from the last
    // message_delta to the final message: the thinking tokens are read here.
    if (ev && ev.type === 'message_delta') {
      if (ev.delta && ev.delta.stop_reason) ctx.stopReason = ev.delta.stop_reason;
      const thinking = callLog.thinkingTokensOf(ev.usage);
      if (thinking != null) ctx.thinkingTokens = thinking;
    }
  });
  stream.on('text', (t) => {
    if (ctx.ttftMs == null && t) ctx.ttftMs = Date.now() - sentAt;
    received += t;
  });
  stream.on('message', (m) => {
    if (m && m.usage) finalUsage = m.usage;
    if (m && m.stop_reason) { stopReason = m.stop_reason; ctx.stopReason = m.stop_reason; }
  });
  // Turns (AUD-31): an upstream error or the route's own watchdog is our
  // failure, so it never uses a turn, whatever had streamed. A client Stop
  // uses one once the student has seen some text, AND when it lands before
  // `message_start`: that call has no usage to bill (it settles at $0, so no
  // dollar cap sees it), and if it used no turn either, a script that
  // cancels every request at once would be bounded by the per-minute
  // limiters alone (review of AUD-31). A Stop between `message_start` and
  // the first text uses no turn; its input is billed.
  stream.on('error', (err) => {
    // Connected but failed before any event: the response had its id.
    if (!ctx.requestId) ctx.requestId = stream.request_id;
    settle(ctx, { status: 'error', usage: startUsage, error: err, estimatedOutputTokens: pricing.estimateTokens(received, ctx.params.model), answered: false });
    endCall(ctx);
  });
  stream.on('abort', () => {
    // The route aborts through `signal` only from its own watchdogs; any
    // other abort is the client going away (Stop, app backgrounded), which
    // is billed but is not an error in the founder's stats.
    const errorKind = signal && signal.aborted ? 'timeout' : 'client_abort';
    if (!ctx.requestId) ctx.requestId = stream.request_id;
    settle(ctx, {
      status: 'aborted',
      usage: startUsage,
      errorKind,
      estimatedOutputTokens: pricing.estimateTokens(received, ctx.params.model),
      answered: errorKind === 'client_abort' && (hasAnswer(received, stopReason) || !startUsage),
    });
    endCall(ctx);
  });
  stream.on('end', () => {
    if (!(stream.errored || stream.aborted)) {
      settle(ctx, {
        status: 'ok',
        usage: finalUsage || startUsage,
        estimatedOutputTokens: pricing.estimateTokens(received, ctx.params.model),
        answered: hasAnswer(received, stopReason),
      });
    }
    endCall(ctx);
  });

  // Expose the accounting result for callers that want it after 'end'.
  stream.accounting = () => ctx.result;
  stream.releaseLedger = () => releaseLedger(ctx);
  stream.reportValidation = (code) => reportValidation(ctx, code);
  return stream;
}

/**
 * A stored photo upload (POST /api/images) on the same ledger: not a model
 * call, but the day's photos have caps per session and per network, and
 * this row is what a restart counts them from (kind 'image', $0, answered,
 * its size in `bytes`). The route has already counted it in lib/quotas
 * (reserveImage); this writes the durable copy, with the address hashed.
 */
function recordImageUpload({ route = '/api/images', sessionId = null, ip = null, traceId = null, bytes = 0 } = {}) {
  writeLedgerRow({
    session_id: sessionId || null,
    ip_hash: hashIp(ip),
    route,
    kind: 'image',
    trace_id: traceId || null,
    answered: true,
    bytes,
  });
}

/**
 * A network's new session and its stored content reports, on the same
 * ledger, so a restart can count the network's day (IP_DAILY_NEW_SESSIONS,
 * IP_DAILY_REPORTS). The row is the network's, not the student's: kind
 * 'session' / 'report', $0, the hashed address and no session id, and
 * answered = 0, so it is never a turn. lib/quotas has already counted it.
 * Without an address there is no network to count, and nothing is written.
 *
 * Its time is the start of the product day, not the moment: the count is
 * all a restart needs (networkUsageSince reads ts >= that start), and the
 * moment would say when an erased session first appeared or filed its
 * report. The scheduler deletes these rows after two days
 * (NETWORK_COUNT_RETENTION_DAYS).
 */
// 'debate_web_start': a Daily Debate started from the web, for the
// network's IP_DAILY_DEBATE_WEB_STARTS (lib/quotas.noteWebDebateStart).
const NETWORK_EVENT_KINDS = new Set(['session', 'report', 'debate_web_start']);
function recordNetworkEvent(kind, { route, ip = null } = {}) {
  const ipHash = hashIp(ip);
  if (!ipHash || !NETWORK_EVENT_KINDS.has(kind)) return;
  writeLedgerRow({ ts: productDay.startOfDayMs(), session_id: null, ip_hash: ipHash, route: route || 'unknown', kind, trace_id: null, answered: false });
}

// A $0 ledger row that is not a model call, stamped now unless `row.ts`
// says otherwise. The drain waits for it.
function writeLedgerRow(row) {
  if (!db || typeof db.recordUsage !== 'function') return;
  pendingWrites += 1;
  Promise.resolve()
    .then(() => db.recordUsage({ ts: Date.now(), model: null, cost_usd: 0, status: 'ok', ...row }))
    .catch((e) => logger.warn({ err: e.message }, 'usage ledger write failed'))
    .finally(() => { pendingWrites -= 1; });
}

/**
 * A chat or lesson turn the server refused before any model call (kill
 * switch, spend cap, a daily or per-minute limit, a network's cap, busy,
 * restarting), on the same ledger: status 'refused', the refusal code in
 * error_kind, $0, answered = 0, the session id (null when the route says
 * the server has never seen it) and the hashed address. A row with no
 * session id is a network row: day-stamped and kept two days (below). It feeds only the
 * founder's refusal counts: db.js leaves refused rows out of every quota
 * read-back, the spend cap, the call and error counts, and activity (DAU,
 * cohorts). Nothing in lib/quotas or lib/spendCap is touched here.
 *
 * Bounded, because a refused client can keep asking: at most
 * REFUSAL_ROWS_PER_KEY rows per session (or, without one, per network) per
 * code per product day, and REFUSAL_ROWS_PER_DAY in all. Past those the
 * refusal still happens; it just isn't written again. Returns true when a
 * row was queued.
 */
const REFUSAL_ROWS_PER_KEY = 30;
const REFUSAL_ROWS_PER_DAY = 20000;
const refusalCounts = { day: null, total: 0, perKey: new Map() };
function recordRefusal({ route = 'unknown', kind = 'chat', sessionId = null, ip = null, traceId = null, code = 'unknown' } = {}) {
  if (!db || typeof db.recordUsage !== 'function') return false;
  const today = productDay.dayKey();
  if (refusalCounts.day !== today) {
    refusalCounts.day = today;
    refusalCounts.total = 0;
    refusalCounts.perKey.clear();
  }
  const ipHash = hashIp(ip);
  const who = sessionId ? `s:${sessionId}` : ipHash ? `n:${ipHash}` : 'anon';
  const key = `${who}|${code}`;
  const seen = refusalCounts.perKey.get(key) || 0;
  if (seen >= REFUSAL_ROWS_PER_KEY || refusalCounts.total >= REFUSAL_ROWS_PER_DAY) return false;
  refusalCounts.perKey.set(key, seen + 1);
  refusalCounts.total += 1;
  // Without a session id the row belongs to the network, like the network
  // counts (recordNetworkEvent): stamped with the start of the product day,
  // not the moment, no trace id, and deleted after two days with them
  // (db.purgeNetworkCountsBefore). The daily_stats snapshot, written an hour
  // into the next product day, keeps the day's refusal count.
  const networkRow = !sessionId;
  writeLedgerRow({
    ...(networkRow ? { ts: productDay.startOfDayMs() } : {}),
    session_id: sessionId || null,
    ip_hash: ipHash,
    route,
    kind,
    status: 'refused',
    error_kind: String(code || 'unknown').slice(0, 64),
    trace_id: networkRow ? null : traceId || null,
    answered: false,
  });
  return true;
}

/**
 * An error from the model API itself (any SDK error: an HTTP status, a
 * connection failure, an overload), not from our own code. For a route that
 * treats an upstream failure differently from a bug.
 */
function isUpstreamError(err) {
  return err instanceof Anthropic.AnthropicError;
}

/** Model calls currently open (every kind, streaming or not). For the drain. */
function inflight() {
  return quotas.inflight().global;
}

/** Ledger rows not yet written. For the drain. */
function pendingLedgerWrites() {
  return pendingWrites;
}

function __resetForTest() {
  client = null;
  db = null;
  recentErrors = [];
  pendingWrites = 0;
  refusalCounts.day = null;
  refusalCounts.total = 0;
  refusalCounts.perKey.clear();
}

module.exports = {
  init,
  getClient,
  createMessage,
  streamMessage,
  isUpstreamError,
  recordImageUpload,
  recordNetworkEvent,
  recordRefusal,
  REFUSAL_ROWS_PER_KEY,
  REFUSAL_ROWS_PER_DAY,
  classifyError,
  hashIp,
  hashDevice,
  inflight,
  pendingLedgerWrites,
  QuotaError,
  // Older name for the in-flight refusal; same class.
  BusyError: QuotaError,
  __resetForTest,
};
