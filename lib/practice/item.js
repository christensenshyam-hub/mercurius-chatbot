'use strict';

/**
 * Spec R2 Pass 2: validates one model-authored practice item (spec §7
 * "Grading", §9 "Practice author policy"; docs/spec-r2/DESIGN.md §6;
 * docs/r2-fixes/CONTRACT-PASS1.md section 2 for the reply's fields). The
 * model's JSON is untrusted. An item is accepted only when code can grade it
 * deterministically and it can't give itself away; anything else is dropped
 * with a coarse reason (never repaired here, never replaced by a made-up
 * item; the route may ask the model once more).
 *
 * validateItem(raw, { source, avoid }) →
 *   { ok: true, item: { responseType, question, choices?, correctId?, answer?, explanation, hint, misconceptions? } }
 *   { ok: false, reason }
 *
 * The shapes it takes (fromReply makes them from the model's fields):
 *   single_choice: {responseType, question, choices:[{id,label}] (3–4), correctId, explanation, hint,
 *                   misconceptions?: {<wrong choice id>: <which wrong idea it stands for>}}
 *   numeric:       {responseType, question, answer:{value: <JSON number>, unit, tolerance:{abs?, rel?}},
 *                   explanation, hint}
 *
 * Rules (each a reason code):
 *   shape         strict JSON shape, lengths, no markup or links
 *   choices       3–4 choices, ids unique, labels distinct, exactly one
 *                 correctId among them, no positional option ("all of the
 *                 above", "A and B", "option C": the server reorders them)
 *   value         a finite JSON number (never an expression or a string)
 *   unit          a unit the numeric reader accepts (or none)
 *   explanation   the explanation states the keyed answer (the correct
 *                 choice's text, or a number within tolerance)
 *   leak          the question states its own answer
 *   source        the question reuses the student's own problem, or is a
 *                 question from `avoid` / the source with only the word
 *                 order changed
 *   claim         (Pass 3, spec §7) the item claims to be official exam
 *                 content, names an exam board, says it was on / will be on
 *                 an exam, or predicts a score
 *   draft         the question or explanation changes its mind on the page
 *                 ("No, instead: …"): the first problem's numbers are still in it
 *
 * A hint that would give the answer away is dropped (hint: null); the item
 * stays.
 */

const { z } = require('zod');
const { looksLikeMarkup } = require('../coach/card');
const numeric = require('./numeric');
const homeworkGuard = require('../homeworkGuard');
const { normalizeNotation } = require('../notation');
const { falseMathClaims } = require('../coach/mathClaims');

// Every reason validateItem can give (the list above). lib/practice/author
// reads them as "the question was no good", not as a call that failed.
const REASONS = Object.freeze(['shape', 'choices', 'value', 'unit', 'explanation', 'false_math', 'leak', 'source', 'claim', 'draft']);

const MAX_QUESTION = 600;
const MAX_LABEL = 120;
const MAX_EXPLANATION = 1200;
const MAX_HINT = 300;
const MAX_UNIT = 24;
const MAX_MISCONCEPTION = 160;

const Text = (min, max) => z.string().trim().min(min).max(max);

const ChoiceSchema = z.object({ id: z.string().trim().min(1).max(2), label: Text(1, MAX_LABEL) }).strict();

const ChoiceItem = z.object({
  responseType: z.literal('single_choice'),
  question: Text(10, MAX_QUESTION),
  choices: z.array(ChoiceSchema).min(3).max(4),
  correctId: z.string().trim().min(1).max(2),
  explanation: Text(10, MAX_EXPLANATION),
  hint: Text(1, MAX_HINT).optional().nullable(),
  misconceptions: z.record(z.string(), z.string().max(MAX_MISCONCEPTION)).optional(),
}).strict();

const NumericItem = z.object({
  responseType: z.literal('numeric'),
  question: Text(10, MAX_QUESTION),
  answer: z.object({
    value: z.number().finite(),
    unit: z.string().trim().max(MAX_UNIT).optional().nullable(),
    tolerance: z.object({ abs: z.number().finite().min(0).optional(), rel: z.number().finite().min(0).optional() }).strict().optional().nullable(),
  }).strict(),
  explanation: Text(10, MAX_EXPLANATION),
  hint: Text(1, MAX_HINT).optional().nullable(),
}).strict();

// The model correcting itself mid-text. Seen live on 2026-12-22 in 3 of 98 questions:
// "12 mol of A? No: the batch used 45 mol of B", "started from rest. No, instead: …".
// After a question mark "No" is usually the answer ("Is 6 mol enough? No, 9 mol
// are needed."), so there it takes a word that starts over ("No, wait"). Only
// in the question itself is a bare "? No," a correction: it answers nothing.
const DRAFT_RE = new RegExp([
  String.raw`(?:[.!…]|\.\.)\s*no\s*[,:;.\u2014-]`,
  String.raw`\?\s*no\s*[,:;.\u2014-]+\s*(?:wait|instead|actually|hmm|sorry|correction|scratch that|let me|let's (?:try|use|change|make))\b`,
  String.raw`(?:[.?!…]|\.\.)\s*(?:wait|actually|hmm|correction|scratch that|let me|let's (?:try|use|change|make))\b\s*[,:;.\u2014-]`,
  String.raw`\binstead\s*:`,
  String.raw`\b(?:simpler|better|try again|re-?do(?:ing)?|let me (?:fix|redo|change|rephrase|correct))\s*[:,]`,
].join('|'), 'i');
const BARE_NO_RE = /\?\s*no\s*[,:;.\u2014-]/i;
const changesItsMind = (...texts) => texts.some((t) => DRAFT_RE.test(String(t || '')));

// "All of the above", "both A and B", "option C", "(b)": the server shuffles
// the choices, so a reference to a position or a letter would be wrong.
const POSITIONAL_RE = [
  /\b(?:all|none|both|neither|either)\s+of\s+(?:the\s+|these\s+|those\s+)?(?:above|below|options|answers|choices)\b/i,
  /^(?:all|none|both|neither)\s+of\s+(?:these|those|them)\s*[.!?]?$/i,
  /\b(?:the|options?|answers?|choices?)\s+(?:above|below)\b/i,
  /\b(?:[Oo]ptions?|[Aa]nswers?|[Cc]hoices?)\s+\(?[A-Da-d]\)?(?![a-z])/,
  /\b[A-D](?:,?\s+(?:and|or|nor)\s+|\s*&\s*)[A-D]\b/,
  /(?:^|\s)\(?[A-Da-d]\)(?=\s|$)|\([A-Da-d]\)/,
];
const positional = (t) => POSITIONAL_RE.some((re) => re.test(t));

const SUP = { '⁰': '0', '¹': '1', '²': '2', '³': '3', '⁴': '4', '⁵': '5', '⁶': '6', '⁷': '7', '⁸': '8', '⁹': '9', '⁻': '-' };
const plain = (t) => homeworkGuard.normalizeMath(String(t || ''))
  .replace(/[⁰¹²³⁴⁵⁶⁷⁸⁹⁻]+/g, (run) => `^${[...run].map((c) => SUP[c]).join('')}`)
  .toLowerCase()
  .replace(/[₀-₉]/g, (c) => String(c.charCodeAt(0) - 0x2080))
  .replace(/[^a-z0-9.%/^+\-=]+/g, ' ')
  .replace(/\s+/g, ' ')
  .trim();
const words = (t) => plain(t).split(' ').map((w) => w.replace(/^[.]+|[.]+$/g, '')).filter((w) => /[a-z0-9]/.test(w));
const sameWords = (a, b) => {
  const x = words(a).sort().join(' ');
  return x.length > 0 && x === words(b).sort().join(' ');
};
// "Changes only word order" or a near copy: ≥ 90 % of the longer question's
// words in common, as multisets.
function nearCopy(a, b) {
  const wa = words(a);
  const wb = words(b);
  if (!wa.length || !wb.length) return false;
  if (sameWords(a, b)) return true;
  const counts = new Map();
  for (const w of wa) counts.set(w, (counts.get(w) || 0) + 1);
  let common = 0;
  for (const w of wb) {
    const c = counts.get(w) || 0;
    if (c > 0) { common += 1; counts.set(w, c - 1); }
  }
  return common / Math.max(wa.length, wb.length) >= 0.9;
}

/** The label's text is in `text` (as a phrase), or every one of its numbers and most of its words are. */
function statesLabel(text, label) {
  const t = plain(text);
  const l = plain(label);
  if (!l) return false;
  if (` ${t} `.includes(` ${l} `)) return true;
  const lw = words(label).filter((w) => w.length >= 3 || /\d/.test(w));
  if (!lw.length) return false;
  const tw = new Set(words(text));
  const nums = lw.filter((w) => /\d/.test(w));
  if (nums.some((n) => !tw.has(n))) return false;
  // Singular and plural are the same word here: a real-model explanation of
  // the label "Lysosome" says "Lysosomes contain digestive enzymes…", and the
  // item was thrown away (2026-12-20 real-model run: 3 of 5 rejected so).
  const ts = new Set([...tw].map(singular));
  return lw.filter((w) => tw.has(w) || ts.has(singular(w))).length / lw.length >= 0.75;
}

/** A crude singular for word matching: "lysosomes" → "lysosome", "bodies" → "body", "nuclei" stays. */
function singular(w) {
  if (w.length <= 3 || /\d/.test(w)) return w;
  if (/ies$/.test(w)) return `${w.slice(0, -3)}y`;
  if (/(?:ss|us|is)$/.test(w)) return w;
  if (/(?:sses|xes|zes|ches|shes)$/.test(w)) return w.slice(0, -2);
  if (/s$/.test(w)) return w.slice(0, -1);
  return w;
}

/** The label, as a whole phrase, inside `text` (markdown, case and spacing ignored). */
function includesPhrase(text, label) {
  const l = plain(label);
  return l.length > 0 && ` ${plain(text)} `.includes(` ${l} `);
}

function unsafeText(...texts) {
  return texts.some((t) => t && looksLikeMarkup(t));
}

// Spec R2 Pass 3 (spec §7): starter topics and typed topics may name a course
// ("AP Chemistry"), but an item is always Merc's own original practice: no
// claim of official or released exam content, no exam board, no "this will be
// on the test", no predicted score. Naming the course itself is fine.
//
// Every rule needs exam context (an exam's name, an exam board, or "official /
// released / retired"): ordinary statistics, probability and history items use
// "predicted score" (regression), "expected score" (expected value), "you will
// get a 3" (dice) and "a previous test" (data) as plain content.
// Exam names, case-sensitive where a lowercase word ("act", "ap") would be
// ordinary English.
const EXAM_CS = String.raw`(?:AP|SAT|PSAT|ACT|IB|GCSE|A[- ]?[Ll]evels?|Regents|MCAT|LSAT|GRE)`;
const CLAIM_RE = [
  /\bCollege\s*Board\b/,
  /\b(?:educational testing service|cambridge assessment|international baccalaureate organization)\b/i,
  /\b(?:official|released|retired)\s+(?:exams?\b|test\s+(?:paper|question|item|problem|FRQ)s?\b)/i,
  new RegExp(String.raw`\b(?:official|released|actual|real|past|previous|retired)\s+${EXAM_CS}\s+(?:exam|test|paper|question|item|problem|FRQ)s?\b`, 'i'),
  new RegExp(String.raw`\b(?:from|on|appeared on|taken from|asked on)\s+(?:the|a|an)\s+(?:(?:19|20)\d\d\s+)?${EXAM_CS}\s+(?:exam|test)\b`),
  // "the 2019 AP …" (case-sensitive: "the 1935 Act" is history, not an exam).
  /\b(?:19|20)\d\d\s+(?:AP|SAT|PSAT|ACT|IB|GCSE|MCAT|LSAT|GRE)\b/,
  new RegExp(String.raw`\b${EXAM_CS}\s+(?:exam|test)\s+(?:question|item|problem|FRQ)s?\b`),
  /\b(?:will|is going to|are going to|is sure to|is likely to)\s+(?:be|appear|come up)\s+on\s+(?:the|your|a)\s+(?:\w+\s+)?(?:exam|test)\b/i,
  // A predicted exam score needs the exam: "your predicted AP score", "your
  // expected score on the SAT" (never a regression's or an expected value's).
  new RegExp(String.raw`\b(?:predicted|expected|estimated|projected)\s+${EXAM_CS}\s+(?:exam\s+|test\s+)?(?:score|grade)s?\b`),
  new RegExp(String.raw`\b(?:predicted|expected|estimated|projected)\s+(?:score|grade)s?\s+on\s+(?:the|your|an?)\s+${EXAM_CS}\b`),
  new RegExp(String.raw`\byou(?:'ll|’ll| will)\s+(?:get|score|earn)\s+(?:a|an)\s+(?:[1-7]|A|B)\s+on\s+(?:the|your|an?)\s+${EXAM_CS}\b`),
  /\b(?:endorsed|approved|written|authorized)\s+by\s+(?:the\s+|an?\s+)?(?:college board|exam board|testing agency)\b/i,
];

/** Does any text claim official exam content, an exam board, or a score? (spec §7) */
function examClaim(...texts) {
  return texts.some((t) => t && CLAIM_RE.some((re) => re.test(String(t))));
}

/** The numeric key's value written next to its unit ("6 mol H2O"), or "the answer is 6". */
function statesNumericAnswer(text, answer) {
  const tol = numeric.normalizeTolerance(answer.value, answer.tolerance);
  const s = homeworkGuard.normalizeMath(String(text || ''));
  if (/\b(?:answer|result|solution)\s+(?:is|=|:)\s*-?\d/i.test(s)
    && numeric.mentionsValue(s.replace(/^[\s\S]*?\b(?:answer|result|solution)\s+(?:is|=|:)/i, '').slice(0, 40), answer)) return true;
  const unit = answer.unit ? numeric.unitInfo(answer.unit) : null;
  if (!unit || !unit.key) return false;
  if (/^(?:US )?dollars?$/i.test(answer.unit) && [...s.matchAll(/\$\s?(\d[\d,]*(?:\.\d+)?)/g)].some((m) => numeric.within(Number(m[1].replace(/,/g, '')), answer.value, tol))) return true;
  const NUM = /-?\d[\d,]*(?:\.\d+)?(?:e[+-]?\d+)?/gi;
  let m;
  while ((m = NUM.exec(s))) {
    const after = s.slice(m.index + m[0].length).split(/[\s,;:.!?()]+/).filter(Boolean).slice(0, 4);
    for (let k = 1; k <= after.length; k += 1) {
      const p = numeric.parse(`${m[0]} ${after.slice(0, k).join(' ')}`);
      if (!p.ok || !p.unit || !numeric.within(p.value, answer.value, tol)) continue;
      const r = numeric.unitInfo(p.unit);
      if (r.dim !== unit.dim) continue;
      if (r.dim === 'literal' ? r.key === unit.key : (!unit.rest || (r.rest && plain(r.rest) === plain(unit.rest)))) return true;
    }
  }
  return false;
}

/**
 * @param {unknown} raw         one item object from the model's JSON
 * @param {object} [o]
 * @param {string} [o.source]   the student's own problem ("Practice this"), never to be reused
 * @param {string[]} [o.avoid]  earlier questions on this skill, never to be repeated
 */
function validateItem(raw, { source = '', avoid = [] } = {}) {
  const type = raw && typeof raw === 'object' ? raw.responseType : null;
  const schema = type === 'single_choice' ? ChoiceItem : type === 'numeric' ? NumericItem : null;
  if (!schema) return { ok: false, reason: 'shape' };
  const r = schema.safeParse(raw);
  if (!r.success) return { ok: false, reason: type === 'numeric' && raw && raw.answer && typeof raw.answer.value !== 'number' ? 'value' : 'shape' };
  const it = r.data;
  const hint0 = it.hint || null;
  if (unsafeText(it.question, it.explanation, hint0)) return { ok: false, reason: 'shape' };
  if (examClaim(it.question, it.explanation, hint0, ...(it.choices || []).map((c) => c.label))) return { ok: false, reason: 'claim' };

  if (BARE_NO_RE.test(it.question) || changesItsMind(it.question, it.explanation, ...(it.choices || []).map((c) => c.label))) return { ok: false, reason: 'draft' };

  // The student's own problem (Practice this) and earlier questions are
  // never reused: not the same equation, not the same words reordered.
  const problems = source ? homeworkGuard.studentProblems([{ role: 'user', content: String(source) }]) : [];
  for (const prior of [source, ...(Array.isArray(avoid) ? avoid : [])]) {
    if (prior && nearCopy(it.question, prior)) return { ok: false, reason: 'source' };
  }

  if (falseMathClaims(it.explanation, { context: it.question }).length) return { ok: false, reason: 'false_math' };

  if (it.responseType === 'single_choice') {
    const ids = it.choices.map((c) => c.id);
    if (new Set(ids).size !== ids.length) return { ok: false, reason: 'choices' };
    const labels = it.choices.map((c) => plain(c.label));
    if (labels.some((l) => !l) || new Set(labels).size !== labels.length) return { ok: false, reason: 'choices' };
    if (ids.filter((id) => id === it.correctId).length !== 1) return { ok: false, reason: 'choices' };
    if (it.choices.some((c) => positional(c.label) || looksLikeMarkup(c.label))) return { ok: false, reason: 'choices' };
    if (positional(it.question) || positional(it.explanation)) return { ok: false, reason: 'choices' };
    const correct = it.choices.find((c) => c.id === it.correctId);
    if (!statesLabel(it.explanation, correct.label)) return { ok: false, reason: 'explanation' };
    // The stem names its own answer (a long, specific label that is in the
    // question when no other label is).
    const inStem = (l) => plain(l).length >= 6 && ` ${plain(it.question)} `.includes(` ${plain(l)} `);
    if (inStem(correct.label) && !it.choices.some((c) => c.id !== it.correctId && inStem(c.label))) return { ok: false, reason: 'leak' };
    const asQuiz = { q: it.question, options: it.choices.map((c, i) => `${'ABCD'[i]}) ${c.label}`), answer: 'ABCD'[ids.indexOf(it.correctId)], explanation: it.explanation };
    if (problems.length && homeworkGuard.quizQuestionLeaks(asQuiz, problems)) return { ok: false, reason: 'source' };
    const hint = hint0 && !statesLabel(hint0, correct.label) ? hint0 : null;
    return {
      ok: true,
      item: {
        responseType: 'single_choice',
        question: it.question,
        choices: it.choices.map((c) => ({ id: c.id, label: c.label })),
        correctId: it.correctId,
        explanation: it.explanation,
        hint,
        ...(it.misconceptions && Object.keys(it.misconceptions).length ? { misconceptions: it.misconceptions } : {}),
      },
    };
  }

  // numeric
  // A price is graded in "dollars": "$" is not a unit the reader keeps.
  const unit = (it.answer.unit || '').trim().replace(/^(?:US\s?)?\$$/i, 'dollars');
  // A unit the answer reader accepts after a number ("mol H₂O", "m/s^2", "%").
  if (unit && !(numeric.parse(`1 ${unit}`).ok && numeric.parse(`1 ${unit}`).unit)) return { ok: false, reason: 'unit' };
  const answer = { value: it.answer.value, unit, tolerance: numeric.normalizeTolerance(it.answer.value, it.answer.tolerance || {}) };
  if (!numeric.mentionsValue(it.explanation, answer)) return { ok: false, reason: 'explanation' };
  if (statesNumericAnswer(it.question, answer)) return { ok: false, reason: 'leak' };
  const asQuiz = { q: it.question, options: [], answer: '', explanation: it.explanation };
  if (problems.length && homeworkGuard.quizQuestionLeaks(asQuiz, problems)) return { ok: false, reason: 'source' };
  // Student's own linear problem's answer as the key ("Practice this" on 3(x − 2) = 12).
  if (problems.some((p) => Number(p.value) === answer.value && nearCopy(it.question, source))) return { ok: false, reason: 'source' };
  const hint = hint0 && !statesNumericAnswer(hint0, answer) ? hint0 : null;
  return { ok: true, item: { responseType: 'numeric', question: it.question, answer, explanation: it.explanation, hint } };
}

/** Is there a wrong choice whose misconception the model left out? (The question stays: lib/practice/author.) */
function lacksMisconception(item) {
  return item.responseType === 'single_choice'
    && item.choices.some((c) => c.id !== item.correctId && !(item.misconceptions && item.misconceptions[c.id]));
}

/** Does `text` state the validated item's keyed answer? */
function statesAnswer(text, item) {
  if (item.responseType === 'single_choice') return statesLabel(text, item.choices.find((c) => c.id === item.correctId).label);
  return numeric.mentionsValue(text, item.answer);
}

/** The rule an explanation written later for a validated item breaks, or null. */
function explanationProblem(text, item) {
  if (text.length < 10 || text.length > MAX_EXPLANATION || unsafeText(text)) return 'shape';
  if (examClaim(text)) return 'claim';
  if (changesItsMind(text)) return 'draft';
  if (item.responseType === 'single_choice' && positional(text)) return 'choices';
  return statesAnswer(text, item) ? null : 'explanation';
}

/**
 * One parsed reply of the `practice_item` call (lib/callConfig
 * PRACTICE_ITEM_SCHEMA: every field present, an absent value null) → the raw
 * item validateItem takes. An empty hint is no hint. Values that don't belong
 * to the item's type are left out, not refused. Every text a student reads is
 * put in our notation here, so what is validated is what is shown.
 */
function fromReply(reply) {
  const text = normalizeNotation;
  const base = { question: text(reply.question), explanation: text(reply.explanation), hint: text(reply.hint.trim()) || null };
  if (reply.item_type === 'numeric') {
    return {
      responseType: 'numeric',
      ...base,
      answer: {
        value: reply.numeric_value,
        unit: reply.numeric_unit && text(reply.numeric_unit),
        tolerance: {
          ...(reply.tolerance_abs === null ? {} : { abs: reply.tolerance_abs }),
          ...(reply.tolerance_rel === null ? {} : { rel: reply.tolerance_rel }),
        },
      },
    };
  }
  const ids = ['a', 'b', 'c', 'd'].filter((id) => reply[`option_${id}`] !== null);
  const misconceptions = {};
  for (const id of ids) {
    const idea = text(String(reply[`misconception_${id}`] || '').trim());
    // Kept only for later coaching on a wrong pick: one that can't be used is
    // dropped, the question stays (and the call log counts it: lacksMisconception).
    if (id !== reply.key && idea && !looksLikeMarkup(idea)) misconceptions[id] = idea.slice(0, MAX_MISCONCEPTION);
  }
  return {
    responseType: 'single_choice',
    ...base,
    choices: ids.map((id) => ({ id, label: text(reply[`option_${id}`]) })),
    correctId: reply.key,
    misconceptions,
  };
}

module.exports = Object.freeze({ REASONS, validateItem, fromReply, lacksMisconception, explanationProblem, examClaim, nearCopy, statesLabel, includesPhrase, statesNumericAnswer, positional, MAX_QUESTION, MAX_LABEL, MAX_EXPLANATION, MAX_HINT });
