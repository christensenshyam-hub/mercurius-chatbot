'use strict';

/**
 * lib/practice/queue.js: practice questions wait for room instead of being
 * refused (docs/r2-fixes/CONTRACT-PASS1.md section 4: "calls beyond the
 * in-flight caps wait in a queue"). A class of 30 that starts practice at
 * once is one address.
 *
 *   createQueue({ quotas, blocked, max, perAddress, pollMs }) → { run, wake, size }
 *
 *   run({ ip, sessionId, first, counted, signal, deadlineAt }, call)
 *     → what `call` resolves, or { status: 'failed', rule, attempts: 0 } when
 *       it was never made: 'aborted', 'timeout', 'daily_limit', or the code
 *       blocked() gave.
 *
 * Its own limits (24 calls at once, 16 for one address) stay under
 * lib/quotas' in-flight caps (80 and 40), so practice never takes the room a
 * chat answer needs. A set's first question goes ahead of every later one:
 * nobody waits for a first question behind somebody else's fifth.
 *
 * blocked() (kill switch, spend cap, draining) and quotas.check run right
 * before each call, in the same tick as the call's own check.
 */

function createQueue({ quotas, blocked = () => null, max = 24, perAddress = 16, pollMs = 250, now = Date.now }) {
  const waiting = [];
  const running = new Map(); // address → calls
  let active = 0;
  let timer = null;

  const never = (rule) => ({ status: 'failed', rule, attempts: 0 });

  function start(job) {
    active += 1;
    if (job.ip) running.set(job.ip, (running.get(job.ip) || 0) + 1);
    const done = () => {
      active -= 1;
      if (job.ip) {
        const left = running.get(job.ip) - 1;
        if (left > 0) running.set(job.ip, left);
        else running.delete(job.ip);
      }
      wake();
    };
    // Called here, not in a later tick: the call takes its own in-flight
    // place before the next one is checked.
    let result;
    try { result = Promise.resolve(job.call()); } catch (err) { result = Promise.reject(err); }
    result.then(job.resolve, job.reject).finally(done);
  }

  /** Starts, refuses or keeps one waiting job. Returns true when it is settled. */
  function settle(job) {
    if (job.signal && job.signal.aborted) { job.resolve(never('aborted')); return true; }
    const stop = blocked();
    if (stop) { job.resolve(never(stop)); return true; }
    if (job.deadlineAt <= now()) { job.resolve(never('timeout')); return true; }
    if (active >= max || (job.ip && (running.get(job.ip) || 0) >= perAddress)) return false;
    const verdict = quotas.check({ sessionId: job.sessionId, ip: job.ip, kind: 'helper', ...(job.counted() ? {} : { counted: false }) });
    if (!verdict.ok) {
      if (verdict.error === 'busy') return false;
      job.resolve(never('daily_limit'));
      return true;
    }
    start(job);
    return true;
  }

  function wake() {
    for (const job of [...waiting].sort((a, b) => Number(b.first) - Number(a.first))) {
      if (settle(job)) waiting.splice(waiting.indexOf(job), 1);
    }
    if (waiting.length && !timer) {
      timer = setInterval(wake, pollMs);
      timer.unref();
    } else if (!waiting.length && timer) {
      clearInterval(timer);
      timer = null;
    }
  }

  function run({ ip = null, sessionId, first = false, counted = () => true, signal = null, deadlineAt }, call) {
    return new Promise((resolve, reject) => {
      const settled = (fn) => (value) => { signal?.removeEventListener('abort', wake); fn(value); };
      signal?.addEventListener('abort', wake, { once: true });
      waiting.push({ ip, sessionId, first, counted, signal, deadlineAt, call, resolve: settled(resolve), reject: settled(reject) });
      wake();
    });
  }

  return { run, wake, size: () => ({ active, waiting: waiting.length }) };
}

module.exports = Object.freeze({ createQueue });
