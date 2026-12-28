'use strict';

/**
 * lib/coach/tap.js — what a tap on a card gets (docs/r2-fixes/
 * CONTRACT-PASS2-3.md section 1), worked out by code from the card's sealed
 * fields. No tutor-model call, no daily turn, no streak.
 *
 *   readTap(payload, { sessionId, choiceId }) → null when code can't answer it
 *     (a question without a sealed key and `why`: older cards, a typed
 *     question), else { question, result, text, stepTwo }:
 *       question  frames.openQuestion
 *       result    'correct' | 'incorrect' | 'unsure' (never a miss by name)
 *       text      what the student reads; it asks nothing
 *       stepTwo   what requestStepTwo needs ({ first, picked }), or null when
 *                 this tap ends the card
 *   tapDecision(payload, tap, next) → frames.followupFrame's decision. `next`
 *     is the step-two card (lib/coach/cardCall), or null: then the card is
 *     explained at once.
 *   endText(tap, next) → the reply once step two is known: the first card's
 *     `why` is added when there is no step two.
 *   feedback(misconception, question, { label, sources }) → the line after a wrong
 *     pick. `label` is the option, `sources` the chat's question and answer: a
 *     sentence that is false by them is not said (lib/coach/cardSolve).
 */

const { openQuestion, givesAway } = require('./frames');
const { falseMathClaims } = require('./mathClaims');
const { falseMistake } = require('./cardSolve');

const UNSURE_LINE = "That's okay: not being sure is a normal place to start.";
const PLAIN_MISS = "Not quite: that isn't the one that fits here.";

// A misconception is a sentence to the student ("That is the mass of one
// mole."), but the model also writes notes ("Forgets the coefficient",
// "Adding instead of subtracting"). Each form gets words that read as one
// sentence; anything else follows "Not quite." as it is, and so does a whole
// sentence that only looks like a note ("Boiling point is not the same as heat.").
const SENTENCE_START_RE = /^(?:That|This|These|Those|It|They|There|Here|The|A|An|You|Your|One|Two|Both|Each|If|When|In|On|At|For|With|Without|By|Only)\b/;
const VERBS = 'adds|applies|assumes|believes|calls|changes|compares|confuses|converts|copies|counts|describes|divides|doubles|drops|finds|flips|focuses|forgets|gives|ignores|includes|keeps|leaves|looks|makes|misreads|misses|mistakes|mixes|moves|multiplies|names|needs|overlooks|picks|puts|reads|removes|reverses|rounds|says|skips|solves|squares|stops|subtracts|swaps|switches|takes|thinks|treats|turns|uses|works';
const VERB_START_RE = new RegExp(`^(?:${VERBS})\\b`, 'i');
const NOT_A_VERB_RE = /^(?:during|nothing|something|everything|anything|spring|string|king|ring|evening|morning)\b/i;
// These start a sentence as a noun as well: "Changes in temperature do not …".
const NOUN_START_RE = /^(?:adds|changes|copies|counts|doubles|drops|flips|focuses|looks|mistakes|moves|names|needs|picks|reads|reverses|rounds|stops|swaps|switches|takes|treats|turns|uses|works)\s+(?:in|of|to|from|between|among|are|do|have|can|will|may|on)\b/i;
const HAS_VERB_RE = new RegExp(`\\b(?:is|are|was|were|has|have|had|do|does|did|can|could|will|would|should|may|might|must|${VERBS})\\b|n't\\b`, 'i');
const hasVerb = (s) => HAS_VERB_RE.test(s.replace(/^\S+/, '')); // after the first word
const lowerFirst = (s) => s.charAt(0).toLowerCase() + s.slice(1);

function feedback(misconception, question, { label = '', sources = [] } = {}) {
  let said = String(misconception || '').trim();
  // "The student thinks …", never "They cancel out …".
  const note = said.replace(/^(?:the student|a student|students?|they)\s+/i, '');
  if (VERB_START_RE.test(note)) said = note;
  if (!said || said.includes('?')) return PLAIN_MISS;
  if (!/[.!…]$/.test(said)) said += '.';
  let line;
  if (VERB_START_RE.test(said) && !(NOUN_START_RE.test(said) && hasVerb(said))) line = `Not quite: that option ${lowerFirst(said).replace(/^(?:thinks|believes)\b/, 'assumes')}`;
  else if (/^[A-Z]?[a-z]+ing\b/.test(said) && !NOT_A_VERB_RE.test(said) && !hasVerb(said)) line = `Not quite: that comes from ${lowerFirst(said)}`;
  else if (SENTENCE_START_RE.test(said)) line = `Not quite: ${lowerFirst(said)}`;
  else line = `Not quite. ${said.charAt(0).toUpperCase()}${said.slice(1)}`;
  const context = [question.prompt, ...question.choices.map((c) => c.label)].join(' ');
  if (falseMathClaims(line, { context }).length || falseMistake(said, { label, question: question.prompt, sources }) || givesAway(line, question)) return PLAIN_MISS;
  return line;
}

const joined = (...parts) => [...new Set(parts.filter(Boolean))].join('\n\n');

function readTap(payload, { sessionId, choiceId }) {
  const question = openQuestion(payload, sessionId);
  if (!question.key || !question.why) return null;
  if (choiceId === question.key) return { question, result: 'correct', text: question.why, stepTwo: null };
  const unsure = choiceId === 'unsure';
  const result = unsure ? 'unsure' : 'incorrect';
  if (question.step > 1) {
    return { question, result, text: joined(question.why, question.first && question.first.why), stepTwo: null };
  }
  const picked = unsure ? null : {
    label: (question.choices.find((c) => c.id === choiceId) || {}).label || '',
    misconception: question.misconceptions[choiceId] || '',
  };
  return {
    question,
    result,
    text: unsure ? UNSURE_LINE : feedback(picked.misconception, question, { label: picked.label, sources: [(payload.src || {}).q || '', (payload.src || {}).a || ''] }),
    stepTwo: {
      first: { prompt: question.prompt, labels: question.choices.map((c) => c.label), keyLabel: question.keyLabel, why: question.why },
      picked,
    },
  };
}

function tapDecision(payload, tap, next = null) {
  const right = tap.result === 'correct';
  return {
    turn: (Number(payload.turn) || 0) + 1,
    replies: (Number(payload.replies) || 0) + 1,
    misses: right ? 0 : (Number(payload.misses) || 0) + 1,
    status: right ? 'finished' : next ? 'open' : 'explained',
    offer: !next,
    invalidated: false,
    next,
  };
}

/** The step-two card (cardCall's result) as frames.followupFrame's `next`. */
const nextOf = (card) => ({
  ...card.card, key: card.key, why: card.why, misconceptions: card.misconceptions, expression: card.expression, unit: card.unit,
});

const endText = (tap, next) => (tap.stepTwo && !next ? joined(tap.text, tap.question.why) : tap.text);

module.exports = Object.freeze({ readTap, tapDecision, nextOf, endText, feedback, UNSURE_LINE, PLAIN_MISS });
