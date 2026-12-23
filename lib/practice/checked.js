'use strict';

/**
 * lib/practice/checked.js: a practice question against the answer code works
 * out itself (R2 fixes section 4 item 2, docs/r2-fixes/CONTRACT-PASS2-3.md
 * section 2). The arithmetic and the reading of explanations are in
 * lib/practice/audit; this file ties them to an item.
 *
 *   checkItem(item, rawSpec)   a validated item and the `audit` field the
 *                              model wrote beside it →
 *     { status: 'none' }               not one of the four audited kinds
 *     { status: 'unaudited', rule }    code can't be sure that it computed this
 *                                      question (the spec doesn't fit it, the
 *                                      'unit', the 'rounding', an 'option' it
 *                                      can't read): it goes out as "not checked"
 *     { status: 'refused', rule }      wrong: 'audit_key' (the keyed answer is
 *                                      not the computed one, or a second option
 *                                      is right too), 'audit_problem' (the
 *                                      problem itself: an unbalanced equation, a
 *                                      false molar mass, no limiting reactant)
 *     { status: 'ok', item, spec, steps }
 *                                      `item` has the computed answer as its key
 *                                      and the computed steps as its explanation
 *   stepsText(steps)           the steps as one text
 *   explanationProblem(text, item, spec)
 *                              → null, or the rule a written explanation breaks
 *                              ('audit_<rule of auditExplanation>', or one of
 *                              lib/practice/item)
 *   feedbackFits(text, spec, side)
 *                              may feedback on a wrong answer be shown? Not when
 *                              it contradicts the computed problem, and not when
 *                              it says something about the method that code can't
 *                              check. sideOf(item, response) gives `side`
 *   questionFits(text, spec)   the same for the question that follows it
 *   wrongAmount(text, spec)    does a reply in the model's own words, which may
 *                              be about how the student feels, state an amount
 *                              the problem contradicts? Nothing else drops one
 *   labelFits(label, spec)     are the numbers in its keyed choice all computed ones?
 */

const { validateSpec, solve, auditExplanation, factsForPrompt, fallback, KINDS } = require('./audit');
const { NAMES, parseEquation } = require('./audit/chemistry');
const R = require('./audit/rational');
const { normalizeNotation, plainNotation } = require('../notation');
const itemRules = require('./item');
const numeric = require('./numeric');

// How far a keyed answer may be from the computed one. Up to ROUNDING a value
// written rounded is the same answer. Molar mass tables and rounded middle
// steps explain up to TABLES; up to DOUBTFUL code can't tell.
const ROUNDING = 0.005;
const TABLES = 0.01;
const DOUBTFUL = 0.02;
// A spec that fails for one of these shows a mistake in the question.
const BROKEN_PROBLEM = new Set(['unbalanced', 'molar_mass', 'tie']);
const PARTICLES = Object.freeze(['particles', 'molecules', 'atoms', 'formula units']);

const lower = (s) => String(s || '').trim().toLowerCase();
const singular = (s) => lower(s).replace(/s$/, '');

// ---------------------------------------------------------------------------
// The keyed answer and the computed one
// ---------------------------------------------------------------------------

/** The places a number is written to: 0.56 → 2, 3.01e23 → −21. */
function placesOf(value) {
  const [, decimals = '', exp = '0'] = /^-?\d*(?:\.(\d+))?(?:e([+-]\d+))?$/.exec(String(value)) || [];
  return decimals.length - Number(exp);
}
/** Is `value`, written to `places`, the computed value rounded? 1300 may be written to the hundreds. */
function isRounding(value, places, computed) {
  const zeros = places === 0 ? /0*$/.exec(String(value))[0].length : 0;
  return Math.abs(value - computed) <= 0.5 * 10 ** (zeros - places) * (1 + 1e-9);
}

const PLACES = Object.freeze({
  whole: 0, integer: 0, number: 0, one: 0, unit: 0, dollar: 0, percent: 0, gram: 0, mole: 0, molecule: 0,
  thousandth: 3, hundredth: 2, cent: 2, penny: 2, tenth: 1, ten: -1, hundred: -2, thousand: -3,
});
/** The places the question asks to round to, or null. */
function askedPlaces(question) {
  const said = [...String(question).matchAll(/\bnearest\s+([a-z]+)/gi)].map((m) => PLACES[m[1].toLowerCase()]).filter((n) => n !== undefined);
  return said.length && said.every((n) => n === said[0]) ? said[0] : null;
}

/** What the values of this item are held against. */
function measure(item, solution) {
  const { answer, trace } = solution;
  if (answer.value === null) return { answer };
  const exact = R.fromKey(trace.find((e) => e.id === 'answer').exact);
  const money = answer.unit === '$';
  const round = (places) => (places >= 0 ? Number(R.toFixed(exact, places)) : Math.round(answer.value / 10 ** -places) * 10 ** -places);
  const asked = askedPlaces(item.question);
  return {
    answer,
    money,
    tables: trace.some((e) => e.id.startsWith('molar_mass_') || e.id === 'avogadro'),
    asked: asked === null ? null : round(asked),
    // As the steps write it.
    shown: money ? round(2) : Number(R.show(exact).replace(/,/g, '').replace(' × 10^', 'e')),
  };
}

/**
 * 'same' | 'near' (the same value, rounded) | 'unknown' (a rounding too coarse
 * to call right or wrong) | 'differs'. `allowed`: the author's own tolerance.
 */
function compareValue(value, places, m, allowed = 0) {
  const { value: computed } = m.answer;
  const off = Math.abs(value - computed);
  if (off <= 1e-9 * Math.max(1, Math.abs(computed))) return 'same';
  if (m.asked !== null && value === m.asked) return 'near';
  const size = Math.abs(computed);
  const rounded = isRounding(value, places, computed);
  if (rounded && off <= Math.max(ROUNDING * size, allowed)) return 'near';
  if (m.tables && off <= TABLES * size) return 'near';
  return (rounded && off <= numeric.REL_CAP * size) || (m.tables && off <= DOUBTFUL * size) ? 'unknown' : 'differs';
}

/** What an amount counts, against the computed formula: 'same' | 'differs' | 'unknown'. */
function sameSubstance(counted, formula) {
  const said = plainNotation(counted).trim().replace(/^of\s+/i, '');
  if (!said || !formula || said === formula) return 'same';
  const bare = lower(said).replace(/\s+/g, '');
  const named = (names) => (names || []).some((n) => n.replace(/\s+/g, '') === bare);
  if (named(NAMES[formula])) return 'same';
  return /^(?:[A-Z][a-z]?\d*|[()]\d*)+$/.test(said) || Object.values(NAMES).some(named) ? 'differs' : 'unknown';
}

const stem = (w) => w.replace(/ies$/, 'y').replace(/(ss|x|ch|sh)es$/, '$1').replace(/([^s])s$/, '$1');
const wordsOf = (t) => lower(t).split(/[^a-z0-9']+/).filter(Boolean).map(stem);
/** Is `unit` what the question counts: "40 students", "how many students"? */
function countedThing(unit, question) {
  if (numeric.unitInfo(unit).dim !== 'literal') {
    // "g", "h", "m": only as a unit behind a number.
    return new RegExp(`\\d\\s?${lower(unit).replace(/[^a-z0-9]/g, '\\$&')}(?![a-z0-9])`).test(lower(question));
  }
  const said = wordsOf(unit);
  const q = wordsOf(question);
  if (!said.length) return false;
  return q.some((_, i) => said.every((w, k) => q[i + k] === w)
    // Right behind the number or "how many", at most one word between ("40 new members").
    && [1, 2].some((k) => /^\d+$/.test(q[i - k] || '') || (q[i - k] === 'many' && q[i - k - 1] === 'how') || (q[i - k] === 'of' && q[i - k - 1] === 'number')));
}

/** An answer's unit against the computed one: 'same' | 'none' (it has no unit) | 'differs' | 'unknown'. */
function sameUnit(unit, answer, question) {
  const said = String(unit || '').trim();
  if (!answer.unit) {
    if (!said) return 'same';
    if (numeric.unitInfo(said).key === '%') return 'differs';
    // "20 students": the audit counts, the question says what.
    return countedThing(said, question) ? 'same' : 'unknown';
  }
  if (!said) return 'none';
  if (answer.unit === '%') return numeric.unitInfo(said).key === '%' ? 'same' : 'differs';
  if (answer.unit === '$') return /^(?:\$|dollars?|usd)$/i.test(said) ? 'same' : 'differs';
  if (PARTICLES.includes(answer.unit)) {
    const word = PARTICLES.find((p) => lower(said).startsWith(singular(p)));
    if (word !== answer.unit) return word ? 'unknown' : 'differs';
    return sameSubstance(said.slice(singular(word).length).replace(/^s\b/, ''), answer.substance);
  }
  const info = numeric.unitInfo(said);
  if (info.dim === 'literal') return 'unknown';
  return info.key === answer.unit ? sameSubstance(info.rest, answer.substance) : 'differs';
}

/** An option's text as a number and a unit ("$60", "x = 5", "6 mol NH₃"), or null. */
function readLabel(label) {
  const text = String(label).trim().replace(/^(-|−)?\$\s?([\d,.]+)$/, '$1$2 dollars');
  const p = numeric.parse(text);
  if (!p.ok) return null;
  // "212.50" is written to the cent; the number alone wouldn't say so.
  const plain = /^\D*[\d,]*\.(\d+)(?!\d|\s?(?:e[+-]?\d|[×x*/]))/i.exec(text);
  return { ...p, places: plain ? plain[1].length : placesOf(p.value) };
}

/** A unit of the same kind as the computed one ("kg" for g): how many of those it is, else 1. */
function scale(unit, answer) {
  if (!unit || !answer.unit || answer.unit === '$' || answer.unit === '%' || PARTICLES.includes(answer.unit)) return 1;
  const [said, own] = [numeric.unitInfo(unit), numeric.unitInfo(answer.unit)];
  return said.dim === own.dim && said.key !== own.key && !said.offset ? said.factor / own.factor : 1;
}

/** 'same' | 'near' | 'differs' | 'unknown' | 'converted' (right, in another unit) */
function compareAnswer({ value, unit, places = placesOf(value) }, m, question, allowed) {
  const by = scale(unit, m.answer);
  if (by !== 1) return compareValue(value * by, placesOf(value), { ...m, tables: true }) === 'differs' ? 'differs' : 'converted';
  const match = compareValue(value, places, m, allowed);
  if (match === 'differs') return match;
  const u = sameUnit(unit, m.answer, question);
  return u === 'differs' || u === 'unknown' ? u : match;
}

// Not an answer when code has computed one: "Neither", "Not enough information".
const NO_ANSWER_RE = /^(?:neither|both|none|not enough information|(?:it )?(?:can ?not|can't|can’t) be (?:determined|found|known))(?: (?:one|of them|reactants?|is|are|limiting|limits?|runs?|out|together|at the same time|the reaction|from this|given))*$/i;

const LETTERS = '(?![A-Za-z0-9])';
/** The substances of the equation that a text names, by formula or name. */
function namedIn(text, species) {
  const t = plainNotation(text);
  return species.filter((f) => [f, ...(NAMES[f] || [])].some((n) => new RegExp(`(?<![A-Za-z0-9])${n.replace(/[()]/g, '\\$&')}${LETTERS}`, n === f ? '' : 'i').test(t)));
}

/** Does this option name the limiting reactant? 'same' | 'differs' | 'unknown' */
function compareLimiting(label, spec, solution) {
  const right = solution.answer.substance;
  const text = plainNotation(label).trim().replace(/[.\s]+$/, '');
  const eq = parseEquation(spec.equation);
  const said = namedIn(text, [...eq.left, ...eq.right].map((x) => x.formula));
  const bare = text.replace(/^the /i, '').replace(/ (?:gas|metal)$/i, '');
  if (said.length === 1 && (bare === said[0] || (NAMES[said[0]] || []).includes(lower(bare)))) return said[0] === right ? 'same' : 'differs';
  if (!said.includes(right)) return said.length === 1 && !/\b(?:not|no|other|than|isn't|isn’t)\b/i.test(text) ? 'differs' : 'unknown';
  return auditExplanation(`${text} is the limiting reactant.`, spec, solution).ok ? 'same' : 'unknown';
}

const REFUSED = Object.freeze({ status: 'refused', rule: 'audit_key' });
const WORD_NUMBERS = Object.freeze(['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve']);

/** Is the computed answer somewhere in an option code can't read ("Six moles of ammonia")? */
function hidesAnswer(label, m, spec) {
  if (m.answer.value === null) {
    const eq = parseEquation(spec.equation);
    const said = namedIn(label, eq.left.map((x) => x.formula));
    return said.length === 1 && said[0] === m.answer.substance;
  }
  const bare = plainNotation(label).replace(/\b[A-Z][A-Za-z0-9()]*\d[A-Za-z0-9()]*/g, ' ');
  const inWords = lower(bare).split(/[^a-z]+/).map((w) => WORD_NUMBERS.indexOf(w)).filter((n) => n >= 0);
  return [...numeric.findNumbers(bare), ...inWords].some((n) => ['same', 'near'].includes(compareValue(n, placesOf(n), m)));
}

/** The item with the computed answer as its key; or REFUSED, or { unaudited: rule }. */
function withComputedKey(item, spec, m) {
  const { answer } = m;
  if (item.responseType === 'single_choice') {
    const verdict = (label) => {
      if (NO_ANSWER_RE.test(label.trim().replace(/[.\s]+$/, '')) && answer.value !== 0) return 'differs';
      if (answer.value === null) return compareLimiting(label, spec, m.solution);
      const p = readLabel(label);
      if (!p) return 'unknown';
      const v = compareAnswer(p, m, item.question);
      // The question asks for a rounding this isn't.
      return m.asked !== null && (v === 'near' || v === 'same') && p.value !== m.asked ? 'unknown' : v;
    };
    const keyed = verdict(item.choices.find((c) => c.id === item.correctId).label);
    if (keyed === 'differs') return REFUSED;
    if (keyed === 'unknown' || keyed === 'converted') return { unaudited: 'answer' };
    let unread = false;
    for (const { label } of item.choices.filter((c) => c.id !== item.correctId)) {
      const v = verdict(label);
      if (['same', 'near', 'converted'].includes(v) || (v === 'unknown' && hidesAnswer(label, m, spec))) return REFUSED;
      unread = unread || v === 'unknown';
    }
    return unread ? { unaudited: 'option' } : item;
  }
  if (answer.value === null) return { unaudited: 'answer' };
  const { value: key, unit, tolerance } = item.answer;
  const allowed = Math.max(tolerance.abs || 0, (tolerance.rel || 0) * Math.abs(key));
  const verdict = compareAnswer(item.answer, m, item.question, allowed);
  if (verdict === 'differs') return REFUSED;
  if (verdict === 'unknown' || verdict === 'converted') return { unaudited: sameUnit(unit, answer, item.question) === 'same' ? 'rounding' : 'unit' };
  return {
    ...item,
    answer: {
      unit: unit || normalizeNotation(answer.unit === '$' ? 'dollars' : [answer.unit, answer.substance && PARTICLES.includes(answer.unit) ? 'of' : null, answer.unit && answer.unit !== '%' ? answer.substance : null].filter(Boolean).join(' ')),
      ...sealedValue(key, tolerance, m, verdict),
    },
  };
}

/** The value and tolerance a checked number is graded with. */
function sealedValue(key, tolerance, m, verdict) {
  const { value: computed } = m.answer;
  if (m.money && (m.asked === null || m.asked === m.shown)) return { value: m.shown, tolerance: { abs: 0.01, rel: 0 } }; // a price is right to the cent
  if (m.asked === null && verdict === 'same') return { value: key, tolerance };
  // A fair rounding stays as it is written; a value from another table or a
  // rounded middle step gives way to the one the steps end with.
  const value = m.asked ?? (isRounding(key, placesOf(key), computed) ? key : m.shown);
  // Both the rounded and the unrounded value are right.
  const abs = Math.max(tolerance.abs || 0, Math.abs(value - computed), m.asked === null ? Math.abs(value - key) : 0);
  return { value, tolerance: { abs, rel: m.asked === null ? Math.max(tolerance.rel || 0, ROUNDING) : tolerance.rel || 0 } };
}

// A blank line between steps, as in lib/notation's rule.
const stepsText = (steps) => steps.join('\n\n');

/** The answer in the item's own words, when the steps end in others: "Oxygen" for O₂, "34 g" for 34.05 g. */
function lastStep(item, m, steps) {
  if (item.responseType === 'numeric') return item.answer.value === m.shown || item.answer.value === m.answer.value ? null : `Rounded, the answer is ${numeric.formatKey(item.answer)}.`;
  const { label } = item.choices.find((c) => c.id === item.correctId);
  const p = m.answer.value === null ? null : readLabel(label);
  if (p && p.value !== m.shown && compareValue(p.value, p.places, m) === 'near') return `Rounded, the answer is ${label}.`;
  return itemRules.explanationProblem(stepsText(steps), item) === 'explanation' ? `So the answer is ${label}.` : null;
}

function checkItem(item, rawSpec) {
  if (!rawSpec || !KINDS.includes(rawSpec.kind)) return { status: 'none' };
  const tied = validateSpec(rawSpec, item.question);
  if (!tied.ok) {
    return BROKEN_PROBLEM.has(tied.rule) ? { status: 'refused', rule: 'audit_problem' } : { status: 'unaudited', rule: tied.rule };
  }
  const solution = solve(tied.spec);
  const m = { ...measure(item, solution), solution };
  const checked = withComputedKey(item, tied.spec, m);
  if (checked.unaudited) return { status: 'unaudited', rule: checked.unaudited };
  if (checked.status === 'refused') return checked;
  const steps = fallback(solution).steps.map(normalizeNotation);
  const last = lastStep(checked, m, steps);
  if (last) steps.push(last);
  return { status: 'ok', item: { ...checked, explanation: stepsText(steps) }, spec: tied.spec, steps };
}

// ---------------------------------------------------------------------------
// Texts the model writes about a checked item
// ---------------------------------------------------------------------------

/** `text` with a rounded answer ("33%") put back as the steps write it ("33.33%"), which is what the audit knows. */
function unrounded(text, item, solution) {
  if (solution.answer.value === null) return text;
  const m = measure({ question: '' }, solution);
  const value = item.responseType === 'numeric' ? item.answer.value : (readLabel(item.choices.find((c) => c.id === item.correctId).label) || {}).value;
  if (value === undefined || value === m.shown || value === m.answer.value) return text;
  // Only as an amount: with a unit behind it, or $ in front.
  const said = String(value).replace('.', '\\.');
  const shown = R.show(R.fromKey(solution.trace.find((e) => e.id === 'answer').exact), { money: m.money });
  return text.replace(new RegExp(`(\\$\\s?)?(?<![\\d.,])${said}(?![\\d,]*\\d|\\.\\d)(\\s?(?:%|[A-Za-z]))?`, 'g'), (all, money, unit) => (money || unit || solution.answer.unit === null ? `${money || ''}${shown}${unit || ''}` : all));
}

function explanationProblem(text, item, spec) {
  const rule = itemRules.explanationProblem(text, item);
  if (rule) return rule;
  const solution = solve(spec);
  const r = auditExplanation(unrounded(text, item, solution), spec, solution);
  return r.ok ? null : `audit_${r.rule}`;
}

// What the audit says about a sentence it can't read, not one that is untrue.
const UNREAD = new Set(['unclear_clause', 'negated_claim', 'unreadable']);
// Words that say something about the amounts without a number.
const CLAIM_RE = /\b(?:limit\w*|excess|runs?|ran|out|left ?over|remain\w*|used up|enough|short|more|less|fewer|greater|larger|smaller|bigger|higher|lower|too|increas\w*|decreas\w*|double\w*|triple\w*|twice|half|than|equal\w*|same)\b/i;
const NUMBER_WORD_RE = /\b(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|dozen)\b/i;
const NAME_RE = new RegExp(`\\b(?:${Object.values(NAMES).flat().map((n) => n.replace(/[()]/g, '\\$&')).join('|')})\\b`, 'i');
const namesSubstance = (sentence) => NAME_RE.test(sentence) || /\b[A-Z][a-z]?(?:\d|[A-Z])/.test(plainNotation(sentence));
// "The two amounts", "which one": a count of things, not a quantity.
const COUNT_RE = /\b(?:one|two|three) (?:amounts?|reactants?|numbers?|sides?|steps?|values?|quantities|terms?|prices?)\b|\b(?:which|that|this|other|first|second) one\b/gi;
/** No number in it (the digits of H₂O don't count). */
const noNumber = (sentence) => !/\d/.test(plainNotation(sentence).replace(/\b[A-Z][A-Za-z0-9()]*/g, '')) && !NUMBER_WORD_RE.test(sentence.replace(COUNT_RE, ' '));

const sentences = (text) => String(text).split(/(?<=[.!?])\s+/).filter(Boolean);

/** `harmless(sentence)`: may it pass although the audit can't read it? */
function fits(text, spec, harmless) {
  const solution = solve(spec);
  const audited = (t) => auditExplanation(t, spec, solution);
  if (audited(text).ok) return true;
  return sentences(text).every((sentence) => {
    const r = audited(sentence);
    return r.ok || (UNREAD.has(r.rule) && noNumber(sentence) && harmless(sentence));
  });
}

// Words about the method. Nothing here checks them ("Always pick the smaller
// amount", "A discount is added to the price"), so a line with one isn't shown.
const METHOD_RE = /\b(?:add\w*|plus|sum|subtract\w*|minus|tak(?:e|es|ing) away|multipl\w*|times|divi\w*|always|never|must|should|ha(?:ve|s) to|need\w*|only|instead|not|n't|equations?|ratios?|coefficients?|balanc\w*|formulas?|rules?|means?|matters?|sides?|pick|choose|convert\w*|round\w*|percent\w*|base|because|since)\b|n['’]t\b/i;
const TOO_RE = /\btoo (large|big|high|much|many|small|low|little|few)\b/gi;
const TOO_ONLY_RE = /^(?:your|this|that|the) (?:final )?(?:answer|number|result|value|amount|total|price) is (?:(?:a bit|a little|slightly|much|far|just|still) )?too \w+[.!]?$/i;
const RIGHT_RE = /\b(?:answer|result|you)(?:['’]re| (?:is|was|are)) (?:right|correct)\b/i;

/**
 * `side`: is the student's answer too 'large' or too 'small' (sideOf)? Null
 * when that isn't known: then no line may say so.
 */
function feedbackFits(text, spec, side = null) {
  const solution = solve(spec);
  const whole = auditExplanation(text, spec, solution).ok;
  return sentences(text).every((sentence) => {
    if (RIGHT_RE.test(sentence)) return false; // it is about a miss
    for (const [, word] of sentence.matchAll(TOO_RE)) if (side !== (/^(?:large|big|high|much|many)$/i.test(word) ? 'large' : 'small')) return false;
    if (side && TOO_ONLY_RE.test(sentence)) return true;
    const r = whole ? { ok: true } : auditExplanation(sentence, spec, solution);
    if (!noNumber(sentence)) return r.ok;
    // In words only: nothing about the method, and of amounts and reactants only
    // what the audit reads ("Hydrogen runs out first").
    if (METHOD_RE.test(sentence)) return false;
    const [claims, names] = [CLAIM_RE.test(sentence), namesSubstance(sentence)];
    return claims || names ? r.ok && claims && names : r.ok || UNREAD.has(r.rule);
  });
}

/** Is a missed answer 'large' or 'small' against a checked item's key? Null when they can't be compared. `item`: an opened token. */
function sideOf(item, response) {
  const read = (id) => { const c = (item.ch || []).find((x) => x.id === id); return c ? readLabel(c.label) : null; };
  const numericItem = item.rt === 'numeric';
  const said = numericItem ? numeric.parse(String((response && response.text) || '')) : read(response && response.choiceId);
  const key = numericItem ? item.k : read(item.k.choiceId);
  if (!said || said.ok === false || !key) return null;
  const conv = numeric.inKeyUnit(said, key.unit || '');
  if (!conv.ok || !(conv.value >= 0) || !(key.value >= 0) || conv.value === key.value) return null;
  return conv.value > key.value ? 'large' : 'small';
}

const AMOUNT_RE = /\$\s?\d|\d\s*(?:%|percent\b|mol(?:es?)?\b|g\b|grams?\b|molecules?\b|atoms?\b|particles?\b|dollars?\b)|[=×÷]/i;
function wrongAmount(text, spec) {
  const solution = solve(spec);
  return sentences(text).some((sentence) => AMOUNT_RE.test(sentence) && !auditExplanation(sentence, spec, solution).ok);
}

/** Is every number in `text` one of the computed problem's? */
function onlyComputed(text, spec) {
  const { trace } = solve(spec);
  const bare = plainNotation(text).replace(/\b[A-Z][A-Za-z0-9()]*/g, ' ');
  return numeric.findNumbers(bare).every((n) => trace.some((e) => Math.abs(Math.abs(n) - Math.abs(e.value)) <= ROUNDING * Math.abs(e.value)));
}

// "What is 22 − 7?": it states nothing, so its numbers only have to be the problem's own.
const SUM_RE = /^\s*what(?:'s|’s| is| does)?\s[\d\s.,()×*·÷/+−%$-]+(?:equals?|as a decimal)?\s*\?\s*$/i;

// "Which quantity runs out first?" is fine; "Why isn't hydrogen limiting?" has the answer to that in it.
const questionFits = (text, spec) => (SUM_RE.test(text)
  ? onlyComputed(text, spec)
  : fits(text, spec, (sentence) => /\?\s*$/.test(sentence) && !namesSubstance(sentence)));

module.exports = Object.freeze({
  checkItem, stepsText, explanationProblem, feedbackFits, sideOf, questionFits, wrongAmount, labelFits: onlyComputed, factsFor: (spec) => factsForPrompt(solve(spec).trace),
});
