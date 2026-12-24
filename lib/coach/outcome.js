'use strict';

/**
 * Spec R2 Pass 2: the follow-up reply's outcome block (docs/spec-r2/DESIGN.md §4).
 * A reply to a "Merc asks" card ends with ONE block the cut stage removes
 * from the visible text:
 *
 *   <merc_outcome>{"v":1,"assessment":"correct|partial|incorrect|unsure|unclear|merc_wrong",
 *     "outcome":"continue|finish|explain","prompt":"…","choices":[{"id":"a","label":"…"}],"key":"a","why":"…",
 *     "answer_expression":"4 / 2","answer_unit":"mol"}</merc_outcome>
 *
 * The block is untrusted model text. It never sets ids, turns, limits, scores
 * or permissions: lib/coach/frames decides the next state in code and only
 * READS the assessment where the server can't know it itself (a typed reply,
 * or a tap on a card without a sealed key), and clamps the rest.
 *
 * parseOutcome(raw, { question, answer, asked }) →
 *   { ok: true, assessment, outcome, next: {kind, prompt, choices, key, why, itemType?, expression?, unit?} | null }
 *   { ok: false, reason: 'missing' | 'malformed' }
 *
 * `next` is the SAME card's next, smaller question: at most 160 characters,
 * with 0 or 2-4 choices, checked like a card (lib/coach/cardValidators). Choices
 * are kept only when the whole question passes, key, arithmetic and `why`
 * included: a tap is answered by code, and the reason is what it answers with.
 * Without a usable key, reason or arithmetic the question is asked alone, for a
 * typed answer, when it makes sense that way (promptRule). Any other fault drops
 * it (next: null) without failing the outcome; what then becomes of the card is
 * lib/coach/frames outOfQuestions.
 */

const { z } = require('zod');
const { normalizeNotation, validateNotation } = require('../notation');
const { Choice, checkTurn, keyOf } = require('./card');
const { validateCard, whyRule, promptRule } = require('./cardValidators');

const ASSESSMENTS = Object.freeze(['correct', 'partial', 'incorrect', 'unsure', 'unclear', 'merc_wrong']);
const OUTCOMES = Object.freeze(['continue', 'finish', 'explain']);
const MAX_RAW = 2000;

const OutcomeBlock = z.object({
  v: z.literal(1),
  assessment: z.enum(ASSESSMENTS),
  outcome: z.enum(OUTCOMES),
  prompt: z.string().trim().min(8).max(240).optional(),
  choices: z.array(Choice).max(4).optional(),
  key: z.unknown().optional(),
  why: z.unknown().optional(),
  answer_expression: z.unknown().optional(),
  answer_unit: z.unknown().optional(),
}).strict();

// Faults of the options or their arithmetic. The question itself may still be
// fine: promptRule reads it again.
const ASK_ALONE = Object.freeze([
  'answer_expression', 'answer_mismatch', 'answer_not_unique', 'option_count', 'long_key', 'absolute_option',
  'meta_option', 'own_words', 'letter_reference', 'duplicate_options', 'false_math', 'self_contradiction',
  'option_verdict', 'answer_kind', 'limit_claim',
]);

function nextQuestion(b, { question, answer, asked }) {
  if (b.outcome !== 'continue' || !b.prompt) return null;
  const prompt = normalizeNotation(b.prompt).trim();
  const choices = (b.choices || []).map((c) => ({ id: c.id, label: normalizeNotation(c.label).trim() }));
  const kind = choices.length ? 'single_choice' : 'short_text';
  if ([prompt, ...choices.map((c) => c.label)].some((s) => !validateNotation(s).ok)) return null;
  if (checkTurn({ kind, prompt, choices }, { answer })) return null;
  const ctx = { question, answer, asked };
  const alone = () => (promptRule(prompt, ctx) ? null : { kind: 'short_text', prompt, choices: [], key: null, why: null });
  const key = keyOf(kind, choices, b.key);
  if (!key) return alone();
  const text = (v) => (typeof v === 'string' ? normalizeNotation(v).trim() : '');
  const expression = typeof b.answer_expression === 'string' ? b.answer_expression.trim() : null;
  const checked = validateCard({
    fit: 'ask', item_type: 'concept', question: prompt, key, ...Object.fromEntries(choices.map((c) => [`option_${c.id}`, c.label])),
    answer_expression: expression, answer_unit: text(b.answer_unit) || null,
  }, { ...ctx, next: true });
  if (!checked.ok) return ASK_ALONE.includes(checked.rule) ? alone() : null;
  const why = text(b.why);
  if (whyRule(why, { prompt, choices, key }, { question, answer })) return alone();
  const { answer_expression: worked, answer_unit: unit } = checked.value;
  return { kind, prompt, choices, key, why, ...(worked ? { itemType: 'numeric', expression: worked, unit } : {}) };
}

function parseOutcome(raw, { question = '', answer = '', asked = [] } = {}) {
  if (raw === undefined || raw === null) return { ok: false, reason: 'missing' };
  const text = String(raw).trim();
  if (!text) return { ok: false, reason: 'missing' };
  if (text.length > MAX_RAW) return { ok: false, reason: 'malformed' };
  let json;
  try { json = JSON.parse(text); } catch { return { ok: false, reason: 'malformed' }; }
  const r = OutcomeBlock.safeParse(json);
  if (!r.success) return { ok: false, reason: 'malformed' };
  const b = r.data;
  return { ok: true, assessment: b.assessment, outcome: b.outcome, next: nextQuestion(b, { question, answer, asked }) };
}

module.exports = Object.freeze({ parseOutcome, ASSESSMENTS, OUTCOMES });
