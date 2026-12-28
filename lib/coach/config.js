'use strict';

/**
 * Spec R2 rollout switch for "answer first + Merc asks" (docs/spec-r2/DESIGN.md §1).
 *
 *   COACH_ENABLED=1|true   → on
 *   COACH_ENABLED=0|false  → off (any other set value is off too)
 *   unset / empty          → on, except under NODE_ENV=production (off until
 *                            the founder sets COACH_ENABLED=1 on Railway)
 *
 * Read per request, so a redeploy with a new value takes effect on the next
 * turn. With it off the server ignores the coach_v1 capability: every client
 * gets today's Socratic prompt bytes, frames and fields, and the coach routes
 * answer 503 {error:'coach_disabled'}. Nothing on a device is deleted.
 *
 * The capability token: a client declares `coach_v1` in ChatRequest.capabilities
 * only when it renders a "Merc asks" card. Shipped iOS 2.3.x, the web widget
 * and the /app web client never send it.
 */

const CAPABILITY = 'coach_v1';
const VERSION = 1;
const PRACTICE_MAX_ITEMS = 10;

function isOn(env = process.env) {
  const raw = env.COACH_ENABLED;
  if (raw === undefined || raw === null || String(raw).trim() === '') return env.NODE_ENV !== 'production';
  return /^(1|true)$/i.test(String(raw).trim());
}

function hasCoach(capabilities) {
  return Array.isArray(capabilities) && capabilities.includes(CAPABILITY);
}

/** GET /api/coach/config body. No session, nothing per learner. */
function coachConfig(env = process.env) {
  return { enabled: isOn(env), version: VERSION, practice: { maxItems: PRACTICE_MAX_ITEMS } };
}

module.exports = Object.freeze({ CAPABILITY, VERSION, PRACTICE_MAX_ITEMS, isOn, hasCoach, coachConfig });
