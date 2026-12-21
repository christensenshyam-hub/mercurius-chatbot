'use strict';

/**
 * Spec R2 Pass 2: validates one model-authored practice item (spec §7
 * "Grading", §9 "Practice author policy"; docs/spec-r2/DESIGN.md §6). The
 * model's JSON is untrusted. An item is accepted only when code can grade it
 * deterministically and it can't give itself away; anything else is dropped
 * with a coarse reason (never repaired here, never replaced by a made-up
 * item; the route may ask the model once more).
 *
 * validateItem(raw, { source, avoid }) →
 *   { ok: true, item: { responseType, question, choices?, correctId?, answer?, explanation, hint } }
 *   { ok: false, reason }
 *
 * Shapes the model writes:
 *   single_choice: {responseType, question, choices:[{id,label}] (3–4), correctId, explanation, hint}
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
 *
 * A hint that would give the answer away is dropped (hint: null); the item
 * stays.
 */

const { z } = require('zod');
const { looksLikeMarkup } = require('../coach/card');
const numeric = require('./numeric');
const homeworkGuard = require('../homeworkGuard');

const MAX_QUESTION = 600;
const MAX_LABEL = 120;
const MAX_EXPLANATION = 1200;
const MAX_HINT = 300;
const MAX_UNIT = 24;

const Text = (min, max) => z.string().trim().min(min).max(max);

const ChoiceSchema = z.object({ id: z.string().trim().min(1).max(2), label: Text(1, MAX_LABEL) }).strict();

const ChoiceItem = z.object({
  responseType: z.literal('single_choice'),
  question: Text(10, MAX_QUESTION),
  choices: z.array(ChoiceSchema).min(3).max(4),
  correctId: z.string().trim().min(1).max(2),
  explanation: Text(10, MAX_EXPLANATION),
  hint: Text(1, MAX_HINT).optional().nullable(),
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

  // The student's own problem (Practice this) and earlier questions are
  // never reused: not the same equation, not the same words reordered.
  const problems = source ? homeworkGuard.studentProblems([{ role: 'user', content: String(source) }]) : [];
  for (const prior of [source, ...(Array.isArray(avoid) ? avoid : [])]) {
    if (prior && nearCopy(it.question, prior)) return { ok: false, reason: 'source' };
  }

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
      },
    };
  }

  // numeric
  const unit = (it.answer.unit || '').trim();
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

/**
 * The complete item objects of a reply cut off inside its "items" array (a
 * five-item reply that ran into max_tokens): every object closed before the
 * cut, each parsed on its own; the cut-off one is dropped. Null when there
 * is no "items" array or nothing in it was complete.
 */
function completeItems(raw) {
  const m = /"items"\s*:\s*\[/.exec(raw);
  if (!m) return null;
  const items = [];
  let depth = 0;
  let inString = false;
  let escaped = false;
  let start = -1;
  for (let i = m.index + m[0].length; i < raw.length; i += 1) {
    const ch = raw[i];
    if (inString) {
      if (escaped) escaped = false;
      else if (ch === '\\') escaped = true;
      else if (ch === '"') inString = false;
      continue;
    }
    if (ch === '"') inString = true;
    else if (ch === '{' || ch === '[') {
      if (depth === 0 && ch === '{') start = i;
      depth += 1;
    } else if (ch === '}' || ch === ']') {
      if (depth === 0) break; // the array's own end: the reply was not cut here
      depth -= 1;
      if (depth === 0 && ch === '}' && start !== -1) {
        try { items.push(JSON.parse(raw.slice(start, i + 1))); } catch { /* not an item */ }
        start = -1;
      }
    }
  }
  return items.length ? items : null;
}

/**
 * The model's whole reply → { status: 'items', items:[raw…] } |
 * { status: 'cannot_generate', reason } | { status: 'malformed' }.
 * Tolerates a code fence or prose around ONE JSON object, and a reply cut
 * off mid-array (max_tokens): its complete items are kept (completeItems),
 * so a cut never costs the items already written.
 */
function readReply(text) {
  const raw = String(text || '').trim();
  let json = null;
  try { json = JSON.parse(raw); } catch {
    const m = raw.match(/\{[\s\S]*\}/);
    if (m) { try { json = JSON.parse(m[0]); } catch { json = null; } }
  }
  if (!json) {
    const kept = completeItems(raw);
    if (kept) return { status: 'items', items: kept.slice(0, 10) };
  }
  if (!json || typeof json !== 'object') return { status: 'malformed' };
  if (json.status === 'cannot_generate') return { status: 'cannot_generate', reason: typeof json.reason === 'string' ? json.reason.slice(0, 120) : null };
  const items = Array.isArray(json.items) ? json.items : Array.isArray(json) ? json : null;
  if (!items) return { status: 'malformed' };
  return { status: 'items', items: items.slice(0, 10) };
}

module.exports = Object.freeze({ validateItem, readReply, examClaim, nearCopy, statesLabel, includesPhrase, statesNumericAnswer, positional, MAX_QUESTION, MAX_LABEL, MAX_EXPLANATION, MAX_HINT });
