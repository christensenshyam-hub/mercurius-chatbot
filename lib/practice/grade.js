'use strict';

/**
 * Spec R2 Pass 2: deterministic practice grading (spec §7 "Grading", §8;
 * docs/spec-r2/DESIGN.md §6). No model call, no eval: single choice by id,
 * numbers by lib/practice/numeric (units, tolerance, equivalent forms).
 *
 *   sealItem / openItem   the item token: the grading key, explanation and
 *                         hint sealed (AES-256-GCM, lib/coach/token) so the
 *                         device never holds them before it submits
 *   sealExplanation / openExplanation
 *                         a checked item's explanation, written after the item
 *                         was sent: the job keeps it, bound to the item
 *   withExplanation       a checked item's token again, with that explanation in it
 *   gradeOne(item, submission, memory, sid) → one result object (below)
 *
 * Independent results (spec §8) are decided HERE from the item's SEALED
 * origin, never from anything the client says it is:
 *
 *   eligible = origin ∈ ELIGIBLE_ORIGINS (practice | test)
 *              && !hintsSeen && !revealed      (the client's honest flags)
 *              && first graded submission for this item (server memory)
 *              && no feedback was given on it before a grade (server memory)
 *
 * A "Merc asks" reply is never an item and never reaches this code: it is a
 * chat turn (lib/coach), so it can't be graded or counted at all. An
 * arbitrary new id can't qualify either: an item exists only as a token this
 * server sealed.
 *
 * Result:
 *   { submissionId, itemId, origin, status: 'graded', correct, reason?, solution, explanation,
 *     checked, steps?, eligible, firstAttempt }
 *       checked: code computed the answer, and the explanation either passed
 *       its audit or is the computed steps (lib/practice/checked); steps: those
 *       steps, on a checked item only
 *   { submissionId, itemId, origin, status: 'unclear', reason, message, eligible: false }
 *       a number it can't read or a choice id that isn't on the item: not
 *       graded, not a miss, nothing about the key is sent; the student answers again
 *   { submissionId, status: 'invalid', error, message, eligible: false }
 *       a token this server didn't seal for this session, or a stale one
 */

const crypto = require('crypto');
const token = require('../coach/token');
const numeric = require('./numeric');
const { stepsText } = require('./checked');

const ITEM_PURPOSE = 'practice-item';
const EXPLANATION_PURPOSE = 'practice-explanation';
const ITEM_MAX_AGE_SEC = 30 * 24 * 3600;
const GEN_VERSION = 1;
const ELIGIBLE_ORIGINS = Object.freeze(['practice', 'test']);

const newItemId = () => crypto.randomBytes(12).toString('base64url');

/**
 * The token for a validated, shuffled item. `item` as lib/practice/item returns
 * it; `checked` ({ spec, steps }) when code computed its answer; `jobId`: where
 * an explanation written later is kept.
 */
function sealItem({ item, itemId, origin, skill, level, checked = null, jobId = null, sessionId }) {
  const key = item.responseType === 'single_choice'
    ? { choiceId: item.correctId }
    : { value: item.answer.value, unit: item.answer.unit, tolerance: item.answer.tolerance };
  return token.seal({
    iid: itemId,
    org: origin,
    rt: item.responseType,
    q: item.question,
    ch: item.choices || null,
    k: key,
    // A checked item's explanation is its steps until one is written: sealed once.
    ex: checked && item.explanation === stepsText(checked.steps) ? null : item.explanation,
    h: item.hint || null,
    sk: skill,
    lv: level || 'standard',
    gv: GEN_VERSION,
    // The wrong idea behind each wrong choice: sealed, never sent.
    ...(item.misconceptions ? { mc: item.misconceptions } : {}),
    ...(checked ? { ck: true, au: checked.spec, st: checked.steps } : {}),
    ...(jobId ? { jb: jobId } : {}),
  }, { sessionId, purpose: ITEM_PURPOSE });
}

function withExplanation(itemToken, text, sessionId) {
  const opened = openItem(itemToken, { sessionId });
  return opened.ok ? token.seal({ ...opened.item, ex: text }, { sessionId, purpose: ITEM_PURPOSE }) : itemToken;
}

const sealExplanation = ({ itemToken, text, sessionId }) => {
  const opened = openItem(itemToken, { sessionId });
  return opened.ok ? token.seal({ iid: opened.item.iid, ex: text }, { sessionId, purpose: EXPLANATION_PURPOSE }) : null;
};

/** → { iid, ex } or null */
function openExplanation(sealed, { sessionId }) {
  const r = token.unseal(sealed, { sessionId, purpose: EXPLANATION_PURPOSE, maxAgeSec: ITEM_MAX_AGE_SEC });
  return r.ok && r.payload && typeof r.payload.ex === 'string' ? r.payload : null;
}

/** What the app needs to label an item's explanation. */
const labelOf = (item) => ({ checked: item.ck === true, ...(item.ck === true ? { steps: item.st } : {}) });

/** → { ok: true, item } | { ok: false, error: 'item_invalid' | 'item_stale' } */
function openItem(itemToken, { sessionId, now } = {}) {
  const r = token.unseal(itemToken, { sessionId, purpose: ITEM_PURPOSE, maxAgeSec: ITEM_MAX_AGE_SEC, now });
  if (!r.ok) return { ok: false, error: r.error === 'stale_token' ? 'item_stale' : 'item_invalid' };
  const p = r.payload;
  if (!p || typeof p.iid !== 'string' || !['single_choice', 'numeric'].includes(p.rt) || !p.k) return { ok: false, error: 'item_invalid' };
  return { ok: true, item: p.ex === null && Array.isArray(p.st) ? { ...p, ex: stepsText(p.st) } : p };
}

/** The keyed answer as the student reads it after grading. */
function solutionOf(item) {
  if (item.rt === 'single_choice') {
    const c = (item.ch || []).find((x) => x.id === item.k.choiceId);
    return { choiceId: item.k.choiceId, label: c ? c.label : null, text: c ? c.label : null };
  }
  return { value: item.k.value, unit: item.k.unit || null, text: numeric.formatKey(item.k) };
}

const UNCLEAR_COPY = {
  unparseable: 'Type your answer as one number, like 6 or 0.25, with the unit if it has one.',
  expression: 'Work it out to one number first, then type that number.',
  ambiguous: 'Give one answer: a single number, with its unit if it has one.',
  empty: 'Type your answer first.',
  bad_choice: 'Pick one of the choices.',
  wrong_kind: 'This question takes a different kind of answer.',
  unit_unclear: 'Merc can\'t check that unit. Type just the number.',
  percent_form: 'Type it as a percent: for 12.5%, type 12.5.',
};

/**
 * The copy for an answer that wasn't graded. The item's unit is already on
 * the student's screen (it is sent with the item), so naming it gives
 * nothing about the key away.
 */
function unclearMessage(reason, item) {
  const unit = item && item.k && item.k.unit ? item.k.unit : '';
  if (reason === 'unit_unclear' && unit) return `Merc can't check that unit. Type the answer in ${unit}.`;
  if (reason === 'formula_unclear' && unit) return `Check what you're counting: type the answer in ${unit}.`;
  return UNCLEAR_COPY[reason] || UNCLEAR_COPY.unparseable;
}

/** Checks one response against the sealed key. → { graded: false, reason } | { graded: true, correct, reason? } */
function check(item, response) {
  const r = response || {};
  if (item.rt === 'single_choice') {
    if (typeof r.choiceId !== 'string') return { graded: false, reason: 'wrong_kind' };
    if (!(item.ch || []).some((c) => c.id === r.choiceId)) return { graded: false, reason: 'bad_choice' };
    return r.choiceId === item.k.choiceId ? { graded: true, correct: true } : { graded: true, correct: false, reason: 'wrong_choice' };
  }
  if (typeof r.text !== 'string') return { graded: false, reason: 'wrong_kind' };
  const p = numeric.parse(r.text);
  if (!p.ok) return { graded: false, reason: p.reason };
  const c = numeric.compare(p, item.k);
  // A unit or form the code can't compare: not graded, never a miss (spec §7).
  if (c.unclear) return { graded: false, reason: c.reason };
  return c.correct ? { graded: true, correct: true } : { graded: true, correct: false, reason: c.reason };
}

/**
 * Grades one submission. `memory` is lib/practice/memory; `sid` the
 * session tag. Repeating a submission id returns the first result (marked
 * duplicate) and never counts twice.
 */
function gradeOne(item, submission, memory, sid) {
  const s = submission || {};
  const prior = memory.result(sid, s.submissionId);
  if (prior) return { ...prior, duplicate: true };
  const base = { submissionId: s.submissionId, itemId: item.iid, origin: item.org };
  const c = check(item, s.response);
  if (!c.graded) {
    // Not a grade, not a miss, and nothing about the key goes back.
    return { ...base, status: 'unclear', reason: c.reason, message: unclearMessage(c.reason, item), eligible: false };
  }
  const firstAttempt = !memory.graded(sid, item.iid);
  const eligible = ELIGIBLE_ORIGINS.includes(item.org)
    && s.hintsSeen !== true
    && s.revealed !== true
    && firstAttempt
    && !memory.assisted(sid, item.iid);
  memory.markGraded(sid, item.iid, c.correct);
  const result = {
    ...base,
    status: 'graded',
    correct: c.correct,
    ...(c.reason ? { reason: c.reason } : {}),
    solution: solutionOf(item),
    explanation: item.ex,
    ...labelOf(item),
    eligible,
    firstAttempt,
  };
  // Only the item's first graded submission is remembered by id (a double
  // tap or a network retry of it must get the same eligible result back).
  // A later submission on the same item regrades to the same answer anyway,
  // so it takes no memory: one session can't flood the shared map with
  // submission ids and push other sessions' marks out (final review F7).
  if (firstAttempt) memory.rememberResult(sid, s.submissionId, result);
  return result;
}

module.exports = Object.freeze({
  sealItem, openItem, withExplanation, sealExplanation, openExplanation, labelOf, check, gradeOne, solutionOf, newItemId, unclearMessage,
  ITEM_PURPOSE, ITEM_MAX_AGE_SEC, GEN_VERSION, ELIGIBLE_ORIGINS, UNCLEAR_COPY,
});
