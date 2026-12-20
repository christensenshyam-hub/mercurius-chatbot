'use strict';

/**
 * Spec R2 Pass 2: the follow-up reply's outcome block (docs/spec-r2/DESIGN.md §4).
 * A reply to a "Merc asks" card ends with ONE block the cut stage removes
 * from the visible text:
 *
 *   <merc_outcome>{"v":1,"assessment":"correct|partial|incorrect|unsure|unclear|merc_wrong",
 *     "outcome":"continue|finish|explain","prompt":"…","choices":[{"id":"a","label":"…"}],"key":"a"}</merc_outcome>
 *
 * The block is untrusted model text. It never sets ids, turns, limits, scores
 * or permissions: lib/coach/frames decides the next state in code and only
 * READS the assessment where the server can't know it itself (a typed reply,
 * or a tap on a card without a sealed key), and clamps the rest.
 *
 * parseOutcome(raw, { answer }) →
 *   { ok: true, assessment, outcome, next: {kind, prompt, choices, key} | null }
 *   { ok: false, reason: 'missing' | 'malformed' }
 *
 * `next` is the SAME card's next, smaller question (prompt 8–240 chars, 0 or
 * 2–4 choices, ids a–d in order, the card validator's shape rules); a bad next
 * question is dropped (next: null) without failing the outcome, so the
 * exchange can still continue in words.
 */

const { z } = require('zod');
const { Choice, checkTurn, keyOf } = require('./card');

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
}).strict();

function nextQuestion(b, answer) {
  if (b.outcome !== 'continue' || !b.prompt) return null;
  const choices = b.choices || [];
  const kind = choices.length ? 'single_choice' : 'short_text';
  if (checkTurn({ kind, prompt: b.prompt, choices }, { answer })) return null;
  return {
    kind,
    prompt: b.prompt,
    choices: choices.map((c) => ({ id: c.id, label: c.label })),
    key: keyOf(kind, choices, b.key),
  };
}

function parseOutcome(raw, { answer = '' } = {}) {
  if (raw === undefined || raw === null) return { ok: false, reason: 'missing' };
  const text = String(raw).trim();
  if (!text) return { ok: false, reason: 'missing' };
  if (text.length > MAX_RAW) return { ok: false, reason: 'malformed' };
  let json;
  try { json = JSON.parse(text); } catch { return { ok: false, reason: 'malformed' }; }
  const r = OutcomeBlock.safeParse(json);
  if (!r.success) return { ok: false, reason: 'malformed' };
  const b = r.data;
  return { ok: true, assessment: b.assessment, outcome: b.outcome, next: nextQuestion(b, answer) };
}

module.exports = Object.freeze({ parseOutcome, ASSESSMENTS, OUTCOMES });
