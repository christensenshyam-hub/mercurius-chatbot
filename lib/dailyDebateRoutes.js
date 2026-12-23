'use strict';

/**
 * Daily Debate routes (docs/daily-debate/API.md is the wire contract):
 *
 *   GET  /api/daily-debate/today   today's puzzle, the session's attempt,
 *                                  stats; no model call, creates no session
 *   POST /api/daily-debate/start   pick a side (one attempt per puzzle)
 *   POST /api/daily-debate/round   one argument → tile, reason, rebuttal
 *   POST /api/daily-debate/tally   anonymous +1 (viewed / shared / opted in)
 *
 * Off unless DAILY_DEBATE_ENABLED (the master switch); web play also needs
 * DAILY_DEBATE_WEB_ENABLED (its own off switch: turning it off stops the
 * web, including rounds of debates the web started, and leaves the apps
 * alone). Both are read per request, so a restart is not needed to flip
 * them.
 *
 * The round's rule: once a round is CLAIMED, every exit either saves it as
 * done or releases the claim. A failed model call never ends the debate: a
 * failed retry, a gate refusal or a QuotaError gives the fixed yellow
 * fallback round (lib/dailyDebate.fallbackRound). The per-puzzle call cap
 * is NOT a fallback: a slot is spent only by a real call, and rounds that
 * end without a tile (under-13, a crisis reply) are the only way to use
 * more than five rounds' worth, so past the cap the round is refused
 * (429 round_limit) rather than handed a free yellow.
 *
 * The web's own gates (its switch, start cap, budget and consentVersion)
 * bind what a browser sends: a browser can't drop its Origin (an opaque
 * context, such as a sandboxed iframe or a file:// page, sends the literal
 * `null`, which counts as web too). A non-browser
 * script that omits Origin and says it is the app skips them; what bounds
 * it is the network's debate bucket (IP_DAILY_DEBATE_USD) and its new
 * sessions (IP_DAILY_NEW_SESSIONS), like any app client.
 */

const dd = require('./dailyDebate');
const topics = require('./dailyDebateTopics');
const {
  DailyDebateStartRequest,
  DailyDebateRoundRequest,
  DailyDebateTallyRequest,
} = require('./schemas');

const DAY_MS = 86_400_000;
const EARLIEST_ZONE = 'Pacific/Kiritimati';
const CLAIM_STALE_MS = 60_000;
const IN_FLIGHT_RETRY_SEC = 3;
// The web page's consent version (web/app.html CONSENT_VERSION): a web
// start must say it passed the same consent + 13+ screen.
const WEB_CONSENT_VERSION = 1;
const TALLY_PER_IP_PER_DAY = 30;
const TALLY_MAP_MAX = 50_000;

function flagOn(raw) {
  return /^(1|true)$/i.test(String(raw || '').trim());
}

function debateEnabled(env = process.env) {
  return flagOn(env.DAILY_DEBATE_ENABLED);
}

// The web's own switch as set, ignoring the master (admin display only).
function webSwitchOn(env = process.env) {
  return flagOn(env.DAILY_DEBATE_WEB_ENABLED);
}

function webEnabled(env = process.env) {
  return debateEnabled(env) && webSwitchOn(env);
}

/** DAILY_DEBATE_PRIVACY_CHECK: drop Merc's privacy flag when the argument
 *  holds no possible detail (dd.privacyNoticeCheck). Off by default: every
 *  flag is shown (at most once per debate, D22). The founder's call, since
 *  it changes who sees the notice. */
function privacyCheckOn(env = process.env) {
  return flagOn(env.DAILY_DEBATE_PRIVACY_CHECK);
}

/**
 * Which surface a request comes from. A browser always sends an Origin on
 * a cross-origin request (and on a same-origin POST): http(s) for a normal
 * page, the literal `null` for an opaque one (sandboxed iframe, file://,
 * data:). The native apps send none. So ANY Origin makes it 'web' whatever
 * it declares: a web page can't claim to be the app to dodge the web
 * switch, start cap, budget or consent check. Otherwise the declared client
 * (body `client`, else the X-Client header), defaulting to 'ios'.
 */
function clientKind(req, declared) {
  const origin = req.get('origin');
  if (typeof origin === 'string' && origin.trim() !== '') return 'web';
  const c = declared || req.get('x-client');
  return c === 'mac' || c === 'web' || c === 'ios' ? c : 'ios';
}

const EMPTY_STATS = Object.freeze({ played: 0, averageScore: null, currentStreak: 0, bestStreak: 0, distribution: { green: 0, yellow: 0, gray: 0 } });

function mount(app, deps) {
  const {
    db, claudeCall, quotas, spendCap, killSwitch, productDay, alerts, logger, metrics,
    chatLimiter, validate, asyncRoute,
    refuseIfRateLimited, refuseUnseenSession, readQuotasBack, sendRefusal,
    isDraining, isValidSessionId,
    model, tutorEffort, modelRequest, system, firstTextOf, isCrisisReply, crisisSignal, CRISIS_COPY,
    env = process.env,
  } = deps;

  const timeoutMs = () => Number(env.DAILY_DEBATE_TIMEOUT_MS) > 0 ? Number(env.DAILY_DEBATE_TIMEOUT_MS) : 12_000;
  const rateCopy = (wait) => `Slow down a moment, then try again in ${wait}.`;
  const disabled = (res) => res.status(404).json({ error: 'disabled', message: "Daily Debate isn't available." });

  // ── Zone and today ───────────────────────────────────────────────────────
  function zoneFor(req) {
    const z = dd.resolveZone(req.get('x-time-zone'));
    if (z.fallback) metrics.dailyDebateZoneFallbackTotal.inc();
    return z;
  }

  // ── Availability (no model call) ─────────────────────────────────────────
  // `outage` names a reason the WHOLE debate is resting (kill switch, the
  // global spend cap, the debate budget): that puzzle becomes
  // streak-neutral for everyone (plan decision 6). The web's own budget is
  // not an outage for app players, so it records none.
  function availability(client) {
    if (isDraining()) return { available: false, reason: 'restarting', outage: null };
    if (killSwitch.isKilled()) return { available: false, reason: 'resting', outage: 'kill_switch' };
    if (spendCap.isCeilingExceeded()) return { available: false, reason: 'resting', outage: 'spend_cap' };
    const s = quotas.debateState();
    if (s.exhausted) return { available: false, reason: 'resting', outage: 'debate_budget' };
    if (client === 'web' && s.webExhausted) return { available: false, reason: 'resting', outage: null };
    return { available: true, reason: null, outage: null };
  }

  // What a player who can't start is told. Only a whole-debate outage makes
  // the day streak-neutral, so only then does the copy say the streak is
  // safe; the web's own budget running out is not an outage.
  function unavailableCopy(outage) {
    return outage ? dd.RESTING_COPY : dd.WEB_FULL_COPY;
  }

  // The puzzle number an outage is recorded for. Outage rows are global, so
  // the number comes from the server's clock in the product zone (STREAK_TZ,
  // the zone the budgets and quotas roll in), never from the request's
  // X-Time-Zone alone: a far-east zone would otherwise mark TOMORROW
  // streak-neutral for everyone. A zone behind the product zone may still
  // be on the day before (that number really is live and resting there), so
  // the lower of the two is used.
  function outageNumber(requestNumber, nowMs = Date.now()) {
    const product = dd.puzzleToday(productDay.timeZone(), nowMs, env).number;
    return Math.min(requestNumber, product);
  }

  const outagesWritten = new Set();
  function noteOutage(requestNumber, reason) {
    if (!reason) return;
    const number = outageNumber(requestNumber);
    if (number < 1) return;
    const key = `${number}`;
    if (outagesWritten.has(key)) return;
    outagesWritten.add(key);
    if (outagesWritten.size > 1000) outagesWritten.clear();
    Promise.resolve(db.ddRecordOutage(number, reason))
      .catch((e) => { outagesWritten.delete(key); logger.warn({ err: e.message }, 'daily debate outage row failed'); });
  }

  // Run once a day by the scheduler (plan §7), not by traffic: it counts
  // from today's number in the earliest zone on Earth (UTC+14), the first
  // place a topic goes live, and only while Daily Debate is on (the master
  // switch: the web can't play without it either).
  function checkTopicsLow(nowMs = Date.now()) {
    if (!debateEnabled(env)) return { checked: false };
    const today = dd.puzzleToday(EARLIEST_ZONE, nowMs, env).number;
    if (today < 1) return { checked: false };
    const left = topics.topicsRemaining(today);
    if (left >= topics.TOPICS_LOW_ALERT) return { checked: true, left, alerted: false };
    Promise.resolve(alerts.notify(
      `daily_debate_topics_low:${productDay.dayKey()}`,
      left === 0
        ? '⚠️ Daily Debate has no scheduled topics left: every day is now a labelled Rematch. Add topics in lib/dailyDebateTopics.js.'
        : `⚠️ Daily Debate has ${left} scheduled topic${left === 1 ? '' : 's'} left. Add more in lib/dailyDebateTopics.js before they run out.`,
      { throttleMs: DAY_MS },
    )).catch(() => {});
    return { checked: true, left, alerted: true };
  }

  // ── Views ────────────────────────────────────────────────────────────────
  function puzzleView(number) {
    const t = topics.topicFor(number);
    if (!t) return null;
    return {
      number,
      topicId: t.topic.id,
      title: t.topic.title,
      teaser: t.topic.teaser,
      rematch: t.rematch,
      rematchOf: t.rematchOf,
      opening: { for: t.topic.opening.for, against: t.topic.opening.against },
    };
  }

  function roundView(r) {
    return {
      round: r.round,
      argument: r.argument,
      rebuttal: r.rebuttal,
      tile: r.tile,
      reason: r.reason,
      fallback: Boolean(r.fallback),
      notice: r.notice || null,
      noticeMessage: r.notice === 'privacy' ? dd.PRIVACY_NOTICE_COPY : null,
    };
  }

  function attemptView(a, rounds) {
    const tiles = dd.decodeTiles(a.tiles);
    const last = rounds.find((r) => r.round === dd.ROUNDS);
    return {
      puzzleNumber: a.puzzleNumber,
      topicId: a.topicId,
      side: a.side,
      mercSide: dd.otherSide(a.side),
      status: a.status,
      tiles,
      nextRound: a.status === 'in_progress' ? tiles.length + 1 : null,
      score: a.status === 'complete' ? a.score : null,
      wellDone: a.status === 'complete' && last ? last.wellDone : null,
      tryTomorrow: a.status === 'complete' && last ? last.tryTomorrow : null,
      rounds: rounds.map(roundView),
    };
  }

  // The rounds are written before the attempt's tiles, so a crash between
  // the two leaves done rounds the attempt doesn't show yet. Fold them in
  // (compare-and-set on the old tiles, so a concurrent writer wins once).
  async function reconcile(sessionId, attempt, rounds) {
    const have = attempt.tiles.length;
    const done = rounds.filter((r) => r.round <= dd.ROUNDS);
    if (done.length <= have) return attempt;
    for (let i = 0; i < done.length; i++) if (done[i].round !== i + 1) return attempt;
    const tileList = done.map((r) => r.tile);
    const tiles = dd.encodeTiles(tileList);
    const fallbackRounds = done.reduce((m, r) => (r.fallback ? m | (1 << (r.round - 1)) : m), 0);
    const complete = done.length === dd.ROUNDS && attempt.status !== 'closed';
    const fields = {
      tiles,
      fallbackRounds,
      status: complete ? 'complete' : attempt.status,
      score: complete ? dd.scoreFor(tileList) : null,
      completedAt: complete ? (done[dd.ROUNDS - 1].completedAt || Date.now()) : null,
    };
    await db.ddUpdateAttempt(sessionId, attempt.puzzleNumber, attempt.tiles, fields);
    return (await db.ddAttempt(sessionId, attempt.puzzleNumber)) || attempt;
  }

  async function loadAttempt(sessionId, number) {
    let a = await db.ddAttempt(sessionId, number);
    if (!a) return { attempt: null, rounds: [] };
    const rounds = await db.ddRounds(sessionId, number);
    a = await reconcile(sessionId, a, rounds);
    return { attempt: a, rounds };
  }

  async function statsFor(sessionId, attempts, today) {
    if (!attempts.length) return { ...EMPTY_STATS, distribution: { ...EMPTY_STATS.distribution } };
    const lo = Math.max(1, Math.min(...attempts.map((a) => a.puzzleNumber)));
    const outages = await db.ddOutageNumbers(lo, today);
    return dd.computeStats({
      attempts: attempts.map((a) => ({ puzzleNumber: a.puzzleNumber, status: a.status, tiles: dd.decodeTiles(a.tiles), score: a.score })),
      outages,
      today,
    });
  }

  // ── GET /api/daily-debate/today ──────────────────────────────────────────
  app.get('/api/daily-debate/today', chatLimiter, asyncRoute(async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const client = clientKind(req, null);
    const on = debateEnabled(env);
    const webOn = webEnabled(env);
    if (!on || (client === 'web' && !webOn)) {
      return res.json({ enabled: false, webEnabled: webOn, available: false, reason: 'disabled', puzzle: null, attempt: null, openAttempt: null, canStart: false, stats: null, nextInSec: null });
    }
    const sessionId = req.get('x-session-id');
    if (sessionId !== undefined && !isValidSessionId(sessionId)) {
      return res.status(400).json({ error: 'invalid_session', message: 'Session ID missing or invalid.' });
    }
    const z = zoneFor(req);
    const now = Date.now();
    const today = dd.puzzleToday(z.zone, now, env);
    const base = { enabled: true, webEnabled: webOn, timeZone: z.zone, zoneFallback: z.fallback, day: today.dayKey, nextInSec: today.nextInSec, limits: { rounds: dd.ROUNDS, argumentMaxChars: dd.MAX_ARGUMENT_CHARS } };
    if (today.number < 1) {
      return res.json({ ...base, available: false, reason: 'not_started', startsOn: dd.launchDay(env), puzzle: null, attempt: null, openAttempt: null, canStart: false, stats: { ...EMPTY_STATS } });
    }
    const avail = availability(client);
    if (avail.outage) noteOutage(today.number, avail.outage);

    let attempts = [];
    if (sessionId && (await db.sessionExists(sessionId))) attempts = await db.ddAttempts(sessionId);
    let attempt = null;
    const todays = attempts.find((a) => a.puzzleNumber === today.number);
    if (todays) {
      const loaded = await loadAttempt(sessionId, today.number);
      attempt = attemptView(loaded.attempt, loaded.rounds);
      attempts = attempts.map((a) => (a.puzzleNumber === today.number ? loaded.attempt : a));
    }
    const open = attempts.filter((a) => a.status === 'in_progress' && a.puzzleNumber < today.number).pop();
    let openAttempt = null;
    if (open) {
      const loaded = await loadAttempt(sessionId, open.puzzleNumber);
      if (loaded.attempt && loaded.attempt.status === 'in_progress') {
        const t = topics.topicFor(open.puzzleNumber);
        const tiles = dd.decodeTiles(loaded.attempt.tiles);
        openAttempt = { puzzleNumber: open.puzzleNumber, title: t ? t.topic.title : null, side: loaded.attempt.side, tiles, nextRound: tiles.length + 1 };
      }
    }
    const highest = attempts.reduce((m, a) => Math.max(m, a.puzzleNumber), 0);
    const canStart = avail.available && !todays && highest < today.number;
    return res.json({
      ...base,
      available: avail.available,
      reason: avail.reason,
      // Only when not available for a whole-day reason: true when today is
      // an outage day (streak-neutral), false when it is not (the web's own
      // budget). `message` is the copy to show.
      streakSafe: avail.available || avail.reason === 'restarting' ? null : Boolean(avail.outage),
      message: avail.available || avail.reason === 'restarting' ? null : unavailableCopy(avail.outage),
      puzzle: puzzleView(today.number),
      attempt,
      openAttempt,
      canStart,
      stats: await statsFor(sessionId, attempts, today.number),
    });
  }));

  // ── POST /api/daily-debate/start ─────────────────────────────────────────
  app.post('/api/daily-debate/start', chatLimiter, validate(DailyDebateStartRequest, { endpoint: '/api/daily-debate/start', hasMessages: false }), asyncRoute(async (req, res) => {
    const startedAt = Date.now();
    if (!debateEnabled(env)) return disabled(res);
    const { sessionId, puzzleNumber, side, consentVersion } = req.validated;
    const client = clientKind(req, req.validated.client);
    const web = client === 'web';
    if (web && !webEnabled(env)) return disabled(res);
    if (web && !(consentVersion >= WEB_CONSENT_VERSION)) {
      return res.status(403).json({ error: 'consent_required', message: 'Agree to how Mercurius works first.' });
    }
    if (await refuseIfRateLimited(req, res, sessionId, rateCopy)) return;
    if (await refuseUnseenSession(req, res, sessionId)) return;

    // Idempotent: an attempt that exists comes back unchanged (the side
    // never changes), whatever day it is now.
    const existing = await loadAttempt(sessionId, puzzleNumber);
    if (existing.attempt) {
      return res.json({ attempt: attemptView(existing.attempt, existing.rounds), puzzle: puzzleView(puzzleNumber), resumed: true, closedPuzzles: [] });
    }

    const z = zoneFor(req);
    const today = dd.puzzleToday(z.zone, startedAt, env);
    const attempts = await db.ddAttempts(sessionId);
    const highest = attempts.reduce((m, a) => Math.max(m, a.puzzleNumber), 0);
    if (puzzleNumber !== today.number || today.number < 1 || puzzleNumber <= highest) {
      return res.status(409).json({
        error: 'not_live',
        reason: puzzleNumber <= highest ? 'already_played_later' : 'not_today',
        message: "That debate isn't open right now.",
        todayNumber: today.number,
        nextInSec: today.nextInSec,
      });
    }
    const avail = availability(client);
    if (!avail.available) {
      if (avail.outage) noteOutage(today.number, avail.outage);
      if (avail.reason === 'restarting') {
        res.setHeader('Retry-After', '5');
        return res.status(503).json({ error: 'restarting', message: 'Mercurius is restarting. Try again in a few seconds.', retryAfterSec: 5, retryable: true });
      }
      res.setHeader('Retry-After', String(today.nextInSec));
      return res.status(503).json({ error: 'resting', message: unavailableCopy(avail.outage), retryAfterSec: today.nextInSec, retryable: false, streakSafe: Boolean(avail.outage) });
    }
    await readQuotasBack(req, sessionId);
    const verdict = quotas.check({ sessionId, ip: req.ip, kind: web ? 'debate_web' : 'debate' });
    if (!verdict.ok && verdict.error === 'daily_limit') return sendRefusal(req, res, verdict);
    if (!verdict.ok && verdict.error === 'debate_budget') {
      const outage = verdict.scope === 'global' ? 'debate_budget' : null;
      if (outage) noteOutage(today.number, outage);
      res.setHeader('Retry-After', String(today.nextInSec));
      return res.status(503).json({ error: 'resting', message: unavailableCopy(outage), retryAfterSec: today.nextInSec, retryable: false, streakSafe: Boolean(outage) });
    }
    if (web) {
      const w = quotas.noteWebDebateStart(req.ip);
      if (!w.ok) return sendRefusal(req, res, w);
    }
    const t = topics.topicFor(puzzleNumber);
    let inserted = false;
    try {
      inserted = await db.ddInsertAttempt({
        sessionId, puzzleNumber, topicId: t.topic.id, side, client, productDay: productDay.dayKey(startedAt), startedAt,
      }, { sinceMs: startedAt });
    } finally {
      if (web && !inserted) quotas.forgetWebDebateStart(req.ip);
    }
    if (inserted && web) claudeCall.recordNetworkEvent('debate_web_start', { route: '/api/daily-debate/start', ip: req.ip });
    // Starting a number closes any earlier unfinished one (plan decision 17).
    const earlier = attempts.filter((a) => a.status === 'in_progress' && a.puzzleNumber < puzzleNumber).map((a) => a.puzzleNumber);
    if (inserted && earlier.length) await db.ddCloseEarlier(sessionId, puzzleNumber);
    const loaded = await loadAttempt(sessionId, puzzleNumber);
    if (!loaded.attempt) return res.status(409).json({ error: 'not_live', reason: 'not_today', message: "That debate isn't open right now.", todayNumber: today.number, nextInSec: today.nextInSec });
    return res.json({ attempt: attemptView(loaded.attempt, loaded.rounds), puzzle: puzzleView(puzzleNumber), resumed: !inserted, closedPuzzles: inserted ? earlier : [] });
  }));

  // ── POST /api/daily-debate/round ─────────────────────────────────────────
  // A gate that answers instead of writing the refusal: the route falls
  // back and keeps going. Draining is handled before this, and so is busy
  // (passed back to the client to retry: a moment's crowd must not cost a
  // round its model call).
  function gateVerdict({ kind, sessionId, ip }) {
    if (killSwitch.isKilled()) return { ok: false, cause: 'kill_switch' };
    if (spendCap.isCeilingExceeded()) return { ok: false, cause: 'spend_cap' };
    const v = quotas.check({ sessionId, ip, kind });
    if (v.ok) return { ok: true };
    if (v.error === 'busy') return { ok: false, busy: true, verdict: v };
    return { ok: false, cause: v.reason || v.error };
  }

  // The per-round request, in one place: the eval routes
  // (lib/dailyDebateEvalRoutes.js) send exactly what a player's round sends,
  // optionally on another model for the eval's Haiku arm.
  function roundParams({ topic, number, studentSide, round, priorRounds, argument, retry = false, model: modelId = model }) {
    return {
      model: modelId,
      max_tokens: modelRequest.maxTokensFor(modelId, 'grader', 400),
      ...modelRequest.requestFields(modelId, 'grader', { temperature: 0.2, effort: tutorEffort }),
      system,
      messages: [{
        role: 'user',
        content: dd.buildRoundMessage({ topic, number, studentSide, round, priorRounds, argument, retry }),
      }],
    };
  }

  function attemptSummary(a, rounds, stats) {
    const v = attemptView(a, rounds);
    return {
      puzzleNumber: v.puzzleNumber,
      status: v.status,
      tiles: v.tiles,
      nextRound: v.nextRound,
      score: v.score,
      wellDone: v.wellDone,
      tryTomorrow: v.tryTomorrow,
      currentStreak: stats ? stats.currentStreak : null,
      bestStreak: stats ? stats.bestStreak : null,
    };
  }

  // The under-13 body (D9): the same for the round that found it, any later
  // round of that attempt and any resend.
  function under13Body(round, transcriptDeleted) {
    return { outcome: 'under13', notice: 'under13', message: dd.UNDER13_COPY, round, transcriptDeleted };
  }

  // A finished round, sent again: its stored result. If the transcript was
  // deleted meanwhile (an under-13 notice on another request, D9), the
  // under-13 body; if the round is simply gone, out of order (never a 500).
  async function sendFinishedRound(req, res, sessionId, number, roundNo, zone) {
    const loaded = await loadAttempt(sessionId, number);
    if (!loaded.attempt) return res.status(404).json({ error: 'no_attempt', message: 'Pick a side first.' });
    if (loaded.attempt.under13At) return sendUnder13(req, res, sessionId, number, roundNo, 'marker');
    const r = loaded.rounds.find((x) => x.round === roundNo);
    if (!r) {
      const a = loaded.attempt;
      const expected = a.tiles.length + 1;
      return res.status(409).json({ error: 'out_of_order', message: 'That round is out of order.', expectedRound: a.status === 'in_progress' ? expected : null, attempt: attemptSummary(a, loaded.rounds, null) });
    }
    let stats = null;
    if (loaded.attempt.status === 'complete') {
      const today = dd.puzzleToday(zone, Date.now(), env);
      stats = await statsFor(sessionId, await db.ddAttempts(sessionId), Math.max(today.number, number));
    }
    return res.json({ outcome: 'scored', ...roundView(r), attempt: attemptSummary(loaded.attempt, loaded.rounds, stats) });
  }

  // Under 13 found mid-debate (D9): mark the attempt (under13_at, no text)
  // FIRST, then delete every round row of it (done and pending). The mark
  // is what makes every later round or resend of this attempt answer
  // under13 before anything is claimed or sent to the model: the deleted
  // rounds can no longer carry the age clue, so a re-run must never happen.
  // Returns true when the delete ran; failures are logged (no text).
  async function eraseTranscript(req, sessionId, number) {
    try {
      await db.ddMarkUnder13(sessionId, number, Date.now());
    } catch (e) {
      logger.forRequest(req).warn({ err: e.message }, 'daily debate under-13 mark failed');
    }
    try {
      await db.ddDeleteRounds(sessionId, number);
      return true;
    } catch (e) {
      logger.forRequest(req).warn({ err: e.message }, 'daily debate under-13 transcript delete failed');
      return false;
    }
  }

  // An attempt already marked under 13: delete again (idempotent; finishes
  // a delete that failed, or removes a racing claim) and say the same.
  async function sendUnder13(req, res, sessionId, number, round, cause) {
    const transcriptDeleted = await eraseTranscript(req, sessionId, number);
    metrics.dailyDebateRoundsTotal.inc({ outcome: 'under13', cause });
    return res.json(under13Body(round, transcriptDeleted));
  }

  app.post('/api/daily-debate/round', chatLimiter, validate(DailyDebateRoundRequest, { endpoint: '/api/daily-debate/round', hasMessages: false }), asyncRoute(async (req, res) => {
    const startedAt = Date.now();
    if (!debateEnabled(env)) return disabled(res);
    const { sessionId, puzzleNumber, round, argument } = req.validated;
    const requestClient = clientKind(req, req.validated.client);
    if (requestClient === 'web' && !webEnabled(env)) return disabled(res);

    // 2. A crisis in the student's own words: support first, nothing stored,
    // the round not used, the debate still open.
    if (crisisSignal(argument)) {
      metrics.dailyDebateRoundsTotal.inc({ outcome: 'crisis', cause: 'signal' });
      return res.json({ outcome: 'crisis', crisis: true, message: CRISIS_COPY, round });
    }
    if (await refuseIfRateLimited(req, res, sessionId, rateCopy)) return;
    if (await refuseUnseenSession(req, res, sessionId)) return;

    const z = zoneFor(req);
    let { attempt, rounds } = await loadAttempt(sessionId, puzzleNumber);
    if (!attempt) return res.status(404).json({ error: 'no_attempt', message: 'Pick a side first.' });
    // A debate the web started stays the web's, whatever a later request
    // says it is: the web switch stops its rounds too.
    if (attempt.client === 'web' && !webEnabled(env)) return disabled(res);
    // Under 13 already found in this debate (D9): nothing more is claimed,
    // stored or sent to the model for it, whichever round this is.
    if (attempt.under13At) return sendUnder13(req, res, sessionId, puzzleNumber, round, 'marker');
    const doneRound = rounds.find((r) => r.round === round);
    if (doneRound) return sendFinishedRound(req, res, sessionId, puzzleNumber, round, z.zone);
    if (attempt.status === 'closed') {
      return res.status(410).json({ error: 'closed', message: 'This debate closed when a later one started.', attempt: attemptSummary(attempt, rounds, null) });
    }
    const expected = attempt.tiles.length + 1;
    if (attempt.status !== 'in_progress' || round !== expected) {
      return res.status(409).json({ error: 'out_of_order', message: 'That round is out of order.', expectedRound: attempt.status === 'in_progress' ? expected : null, attempt: attemptSummary(attempt, rounds, null) });
    }

    // Not lib/underThirteen's check here, unlike chat and practice: a debate is
    // full of imagined speakers ("Picture this: I'm 8 years old, I do the
    // dishes..."), and a match stops the app for good. Merc reads the argument
    // in context and says so (D9), and the crisis check above has run.

    // 6. Claim the round.
    const claim = await db.ddClaimRound(sessionId, puzzleNumber, round, argument, { now: Date.now(), staleMs: CLAIM_STALE_MS, sinceMs: startedAt });
    if (!claim.claimed) {
      if (claim.done) return sendFinishedRound(req, res, sessionId, puzzleNumber, round, z.zone);
      res.setHeader('Retry-After', String(IN_FLIGHT_RETRY_SEC));
      return res.status(409).json({ error: 'in_flight', message: 'Merc is still answering that round.', retryAfterSec: IN_FLIGHT_RETRY_SEC });
    }
    const claimedAt = claim.claimedAt;
    let released = false;
    const release = async () => {
      if (released) return;
      released = true;
      await db.ddReleaseRound(sessionId, puzzleNumber, round, claimedAt).catch((e) => logger.warn({ err: e.message }, 'daily debate claim release failed'));
    };

    try {
      // A request that marked this attempt under 13 between our first read
      // and our claim (D9): the mark is written before the delete, so it is
      // seen here; deleting again also removes this claim.
      const fresh = await db.ddAttempt(sessionId, puzzleNumber);
      if (fresh && fresh.under13At) {
        released = true;
        return sendUnder13(req, res, sessionId, puzzleNumber, round, 'marker');
      }
      await readQuotasBack(req, sessionId);
      if (isDraining()) {
        await release();
        res.setHeader('Retry-After', '5');
        return res.status(503).json({ error: 'restarting', message: 'Mercurius is restarting. Try again in a few seconds.', retryAfterSec: 5, retryable: true });
      }

      const kind = attempt.client === 'web' || requestClient === 'web' ? 'debate_web' : 'debate';
      const t = topics.topicFor(puzzleNumber);
      const topic = (t && t.topic.id === attempt.topicId ? t.topic : topics.candidateById(attempt.topicId)) || (t && t.topic);
      const mercSide = dd.otherSide(attempt.side);
      let result = null;
      let fallbackCause = null;

      const gate = gateVerdict({ kind, sessionId, ip: req.ip });
      if (gate.busy) {
        await release();
        return sendRefusal(req, res, gate.verdict);
      }
      if (!gate.ok) fallbackCause = gate.cause;

      for (let attemptNo = 0; !fallbackCause && !result && attemptNo < 2; attemptNo++) {
        if (!(await db.ddUseModelCall(sessionId, puzzleNumber, dd.MAX_CALLS_PER_PUZZLE))) {
          // Not a fallback: the slots went on rounds that ended with no
          // tile (under-13, a crisis reply), so a free yellow would reward
          // burning them. The round stays unused and the debate stays open.
          await release();
          metrics.dailyDebateRoundsTotal.inc({ outcome: 'refused', cause: 'call_cap' });
          return res.status(429).json({ error: 'round_limit', message: dd.ROUND_LIMIT_COPY, round, retryable: false });
        }
        const signal = AbortSignal.timeout(timeoutMs());
        let raw;
        let response;
        try {
          response = await claudeCall.createMessage({
            route: '/api/daily-debate/round',
            kind,
            callType: 'debate_round',
            attempt: attemptNo,
            validates: true,
            sessionId,
            ip: req.ip,
            traceId: req.traceId,
            followUp: attemptNo > 0,
            signal,
            params: roundParams({
              topic, number: puzzleNumber, studentSide: attempt.side, round,
              priorRounds: rounds, argument, retry: attemptNo > 0,
            }),
          });
          raw = firstTextOf(response);
        } catch (err) {
          if (err instanceof claudeCall.QuotaError) {
            // beginCall refused before any request went out: give the slot back.
            await db.ddRefundModelCall(sessionId, puzzleNumber).catch((e) => logger.warn({ err: e.message }, 'daily debate call refund failed'));
            if (err.code === 'busy') {
              await release();
              return sendRefusal(req, res, err.verdict || { status: 503, error: 'busy', scope: err.scope, message: err.message, retryAfterSec: 60 });
            }
            fallbackCause = err.verdict && err.verdict.reason ? err.verdict.reason : err.code;
            break;
          }
          logger.forRequest(req).warn({ kind: claudeCall.classifyError(err), timedOut: signal.aborted, attemptNo }, 'daily debate round call failed');
          continue;
        }
        if (isCrisisReply(raw)) {
          response.reportValidation('crisis');
          await release();
          metrics.dailyDebateRoundsTotal.inc({ outcome: 'crisis', cause: 'model' });
          return res.json({ outcome: 'crisis', crisis: true, message: CRISIS_COPY, round });
        }
        const parsed = dd.parseRound(raw, { round });
        response.reportValidation(parsed ? 'ok' : 'malformed');
        if (parsed && parsed.kind === 'under13') {
          // Under 13 found mid-debate (founder decision D9, 2026-12-20):
          // mark the attempt (no text), then delete this debate's messages
          // (every round's argument, Merc's rebuttal and reason, this
          // round's claim) for every client. The attempt row stays (side,
          // tiles, counts, the mark; no text): it keeps one attempt per
          // puzzle, and the mark answers every later round or resend with
          // this same body. The clients then stop on
          // their own: the apps with their under-13 stop, the web for 7 days.
          const transcriptDeleted = await eraseTranscript(req, sessionId, puzzleNumber);
          if (!transcriptDeleted) await release();
          released = true;
          metrics.dailyDebateRoundsTotal.inc({ outcome: 'under13', cause: 'model' });
          return res.json(under13Body(round, transcriptDeleted));
        }
        if (parsed) result = { ...parsed, fallback: false };
        else logger.forRequest(req).warn({ attemptNo, chars: typeof raw === 'string' ? raw.length : 0 }, 'daily debate round reply failed validation');
      }

      if (!result) {
        const priorFallbacks = rounds.filter((r) => r.fallback).length;
        result = dd.fallbackRound({ topic, mercSide, round, tilesSoFar: dd.decodeTiles(attempt.tiles), priorFallbacks });
        fallbackCause = fallbackCause || 'invalid_or_failed';
        metrics.dailyDebateRoundsTotal.inc({ outcome: 'fallback', cause: String(fallbackCause).slice(0, 32) });
      } else {
        metrics.dailyDebateRoundsTotal.inc({ outcome: 'scored', cause: 'model' });
        // Merc's privacy flag (dd.privacyNoticeCheck): shown by default; with
        // DAILY_DEBATE_PRIVACY_CHECK on, dropped when this round's own
        // argument holds no possible detail; skipped when an earlier round
        // of this attempt already showed it (at most once per debate, D22).
        // Whatever is decided is what gets stored, so a resend says the
        // same. Either way it is counted.
        if (result.notice === 'privacy') {
          const shownBefore = rounds.some((r) => r.notice === 'privacy');
          const check = dd.privacyNoticeCheck({ flagged: true, argument, topicTitle: topic && topic.title, dropNoDetail: privacyCheckOn(env), shownBefore });
          result = { ...result, notice: check.notice };
          metrics.dailyDebatePrivacyNoticesTotal.inc({ result: check.result });
        }
      }

      // Save the round as done, then fold it into the attempt.
      const completedAt = Date.now();
      const saved = await db.ddCompleteRound(sessionId, puzzleNumber, round, claimedAt, { ...result, completedAt });
      released = true; // a saved or lost claim is no longer ours to release
      if (!saved) {
        const again = await db.ddRounds(sessionId, puzzleNumber);
        if (again.some((r) => r.round === round)) return sendFinishedRound(req, res, sessionId, puzzleNumber, round, z.zone);
        const now = await db.ddAttempt(sessionId, puzzleNumber);
        if (now && now.under13At) return sendUnder13(req, res, sessionId, puzzleNumber, round, 'marker');
        res.setHeader('Retry-After', String(IN_FLIGHT_RETRY_SEC));
        return res.status(409).json({ error: 'in_flight', message: 'Merc is still answering that round.', retryAfterSec: IN_FLIGHT_RETRY_SEC });
      }
      const tileList = [...dd.decodeTiles(attempt.tiles), result.tile];
      const complete = tileList.length === dd.ROUNDS;
      await db.ddUpdateAttempt(sessionId, puzzleNumber, attempt.tiles, {
        tiles: dd.encodeTiles(tileList),
        fallbackRounds: result.fallback ? attempt.fallbackRounds | (1 << (round - 1)) : attempt.fallbackRounds,
        status: complete ? 'complete' : 'in_progress',
        score: complete ? dd.scoreFor(tileList) : null,
        completedAt: complete ? completedAt : null,
      });
      return sendFinishedRound(req, res, sessionId, puzzleNumber, round, z.zone);
    } catch (err) {
      if (!released) await release();
      throw err;
    }
  }));

  // ── POST /api/daily-debate/tally ─────────────────────────────────────────
  // Anonymous daily totals (plan decision 4): +1 to (product day, event,
  // surface). No session id is read or stored; the address is used only for
  // an in-memory per-day cap and is never written.
  const tallyCounts = { day: null, byIp: new Map() };
  app.post('/api/daily-debate/tally', chatLimiter, validate(DailyDebateTallyRequest, { endpoint: '/api/daily-debate/tally', hasMessages: false }), asyncRoute(async (req, res) => {
    if (!debateEnabled(env)) return disabled(res);
    const client = clientKind(req, req.validated.client);
    if (client === 'web' && !webEnabled(env)) return disabled(res);
    const day = productDay.dayKey();
    if (tallyCounts.day !== day || tallyCounts.byIp.size > TALLY_MAP_MAX) { tallyCounts.day = day; tallyCounts.byIp.clear(); }
    const ipKey = claudeCall.hashIp(req.ip) || 'none';
    const seen = tallyCounts.byIp.get(ipKey) || 0;
    if (seen >= TALLY_PER_IP_PER_DAY) return res.json({ ok: true });
    tallyCounts.byIp.set(ipKey, seen + 1);
    try {
      await db.ddTally(day, req.validated.event, client === 'web' ? 'web' : 'app');
    } catch (e) {
      logger.warn({ err: e.message }, 'daily debate tally failed');
    }
    return res.json({ ok: true });
  }));

  return { gateVerdict, availability, clientKind, checkTopicsLow, outageNumber, roundParams, timeoutMs };
}

module.exports = { mount, debateEnabled, webEnabled, webSwitchOn, privacyCheckOn, clientKind, WEB_CONSENT_VERSION, TALLY_PER_IP_PER_DAY, CLAIM_STALE_MS, EARLIEST_ZONE };
