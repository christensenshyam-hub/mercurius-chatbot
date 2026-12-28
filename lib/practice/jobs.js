'use strict';

/**
 * lib/practice/jobs.js: a practice set as a job that goes on without the
 * student's connection (docs/r2-fixes/CONTRACT-PASS1.md section 4).
 *
 *   createJobs(deps) → {
 *     find(sessionId, requestId)     the job this request already made, or null
 *     create({ sessionId, requestId, set, ip, traceId })
 *                                    → { job, start }: the row is saved; no
 *                                    model call is made before start()
 *     read(jobId, sessionId)         the job's row, or null (unknown, or
 *                                    another session's). Picks the job up
 *                                    when nobody is working on it.
 *     view(job)                      the row as GET /api/practice/jobs/:id sends it
 *     watch(jobId, listener)         listener() after every change made here, and
 *                                    listener(frame) for a checking frame; → { stop }
 *     auditing(jobId)                the questions whose explanation is being
 *                                    written and audited here right now
 *     explanationFor(item, sessionId)  the audited explanation of an opened item,
 *                                    or null
 *     isLocal(jobId)                 is this process working on it?
 *     cancel(jobId, sessionId)       → the status it has now, or null
 *     forgetSession(sessionId)       an erase: stops its jobs at once
 *     sweep() / startSweep() / drain() / active()
 *   }
 *
 * How a set is written: the first question alone, saved, then the rest two
 * at a time (three in a set of more than five). A question that fails twice
 * is dropped: `short`. The job fails only when there is no question at all.
 *
 * Who works on it: the process whose id is in lease_owner, until
 * lease_until. It renews the lease while it works, and every write is a
 * conditional UPDATE on that owner and on status 'running'. So after a
 * restart the job goes on elsewhere once the lease is over (claimed at boot,
 * by the sweep, or by the student's next read), a cancel or an erase from any
 * process ends it, and two processes never both write a question. An erased
 * row takes no late write: there is nothing left to update.
 *
 * A question whose answer code computed is sent with the computed steps as
 * its explanation. The model's own explanation, written from the computed
 * values and audited, comes behind it and is kept in the row, sealed; grading
 * reads it there (`explanationFor`) and has the steps without it. The job is
 * 'running' until those calls are over; { type: 'checking', index } goes to the
 * watchers when one starts and { type: 'checking_done', index } when it is over.
 *
 * What stops it: cancel, an erase, or its deadline (120 s from its creation,
 * restarts included). The kill switch, the spend cap and the coach switch are
 * looked at before every call (lib/practice/queue): the job then ends with
 * what it has. A deploy does not end it: this process finishes the questions
 * in flight, gives the lease back, and the next process goes on. A crisis
 * hand-off in a reply ends it whatever else was stopping it, here or in the
 * next process.
 *
 * The row holds item tokens (sealed), never a readable question, and the
 * request (which can hold the student's own problem) only while the job runs.
 */

const crypto = require('crypto');
const { createSet, createTurn, publicFromToken, setError } = require('./author');
const { sealExplanation, openExplanation } = require('./grade');
const { callConfig } = require('../callConfig');

const JOB_MS = 120_000;
const SAVE_TRIES = 3;
const SAVE_PAUSE_MS = 300;
const ID_RE = /^[A-Za-z0-9_-]{16,64}$/;

const sleep = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });
const parsed = (json, fallback) => { try { return JSON.parse(json) ?? fallback; } catch { return fallback; } };

function createJobs({
  db, author, queue, logger, count = () => {}, hydrate = async () => {}, isDraining = () => false,
  messages, now = Date.now, jobMs = JOB_MS, leaseMs = 20_000, sweepMs = 5_000,
}) {
  const owner = crypto.randomBytes(9).toString('base64url');
  const live = new Map(); // jobId → run
  const watchers = new Map(); // jobId → Set(listener)
  let sweepTimer = null;

  const notify = (jobId, frame) => { for (const listener of [...(watchers.get(jobId) || [])]) listener(frame); };
  const log = (run, extra = {}) => ({ job: run.id.slice(0, 8), traceId: run.traceId, ...extra });

  // -------------------------------------------------------------------------
  // One job, while this process works on it
  // -------------------------------------------------------------------------
  function newRun(row) {
    const request = parsed(row.request, null);
    if (!request || !Array.isArray(request.slots)) return null;
    const items = new Map(parsed(row.items, []).map((it) => [it.index, it]));
    const given = [...items.values()].map((it) => publicFromToken(it.token, row.session_id)).filter(Boolean).map((it) => it.question);
    return {
      id: row.job_id,
      sessionId: row.session_id,
      ip: null,
      traceId: null,
      request,
      items,
      dropped: new Map(parsed(row.dropped, []).map((d) => [d.index, d.rule])),
      set: createSet(given),
      turn: createTurn(Boolean(row.turn_used)),
      deadlineAt: row.deadline_at,
      abort: new AbortController(),
      // Why no more questions are started: a code, 'lost' (another owner,
      // cancelled or erased) or 'handover' (this process is going away).
      stop: null,
      saving: Promise.resolve(true),
      behind: [], // the explanations being written
      auditing: new Set(), // of which questions, right now
    };
  }

  const inCrisis = (run) => [...run.dropped.values()].includes('crisis');

  // The first reason stands, except that a crisis hand-off replaces any other
  // and nothing replaces 'lost'. At the deadline and at a hand-over nothing is
  // aborted here: a call has the job's deadline itself (lib/structured), and
  // run.abort means the student left.
  function stop(run, why) {
    if (run.stop === null || why === 'lost' || (why === 'crisis' && run.stop !== 'lost')) run.stop = why;
    if (why !== 'handover' && why !== 'timeout') run.abort.abort();
  }

  /** One write at a time, each with everything the job has by then. → was it saved? */
  function save(run) {
    run.saving = run.saving.then(async () => {
      if (run.stop === 'lost') return false;
      for (let tries = 1; ; tries += 1) {
        try {
          const saved = await db.savePracticeJob(run.id, owner, {
            items: JSON.stringify([...run.items.values()].sort((a, b) => a.index - b.index)),
            dropped: JSON.stringify([...run.dropped].map(([index, rule]) => ({ index, rule }))),
            turnUsed: run.turn.used,
            leaseUntil: now() + leaseMs,
            now: now(),
          });
          if (!saved) stop(run, 'lost');
          return saved;
        } catch (err) {
          logger.warn(log(run, { err: err.message, tries }), 'practice job: a write failed');
          if (tries >= SAVE_TRIES) { stop(run, 'lost'); return false; }
          await sleep(SAVE_PAUSE_MS * tries);
        }
      }
    });
    return run.saving;
  }

  async function renew(run) {
    try {
      if (!(await db.renewPracticeJob(run.id, owner, now() + leaseMs))) stop(run, 'lost');
    } catch (err) {
      // The next beat tries again; a lease that runs out is claimed by
      // whoever gets to it, and this process's next write says so.
      logger.warn(log(run, { err: err.message }), 'practice job: the lease was not renewed');
    }
  }

  const accounting = (run) => ({ route: '/api/practice/jobs', sessionId: run.sessionId, ip: run.ip, traceId: run.traceId });

  /** Has a checked question's explanation written, without holding anything up: the student has the question already. */
  function explainBehind(run, made) {
    if (made.ex === null && !run.stop) run.behind.push(explain(run, made));
  }

  async function explain(run, made) {
    const { index } = made;
    // For the wait and the call together: the steps are there meanwhile.
    const deadlineAt = Math.min(run.deadlineAt, now() + callConfig('practice_explain').timeouts.totalMs);
    try {
      const result = await queue.run({
        ip: run.ip, sessionId: run.sessionId, counted: () => false, signal: run.abort.signal, deadlineAt,
      }, () => author.writeExplanation({
        itemToken: made.token,
        signal: run.abort.signal,
        deadlineAt,
        onStart: () => { run.auditing.add(index); notify(run.id, { type: 'checking', index }); },
        call: accounting(run),
      }));
      // Nothing to keep when the job was stopped. After a deploy, a process that
      // goes on with the job asks again; in a finished one the steps stay.
      if (run.abort.signal.aborted || ['aborted', 'restarting'].includes(result.rule)) return;
      made.ex = (result.status === 'ok' && sealExplanation({ itemToken: made.token, text: result.text, sessionId: run.sessionId })) || '';
      await save(run);
    } catch (err) {
      logger.error(log(run, { err: err.message, errClass: err.name }), 'practice job: an explanation failed on an error');
    } finally {
      if (run.auditing.delete(index)) notify(run.id, { type: 'checking_done', index });
    }
  }

  async function writeOne(run, slot) {
    // A skill the model said it can't write on is not asked about again.
    const key = slot.planIndex ?? 0;
    const sameSkill = run.request.slots.filter((s) => (s.planIndex ?? 0) === key).map((s) => s.index);
    const hopeless = sameSkill.some((i) => run.dropped.get(i) === 'cannot_generate') && !sameSkill.some((i) => run.items.has(i));
    let result = hopeless ? { status: 'failed', rule: 'cannot_generate' } : null;
    while (!result || result.rule === 'quota') {
      // 'quota': the room was gone between the queue and the call. Back in line.
      if (run.stop) return;
      result = await queue.run({
        ip: run.ip,
        sessionId: run.sessionId,
        first: run.items.size === 0,
        counted: run.turn.counted,
        signal: run.abort.signal,
        deadlineAt: run.deadlineAt,
      }, () => author.writeQuestion({
        slot,
        seed: run.id,
        basis: run.request.basis,
        origin: run.request.origin,
        set: run.set,
        turn: run.turn,
        signal: run.abort.signal,
        deadlineAt: run.deadlineAt,
        call: accounting(run),
        jobId: run.id,
      }));
    }
    if (result.status === 'ok') {
      if (run.abort.signal.aborted) return;
      // `ex`, on a checked question only: null until its explanation is written,
      // then that (sealed), or '' when the computed steps stay.
      const made = { index: slot.index, ...(slot.planIndex === null ? {} : { planIndex: slot.planIndex }), token: result.itemToken, ...(result.checked ? { ex: null } : {}) };
      run.items.set(slot.index, made);
      if (await save(run)) {
        notify(run.id);
        explainBehind(run, made);
      }
      return;
    }
    switch (result.rule) {
      case 'aborted': return;
      case 'restarting': stop(run, 'handover'); return;
      case 'service_disabled': case 'spend_cap': case 'coach_disabled': case 'daily_limit':
        if (run.stop === null) run.stop = result.rule; // questions in flight may finish
        return;
      default:
    }
    if (run.stop === 'lost') return;
    run.dropped.set(slot.index, result.rule);
    if (result.rule === 'crisis') stop(run, 'crisis');
    await save(run);
  }

  /** writeOne, with a bug kept to its own question. */
  async function write(run, slot) {
    try {
      await writeOne(run, slot);
    } catch (err) {
      logger.error(log(run, { err: err.message, errClass: err.name }), 'practice job: a question failed on an error');
      run.dropped.set(slot.index, 'other');
      await save(run);
    }
  }

  async function finish(run) {
    await run.saving;
    if (run.stop === 'lost') return;
    const missing = run.request.slots.length - run.items.size - run.dropped.size;
    const crisis = inCrisis(run);
    if (run.stop === 'handover' && missing > 0 && !crisis) {
      // With the turn: a first try that failed used it and saved nothing.
      await db.releasePracticeJob(run.id, owner, run.turn.used);
      logger.info(log(run, { items: run.items.size, missing }), 'practice job handed over');
      return;
    }
    const status = run.items.size ? 'done' : 'failed';
    const why = run.stop && run.stop !== 'handover' ? run.stop : setError([...run.dropped.values()]);
    const saved = await db.finishPracticeJob(run.id, owner, { status, error: status === 'failed' ? why : null, crisis, now: now() });
    if (!saved) return;
    const short = run.items.size < run.request.slots.length;
    count(crisis ? 'crisis' : status === 'failed' ? why : short ? 'short' : 'ok');
    logger.info(log(run, { status, items: run.items.size, requested: run.request.slots.length, stop: run.stop, reasons: [...new Set(run.dropped.values())] }), 'practice job ended');
  }

  async function work(run) {
    const beat = setInterval(() => { void renew(run); }, Math.max(20, Math.floor(leaseMs / 3)));
    beat.unref();
    const limit = setTimeout(() => stop(run, 'timeout'), Math.max(0, run.deadlineAt - now()));
    try {
      // Also the last look before the first call: an erase or a cancel that
      // came in since the row was written leaves nothing to renew.
      await renew(run);
      const todo = run.request.slots.filter((s) => !run.items.has(s.index) && !run.dropped.has(s.index));
      if (isDraining()) stop(run, 'handover');
      // Saved by a process that went away before it could end the job.
      if (inCrisis(run)) stop(run, 'crisis');
      for (const made of run.items.values()) explainBehind(run, made);
      // The first question alone: the student starts on it.
      if (!run.items.size && todo.length && !run.stop) await write(run, todo.shift());
      const lane = async () => { while (todo.length && !run.stop) await write(run, todo.shift()); };
      await Promise.all(Array.from({ length: run.request.slots.length > 5 ? 3 : 2 }, lane));
      await Promise.all(run.behind);
      await finish(run);
    } catch (err) {
      // The row keeps its lease until it runs out; then it is picked up again
      // or, past its deadline, ended.
      logger.error(log(run, { err: err.message }), 'practice job: could not be ended');
    } finally {
      clearInterval(beat);
      clearTimeout(limit);
      live.delete(run.id);
      notify(run.id);
    }
  }

  // -------------------------------------------------------------------------
  // Picking a job up
  // -------------------------------------------------------------------------
  async function resume(jobId) {
    if (isDraining() || live.has(jobId)) return false;
    if (!(await db.claimPracticeJob(jobId, owner, now(), now() + leaseMs))) return false;
    const row = await db.getPracticeJob(jobId);
    const run = row && newRun(row);
    if (!run) {
      if (row) await db.finishPracticeJob(jobId, owner, { status: 'failed', error: 'api_error', crisis: false, now: now() });
      return false;
    }
    live.set(jobId, run);
    logger.info(log(run, { items: run.items.size, requested: run.request.slots.length }), 'practice job picked up');
    // The address is not kept in the row: from here on only the session's own
    // limits and the global ones apply.
    await hydrate(run.sessionId).catch((err) => logger.warn(log(run, { err: err.message }), 'practice job: the day\'s turns were not read back'));
    void work(run);
    return true;
  }

  async function sweep() {
    if (isDraining()) return 0;
    let picked = 0;
    try {
      for (const jobId of await db.idlePracticeJobs(now(), 50)) if (await resume(jobId)) picked += 1;
    } catch (err) {
      logger.warn({ err: err.message }, 'practice jobs: the sweep failed');
    }
    return picked;
  }

  // -------------------------------------------------------------------------
  // The routes' side
  // -------------------------------------------------------------------------
  async function create({ sessionId, requestId, set, ip = null, traceId = null }) {
    const at = now();
    const jobId = crypto.randomBytes(24).toString('base64url');
    const inserted = await db.createPracticeJob({
      jobId,
      sessionId,
      requestId,
      requested: set.slots.length,
      request: JSON.stringify({ basis: set.basis, origin: set.origin, slots: set.slots }),
      owner,
      leaseUntil: at + leaseMs,
      deadlineAt: at + jobMs,
      now: at,
    });
    const job = await find(sessionId, requestId);
    if (!inserted || !job) return { job, start: () => {} };
    const run = Object.assign(newRun(job), { ip, traceId });
    live.set(jobId, run);
    return { job, start: () => { void work(run); } };
  }

  const find = (sessionId, requestId) => db.findPracticeJob(sessionId, requestId);

  async function read(jobId, sessionId) {
    if (!ID_RE.test(String(jobId))) return null;
    const job = await db.getPracticeJob(jobId);
    if (!job || job.session_id !== sessionId) return null;
    if (job.status === 'running' && job.lease_until < now() && (await resume(jobId))) return db.getPracticeJob(jobId);
    return job;
  }

  function view(job) {
    const items = parsed(job.items, []).flatMap(({ index, planIndex, token }) => {
      const item = publicFromToken(token, job.session_id);
      return item ? [{ ...item, index, ...(planIndex === undefined ? {} : { planIndex }) }] : [];
    });
    return {
      jobId: job.job_id,
      status: job.status,
      requested: job.requested,
      items,
      // While it runs there is nothing to call short yet.
      short: job.status !== 'running' && items.length < job.requested,
      error: job.error ? { code: job.error, message: messages[job.error] || messages.api_error } : null,
      ...(job.crisis ? { crisis: true } : {}),
    };
  }

  function watch(jobId, listener) {
    const set = watchers.get(jobId) || new Set();
    watchers.set(jobId, set.add(listener));
    return {
      stop: () => {
        set.delete(listener);
        if (!set.size && watchers.get(jobId) === set) watchers.delete(jobId);
      },
    };
  }

  async function explanationFor(item, sessionId) {
    if (!item.jb) return null;
    const row = await db.getPracticeJob(item.jb);
    if (!row || row.session_id !== sessionId) return null;
    for (const { ex } of parsed(row.items, [])) {
      const opened = ex && openExplanation(ex, { sessionId });
      if (opened && opened.iid === item.iid) return opened.ex;
    }
    return null;
  }

  async function cancel(jobId, sessionId) {
    if (!ID_RE.test(String(jobId))) return null;
    const cancelled = await db.cancelPracticeJob(jobId, sessionId, now());
    if (cancelled) {
      count('cancelled');
      const run = live.get(jobId);
      if (run) stop(run, 'lost');
      notify(jobId);
      return 'cancelled';
    }
    const job = await db.getPracticeJob(jobId);
    return job && job.session_id === sessionId ? job.status : null;
  }

  function forgetSession(sessionId) {
    for (const run of live.values()) if (run.sessionId === sessionId) stop(run, 'lost');
  }

  function startSweep() {
    if (sweepTimer) return;
    sweepTimer = setInterval(() => { void sweep(); }, sweepMs);
    sweepTimer.unref();
    void sweep();
  }

  /** SIGTERM: no new questions here; what is in flight is finished and saved. */
  function drain() {
    clearInterval(sweepTimer);
    for (const run of live.values()) stop(run, 'handover');
    queue.wake();
  }

  return {
    find, create, read, view, watch, explanationFor, cancel, forgetSession, sweep, startSweep, drain,
    auditing: (jobId) => [...(live.get(jobId)?.auditing || [])],
    isLocal: (jobId) => live.has(jobId),
    active: () => live.size,
  };
}

module.exports = Object.freeze({ createJobs, JOB_MS });
