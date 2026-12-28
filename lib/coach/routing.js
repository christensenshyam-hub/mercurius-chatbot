'use strict';

/**
 * Spec R2 §5.1: which behavior a /api/chat turn gets, decided in code before
 * any prompt is built (docs/spec-r2/DESIGN.md §2). Pure; never throws.
 *
 * routeTurn(input) → { policy, card, guard, holdBack, bank, reason, directive }
 *
 * policy:
 *   'legacy'         today's path, byte for byte (no coach_v1, COACH_ENABLED
 *                    off, the widget, a lesson of either track, Debate,
 *                    Discussion). guard/holdBack null = "decide as today".
 *   'guide_first'    today's Socratic pipeline (answer guard + hold-back as
 *                    today) on a coach_v1 client: a "Guide me first" thread,
 *                    a thread with no tutoring style (legacy records), or a
 *                    typed "help me solve it without the answer" that still
 *                    governs the problem.
 *   'answer_first'   the answer streams first, then at most one "Merc asks"
 *                    card (card:true) — or no card (card:false) on a greeting,
 *                    an app question or a safety turn (reason says which).
 *   'direct'         "just the answer" / "show the steps" / "explain simply"
 *                    (chip directive or typed), or "Explain more" (directive
 *                    explain_more): the requested help, no card, no
 *                    preference change. reason 'card_answer': they asked for
 *                    the answer to the question on an earlier card.
 *   'coach_followup' a reply to an open card (ChatRequest.coach): responds
 *                    to the student's reasoning; never a second card.
 *
 * Safety first: a crisis or safety turn never gets a card or a saved topic,
 * even when it arrives as a card reply. The caller computes `crisis`/`safety`
 * with the same detectors the chat handler already uses.
 */

const { directRequest, guidedThread, noCardTurn } = require('./intent');

// explain_more: the app's "Explain more" (asked-for depth, no card).
const DIRECTIVES = Object.freeze(['show_steps', 'explain_simply', 'just_answer', 'explain_more']);
// The card's own direct-help chips.
const CHIP_DIRECTIVES = Object.freeze(['show_steps', 'explain_simply', 'just_answer']);

const LEGACY = Object.freeze({ policy: 'legacy', card: false, guard: null, holdBack: null, bank: false, reason: null, directive: null });

function result(policy, extra = {}) {
  const base = policy === 'guide_first'
    ? { policy, card: false, guard: null, holdBack: null, bank: false }
    : { policy, card: false, guard: false, holdBack: false, bank: false };
  return Object.freeze({ reason: null, directive: null, ...base, ...extra });
}

/**
 * @param {object} o
 * @param {boolean} o.coachOn       lib/coach/config.isOn()
 * @param {boolean} o.capable       the request declared coach_v1
 * @param {boolean} o.isWidget      club_v1 (the web widget)
 * @param {string}  o.mode          session mode: socratic | debate | discussion
 * @param {?string} o.lessonTrack   curriculumTag.lessonTrack(): 'deep' | 'basics' | null
 * @param {?string} o.tutoring      ChatRequest.tutoring: 'answer_first' | 'guide_first' | undefined
 * @param {?object} o.coach         ChatRequest.coach (a card reply), already shape-checked
 * @param {?string} o.directive     ChatRequest.directive
 * @param {string[]} o.userTurns    the thread's user turns' text, oldest first
 * @param {boolean} o.cardAnswer    the latest turn asks for the answer to a card that is still open
 * @param {boolean} o.hasImage      this turn carries a photo
 * @param {boolean} o.crisis        crisisSignal(latest)
 * @param {boolean} o.safety        a safety turn (homeworkGuard.safetyTurn / needsSafetyBudget)
 */
function routeTurn(o = {}) {
  const {
    coachOn = false, capable = false, isWidget = false, mode = 'socratic', lessonTrack = null,
    tutoring, coach = null, directive = null, userTurns = [], hasImage = false, crisis = false, safety = false, cardAnswer = false,
  } = o || {};
  if (!coachOn || !capable || isWidget) return LEGACY;
  if (lessonTrack) return LEGACY;
  if (mode !== 'socratic') return LEGACY;
  const turns = Array.isArray(userTurns) ? userTurns : [];
  const latest = turns.length ? turns[turns.length - 1] : '';
  // Safety, disclosures and crisis hand-offs come before any coaching rule.
  if (crisis || safety) {
    return tutoring === 'answer_first' || coach
      ? result('answer_first', { reason: 'safety' })
      : result('guide_first');
  }
  if (coach) return result('coach_followup');
  // A tapped chip ("Show steps", "Explain simply", "Just the answer") is an
  // explicit request for this turn whatever the thread's style (spec §5.1).
  // A thread switched to "Guide me first" keeps its old cards and their
  // chips. "Explain more" (explain_more) in a guide-first thread keeps
  // today's path, and a TYPED "just the answer" there stays question-first
  // (final review: a founder decision, PROGRESS "Final review").
  if (CHIP_DIRECTIVES.includes(directive)) return result('direct', { directive });
  if (tutoring !== 'answer_first') return result('guide_first');
  if (cardAnswer && !directive) return result('direct', { directive: 'just_answer', reason: 'card_answer' });
  const typedDirect = DIRECTIVES.includes(directive) ? directive : directRequest(latest);
  if (!typedDirect && guidedThread(turns, { hasImage })) return result('guide_first');
  if (typedDirect) return result('direct', { directive: typedDirect });
  const noCard = hasImage ? null : noCardTurn(latest);
  if (noCard) return result('answer_first', { reason: noCard });
  return result('answer_first', { card: true, bank: true });
}

/** The policies that stream answer_done / coach frames to a coach_v1 client. */
function coachFramed(route) {
  return Boolean(route) && (route.policy === 'answer_first' || route.policy === 'direct' || route.policy === 'coach_followup');
}

module.exports = Object.freeze({ routeTurn, coachFramed, DIRECTIVES, LEGACY });
