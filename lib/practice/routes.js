'use strict';

/**
 * Spec R2 Pass 2: the practice routes (docs/spec-r2/DESIGN.md §6,
 * docs/spec-r2/API.md "Practice"). Mounted by server.js with its own
 * helpers injected (the #151 pattern), so this file has no server state.
 *
 *   POST /api/practice/items     one or more fresh items on ONE skill, or (Pass 3)
 *                                a `plan` of up to 5 items over several skills
 *                                (Quick review, Build a test) in the same ONE
 *                                call. No chat history is read, so there is no
 *                                "chat too short" path; a brand-new session works.
 *                                One helper call (a counted helper turn) plus
 *                                at most ONE repair call (follow-up: dollars,
 *                                no turn) when items fail validation. Keys,
 *                                explanations and hints are sealed in itemToken.
 *   POST /api/practice/grade     deterministic, no model call (lib/practice/grade).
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
const quizShuffle = require('../quizShuffle');
const token = require('../coach/token');
const coachFrames = require('../coach/frames');
const coachIntent = require('../coach/intent');
const homeworkGuard = require('../homeworkGuard');
const { Choice, checkTurn, keyOf, looksLikeMarkup } = require('../coach/card');
const { z } = require('zod');
const itemRules = require('./item');
const grade = require('./grade');
const numeric = require('./numeric');
const memory = require('./memory');
const practicePrompt = require('./prompt');

const FEEDBACK_TIMEOUT_MS = 20_000;
const MAX_FEEDBACK_OPENINGS = 2;
const FEEDBACK_PURPOSE = 'practice-feedback';
const ITEMS_MAX_TOKENS_PER_ITEM = 450;
const ITEMS_MAX_TOKENS = 2400;

// Deadlines for /api/practice/items, sized from the helper model's measured
// pace on the real API (usage ledger, 2026-12-20): 345 output tokens in
// 4.1 s, 413 in 4.6 s, 1,388 in 14.3 s, 1,507 in 14.9 s, i.e. about 0.9 s to
// start plus 9.3 ms a token (~107 tokens/s). A five-item set is ~1,450
// tokens (~15 s); a reply that runs to max_tokens (2,400) needs ~23 s.
//
// The old single 20 s AbortSignal covered the first call AND its repair, so
// a 15 s set left the repair ~5 s (it was always aborted, and the whole set
// was thrown away with a 504). Three Quick review plans were also aborted at
// the full 20 s; a non-streaming call that is aborted returns nothing, so
// the ledger's "0 output tokens" says only "not finished", and why those
// plans ran long is NOT known (no real-model run since; see PROGRESS.md).
//
// So the calls are streamed (claudeCall.streamMessage): a deadline keeps the
// text written so far, readReply keeps its complete items (completeItems),
// and the ledger row records the tokens written and first_token_ms. A slow
// stretch costs the item being written, not the set. Each call gets its own
// deadline: ITEMS_FIRST_TOKEN_MS plus ITEMS_MS_PER_TOKEN for every token it
// may write (a 7% slower pace than measured, plus 2 s more to start), never
// under the old 20 s and never past ITEMS_CALL_MAX_MS. (The SDK's own 30 s
// client timeout covers a stream only until its headers arrive.) The repair
// gets what is left of ITEMS_TOTAL_MS (worst case 18 s: a 1–4-item repair
// needs ~4–12 s), and is skipped below ITEMS_REPAIR_MIN_MS. A repair that
// fails on time, the API or a quota never takes the first call's valid
// items away: they are served as a short set. The app waits up to 55 s for
// this route (NetworkingKit APIClient.practiceItemsTimeout), above
// ITEMS_TOTAL_MS. A student who leaves (the response closes) stops the
// call at once, and no repair is started.
const ITEMS_FIRST_TOKEN_MS = 3_000;
const ITEMS_MS_PER_TOKEN = 10;
const ITEMS_CALL_MIN_MS = 20_000;
const ITEMS_CALL_MAX_MS = 27_000;
const ITEMS_TOTAL_MS = 45_000;
const ITEMS_REPAIR_MIN_MS = 5_000;

/** One items call's max_tokens, for `n` items. */
const itemsMaxTokens = (n) => Math.min(ITEMS_MAX_TOKENS, 300 + ITEMS_MAX_TOKENS_PER_ITEM * n);
/** One items call's own deadline, for a reply of up to `maxTokens`. */
const itemsCallMs = (maxTokens) => Math.min(ITEMS_CALL_MAX_MS, Math.max(ITEMS_CALL_MIN_MS, ITEMS_FIRST_TOKEN_MS + ITEMS_MS_PER_TOKEN * maxTokens));

/** The student left while a set was being written (the response closed). */
class ClientGoneError extends Error {
  constructor() {
    super('client gone');
    this.name = 'ClientGoneError';
  }
}

/** For the logs: the error's class, e.g. "RateLimitError", "QuotaError", "TypeError". */
const errorClass = (err) => (err && err.constructor && err.constructor.name) || typeof err;

/**
 * A repair failure that still serves the first call's valid items: an API
 * error (any SDK error: HTTP status, connection, overload) or a quota/spend
 * refusal. A bug (TypeError and the like) is not one: it reaches the 502
 * path and the error metric.
 */
function servesShortSet(err, claudeCall) {
  if (!err || typeof err !== 'object') return false;
  if (err.name === 'QuotaError') return true;
  if (typeof claudeCall.isUpstreamError === 'function' && claudeCall.isUpstreamError(err)) return true;
  return Number.isInteger(err.status) && err.status >= 400;
}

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
  // A safety matter typed into the targeted question (not a crisis: that
  // gets the crisis copy): never graded or coached as an answer.
  safety_close: "That sounds like more than an answer to this problem, so Merc won't treat it as one. You can talk it through with Merc in Ask, or with a trusted adult.",
});

/** Shuffles a validated single-choice item (sha256 order, like Quiz me) and re-letters it a, b, c, d. */
function shuffleItem(item) {
  if (item.responseType !== 'single_choice') return item;
  const order = quizShuffle.optionOrder(item.question, item.choices.map((c) => c.label));
  const choices = order.map((i, k) => ({ id: 'abcd'[k], label: item.choices[i].label }));
  const correctId = 'abcd'[order.indexOf(item.choices.findIndex((c) => c.id === item.correctId))];
  return { ...item, choices, correctId };
}

/** The wire shape of one item: question and choices, never the key. */
function publicItem({ itemToken, itemId, origin, item, skill }) {
  return {
    itemToken,
    itemId,
    origin,
    responseType: item.responseType,
    question: item.question,
    ...(item.responseType === 'single_choice' ? { choices: item.choices } : {}),
    ...(item.responseType === 'numeric' && item.answer.unit ? { unit: item.answer.unit } : {}),
    skill,
    genVersion: grade.GEN_VERSION,
  };
}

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
    readQuotasBack, gate, quotaErrorHandled, sendCrisisResult, claudeCall, helperSystem, helperModel,
    firstTextOf, isCrisisReply, crisisSignal, logger, metrics, db,
  } = deps;
  const AUTHOR_SYSTEM = helperSystem(practicePrompt.PRACTICE_AUTHOR_PROMPT);
  const FEEDBACK_SYSTEM = helperSystem(practicePrompt.PRACTICE_FEEDBACK_PROMPT);
  const count = (route, status) => { try { metrics.practiceTotal.inc({ route, status }); } catch { /* metrics are best effort */ } };
  const disabled = (res) => res.status(503).json({ error: 'coach_disabled', message: COPY.disabled });
  const fail = (res, status, error, extra = {}) => res.status(status).json({ error, message: COPY[error] || COPY.api_error, ...extra });
  const slowDown = (wait) => `Slow down a moment, then try again in ${wait}.`;

  // -------------------------------------------------------------------------
  // POST /api/practice/items
  // -------------------------------------------------------------------------
  app.post('/api/practice/items', chatLimiter, validate(schemas.PracticeItemsRequest, { endpoint: '/api/practice/items', hasMessages: false }), asyncRoute(async (req, res) => {
    if (!coachOn()) return disabled(res);
    const b = req.validated;
    const { sessionId, mode, basis } = b;
    // One shape for both request forms (Pass 3, spec §7): `skill` is one entry,
    // `plan` (Quick review, Build a test) is several skills in ONE call.
    const planned = Array.isArray(b.plan);
    const entries = planned
      ? b.plan.map((e, i) => ({ n: i + 1, skill: e.skill, count: e.count, avoid: e.avoid || [], level: e.level, source: '' }))
      : [{ n: 1, skill: b.skill, count: b.count || 1, avoid: b.avoid || [], level: b.level, source: b.source ? b.source.q : '' }];
    const want = entries.reduce((k, e) => k + e.count, 0);
    if (await refuseIfRateLimited(req, res, sessionId, slowDown)) return;
    // A crisis typed as a topic is answered as one, before any call.
    const typed = entries.flatMap((e) => [e.skill.subject, e.skill.topic, e.skill.skill, e.skill.objective, e.source, ...e.avoid]);
    if (typed.some((t) => t && crisisSignal(t))) {
      count('items', 'crisis');
      return sendCrisisResult(res);
    }
    // Creates the session if it's new: "Choose a topic" works with no history.
    if (await refuseUnseenSession(req, res, sessionId)) return;
    await readQuotasBack(req, sessionId);
    if (gate(req, res, { kind: 'helper', sessionId })) return;
    const origin = mode === 'test' ? 'test' : 'practice';
    const startedAt = Date.now();
    // The student left (the response closed before it was sent): the call
    // in flight is stopped and no repair starts, so nobody pays for a set
    // that can't arrive. (Checked on the socket too: a client gone during
    // the awaits above has already closed it.)
    const gone = new AbortController();
    const noteGone = () => { if (!res.writableFinished) gone.abort(); };
    if (res.destroyed || (req.socket && req.socket.destroyed)) noteGone();
    else if (typeof res.once === 'function') res.once('close', noteGone);
    const log = logger.forRequest(req);
    // `list`: the entries to write now, each with the count still wanted.
    // One streamed call with its own deadline (see ITEMS_FIRST_TOKEN_MS
    // above), at most `budgetMs`. Resolves { text, stopReason, timedOut }:
    // a call that ran out of time resolves with what it had written. Rejects
    // with the upstream error, a QuotaError, or ClientGoneError.
    const ask = async (list, repair, followUp, written, budgetMs = Infinity) => {
      if (gone.signal.aborted) throw new ClientGoneError();
      const n = list.reduce((k, e) => k + e.count, 0);
      const maxTokens = itemsMaxTokens(n);
      const deadline = AbortSignal.timeout(Math.min(itemsCallMs(maxTokens), budgetMs));
      const content = planned
        ? practicePrompt.planMessage({ entries: list, repair, basis, avoidAll: written })
        : practicePrompt.authorMessage({ skill: list[0].skill, count: n, level: list[0].level, source: list[0].source, avoid: list[0].avoid, repair, basis });
      const callStart = Date.now();
      const timing = { firstTokenMs: null };
      const stream = claudeCall.streamMessage({
        route: '/api/practice/items',
        kind: 'helper',
        sessionId,
        ip: req.ip,
        traceId: req.traceId,
        followUp,
        signal: deadline,
        timing,
        params: {
          model: helperModel,
          max_tokens: maxTokens,
          system: AUTHOR_SYSTEM,
          messages: [{ role: 'user', content }],
        },
      });
      const result = await new Promise((resolve, reject) => {
        let text = '';
        let stopReason = null;
        let done = false;
        const stop = () => stream.abort();
        gone.signal.addEventListener('abort', stop, { once: true });
        const finish = (fn, value) => {
          if (done) return;
          done = true;
          gone.signal.removeEventListener('abort', stop);
          try { stream.releaseLedger(); } catch { /* accounting is best effort */ }
          fn(value);
        };
        stream.on('text', (t) => {
          if (timing.firstTokenMs == null) timing.firstTokenMs = Date.now() - callStart;
          text += t;
        });
        stream.on('message', (m) => { if (m && m.stop_reason) stopReason = m.stop_reason; });
        stream.on('error', (err) => finish(reject, err));
        stream.on('abort', () => {
          if (deadline.aborted && !gone.signal.aborted) finish(resolve, { text, stopReason: null, timedOut: true });
          else finish(reject, new ClientGoneError());
        });
        stream.on('end', () => finish(resolve, { text, stopReason, timedOut: false }));
      });
      log.info({
        followUp, items: n, maxTokens, ms: Date.now() - callStart, firstTokenMs: timing.firstTokenMs,
        chars: result.text.length, stopReason: result.stopReason, timedOut: result.timedOut,
      }, 'practice items call');
      return result;
    };
    try {
      const valid = entries.map(() => []);
      const stems = () => valid.flat().map((i) => i.question);
      const reasons = new Set();
      // A plan's items carry "skill": <n>; a lone entry takes untagged ones.
      const entryOf = (raw, list) => {
        if (!planned) return entries[0];
        const tag = raw && typeof raw === 'object' ? raw.skill : undefined;
        const n = Number.isInteger(tag) ? tag : (typeof tag === 'string' && /^\d{1,2}$/.test(tag.trim()) ? Number(tag) : null);
        if (n === null) return list.length === 1 ? list[0] : null;
        return list.find((e) => e.n === n) || null;
      };
      const take = (reply, list) => {
        const r = itemRules.readReply(reply);
        if (r.status !== 'items') { reasons.add(r.status === 'cannot_generate' ? 'cannot_generate' : 'malformed'); return r.status; }
        for (const raw of r.items) {
          const entry = entryOf(raw, list);
          if (!entry) { reasons.add('skill'); continue; }
          const bucket = valid[entry.n - 1];
          if (bucket.length >= entries[entry.n - 1].count) continue;
          const body = planned && raw && typeof raw === 'object' ? Object.fromEntries(Object.entries(raw).filter(([k]) => k !== 'skill')) : raw;
          const v = itemRules.validateItem(body, { source: entry.source, avoid: [...entry.avoid, ...stems()] });
          if (v.ok) bucket.push(v.item);
          else reasons.add(v.reason);
        }
        return 'items';
      };
      const first = await ask(entries, null, false, []);
      if (isCrisisReply(first.text)) { count('items', 'crisis'); return sendCrisisResult(res); }
      const firstStatus = take(first.text, entries);
      let timedOut = first.timedOut;
      // A reply cut off (deadline or max_tokens) kept its complete items;
      // the repair is told why the rest are missing.
      if (first.timedOut || first.stopReason === 'max_tokens') reasons.add('cut off');
      // At most ONE bounded repair, only for items that failed validation or
      // were left out (a model that says it can't write any is believed).
      const missing = () => entries
        .map((e, i) => ({ ...e, count: e.count - valid[i].length }))
        .filter((e) => e.count > 0);
      let repaired = false;
      const left = ITEMS_TOTAL_MS - (Date.now() - startedAt);
      // A first call that wrote nothing at all before its deadline is a
      // stalled upstream, not a slow reply: "took too long" now beats a
      // second wait. The app offers Retry.
      const stalled = first.timedOut && first.text === '';
      if (missing().length && firstStatus !== 'cannot_generate' && !stalled && left >= ITEMS_REPAIR_MIN_MS) {
        repaired = true;
        const list = missing();
        try {
          const second = await ask(list, [...reasons].filter((r) => r !== 'cannot_generate'), true, stems(), left);
          if (second.timedOut) timedOut = true;
          if (!isCrisisReply(second.text)) take(second.text, list);
        } catch (err) {
          // The first call's valid items stand when the repair fails on the
          // API or a quota: a short set, never an error that throws them
          // away. With none, the failure is the answer. Anything else (a bug
          // in take/validateItem, the student gone) goes on to the catch below.
          if (!servesShortSet(err, claudeCall) || !valid.some((v) => v.length)) throw err;
          log.warn({ err: err.message, errClass: errorClass(err) }, 'practice items repair failed; serving a short set');
        }
      }
      const got = valid.reduce((k, v) => k + v.length, 0);
      // Why items were dropped, for the next real-model look (a reason per
      // failed item kind, not the items).
      log.info({ got, want, repaired, timedOut, reasons: [...reasons] }, 'practice items result');
      if (got === 0) {
        // Out of time with nothing usable: the "took too long" answer, not
        // "couldn't write questions".
        if (timedOut && firstStatus !== 'cannot_generate') { count('items', 'timeout'); return fail(res, 504, 'timeout'); }
        const error = firstStatus === 'cannot_generate' ? 'cannot_generate' : 'invalid_result';
        count('items', error);
        return fail(res, 422, error, { retryable: error === 'invalid_result' });
      }
      const items = [];
      entries.forEach((e, i) => {
        for (const raw of valid[i]) {
          const item = shuffleItem(raw);
          const itemId = grade.newItemId();
          const level = e.level;
          const itemToken = grade.sealItem({ item, itemId, origin, skill: e.skill, level, sessionId });
          items.push({ ...publicItem({ itemToken, itemId, origin, item, skill: e.skill }), ...(planned ? { planIndex: i } : {}) });
        }
      });
      count('items', got < want ? 'short' : 'ok');
      return res.json({
        items,
        short: got < want,
        requested: want,
        repaired,
        ...(planned ? { plan: entries.map((e, i) => ({ requested: e.count, returned: valid[i].length })) } : {}),
        ...(basis ? { basis } : {}),
      });
    } catch (err) {
      if (err instanceof ClientGoneError) {
        log.info('practice items stopped: the student left');
        count('items', 'client_gone');
        return undefined;
      }
      if (quotaErrorHandled(err, req, res)) return;
      log.error({ err: err.message, errClass: errorClass(err) }, 'practice items error');
      count('items', 'error');
      return fail(res, 502, 'api_error');
    }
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
    const results = submissions.map((s) => {
      const opened = grade.openItem(s.itemToken, { sessionId });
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
    const explained = (extra = {}) => res.json({
      status: 'explained', verdict: null, question: null, choices: [], workedExplanation: item.ex, token: null, turn: b.turn, ...extra,
    });
    // "See the worked explanation": the sealed, validated explanation; no call.
    if (b.explain) { count('feedback', 'explain'); return explained(); }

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
        const body = { status: 'finished', verdict: COPY.safety_close, question: null, choices: [], workedExplanation: null, token: null, turn: state.turn + 1 };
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
        const body = { status: 'explained', verdict: null, question: null, choices: [], workedExplanation: item.ex, token: null, turn: state.turn + 1 };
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
    const signal = AbortSignal.timeout(FEEDBACK_TIMEOUT_MS);
    let note = null;
    if (state) {
      if (pre.assessment === 'correct') note = 'The server checked their reply: it is the defensible answer to your question. Confirm the step in one sentence, connect it to the solution, and finish (assessment "correct", outcome "finish").';
      else if (pre.assessment === 'incorrect') note = 'The server checked their reply: it is not the defensible answer. Say what it would imply in one sentence and ask one smaller question (assessment "incorrect", outcome "continue").';
      else if (pre.assessment === 'unsure') note = 'They are not sure: give one concrete clue and a simpler question with 2 choices (assessment "unsure", outcome "continue").';
      else if (pre.lastChance) note = 'They already missed once: if this reply is still wrong or stuck, explain the step and finish (outcome "explain").';
    }
    try {
      const response = await claudeCall.createMessage({
        route: '/api/practice/feedback',
        kind: 'helper',
        sessionId,
        ip: req.ip,
        traceId: req.traceId,
        followUp: !state,
        signal,
        params: {
          model: helperModel,
          max_tokens: 500,
          system: FEEDBACK_SYSTEM,
          messages: [{
            role: 'user',
            content: practicePrompt.feedbackMessage({
              item,
              attempt,
              dialogue: state ? { prompt: state.prompt, labels: state.labels, reply: replyText } : null,
              note,
            }),
          }],
        },
      });
      const raw = firstTextOf(response);
      if (isCrisisReply(raw)) { release(); count('feedback', 'crisis'); return sendCrisisResult(res); }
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
        const next = r.success ? feedbackQuestion(r.data, item) : null;
        if (!next || givesAway(r.data.verdict, item) || looksLikeMarkup(r.data.verdict)) {
          // No usable question: the worked explanation instead. Never a made-up grade.
          count('feedback', 'fallback');
          return explained({ turn: 0 });
        }
        count('feedback', 'open');
        return res.json({
          status: 'open', verdict: r.data.verdict, question: next.prompt, kind: next.kind, choices: next.choices,
          workedExplanation: null, turn: 0, token: seal(next, { turn: 0, replies: 0, misses: 0 }),
        });
      }

      // A reply that isn't JSON at all (a model that answered in words, e.g.
      // a caring reply to something sensitive the code didn't catch) is never
      // dropped: plain words are shown as Merc's line and the exchange closes;
      // anything else gets the worked explanation. Never a made-up grade.
      if (!json) {
        const words = String(raw || '').trim();
        const plainWords = words && !/[{}]/.test(words) && !looksLikeMarkup(words);
        const body = plainWords
          ? { status: 'finished', verdict: words.slice(0, 600), question: null, choices: [], workedExplanation: null, token: null, turn: state.turn + 1 }
          : { status: 'explained', verdict: null, question: null, choices: [], workedExplanation: item.ex, token: null, turn: state.turn + 1 };
        mem.set(sid, cacheKey, { sig: signature, body });
        count('feedback', plainWords ? 'words' : 'malformed');
        return res.json(body);
      }
      const r = FeedbackReply.safeParse(json);
      const outcome = r.success
        ? { ok: true, assessment: r.data.assessment, outcome: r.data.outcome, next: r.data.outcome === 'continue' ? feedbackQuestion(r.data, item) : null }
        : { ok: false, reason: 'malformed' };
      const decision = coachFrames.decideFollowup(state, { pre, outcome });
      const verdict = r.success && !givesAway(r.data.verdict, item) && !looksLikeMarkup(r.data.verdict) ? r.data.verdict : null;
      let body;
      if (decision.status === 'open' && decision.next) {
        body = {
          status: 'open', verdict, question: decision.next.prompt, kind: decision.next.kind, choices: decision.next.choices,
          workedExplanation: null, turn: decision.turn, token: seal(decision.next, decision),
        };
      } else if (decision.status === 'open' || (decision.status === 'finished' && decision.reason === 'limit')) {
        // A continue without a usable question, or a limit reached after the
        // call that the model didn't explain: close with the sealed, validated
        // worked explanation (spec §5.4 "second unsuccessful attempt").
        body = { status: 'explained', verdict, question: null, choices: [], workedExplanation: item.ex, token: null, turn: decision.turn };
      } else {
        body = {
          status: decision.status === 'explained' ? 'explained' : 'finished',
          verdict,
          question: null,
          choices: [],
          workedExplanation: decision.status === 'explained' ? item.ex : null,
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

  return { forgetSession: (sessionId) => memory.forgetSession(token.sessionTag(sessionId)) };
}

const ITEMS_TIMING = Object.freeze({
  ITEMS_FIRST_TOKEN_MS, ITEMS_MS_PER_TOKEN, ITEMS_CALL_MIN_MS, ITEMS_CALL_MAX_MS, ITEMS_TOTAL_MS, ITEMS_REPAIR_MIN_MS, ITEMS_MAX_TOKENS, itemsMaxTokens, itemsCallMs,
});

module.exports = Object.freeze({ mount, shuffleItem, publicItem, givesAway, COPY, MAX_FEEDBACK_OPENINGS, FEEDBACK_PURPOSE, ITEMS_TIMING });
