'use strict';

/**
 * lib/secondTry.js — one more try after a failure that passes by itself: the
 * API overloaded (529), a rate limit, a 5xx, a dropped connection. For the
 * calls with deadlines of ours, where the SDK's own hidden retries are off
 * (lib/callConfig maxRetries 0) and lib/structured, which has its own second
 * try, isn't used: an answer-first turn and practice feedback.
 *
 *   streamTwice({ open, msLeft, blocked, signal })  → a stream
 *   callTwice({ call, msLeft, blocked, signal })    → the call's message
 *
 *   open / call  (attempt) → lib/claudeCall streamMessage / createMessage,
 *                attempt 0 or 1 (the ledger row's retry_count)
 *   msLeft       () → ms until the time limit that applies now, over both
 *                tries. No second try that can't finish in it.
 *   blocked      () → why no call may be made any more, or null (server.js
 *                callsBlocked). Asked before the second try.
 *   signal       AbortSignal, also given to both calls
 *
 * The wait before it is what the API asked for (retry-after), or PAUSE_MS.
 * When it can't help, the first failure is what the caller sees.
 *
 * streamTwice's stream has what the chat route uses of the SDK's: `on` for
 * 'streamEvent', 'text', 'error', 'abort' and 'end', `abort()`, `errored`,
 * `aborted`, `receivedMessages`, and claudeCall's three functions. A failure
 * is retried only while there has been no text: text may be on the student's
 * screen, and an answer never starts twice.
 */

const claudeCall = require('./claudeCall');

const PAUSE_MS = 400;
const MIN_LEFT_MS = 2500;

/** The SDK's own rule for what is worth sending again (core.js shouldRetry). */
function passes(err) {
  if (!claudeCall.isUpstreamError(err) || claudeCall.classifyError(err) === 'abort') return false;
  const told = err.headers && err.headers['x-should-retry'];
  if (told === 'true' || told === 'false') return told === 'true';
  // No status: the connection failed, or the stream broke off.
  return !err.status || err.status === 408 || err.status === 409 || err.status === 429 || err.status >= 500;
}

/** What the API asked for, in ms; 0 when it named nothing readable. */
function askedToWait(err) {
  const headers = err.headers || {};
  const ms = parseFloat(headers['retry-after-ms']);
  if (ms >= 0) return ms;
  const after = headers['retry-after'];
  if (!after) return 0;
  const wait = /^\s*[\d.]+\s*$/.test(after) ? parseFloat(after) * 1000 : Date.parse(after) - Date.now();
  return wait > 0 ? wait : 0;
}

/** Ms to wait before the second try, or null for none. */
function waitFor(err, msLeft) {
  if (!passes(err)) return null;
  const wait = Math.max(PAUSE_MS, askedToWait(err));
  return wait + MIN_LEFT_MS <= msLeft ? wait : null;
}

const NONE = () => null;

function streamTwice({ open, msLeft, blocked = NONE, signal = null }) {
  const listeners = {};
  const emit = (event, ...args) => { for (const fn of listeners[event] || []) fn(...args); };
  let inner = null;
  let errored = false;
  let aborted = false;
  let stopWaiting = null; // set while waiting for the second try

  const fail = (err) => { errored = true; emit('error', err); emit('end'); };

  function follow(stream, attempt) {
    inner = stream;
    let spoke = false;
    let replaced = false;
    stream.on('streamEvent', (ev) => emit('streamEvent', ev));
    stream.on('text', (text) => { spoke = true; emit('text', text); });
    stream.on('error', (err) => {
      const wait = attempt === 0 && !spoke && !signal?.aborted ? waitFor(err, msLeft()) : null;
      if (wait === null) { errored = true; emit('error', err); return; }
      replaced = true;
      again(err, wait);
    });
    stream.on('abort', (err) => { errored = true; aborted = true; emit('abort', err); });
    // The SDK emits 'end' after 'error' and 'abort' too.
    stream.on('end', () => { if (!replaced) emit('end'); });
  }

  function again(err, wait) {
    const over = () => {
      clearTimeout(timer);
      signal?.removeEventListener('abort', stopWaiting);
      stopWaiting = null;
    };
    const timer = setTimeout(() => {
      over();
      if (blocked()) { fail(err); return; }
      let stream;
      try { stream = open(1); } catch { fail(err); return; } // a cap was reached meanwhile
      follow(stream, 1);
    }, wait);
    stopWaiting = () => { over(); errored = true; aborted = true; emit('abort', err); emit('end'); };
    signal?.addEventListener('abort', stopWaiting, { once: true });
  }

  follow(open(0), 0);
  return {
    on(event, fn) { (listeners[event] ||= []).push(fn); return this; },
    abort() { if (stopWaiting) stopWaiting(); else inner.abort(); },
    get errored() { return errored; },
    get aborted() { return aborted; },
    get receivedMessages() { return inner.receivedMessages; },
    accounting: () => inner.accounting(),
    releaseLedger: () => inner.releaseLedger(),
    reportValidation: (code) => inner.reportValidation(code),
  };
}

async function callTwice({ call, msLeft, blocked = NONE, signal = null }) {
  try {
    return await call(0);
  } catch (err) {
    const wait = signal?.aborted ? null : waitFor(err, msLeft());
    if (wait === null) throw err;
    await new Promise((resolve) => {
      const done = () => { clearTimeout(timer); signal?.removeEventListener('abort', done); resolve(); };
      const timer = setTimeout(done, wait);
      signal?.addEventListener('abort', done, { once: true });
    });
    if (signal?.aborted || blocked()) throw err;
    try {
      return await call(1);
    } catch (second) {
      throw second instanceof claudeCall.QuotaError ? err : second;
    }
  }
}

module.exports = Object.freeze({ streamTwice, callTwice, PAUSE_MS, MIN_LEFT_MS });
