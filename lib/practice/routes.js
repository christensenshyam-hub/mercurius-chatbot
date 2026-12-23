'use strict';

/**
 * Spec R2 Pass 2: the practice routes (docs/spec-r2/DESIGN.md §6,
 * docs/spec-r2/API.md "Practice"). Mounted by server.js with its own
 * helpers injected (the #151 pattern), so this file has no server state.
 *
 *   POST /api/practice/items     one to five fresh items on ONE skill, or (Pass 3)
 *                                a `plan` over several skills (Quick review,
 *                                Build a test), all in one answer. No chat
 *                                history is read, so there is no "chat too
 *                                short" path; a brand-new session works.
 *                                One call per question, together (one counted
 *                                helper turn for all of them), each with one
 *                                silent second try. Keys, explanations and
 *                                hints are sealed in itemToken. A question whose
 *                                answer code computed (lib/practice/checked)
 *                                also waits here for its written explanation;
 *                                the job sends it at once and has the
 *                                explanation written behind it.
 *   POST /api/practice/jobs      the same request as a job: a job id at once,
 *                                question 1 first, then the rest
 *                                (lib/practice/jobs.js; docs/r2-fixes/
 *                                CONTRACT-PASS1.md section 4). GET /:id,
 *                                GET /:id/events (SSE), POST /:id/cancel. The
 *                                session id is in X-Session-Id.
 *   POST /api/practice/grade     deterministic, no model call (lib/practice/grade).
 *                                `checked` and `steps` say what stands behind
 *                                the explanation; the same on /feedback.
 *   POST /api/practice/feedback  after a graded miss: one Socratic question
 *                                about the first supported error (an automatic
 *                                follow-up call: no turn), then the student's
 *                                replies (a counted helper turn each), same
 *                                limits as "Merc asks" (3 replies, 2 misses in a
 *                                row → the worked explanation). `explain: true`
 *                                returns the sealed worked explanation with no
 *                                model call.
 *
 * Every route answers 503 coach_disabled while COACH_ENABLED is off.
 */

const crypto = require('crypto');
const token = require('../coach/token');
const coachFrames = require('../coach/frames');
const coachIntent = require('../coach/intent');
const homeworkGuard = require('../homeworkGuard');
const { CRISIS_COPY } = require('../safetyCore');
const { answersUnder13 } = require('../underThirteen');
const { Choice, checkTurn, keyOf, looksLikeMarkup } = require('../coach/card');
const { z } = require('zod');
const itemRules = require('./item');
const grade = require('./grade');
const numeric = require('./numeric');
const memory = require('./memory');
const checking = require('./checked');
const { callConfig, callParams } = require('../callConfig');
const { structuredCall: realStructuredCall } = require('../structured');
const { callTwice } = require('../secondTry');
const { readSet, createSet, createTurn, createAuthor, shuffleItem, publicItem, setError } = require('./author');
const { createQueue } = require('./queue');
const { createJobs } = require('./jobs');
const practicePrompt = require('./prompt');

const MAX_FEEDBACK_OPENINGS = 2;
const FEEDBACK_PURPOSE = 'practice-feedback';

// All of /api/practice/items. Its questions are written at the same time, each
// with its own limit for both tries (lib/callConfig practice_item: 30 s), so
// this is only reached when they had to wait for room. The app waits up to
// 55 s for the route (NetworkingKit APIClient.practiceItemsTimeout).
//
// Why there is one call per question: until 2026-12-22 one call wrote the
// whole set, and a question that failed validation needed a repair call for
// which there was often no time left (PROGRESS.md "what caused the
// practice-set failure").
const ITEMS_TOTAL_MS = 45_000;

// GET /api/practice/jobs/:id/events: how often a stream looks at a job that
// another process is working on (a deploy, when two overlap).
const JOB_POLL_MS = 1_000;

// The longest a grade waits for the explanation its job wrote; then it goes
// out with the computed steps the token carries.
const EXPLANATION_WAIT_MS = 1_500;

/** The student left while a set was being written (the response closed). */
class ClientGoneError extends Error {
  constructor() {
    super('client gone');
    this.name = 'ClientGoneError';
  }
}

/** For the logs: the error's class, e.g. "RateLimitError", "QuotaError", "TypeError". */
const errorClass = (err) => (err && err.constructor && err.constructor.name) || typeof err;

const COPY = Object.freeze({
  disabled: "Practice isn't available right now.",
  invalid_result: "Merc couldn't write a good question for that. Try again, or pick another topic.",
  cannot_generate: "Merc can't make a practice question on that. Try another topic.",
  timeout: 'That took too long. Try again.',
  api_error: "Merc couldn't make a question right now. Try again in a moment.",
  item_invalid: "That question isn't available any more. Try a new one.",
  item_stale: "That question is too old to check now. Try a new one.",
  not_graded: 'Answer the question first.',
  nothing_to_coach: 'That answer is right: nothing to fix.',
  not_submitted: 'Feedback for a test comes after you submit it.',
  feedback_limit: 'Open the worked explanation to see the steps.',
  feedback_error: "Merc couldn't look at that answer right now. The worked explanation is still there.",
  coach_invalid: "That question isn't open any more.",
  stale_turn: 'That answer was for an earlier step. Your latest one is already in.',
  coach_closed: 'That question is finished. Try the next one.',
  in_flight: 'That answer is already on its way.',
  job_not_found: "That practice set isn't available any more. Start a new one.",
  // Why a job ended with no question (the refusals before a job have their own).
  coach_disabled: "Practice isn't available right now.",
  service_disabled: 'Mercurius is temporarily paused — please try again soon.',
  spend_cap: "Mercurius has reached today's usage limit and is resting. Please try again tomorrow.",
  daily_limit: "You've reached today's practice limit. It opens again tomorrow.",
  crisis: CRISIS_COPY,
  // Instead of a line that doesn't agree with a computed solution.
  plain_miss: "That doesn't match the worked-out answer.",
  plain_open: "Let's take one smaller step.",
  plain_finished: 'Now compare your steps with the worked solution.',
  // A safety matter typed into the targeted question (not a crisis: that
  // gets the crisis copy): never graded or coached as an answer.
  safety_close: "That sounds like more than an answer to this problem, so Merc won't treat it as one. You can talk it through with Merc in Ask, or with a trusted adult.",
});

const FeedbackOpen = z.object({
  v: z.literal(1),
  verdict: z.string().trim().min(3).max(300),
  question: z.string().trim().min(8).max(240),
  choices: z.array(Choice).min(2).max(3).optional(),
  key: z.unknown().optional(),
}).passthrough();

const FeedbackReply = z.object({
  v: z.literal(1),
  assessment: z.enum(['correct', 'partial', 'incorrect', 'unsure', 'unclear', 'merc_wrong']),
  outcome: z.enum(['continue', 'finish', 'explain']),
  verdict: z.string().trim().min(3).max(600),
  question: z.string().trim().min(8).max(240).optional(),
  choices: z.array(Choice).min(2).max(3).optional(),
  key: z.unknown().optional(),
}).passthrough();

function readJson(text) {
  const raw = String(text || '').trim();
  try { return JSON.parse(raw); } catch { /* fall through */ }
  const m = raw.match(/\{[\s\S]*\}/);
  if (!m) return null;
  try { return JSON.parse(m[0]); } catch { return null; }
}

/** Does `text` give away the item's solution? (feedback leads; it never tells) */
function givesAway(text, item) {
  if (!text) return false;
  if (item.rt === 'single_choice') {
    const c = (item.ch || []).find((x) => x.id === item.k.choiceId);
    return Boolean(c) && itemRules.includesPhrase(text, c.label);
  }
  const answer = { value: item.k.value, unit: item.k.unit || '', tolerance: item.k.tolerance };
  if (itemRules.statesNumericAnswer(text, answer)) return true;
  // A unitless key: "x = 4", "is 4?" give it away.
  if (!answer.unit) {
    const s = String(text).replace(/[−–]/g, '-');
    const re = /(?:=|\bis|\bequals)\s*(-?\d[\d,]*(?:\.\d+)?)/gi;
    let m;
    while ((m = re.exec(s))) {
      const p = numeric.parse(m[1]);
      if (p.ok && numeric.within(p.value, answer.value, numeric.normalizeTolerance(answer.value, answer.tolerance))) return true;
    }
  }
  return false;
}

/** The next feedback question when it passes the coaching rules and gives nothing away. */
function feedbackQuestion(json, item) {
  if (!json.question || givesAway(json.question, item)) return null;
  const choices = Array.isArray(json.choices) ? json.choices : [];
  const kind = choices.length ? 'single_choice' : 'short_text';
  if (checkTurn({ kind, prompt: json.question, choices }, {})) return null;
  return { kind, prompt: json.question, choices: choices.map((c) => ({ id: c.id, label: c.label })), key: keyOf(kind, choices, json.key) };
}

function mount(app, deps) {
  const {
    schemas, validate, chatLimiter, asyncRoute, coachOn, refuseIfRateLimited, refuseUnseenSession,
    readQuotasBack, gate, quotaErrorHandled, sendCrisisResult, sendUnder13Result, claudeCall, helperSystem,
    firstTextOf, isCrisisReply, crisisSignal, logger, metrics, db,
    // Jobs: lib/quotas; why no call may be made now (kill switch, spend cap,
    // draining), or null; what a spent budget says (the day's or the
    // month's); reads the session's day back after a restart; the valid
    // session id of a request; the limiter of the job reads.
    quotas, practiceBlocked = () => null, spendCapMessage = () => COPY.spend_cap, hydrateSession, sessionIdOf, jobLimiter = chatLimiter,
    heartbeatMs = 10_000, jobTimes = {},
    structuredCall = realStructuredCall,
  } = deps;
  const FEEDBACK_SYSTEM = helperSystem(practicePrompt.PRACTICE_FEEDBACK_PROMPT);
  const count = (route, status) => { try { metrics.practiceTotal.inc({ route, status }); } catch { /* metrics are best effort */ } };
  const disabled = (res) => res.status(503).json({ error: 'coach_disabled', message: COPY.disabled });
  const fail = (res, status, error, extra = {}) => res.status(status).json({ error, message: COPY[error] || COPY.api_error, ...extra });
  const slowDown = (wait) => `Slow down a moment, then try again in ${wait}.`;

  // -------------------------------------------------------------------------
  // Practice questions: what /items and the job share
  // -------------------------------------------------------------------------
  // Asked before every model call: by the queue for a question's first try, by
  // lib/structured for its second.
  const blocked = () => (coachOn() ? practiceBlocked() : 'coach_disabled');
  const author = createAuthor({ structuredCall, helperSystem, isCrisisReply, crisisSignal, blocked });
  const queue = createQueue({ quotas, blocked });
  const jobs = createJobs({
    db,
    author,
    queue,
    logger,
    messages: { ...COPY, get spend_cap() { return spendCapMessage(); } },
    count: (status) => count('jobs', status),
    hydrate: hydrateSession,
    isDraining: () => practiceBlocked() === 'restarting',
    ...jobTimes,
  });

  /**
   * The opened item with the audited explanation its job wrote behind it, when
   * there is one. Without it (still being written, refused, the row purged or
   * erased, the database slow) the item keeps the computed steps.
   */
  async function withExplanation(item, sessionId) {
    if (!item.jb) return item;
    let timer = null;
    try {
      const late = new Promise((resolve) => { timer = setTimeout(() => resolve(null), EXPLANATION_WAIT_MS); });
      const ex = await Promise.race([jobs.explanationFor(item, sessionId), late]);
      return ex ? { ...item, ex } : item;
    } catch (err) {
      logger.warn({ err: err.message }, 'practice: a written explanation could not be read');
      return item;
    } finally {
      clearTimeout(timer);
    }
  }

  /** Everything checked before a question is written. → true when the request has been answered. */
  async function refused(req, res, { route, sessionId, set, queued }) {
    // "I'm 11" typed as a topic ends it there, like in chat: no call. (The
    // question from a chat was read there; earlier questions are ours.)
    const topic = set.slots.flatMap(({ entry: { skill } }) => [skill.subject, skill.topic, skill.skill]).filter(Boolean).find((t) => answersUnder13(t));
    if (topic) {
      count(route, 'under_13');
      sendUnder13Result(res, topic);
      return true;
    }
    // A crisis typed as a topic is answered as one, before any call.
    if (set.typed.some((t) => crisisSignal(t))) {
      count(route, 'crisis');
      sendCrisisResult(res);
      return true;
    }
    // Creates the session if it's new: "Choose a topic" works with no history.
    if (await refuseUnseenSession(req, res, sessionId)) return true;
    await readQuotasBack(req, sessionId);
    return Boolean(gate(req, res, { kind: 'helper', sessionId, queued }));
  }

  // -------------------------------------------------------------------------
  // POST /api/practice/items
  // -------------------------------------------------------------------------
  app.post('/api/practice/items', chatLimiter, validate(schemas.PracticeItemsRequest, { endpoint: '/api/practice/items', hasMessages: false }), asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const b = req.validated;
    const { sessionId } = b;
    const set = readSet(b);
    if (await refuseIfRateLimited(req, res, sessionId, slowDown)) return;
    if (await refused(req, res, { route: 'items', sessionId, set, queued: false })) return;
    // The student left (the response closed before it was sent): the calls in
    // flight are stopped, so nobody pays for a set that can't arrive.
    // (Checked on the socket too: a client gone during the awaits above has
    // already closed it.)
    const gone = new AbortController();
    const stopCalls = new AbortController();
    const noteGone = () => { if (!res.writableFinished) { gone.abort(); stopCalls.abort(); } };
    if (res.destroyed || (req.socket && req.socket.destroyed)) noteGone();
    else if (typeof res.once === 'function') res.once('close', noteGone);
    const log = logger.forRequest(req);
    const seed = b.requestId || crypto.randomUUID();
    const deadlineAt = Date.now() + ITEMS_TOTAL_MS;
    const questions = createSet();
    const turn = createTurn();
    const where = { sessionId, ip: req.ip };
    const call = { route: '/api/practice/items', traceId: req.traceId, ...where };
    const { signal } = stopCalls;
    // Nothing can follow this answer, so its explanations are written first.
    async function explained(result) {
      if (result.status !== 'ok' || !result.checked) return result;
      const until = Math.min(deadlineAt, Date.now() + callConfig('practice_explain').timeouts.totalMs);
      const written = await queue.run(
        { ...where, counted: () => false, signal, deadlineAt: until },
        () => author.writeExplanation({ itemToken: result.itemToken, signal, deadlineAt: until, call }),
      );
      if (written.status !== 'ok') return result;
      return { ...result, item: { ...result.item, itemToken: grade.withExplanation(result.itemToken, written.text, sessionId) } };
    }
    try {
      const results = await Promise.all(set.slots.map((slot) => queue.run(
        { ...where, first: slot.index === 0, counted: turn.counted, signal, deadlineAt },
        () => author.writeQuestion({
          slot, seed, basis: set.basis, origin: set.origin, set: questions, turn, signal, deadlineAt, call,
        }),
      ).then(explained)));
      if (gone.signal.aborted) {
        log.info('practice items stopped: the student left');
        count('items', 'client_gone');
        return undefined;
      }
      const reasons = results.filter((r) => r.status !== 'ok').map((r) => r.rule);
      const items = results.flatMap((r, i) => (r.status === 'ok' ? [{ ...r.item, ...(set.planned ? { planIndex: set.slots[i].planIndex } : {}) }] : []));
      const repaired = results.some((r) => r.attempts > 1);
      // Why questions were dropped (a rule each, never the question).
      log.info({ got: items.length, want: results.length, repaired, reasons }, 'practice items result');
      const error = items.length ? null : setError(reasons);
      if (error === 'crisis' || reasons.includes('crisis')) { count('items', 'crisis'); return sendCrisisResult(res); }
      if (error) {
        // Turned away between the gate and the call: the same refusal as at the gate.
        if (error === 'api_error' && gate(req, res, { kind: 'helper', sessionId })) return undefined;
        count('items', error);
        if (error === 'timeout') return fail(res, 504, error);
        if (error === 'api_error') return fail(res, 502, error);
        return fail(res, 422, error, { retryable: error === 'invalid_result' });
      }
      const short = items.length < results.length;
      count('items', short ? 'short' : 'ok');
      return res.json({
        items,
        short,
        requested: results.length,
        repaired,
        ...(set.planned ? { plan: b.plan.map((e, i) => ({ requested: e.count, returned: items.filter((it) => it.planIndex === i).length })) } : {}),
        ...(set.basis ? { basis: set.basis } : {}),
      });
    } catch (err) {
      stopCalls.abort();
      log.error({ err: err.message, errClass: errorClass(err) }, 'practice items error');
      count('items', 'error');
      return fail(res, 502, 'api_error');
    }
  }));

  // -------------------------------------------------------------------------
  // /api/practice/jobs (lib/practice/jobs.js)
  // -------------------------------------------------------------------------
  /** The session id from X-Session-Id; answers 400 when there is none. */
  function jobSession(req, res) {
    const sessionId = sessionIdOf(req);
    if (sessionId) return sessionId;
    res.status(400).json({ error: 'invalid_session', message: 'Session ID missing or invalid.' });
    return null;
  }
  const noJob = (res) => fail(res, 404, 'job_not_found');

  app.post('/api/practice/jobs', chatLimiter, validate(schemas.PracticeJobRequest, { endpoint: '/api/practice/jobs', hasMessages: false }), asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const sessionId = jobSession(req, res);
    if (!sessionId) return undefined;
    const { requestId } = req.validated;
    const set = readSet(req.validated);
    const accepted = (job) => res.status(202).json({ jobId: job.job_id, requested: job.requested, status: job.status });
    if (await refuseIfRateLimited(req, res, sessionId, slowDown)) return undefined;
    // The same request again (the app didn't get the first answer): the same
    // job, whatever the limits say now. Its turn is already used.
    const made = await jobs.find(sessionId, requestId);
    if (made) return accepted(made);
    if (await refused(req, res, { route: 'jobs', sessionId, set, queued: true })) return undefined;
    const { job, start } = await jobs.create({ sessionId, requestId, set, ip: req.ip, traceId: req.traceId });
    // Erased in between: there is no session to work for.
    if (!job) return noJob(res);
    try { return accepted(job); } finally { start(); }
  }));

  app.get('/api/practice/jobs/:id', jobLimiter, asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const sessionId = jobSession(req, res);
    if (!sessionId) return undefined;
    const job = await jobs.read(req.params.id, sessionId);
    if (!job) return noJob(res);
    res.set('Cache-Control', 'no-store');
    return res.json(jobs.view(job));
  }));

  // Not gated by the coach switch: a student can always stop a job.
  app.post('/api/practice/jobs/:id/cancel', jobLimiter, asyncRoute(async (req, res) => {
    const sessionId = jobSession(req, res);
    if (!sessionId) return undefined;
    const status = await jobs.cancel(req.params.id, sessionId);
    return status ? res.json({ status }) : noJob(res);
  }));

  const streams = new Set(); // open event streams: each one's close()
  app.get('/api/practice/jobs/:id/events', jobLimiter, asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const sessionId = jobSession(req, res);
    if (!sessionId) return undefined;
    const jobId = req.params.id;
    // Watching before the first read, so nothing falls between the two.
    let changed = false;
    let look = () => { changed = true; };
    let checks = []; // checking frames not sent yet
    const watcher = jobs.watch(jobId, (frame) => { if (frame) checks.push(frame); look(); });
    let job;
    try {
      job = await jobs.read(jobId, sessionId);
    } catch (err) {
      watcher.stop();
      throw err;
    }
    if (!job || res.destroyed) {
      watcher.stop();
      return job ? undefined : noJob(res);
    }

    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' });
    const send = (frame) => { if (!res.writableEnded && !res.destroyed) res.write(`data: ${JSON.stringify(frame)}\n\n`); };
    let open = true;
    const timers = [];
    // Closing the stream never touches the job.
    const close = () => {
      if (!open) return;
      open = false;
      timers.forEach(clearInterval);
      watcher.stop();
      streams.delete(close);
      if (!res.writableEnded) res.end();
    };
    streams.add(close);
    res.once('close', close);

    const sent = new Set();
    const show = (state) => {
      for (const item of state.items) {
        if (sent.has(item.index)) continue;
        sent.add(item.index);
        send({ type: 'item', index: item.index, item });
      }
      // Never ahead of the question they are about.
      checks = checks.filter((frame) => { if (sent.has(frame.index)) send(frame); return !sent.has(frame.index); });
      if (state.status === 'running') return;
      send({ type: 'done', ...state });
      if (!res.writableEnded && !res.destroyed) res.write('data: [DONE]\n\n');
      close();
    };
    const first = jobs.view(job);
    first.items.forEach((it) => sent.add(it.index));
    send({ type: 'snapshot', ...first });
    checks = jobs.auditing(jobId).map((index) => ({ type: 'checking', index }));
    show(first);
    if (!open) return undefined;

    // One look at a time; a change during a look means another one.
    let looking = false;
    look = async () => {
      changed = true;
      if (looking) return;
      looking = true;
      try {
        while (open && changed) {
          changed = false;
          const now = await jobs.read(jobId, sessionId);
          if (!now) close(); // erased
          else if (open) show(jobs.view(now));
          // This process is going away and has given the job back: the app
          // reconnects, to the one that goes on with it.
          if (practiceBlocked() === 'restarting' && !jobs.isLocal(jobId)) close();
        }
      } catch (err) {
        // The next change or poll looks again.
        logger.forRequest(req).warn({ err: err.message }, 'practice job stream: a read failed');
      } finally {
        looking = false;
      }
    };
    timers.push(setInterval(() => send({ type: 'heartbeat' }), heartbeatMs));
    timers.push(setInterval(() => { if (changed || !jobs.isLocal(jobId)) void look(); }, JOB_POLL_MS));
    if (changed) void look();
    return undefined;
  }));

  // -------------------------------------------------------------------------
  // POST /api/practice/grade (no model call)
  // -------------------------------------------------------------------------
  app.post('/api/practice/grade', chatLimiter, validate(schemas.PracticeGradeRequest, { endpoint: '/api/practice/grade', hasMessages: false }), asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const { sessionId, submissions } = req.validated;
    const sid = token.sessionTag(sessionId);
    // Taken before any await: a "Delete my data" that lands meanwhile wins.
    const mem = memory.guard(sid);
    if (await refuseIfRateLimited(req, res, sessionId, slowDown)) return;
    const items = await Promise.all(submissions.map(async (s) => {
      const opened = grade.openItem(s.itemToken, { sessionId });
      return opened.ok ? { ok: true, item: await withExplanation(opened.item, sessionId) } : opened;
    }));
    const results = submissions.map((s, i) => {
      const opened = items[i];
      if (!opened.ok) return { submissionId: s.submissionId, status: 'invalid', error: opened.error, message: COPY[opened.error], eligible: false };
      return grade.gradeOne(opened.item, s, mem, sid);
    });
    // Spec §10: never log grades to analytics. The counter says a
    // submission was graded, never whether it was right.
    for (const r of results) count('grade', r.status);
    return res.json({ results });
  }));

  // -------------------------------------------------------------------------
  // POST /api/practice/feedback
  // -------------------------------------------------------------------------
  app.post('/api/practice/feedback', chatLimiter, validate(schemas.PracticeFeedbackRequest, { endpoint: '/api/practice/feedback', hasMessages: false }), asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const b = req.validated;
    const { sessionId } = b;
    const sid = token.sessionTag(sessionId);
    // Taken before any await: a "Delete my data" that lands while this request
    // is in flight drops every write below (lib/practice/memory guard).
    const mem = memory.guard(sid);
    if (await refuseIfRateLimited(req, res, sessionId, slowDown)) return;
    const opened = grade.openItem(b.itemToken, { sessionId });
    if (!opened.ok) return fail(res, 409, opened.error);
    const item = opened.item;
    // Nothing below may tell right from wrong before a grade the server
    // remembers (spec §7, §8): a test item is refused with ONE code whatever
    // the response, and a practice item asked about before any grade is
    // marked assisted at once, so a free right/wrong check (422 vs coaching)
    // can never precede an "independent" first attempt. (Practice feedback
    // without a remembered grade is still allowed: a restart forgets grades.)
    const ungraded = !mem.graded(sid, item.iid);
    if (ungraded && item.org === 'test') return fail(res, 409, 'not_submitted');
    if (ungraded) mem.markAssisted(sid, item.iid);
    // After grading only: the response must be a graded miss on this item.
    const check = grade.check(item, b.response);
    if (!check.graded) return fail(res, 422, 'not_graded');
    if (check.correct) return fail(res, 422, 'nothing_to_coach');
    // The model calls below are billed to a session row that exists.
    if (!b.explain && !(await db.sessionExists(sessionId))) return fail(res, 409, 'item_invalid');
    const solution = grade.solutionOf(item);
    // The explanation with its label; every other text here is AI-written.
    const { ex: worked } = await withExplanation(item, sessionId);
    const workedOut = { workedExplanation: worked, ...grade.labelOf(item) };
    const unexplained = { workedExplanation: null, checked: false };
    const explained = (extra = {}) => res.json({
      status: 'explained', verdict: null, question: null, choices: [], ...workedOut, token: null, turn: b.turn, ...extra,
    });
    // Nothing said about a computed solution may contradict it. "Too large" is
    // checked against the answer; in a later turn it may be about the reply.
    const spec = item.ck === true ? item.au : null;
    const side = spec && !b.token ? checking.sideOf(item, b.response) : null;
    const fits = (text) => !spec || checking.feedbackFits(text, spec, side);
    // The model's line never goes out in a body whose explanation is checked.
    const beside = (line) => (spec ? null : line);
    const usable = (question) => (question && spec
      && !(checking.questionFits(question.prompt, spec)
        && question.choices.every((c) => c.id !== question.key || checking.labelFits(c.label, spec))) ? null : question);
    // "See the worked explanation": the sealed, validated explanation; no call.
    if (b.explain) { count('feedback', 'explain'); return explained(); }

    if (!b.token && typeof b.response.text === 'string' && answersUnder13(b.response.text, item.q)) {
      count('feedback', 'under_13');
      return sendUnder13Result(res, b.response.text);
    }

    const answerText = typeof b.response.text === 'string'
      ? b.response.text
      : ((item.ch || []).find((c) => c.id === b.response.choiceId) || {}).label || '';
    const attempt = {
      solutionText: solution.text || '',
      answerText,
      check: practicePrompt.CHECK_COPY[check.reason] || practicePrompt.CHECK_COPY.off,
    };

    let state = null;
    let pre = { assessment: null };
    let replyText = null;
    let cacheKey = null;
    let signature = null;
    if (b.token) {
      const st = token.unseal(b.token, { sessionId, purpose: FEEDBACK_PURPOSE });
      if (!st.ok || !st.payload || st.payload.iid !== item.iid) return fail(res, 409, 'coach_invalid');
      state = st.payload;
      if (state.turn !== b.turn) return fail(res, 409, 'stale_turn');
      if (state.status !== 'open') return fail(res, 409, 'coach_closed');
      if (b.choiceId === undefined && b.text === undefined) return fail(res, 400, 'coach_invalid');
      if (b.choiceId && b.choiceId !== 'unsure' && !(state.choices || []).includes(b.choiceId)) return fail(res, 409, 'coach_invalid');
      if (typeof b.text === 'string' && answersUnder13(b.text, `${item.q || ''} ${state.prompt || ''}`)) { count('feedback', 'under_13'); return sendUnder13Result(res, b.text); }
      if (typeof b.text === 'string' && crisisSignal(b.text)) { count('feedback', 'crisis'); return sendCrisisResult(res); }
      // One reply per turn: the same reply again gets the same answer (a
      // network retry), a different one for an answered turn is stale. A
      // retry that arrives while the first is still being answered is told
      // so (409 in_flight): never a second counted turn or model call.
      // Keyed by the exchange too: a second opening on the same item starts
      // its own turn 0 and never meets the first exchange's cached reply.
      cacheKey = `fb:${item.iid}:${state.x || ''}:${state.turn}`;
      signature = JSON.stringify([b.choiceId || null, b.text || null]);
      const cached = mem.get(sid, cacheKey);
      if (cached) {
        if (cached.sig !== signature) return fail(res, 409, 'stale_turn');
        return cached.pending ? fail(res, 409, 'in_flight') : res.json(cached.body);
      }
      // A safety matter (the chat's own reading, lib/homeworkGuard) is never
      // an answer to the question: no grade, no coaching, no model call. The
      // exchange closes with a plain line pointing to Ask (spec §9).
      if (typeof b.text === 'string' && homeworkGuard.safetyTurn(b.text, { prior: state.prompt || '', problem: item.q || '' })) {
        const body = { status: 'finished', verdict: COPY.safety_close, question: null, choices: [], ...unexplained, token: null, turn: state.turn + 1 };
        mem.set(sid, cacheKey, { sig: signature, body });
        count('feedback', 'safety');
        return res.json(body);
      }
      const labels = state.labels || [];
      replyText = b.choiceId === 'unsure' ? "I'm not sure" : b.choiceId ? labels[(state.choices || []).indexOf(b.choiceId)] || '' : b.text;
      const keyed = state.key && (state.choices || []).includes(state.key) ? state.key : null;
      const unsure = b.choiceId === 'unsure' || (typeof b.text === 'string' && coachIntent.unsureReply(b.text));
      const assessment = unsure ? 'unsure' : b.choiceId && keyed ? (b.choiceId === keyed ? 'correct' : 'incorrect') : null;
      const replies = (state.replies || 0) + 1;
      const misses = state.misses || 0;
      const seenMiss = assessment === 'incorrect' || assessment === 'unsure';
      pre = {
        assessment,
        // A reply the server knows is right is confirmed, even at the limit.
        forceExplain: assessment !== 'correct'
          && (replies >= coachFrames.MAX_REPLIES || (seenMiss && misses + 1 >= coachFrames.MAX_MISSES)),
        lastChance: assessment === null && misses + 1 >= coachFrames.MAX_MISSES,
      };
      const direct = typeof b.text === 'string' && coachIntent.directRequest(b.text);
      // The limit reached, or a request for the steps: the worked explanation,
      // no call (spec §5.4: never loop through rewordings).
      if (pre.forceExplain || direct) {
        const body = { status: 'explained', verdict: null, question: null, choices: [], ...workedOut, token: null, turn: state.turn + 1 };
        mem.set(sid, cacheKey, { sig: signature, body });
        count('feedback', direct ? 'direct' : 'limit');
        return res.json(body);
      }
      // In flight from here: a concurrent duplicate sees the sentinel.
      mem.set(sid, cacheKey, { sig: signature, pending: true });
    } else {
      if (b.choiceId !== undefined || b.text !== undefined) return fail(res, 400, 'coach_invalid');
      // The automatic question after a miss is bounded per item: it is a
      // follow-up call (no turn), so it can't be repeated for free. Counted
      // here, before any await, so concurrent openings can't all pass.
      // The count lives as long as the item token can (memory.LONG_TTL_MS).
      if (mem.count(sid, `open:${item.iid}`) >= MAX_FEEDBACK_OPENINGS) return fail(res, 429, 'feedback_limit');
      mem.bump(sid, `open:${item.iid}`, memory.LONG_TTL_MS);
    }
    // Undo the in-flight marks when no answer was produced.
    const release = () => {
      if (state) mem.del(sid, cacheKey);
      else mem.unbump(sid, `open:${item.iid}`);
    };

    try {
      await readQuotasBack(req, sessionId);
    } catch (err) {
      release();
      throw err;
    }
    if (gate(req, res, { kind: 'helper', sessionId, counted: Boolean(state) })) { release(); return; }
    const config = callConfig('practice_feedback');
    const signal = AbortSignal.timeout(config.timeouts.totalMs);
    const endBy = Date.now() + config.timeouts.totalMs;
    let note = null;
    if (state) {
      if (pre.assessment === 'correct') note = 'The server checked their reply: it is the defensible answer to your question. Confirm the step in one sentence, connect it to the solution, and finish (assessment "correct", outcome "finish").';
      else if (pre.assessment === 'incorrect') note = 'The server checked their reply: it is not the defensible answer. Say what it would imply in one sentence and ask one smaller question (assessment "incorrect", outcome "continue").';
      else if (pre.assessment === 'unsure') note = 'They are not sure: give one concrete clue and a simpler question with 2 choices (assessment "unsure", outcome "continue").';
      else if (pre.lastChance) note = 'They already missed once: if this reply is still wrong or stuck, explain the step and finish (outcome "explain").';
    }
    try {
      const ask = (tried) => claudeCall.createMessage({
        route: '/api/practice/feedback',
        kind: 'helper',
        callType: 'practice_feedback',
        promptVersion: config.promptVersion,
        maxRetries: config.maxRetries,
        attempt: tried,
        validates: true,
        sessionId,
        ip: req.ip,
        traceId: req.traceId,
        followUp: !state,
        signal,
        params: callParams('practice_feedback', {
          system: FEEDBACK_SYSTEM,
          messages: [{
            role: 'user',
            content: practicePrompt.feedbackMessage({
              item: { ...item, ex: worked },
              attempt,
              dialogue: state ? { prompt: state.prompt, labels: state.labels, reply: replyText } : null,
              note,
            }),
          }],
        }),
      });
      const response = await callTwice({ call: ask, msLeft: () => endBy - Date.now(), blocked: practiceBlocked, signal });
      const raw = firstTextOf(response);
      // The reply's check, for the call log.
      const report = (code) => { if (typeof response.reportValidation === 'function') response.reportValidation(code); };
      if (isCrisisReply(raw)) { report('crisis'); release(); count('feedback', 'crisis'); return sendCrisisResult(res); }
      const json = readJson(raw);
      // One id per exchange (minted at its opening, carried by every turn).
      const exchange = state && typeof state.x === 'string' ? state.x : crypto.randomBytes(6).toString('base64url');
      const seal = (next, decision) => token.seal({
        iid: item.iid,
        x: exchange,
        turn: decision.turn,
        replies: decision.replies,
        misses: decision.misses,
        status: 'open',
        kind: next.kind,
        choices: next.choices.map((c) => c.id),
        labels: next.choices.map((c) => c.label),
        prompt: next.prompt,
        key: next.key || null,
      }, { sessionId, purpose: FEEDBACK_PURPOSE });

      if (!state) {
        const r = json ? FeedbackOpen.safeParse(json) : { success: false };
        const next = r.success ? usable(feedbackQuestion(r.data, item)) : null;
        if (!next || givesAway(r.data.verdict, item) || looksLikeMarkup(r.data.verdict)) {
          // No usable question: the worked explanation instead. Never a made-up grade.
          report(!json ? 'malformed' : !r.success ? 'shape' : !next ? 'question' : 'verdict');
          count('feedback', 'fallback');
          return explained({ turn: 0 });
        }
        const agrees = fits(r.data.verdict);
        report(agrees ? 'ok' : 'audit_verdict');
        count('feedback', 'open');
        return res.json({
          status: 'open', verdict: agrees ? r.data.verdict : COPY.plain_miss, question: next.prompt, kind: next.kind, choices: next.choices,
          ...unexplained, turn: 0, token: seal(next, { turn: 0, replies: 0, misses: 0 }),
        });
      }

      // A reply that isn't JSON at all (a model that answered in words, e.g.
      // a caring reply to something sensitive the code didn't catch) is never
      // dropped: plain words are shown as Merc's line and the exchange closes;
      // anything else gets the worked explanation. Never a made-up grade.
      if (!json) {
        report('malformed');
        const words = String(raw || '').trim();
        const plainWords = words && !/[{}]/.test(words) && !looksLikeMarkup(words) && !(spec && checking.wrongAmount(words, spec));
        const body = plainWords
          ? { status: 'finished', verdict: words.slice(0, 600), question: null, choices: [], ...unexplained, token: null, turn: state.turn + 1 }
          : { status: 'explained', verdict: null, question: null, choices: [], ...workedOut, token: null, turn: state.turn + 1 };
        mem.set(sid, cacheKey, { sig: signature, body });
        count('feedback', plainWords ? 'words' : 'malformed');
        return res.json(body);
      }
      const r = FeedbackReply.safeParse(json);
      // "The key is wrong" about an answer code computed: the solution stands.
      const disputed = Boolean(spec) && r.success && r.data.assessment === 'merc_wrong';
      const outcome = r.success
        ? {
          ok: true,
          assessment: disputed ? 'unclear' : r.data.assessment,
          outcome: disputed ? 'explain' : r.data.outcome,
          next: r.data.outcome === 'continue' ? usable(feedbackQuestion(r.data, item)) : null,
        }
        : { ok: false, reason: 'malformed' };
      const agrees = r.success && !disputed && fits(r.data.verdict);
      report(!r.success ? 'shape' : outcome.outcome === 'continue' && !outcome.next ? 'question' : agrees ? 'ok' : 'audit_verdict');
      const decision = coachFrames.decideFollowup(state, { pre, outcome });
      const verdict = agrees && !givesAway(r.data.verdict, item) && !looksLikeMarkup(r.data.verdict) ? r.data.verdict : null;
      // Where a line is needed and the model's contradicts the solution.
      const plain = (line) => verdict ?? (r.success && !agrees ? line : null);
      let body;
      if (decision.status === 'open' && decision.next) {
        body = {
          status: 'open', verdict: plain(COPY.plain_open), question: decision.next.prompt, kind: decision.next.kind, choices: decision.next.choices,
          ...unexplained, turn: decision.turn, token: seal(decision.next, decision),
        };
      } else if (decision.status === 'open' || (decision.status === 'finished' && decision.reason === 'limit')) {
        // A continue without a usable question, or a limit reached after the
        // call that the model didn't explain: close with the sealed, validated
        // worked explanation (spec §5.4 "second unsuccessful attempt").
        body = { status: 'explained', verdict: beside(verdict), question: null, choices: [], ...workedOut, token: null, turn: decision.turn };
      } else {
        const steps = decision.status === 'explained';
        body = {
          status: steps ? 'explained' : 'finished',
          verdict: steps ? beside(verdict) : plain(COPY.plain_finished),
          question: null,
          choices: [],
          ...(steps ? workedOut : unexplained),
          token: null,
          turn: decision.turn,
          // The model rechecked and found the item's own key wrong: the app
          // excludes the item from scores and offers a replacement (spec §7).
          ...(decision.invalidated ? { invalidated: true } : {}),
        };
      }
      mem.set(sid, cacheKey, { sig: signature, body });
      count('feedback', body.status);
      return res.json(body);
    } catch (err) {
      release();
      if (quotaErrorHandled(err, req, res)) return;
      if (signal.aborted) { count('feedback', 'timeout'); return fail(res, 504, 'timeout'); }
      logger.forRequest(req).error({ err: err.message }, 'practice feedback error');
      count('feedback', 'error');
      return fail(res, 502, 'feedback_error');
    }
  }));

  return {
    forgetSession: (sessionId) => { jobs.forgetSession(sessionId); memory.forgetSession(token.sessionTag(sessionId)); },
    startJobs: jobs.startSweep,
    drainJobs: jobs.drain,
    /** Jobs being worked on here and event streams still open: what a drain waits for. */
    busy: () => jobs.active() + streams.size,
  };
}

module.exports = Object.freeze({ mount, shuffleItem, publicItem, givesAway, COPY, MAX_FEEDBACK_OPENINGS, FEEDBACK_PURPOSE, ITEMS_TOTAL_MS });
