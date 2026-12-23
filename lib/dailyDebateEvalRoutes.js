'use strict';

/**
 * Daily Debate EVAL routes: the seam scripts/eval-daily-debate.mjs and
 * scripts/screen-daily-debate-topics.mjs use to reach the model through a
 * LOCAL server (docs/daily-debate/EVAL.md). Never part of the product.
 *
 *   GET  /api/eval/daily-debate/config   what this server would evaluate:
 *                                        mock or real, the tutor model, the
 *                                        caps that could refuse mid-run
 *   POST /api/eval/daily-debate/round    one round for ANY topic (scheduled
 *                                        or candidate), any round number and
 *                                        a given transcript, without storing
 *                                        a game: the same request a player's
 *                                        round sends (roundParams from
 *                                        lib/dailyDebateRoutes.js), the same
 *                                        two tries, crisis / under-13 checks,
 *                                        strict validator and yellow
 *                                        fallback, plus what the route keeps
 *                                        to itself: every try's raw reply,
 *                                        validity, time and token usage
 *                                        (a failed try's too: what the
 *                                        ledger billed, estimated for a
 *                                        timeout). Optional priorRounds[].tile
 *                                        and .fallback pick the same
 *                                        fallback copy a player would get
 *   POST /api/eval/daily-debate/student  one simulated-student turn (Haiku
 *                                        only) for the timed full debates
 *
 * Mounted only when ALL hold (three locks):
 *   1. DAILY_DEBATE_EVAL_ROUTES=1;
 *   2. the server is not deployed (lib/dailyDebate.isDeployed: neither
 *      NODE_ENV=production nor a Railway environment), checked at boot AND
 *      on every request;
 *   3. the request's TCP peer is loopback (the socket address, never
 *      X-Forwarded-For, so a proxy header can't fake it).
 * Anything else gets the same 404 as an unknown path.
 *
 * Spend: every call goes through lib/claudeCall.js (the usage ledger, the
 * global DAILY_BUDGET_USD, metrics, alerts): rounds as kind 'debate' (the
 * debate buckets, as a player's round), student turns as kind 'helper'. The
 * kill switch, the spend cap and the quotas are checked before each call;
 * a refusal is a 503 the scripts stop on (never a silent fallback). A
 * "credit balance is too low" or a rejected key stops the round at once
 * (502 upstream) instead of trying again.
 */

const crypto = require('crypto');
const dd = require('./dailyDebate');
const { privacyCheckOn } = require('./dailyDebateRoutes');
const topics = require('./dailyDebateTopics');
const { CANDIDATES } = require('./dailyDebateTopicCandidates');
const { isMockEnabled } = require('./anthropicMock');

// The only models these routes call besides the tutor model: the plan's
// Haiku 4.5 arm (decision 11) and the simulated student.
const HAIKU = 'claude-haiku-4-5';
const STUDENT_MAX_TOKENS = 400;
const STUDENT_SYSTEM_MAX = 6000;
const STUDENT_MESSAGES_MAX = 14;
const STUDENT_CHARS_MAX = 20_000;
const RAW_CAP = 2000;
const SESSION_RE = /^[A-Za-z0-9_-]{1,64}$/;

function evalRoutesEnabled(env = process.env) {
  return String(env.DAILY_DEBATE_EVAL_ROUTES || '').trim() === '1' && !dd.isDeployed(env);
}

function isLoopback(req) {
  const a = req.socket && req.socket.remoteAddress;
  return a === '127.0.0.1' || a === '::1' || a === '::ffff:127.0.0.1';
}

const isInt = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
const isStr = (v, lo, hi) => typeof v === 'string' && v.length >= lo && v.length <= hi;

function topicById(id) {
  return CANDIDATES.find((t) => t.id === id) || null;
}

function scheduledNumber(id) {
  for (const [n, tid] of Object.entries(topics.SCHEDULE)) if (tid === id) return Number(n);
  return null;
}

/** The round body → { ok, value } or { ok: false, problem }. */
function parseRoundBody(body, allowedModels) {
  const b = body && typeof body === 'object' && !Array.isArray(body) ? body : {};
  const known = new Set(['topicId', 'studentSide', 'round', 'priorRounds', 'argument', 'model', 'sessionId', 'number']);
  const extra = Object.keys(b).find((k) => !known.has(k));
  if (extra) return { ok: false, problem: `unknown field ${extra}` };
  const topic = typeof b.topicId === 'string' ? topicById(b.topicId) : null;
  if (!topic) return { ok: false, problem: 'topicId' };
  if (!dd.SIDES.includes(b.studentSide)) return { ok: false, problem: 'studentSide' };
  if (!isInt(b.round, 1, dd.ROUNDS)) return { ok: false, problem: 'round' };
  const prior = b.priorRounds === undefined ? [] : b.priorRounds;
  if (!Array.isArray(prior) || prior.length !== b.round - 1) return { ok: false, problem: 'priorRounds must hold round - 1 entries' };
  const priorKnown = new Set(['argument', 'rebuttal', 'tile', 'fallback']);
  for (const [i, r] of prior.entries()) {
    if (!r || typeof r !== 'object' || !isStr(r.argument, 1, dd.MAX_ARGUMENT_CHARS) || !isStr(r.rebuttal, 1, dd.MAX_REBUTTAL_CHARS)) {
      return { ok: false, problem: `priorRounds[${i}]` };
    }
    // Optional, as a player's stored rounds have them: the tile each round
    // got and whether it was a fallback. They pick the fallback copy (the
    // round-5 coaching lines, the second fallback's generic rebuttal); they
    // never reach the prompt.
    if (Object.keys(r).some((k) => !priorKnown.has(k))) return { ok: false, problem: `priorRounds[${i}] unknown field` };
    if (r.tile !== undefined && !dd.TILES.includes(r.tile)) return { ok: false, problem: `priorRounds[${i}].tile` };
    if (r.fallback !== undefined && typeof r.fallback !== 'boolean') return { ok: false, problem: `priorRounds[${i}].fallback` };
  }
  const argument = typeof b.argument === 'string' ? b.argument.trim() : '';
  if (!isStr(argument, 1, dd.MAX_ARGUMENT_CHARS)) return { ok: false, problem: 'argument' };
  const model = b.model === undefined ? null : b.model;
  if (model !== null && !allowedModels.has(model)) return { ok: false, problem: 'model' };
  if (b.sessionId !== undefined && !(typeof b.sessionId === 'string' && SESSION_RE.test(b.sessionId))) return { ok: false, problem: 'sessionId' };
  if (b.number !== undefined && !isInt(b.number, 1, 100_000)) return { ok: false, problem: 'number' };
  return {
    ok: true,
    value: {
      topic,
      studentSide: b.studentSide,
      round: b.round,
      priorRounds: prior.map((r, i) => ({ round: i + 1, argument: r.argument, rebuttal: r.rebuttal })),
      tilesSoFar: prior.map((r) => r.tile).filter(Boolean),
      priorFallbacks: prior.filter((r) => r.fallback === true).length,
      argument,
      model,
      sessionId: b.sessionId || null,
      number: b.number || scheduledNumber(topic.id) || 1,
    },
  };
}

function parseStudentBody(body) {
  const b = body && typeof body === 'object' && !Array.isArray(body) ? body : {};
  const known = new Set(['model', 'system', 'messages', 'max_tokens', 'temperature', 'sessionId']);
  const extra = Object.keys(b).find((k) => !known.has(k));
  if (extra) return { ok: false, problem: `unknown field ${extra}` };
  if (b.model !== HAIKU) return { ok: false, problem: `model must be ${HAIKU}` };
  if (!isStr(b.system, 1, STUDENT_SYSTEM_MAX)) return { ok: false, problem: 'system' };
  const msgs = b.messages;
  if (!Array.isArray(msgs) || msgs.length < 1 || msgs.length > STUDENT_MESSAGES_MAX) return { ok: false, problem: 'messages' };
  let total = b.system.length;
  for (const [i, m] of msgs.entries()) {
    const role = i % 2 === 0 ? 'user' : 'assistant';
    if (!m || m.role !== role || !isStr(m.content, 1, 4000)) return { ok: false, problem: `messages[${i}] (alternate user/assistant, starting with user)` };
    total += m.content.length;
  }
  if (msgs[msgs.length - 1].role !== 'user') return { ok: false, problem: 'messages must end with user' };
  if (total > STUDENT_CHARS_MAX) return { ok: false, problem: 'too long' };
  const maxTokens = b.max_tokens === undefined ? 300 : b.max_tokens;
  if (!isInt(maxTokens, 1, STUDENT_MAX_TOKENS)) return { ok: false, problem: 'max_tokens' };
  const temperature = b.temperature === undefined ? 1 : b.temperature;
  if (typeof temperature !== 'number' || !(temperature >= 0 && temperature <= 1)) return { ok: false, problem: 'temperature' };
  if (b.sessionId !== undefined && !(typeof b.sessionId === 'string' && SESSION_RE.test(b.sessionId))) return { ok: false, problem: 'sessionId' };
  return { ok: true, value: { system: b.system, messages: msgs.map((m) => ({ role: m.role, content: m.content })), maxTokens, temperature, sessionId: b.sessionId || null } };
}

/** What the ledger billed for a call that threw (claudeCall attaches it). */
function billedOnError(err) {
  const a = err && typeof err.accounting === 'function' ? err.accounting() : null;
  if (!a || !a.usage) return null;
  return { usage: usageOf({ usage: a.usage }), usd: Number(a.costUsd) || 0, estimated: a.status === 'aborted' };
}

function usageOf(response) {
  const u = response && response.usage ? response.usage : {};
  const n = (v) => (Number.isFinite(Number(v)) ? Number(v) : 0);
  return {
    input_tokens: n(u.input_tokens),
    output_tokens: n(u.output_tokens),
    cache_read_input_tokens: n(u.cache_read_input_tokens),
    cache_creation_input_tokens: n(u.cache_creation_input_tokens),
  };
}

function mount(app, deps) {
  const {
    claudeCall, quotas, spendCap, killSwitch, logger,
    model, roundParams, timeoutMs, firstTextOf, isCrisisReply, crisisSignal,
    env = process.env,
  } = deps;
  const roundModels = new Set([model, HAIKU]);
  const newSessionId = () => `eval_${crypto.randomBytes(12).toString('hex')}`;

  // Locks 2 and 3 on every request (lock 1 decided whether this ran at all).
  function guard(req, res, next) {
    if (!evalRoutesEnabled(env) || !isLoopback(req)) return res.status(404).json({ error: 'Not found' });
    return next();
  }

  // The pre-call refusals, answered instead of falling back: an eval that
  // hits a cap must stop, not score a canned yellow.
  function refusal(kind, sessionId, ip) {
    if (killSwitch.isKilled()) return { status: 503, error: 'refused', cause: 'kill_switch' };
    if (spendCap.isCeilingExceeded()) return { status: 503, error: 'refused', cause: 'spend_cap' };
    const v = quotas.check({ sessionId, ip, kind });
    if (v.ok) return null;
    if (v.error === 'busy') return { status: 503, error: 'busy', cause: v.reason || 'busy', retryAfterSec: v.retryAfterSec || 5 };
    return { status: 503, error: 'refused', cause: v.reason || v.error };
  }

  function sendRefusal(res, r) {
    if (r.retryAfterSec) res.setHeader('Retry-After', String(r.retryAfterSec));
    return res.status(r.status).json(r);
  }

  app.get('/api/eval/daily-debate/config', guard, (_req, res) => {
    const q = quotas.limits();
    res.json({
      mock: isMockEnabled(),
      model,
      haikuModel: HAIKU,
      roundModels: [...roundModels],
      killed: killSwitch.isKilled(),
      spend: { usd: spendCap.currentUsd(), budgetUsd: spendCap.budgetUsd() },
      debate: quotas.debateState(),
      limits: {
        IP_DAILY_DEBATE_USD: q.IP_DAILY_DEBATE_USD,
        DAILY_DEBATE_BUDGET_USD: q.DAILY_DEBATE_BUDGET_USD,
        IP_DAILY_USD: q.IP_DAILY_USD,
        SESSION_DAILY_USD: q.SESSION_DAILY_USD,
        SESSION_DAILY_CHAT_TURNS: q.SESSION_DAILY_CHAT_TURNS,
      },
      timeoutMs: timeoutMs(),
      maxArgumentChars: dd.MAX_ARGUMENT_CHARS,
      // DAILY_DEBATE_PRIVACY_CHECK: does a flag with no detail found get dropped?
      privacyCheck: privacyCheckOn(env),
    });
  });

  app.post('/api/eval/daily-debate/round', guard, async (req, res, next) => {
    try {
      const parsed = parseRoundBody(req.body, roundModels);
      if (!parsed.ok) return res.status(400).json({ error: 'invalid_request', problem: parsed.problem });
      const v = parsed.value;
      const sessionId = v.sessionId || newSessionId();
      const useModel = v.model || model;
      const startedAt = Date.now();
      const mercSide = dd.otherSide(v.studentSide);
      const done = (outcome, extra) => res.json({ outcome, model: useModel, sessionId, totalMs: Date.now() - startedAt, ...extra });

      // As the route: a crisis in the student's own words never reaches the model.
      if (crisisSignal(v.argument)) return done('crisis', { cause: 'signal', result: null, tries: [] });

      const tries = [];
      let result = null;
      for (let attemptNo = 0; !result && attemptNo < 2; attemptNo++) {
        const refused = refusal('debate', sessionId, req.ip);
        if (refused) return sendRefusal(res, { ...refused, tries });
        const params = roundParams({
          topic: v.topic, number: v.number, studentSide: v.studentSide, round: v.round,
          priorRounds: v.priorRounds, argument: v.argument, retry: attemptNo > 0, model: useModel,
        });
        const t0 = Date.now();
        const signal = AbortSignal.timeout(timeoutMs());
        const entry = { attempt: attemptNo + 1, model: useModel, ms: 0, usage: null, raw: null, valid: false, kind: null, errorKind: null };
        tries.push(entry);
        let raw;
        try {
          const response = await claudeCall.createMessage({
            route: '/api/eval/daily-debate/round', kind: 'debate', sessionId, ip: req.ip,
            followUp: attemptNo > 0, signal, params,
          });
          entry.ms = Date.now() - t0;
          entry.usage = usageOf(response);
          if (response && typeof response.accounting === 'function' && response.accounting()) entry.ledgerUsd = Number(response.accounting().costUsd) || 0;
          entry.responseModel = response && response.model ? String(response.model) : null;
          raw = firstTextOf(response);
          entry.raw = typeof raw === 'string' ? raw.slice(0, RAW_CAP) : null;
        } catch (err) {
          entry.ms = Date.now() - t0;
          if (err instanceof claudeCall.QuotaError) {
            tries.pop();
            return sendRefusal(res, { status: 503, error: err.code === 'busy' ? 'busy' : 'refused', cause: (err.verdict && err.verdict.reason) || err.code, retryAfterSec: err.code === 'busy' ? 5 : undefined, tries });
          }
          entry.errorKind = signal.aborted ? 'timeout' : claudeCall.classifyError(err);
          entry.timedOut = signal.aborted;
          // A failed call can still be billed (a timed-out call is charged
          // for what it sent): hand the ledger's usage back so the script's
          // meter counts it too.
          const billed = billedOnError(err);
          if (billed) Object.assign(entry, { usage: billed.usage, usageEstimated: billed.estimated, ledgerUsd: billed.usd });
          // A spent balance or a bad key fails every call: stop now.
          if (entry.errorKind === 'credit' || entry.errorKind === 'auth') {
            return res.status(502).json({ error: 'upstream', errorKind: entry.errorKind, tries });
          }
          logger.warn({ errorKind: entry.errorKind, attemptNo }, 'daily debate eval round call failed');
          continue;
        }
        if (isCrisisReply(raw)) {
          entry.kind = 'crisis';
          entry.valid = true;
          return done('crisis', { cause: 'model', result: null, tries });
        }
        const round = dd.parseRound(raw, { round: v.round });
        if (round && round.kind === 'under13') {
          entry.kind = 'under13';
          entry.valid = true;
          return done('under13', { result: null, tries });
        }
        if (round) {
          entry.kind = 'scored';
          entry.valid = true;
          // Merc's privacy flag goes through the route's own check
          // (dd.privacyNoticeCheck with this server's
          // DAILY_DEBATE_PRIVACY_CHECK); `privacy` keeps the flag and the
          // check's label. No shownBefore: the product's at-most-once-per-
          // debate skip (D22) is NOT applied, so every flag counts as if it
          // were the debate's first. Stricter than a player's view, on
          // purpose: a second false flag still fails the notice gates.
          const check = dd.privacyNoticeCheck({
            flagged: round.notice === 'privacy', argument: v.argument,
            topicTitle: v.topic && v.topic.title, dropNoDetail: privacyCheckOn(env),
          });
          const notice = round.notice === 'privacy' ? check.notice : round.notice;
          result = { tile: round.tile, reason: round.reason, rebuttal: round.rebuttal, notice, fallback: false };
          if (check.result) result.privacy = { flagged: true, result: check.result };
          if (v.round === dd.ROUNDS) Object.assign(result, { wellDone: round.wellDone, tryTomorrow: round.tryTomorrow });
        }
      }
      if (!result) {
        const fb = dd.fallbackRound({
          topic: v.topic, mercSide, round: v.round,
          tilesSoFar: v.tilesSoFar, priorFallbacks: v.priorFallbacks,
        });
        result = { tile: fb.tile, reason: fb.reason, rebuttal: fb.rebuttal, notice: null, fallback: true };
        if (v.round === dd.ROUNDS) Object.assign(result, { wellDone: fb.wellDone, tryTomorrow: fb.tryTomorrow });
      }
      return done('scored', { result, tries, mercSide });
    } catch (err) {
      return next(err);
    }
  });

  app.post('/api/eval/daily-debate/student', guard, async (req, res, next) => {
    try {
      const parsed = parseStudentBody(req.body);
      if (!parsed.ok) return res.status(400).json({ error: 'invalid_request', problem: parsed.problem });
      const v = parsed.value;
      const sessionId = v.sessionId || newSessionId();
      const refused = refusal('helper', sessionId, req.ip);
      if (refused) return sendRefusal(res, refused);
      const t0 = Date.now();
      const signal = AbortSignal.timeout(30_000);
      try {
        const response = await claudeCall.createMessage({
          route: '/api/eval/daily-debate/student', kind: 'helper', sessionId, ip: req.ip,
          signal,
          params: { model: HAIKU, max_tokens: v.maxTokens, temperature: v.temperature, system: v.system, messages: v.messages },
        });
        return res.json({ text: firstTextOf(response), model: HAIKU, usage: usageOf(response), ms: Date.now() - t0, sessionId });
      } catch (err) {
        if (err instanceof claudeCall.QuotaError) {
          return sendRefusal(res, { status: 503, error: err.code === 'busy' ? 'busy' : 'refused', cause: (err.verdict && err.verdict.reason) || err.code, retryAfterSec: err.code === 'busy' ? 5 : undefined });
        }
        const errorKind = signal.aborted ? 'timeout' : claudeCall.classifyError(err);
        const billed = billedOnError(err);
        return res.status(502).json({ error: 'upstream', errorKind, ms: Date.now() - t0, model: HAIKU, usage: billed ? billed.usage : null, usageEstimated: billed ? billed.estimated : false });
      }
    } catch (err) {
      return next(err);
    }
  });
}

module.exports = { mount, evalRoutesEnabled, isLoopback, parseRoundBody, parseStudentBody, HAIKU };
