'use strict';

/**
 * Prometheus metrics registry + Express middleware.
 *
 * Exposes:
 *   - `http_requests_total` — Counter{method, route, status}
 *   - `http_request_duration_seconds` — Histogram{method, route}
 *   - `anthropic_errors_total` — Counter{endpoint, kind}
 *   - `rate_limit_rejections_total` — Counter{scope, endpoint}
 *   - `validation_errors_total` — Counter{endpoint, code}
 *   - `crisis_resource_replies_total` — Counter{kind}
 *   - `model_refusals_total` — Counter{route, kind}
 *   - Node process metrics (`process_*`, `nodejs_*`) via
 *     `collectDefaultMetrics` — memory, event-loop lag, GC duration.
 *
 * Design:
 *   - One shared `Registry`, exported via `getRegister()` so the
 *     `/metrics` handler can render it.
 *   - `observe(req, res)` middleware fires on `res.finish` so every
 *     response — regardless of origin — updates the counters.
 *   - Route labels are normalized via Express's matched route
 *     pattern (`req.route?.path`) rather than the raw URL, so
 *     `/api/session/abc_123` and `/api/session/xyz_999` both land
 *     in the same bucket (`/api/session/:sessionId`). Unrecognized
 *     paths collapse to `unmatched` to prevent label-cardinality
 *     blowup from scanners / random 404 traffic.
 *   - Status labels are the numeric code as a string. 2xx / 4xx /
 *     5xx granularity matters; prom-client doesn't bucket it for us.
 *
 * Operator notes:
 *   - Scrape at `GET /metrics`. server.js mounts it behind its
 *     rate limiter and requireAdmin (send `x-admin-password`): the
 *     series expose per-route cost and token counts. Without the
 *     header it answers 401.
 *   - Running multiple instances: prom-client's default registry is
 *     per-process. Prometheus handles aggregation via multiple
 *     scrapes, no Redis needed.
 */

const promClient = require('prom-client');

const register = new promClient.Registry();

// Add service-level labels so multi-service dashboards can filter.
register.setDefaultLabels({ service: 'mercurius' });

// Default process metrics (heap, event-loop lag, GC pauses).
promClient.collectDefaultMetrics({ register });

const httpRequestsTotal = new promClient.Counter({
  name: 'http_requests_total',
  help: 'Count of inbound HTTP requests by method, matched route, and status code',
  labelNames: ['method', 'route', 'status'],
  registers: [register],
});

const httpRequestDurationSeconds = new promClient.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Wall-clock duration of inbound HTTP requests',
  labelNames: ['method', 'route'],
  // Buckets tuned for an AI-proxying API: most requests are under
  // a second (quick validation rejects, health checks), streaming
  // chats run multi-second. Beyond 30s we just collapse to +Inf.
  buckets: [0.01, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 30],
  registers: [register],
});

const anthropicErrorsTotal = new promClient.Counter({
  name: 'anthropic_errors_total',
  help: 'Errors returned by the upstream Anthropic API, by endpoint + kind',
  labelNames: ['endpoint', 'kind'],
  registers: [register],
});

const rateLimitRejectionsTotal = new promClient.Counter({
  name: 'rate_limit_rejections_total',
  help: '429 rejections, labeled by limit scope + endpoint',
  labelNames: ['scope', 'endpoint'],
  registers: [register],
});

const validationErrorsTotal = new promClient.Counter({
  name: 'validation_errors_total',
  help: 'Zod-layer validation rejections, labeled by endpoint + legacy error code',
  labelNames: ['endpoint', 'code'],
  registers: [register],
});

// ── Standby gamification (mascot: Mercury) ──
// Only ever incremented from the flag-gated /api/progression routes, so these
// stay at zero unless GAMIFICATION_ENABLED is on. They track the *engagement*
// layer (XP/Level) — never rank, which is a separate, un-instrumented track.
const gamificationEventsTotal = new promClient.Counter({
  name: 'gamification_events_total',
  help: 'Progression events by reason + outcome status (awarded/capped_day/capped_session/idempotent/diminished_to_zero)',
  labelNames: ['reason', 'status'],
  registers: [register],
});

const gamificationXpAwardedTotal = new promClient.Counter({
  name: 'gamification_xp_awarded_total',
  help: 'Total XP points awarded, by reason',
  labelNames: ['reason'],
  registers: [register],
});

// ── Model spend + capacity (incremented only from lib/claudeCall.js) ──
// `kind` is one of input | output | cache_read | cache_write so a single
// counter family answers "what did caching actually save" per route.
const anthropicTokensTotal = new promClient.Counter({
  name: 'anthropic_tokens_total',
  help: 'Tokens consumed by upstream model calls, by route, model, and token kind',
  labelNames: ['route', 'model', 'kind'],
  registers: [register],
});

const anthropicCostUsdTotal = new promClient.Counter({
  name: 'anthropic_cost_usd_total',
  help: 'Estimated USD cost of upstream model calls (lib/pricing rates), by route and model',
  labelNames: ['route', 'model'],
  registers: [register],
});

const inflightStreams = new promClient.Gauge({
  name: 'inflight_model_calls',
  help: 'Model calls currently open (streams + non-streaming requests)',
  registers: [register],
});

const quotaRejectionsTotal = new promClient.Counter({
  name: 'quota_rejections_total',
  help: 'Requests refused by a daily quota, in-flight cap, budget, or kill switch, by scope',
  labelNames: ['scope'],
  registers: [register],
});

// Spec R2: one coarse count per answer-first turn's coaching frame — no text,
// no ids. status: open | none; reason: none on open, else not_asked | safety |
// cut_off | model | dropped (lib/coach/frames frameMetricLabels).
const coachCardTotal = new promClient.Counter({
  name: 'coach_card_total',
  help: 'Spec R2 "Merc asks" card outcomes per answer-first turn, by status and coarse reason',
  labelNames: ['status', 'reason'],
  registers: [register],
});

// Spec R2 Pass 4 (spec §9 "measure … time to card readiness", §10 coverage):
// coach_card_total above counts only the answer's own `coach` frame (see
// lib/coach/frames.js frameMetricLabels); a card reply's `coach_state` and a
// "Retry question" have their own series, so neither inflates coverage.
const coachReplyTotal = new promClient.Counter({
  name: 'coach_reply_total',
  help: 'Spec R2 card replies answered, by the coach_state they produced (open | finished | explained | invalidated)',
  labelNames: ['status'],
  registers: [register],
});

const coachRetryTotal = new promClient.Counter({
  name: 'coach_retry_total',
  help: 'Spec R2 "Retry question" calls that reached the model, by result (open | none | dropped)',
  labelNames: ['status'],
  registers: [register],
});

// R2 fixes: a tap answered by code. "I'm not sure" is its own result, never a
// wrong answer.
const coachTapTotal = new promClient.Counter({
  name: 'coach_tap_total',
  help: 'Taps on a card, by step (1 | 2) and result (correct | incorrect | unsure)',
  labelNames: ['step', 'result'],
  registers: [register],
});

const coachStepTwoTotal = new promClient.Counter({
  name: 'coach_step_two_total',
  help: 'The smaller question after a miss, by what came of it (shown | dropped)',
  labelNames: ['status'],
  registers: [register],
});

const coachResolvedTotal = new promClient.Counter({
  name: 'coach_resolved_total',
  help: 'Cards that ended with their right option shown, by who ended them (student | merc) and outcome (correct | explained)',
  labelNames: ['by', 'outcome'],
  registers: [register],
});

const coachHelpTotal = new promClient.Counter({
  name: 'coach_help_total',
  help: 'POST /api/coach/help calls that reached the model, by kind and result (open | resolved | failed)',
  labelNames: ['kind', 'status'],
  registers: [register],
});

// Server-side time from receiving an answer-first turn to writing its `coach`
// frame (the card is ready). Time to the first visible answer is the usage
// ledger's first_token_ms (admin stats `ttft`). Server clock only: the
// network to the device is not in either number.
const coachCardReadySeconds = new promClient.Histogram({
  name: 'coach_card_ready_seconds',
  help: 'Spec R2: seconds from receiving an answer-first turn to sending its coach frame, by frame status',
  labelNames: ['status'],
  buckets: [0.5, 1, 2, 3, 5, 8, 13, 20, 30, 60],
  registers: [register],
});

/** Records one coaching frame's labels (lib/coach/frames.js frameMetricLabels); best effort. */
function recordCoachFrame(labels, { seconds = null } = {}) {
  if (!labels) return;
  try {
    if (labels.series === 'reply') {
      coachReplyTotal.inc({ status: labels.status });
      if (labels.by) coachResolvedTotal.inc({ by: labels.by, outcome: labels.outcome });
      return;
    }
    coachCardTotal.inc({ status: labels.status, reason: labels.reason });
    if (typeof seconds === 'number' && Number.isFinite(seconds) && seconds >= 0) {
      coachCardReadySeconds.observe({ status: labels.status }, seconds);
    }
  } catch { /* metrics are best effort */ }
}

// Spec R2 practice routes: coarse outcomes only, no ids, no text. status by route:
//   items     ok, short, invalid_result, cannot_generate, timeout, api_error,
//             error (a bug), crisis, client_gone
//   jobs      one per job, when it ends: ok, short, cancelled, crisis, or why it
//             has no question: invalid_result, cannot_generate, timeout, api_error,
//             daily_limit, coach_disabled, service_disabled, spend_cap
//   grade     graded, unclear, invalid
//   feedback  open, finished, explained, fallback, explain, direct, limit,
//             safety, crisis, words, malformed, timeout, error
const practiceTotal = new promClient.Counter({
  name: 'practice_total',
  help: 'Spec R2 practice route outcomes, by route and coarse status',
  labelNames: ['route', 'status'],
  registers: [register],
});

const lessonEventsTotal = new promClient.Counter({
  name: 'lesson_events_total',
  help: 'Curriculum lesson lifecycle events (start / turn / complete)',
  labelNames: ['event'],
  registers: [register],
});

// Replies that handed a student the crisis resources (988 / 741741). A count
// only: no text, no session. What to alert on is the founder's policy call.
const crisisResourceRepliesTotal = new promClient.Counter({
  name: 'crisis_resource_replies_total',
  help: 'Chat replies that contained the crisis resources (988 / 741741), by call kind',
  labelNames: ['kind'],
  registers: [register],
});

// Chat turns that were a safety turn (contract section 3): what kind, and
// whether our own check or the model's field said so. A count only.
const safetyTurnsTotal = new promClient.Counter({
  name: 'safety_turns_total',
  help: 'Safety turns in chat, by kind (crisis, under_13, refused) and source (check, model)',
  labelNames: ['kind', 'source'],
  registers: [register],
});

// Model replies refused outright (stop_reason "refusal", or no text at all)
// that the server answered with REFUSAL_COPY instead. A count only.
const modelRefusalsTotal = new promClient.Counter({
  name: 'model_refusals_total',
  help: 'Chat replies the model refused outright, answered with the safe refusal copy, by route and call kind',
  labelNames: ['route', 'kind'],
  registers: [register],
});

// Earlier photos shown to the model again on a later turn (photo re-attach,
// AUD-10). A count only: each image costs image tokens on that turn.
const photoReattachedImagesTotal = new promClient.Counter({
  name: 'photo_reattached_images_total',
  help: 'Earlier photos re-attached to the user turn they came with, by call kind',
  labelNames: ['kind'],
  registers: [register],
});

const crisisTurnsWithheldTotal = new promClient.Counter({
  name: 'crisis_turns_withheld_total',
  help: 'Historical user turns sent to the model as a placeholder because the reply to them gave crisis resources, by call kind',
  labelNames: ['kind'],
  registers: [register],
});

/**
 * Normalize an Express request to a stable route label. Falls back
 * to `unmatched` when no route was matched (unknown URL / 404s from
 * the fallthrough) — keeps label cardinality bounded.
 */
function routeLabel(req) {
  // `req.route` is only set for matched Express routes after the
  // router runs. Prefer `baseUrl + route.path`, fall back to the
  // literal path. Unmatched paths → single bucket.
  if (req.route && req.route.path) {
    return (req.baseUrl || '') + req.route.path;
  }
  if (req.originalUrl && req.originalUrl.startsWith('/api/')) {
    // Some 404 fallthroughs never acquire a matched route.
    return 'unmatched';
  }
  return 'unmatched';
}

/**
 * Express middleware that observes every response. Stashes a
 * high-resolution start time on the request, then on
 * `res.on('finish')` records the count + duration.
 */
function observe() {
  return (req, res, next) => {
    const start = process.hrtime.bigint();
    res.on('finish', () => {
      const route = routeLabel(req);
      const status = String(res.statusCode);
      const method = req.method;
      const durationSec = Number(process.hrtime.bigint() - start) / 1e9;

      httpRequestsTotal.inc({ method, route, status });
      httpRequestDurationSeconds.observe({ method, route }, durationSec);
    });
    next();
  };
}

/**
 * Mount GET /metrics on the given Express app. Any extra arguments are
 * Express middleware run before the handler (server.js passes the admin
 * limiter + password check so the scrape endpoint is not public).
 */
function mount(app, path = '/metrics', ...middleware) {
  app.get(path, ...middleware, async (_req, res) => {
    res.setHeader('Content-Type', register.contentType);
    res.send(await register.metrics());
  });
}

// Daily Debate: how each round ended (scored by the model, the fixed
// fallback, a crisis hand-off, the under-13 notice) and how often a
// request's X-Time-Zone was missing or unknown (New York was used). An
// under13 with cause "model" is Merc's notice; cause "marker" is a later
// round or resend of an attempt already marked under 13 (D9: no model call).
const dailyDebateRoundsTotal = new promClient.Counter({
  name: 'daily_debate_rounds_total',
  help: 'Daily Debate rounds by outcome (scored, fallback, crisis, under13) and fallback cause',
  labelNames: ['outcome', 'cause'],
  registers: [register],
});
// Merc's privacy flag (dd.privacyNoticeCheck): shown (the argument held a
// possible detail), shown_no_detail (none found, shown anyway: the default)
// or dropped (none found, DAILY_DEBATE_PRIVACY_CHECK on), or repeat (this
// debate already showed it: at most once per debate, D22). repeat is decided
// first, so with the check on, a later flag that would have been dropped is
// counted as repeat (dropped counts only flags before the debate's notice).
// shown_no_detail is a false flag OR a detail the check missed; this count
// can't tell which.
const dailyDebatePrivacyNoticesTotal = new promClient.Counter({
  name: 'daily_debate_privacy_notices_total',
  help: 'Daily Debate rounds the model flagged for the privacy notice, by result (shown, shown_no_detail, dropped, repeat)',
  labelNames: ['result'],
  registers: [register],
});
const dailyDebateZoneFallbackTotal = new promClient.Counter({
  name: 'daily_debate_zone_fallback_total',
  help: 'Daily Debate requests whose time zone was missing or unknown (New York used)',
  registers: [register],
});

module.exports = {
  register,
  observe,
  mount,
  routeLabel,
  // Domain counters exposed for server.js to increment directly.
  anthropicErrorsTotal,
  rateLimitRejectionsTotal,
  validationErrorsTotal,
  anthropicTokensTotal,
  anthropicCostUsdTotal,
  inflightStreams,
  quotaRejectionsTotal,
  coachCardTotal,
  coachReplyTotal,
  coachRetryTotal,
  coachTapTotal,
  coachStepTwoTotal,
  coachResolvedTotal,
  coachHelpTotal,
  coachCardReadySeconds,
  recordCoachFrame,
  practiceTotal,
  lessonEventsTotal,
  crisisResourceRepliesTotal,
  safetyTurnsTotal,
  modelRefusalsTotal,
  photoReattachedImagesTotal,
  crisisTurnsWithheldTotal,
  gamificationEventsTotal,
  gamificationXpAwardedTotal,
  dailyDebateRoundsTotal,
  dailyDebatePrivacyNoticesTotal,
  dailyDebateZoneFallbackTotal,
};
