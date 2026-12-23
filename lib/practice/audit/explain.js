'use strict';

/**
 * Spec R2 fixes, pass 2: is this explanation true to the computed problem?
 *
 *   auditExplanation(text, spec, solution) → { ok: true }
 *                                          | { ok: false, rule, found }
 *
 * Every number in the text must be in the trace, and must be used in the role
 * its clause claims (chemClaims.js, algebraClaims.js); every line of
 * arithmetic must be true, every equation must hold, and the limiting reactant
 * must be the right one. Every claim is checked against the one computed
 * problem, so two sentences that contradict each other can't both pass.
 * Rejecting is always safe: the student sees fallback(solution) instead.
 *
 * rule: number_not_in_trace, wrong_role, wrong_unit, wrong_substance,
 *   wrong_value, wrong_answer, wrong_limiting_reactant, wrong_excess,
 *   wrong_equation, wrong_ratio, wrong_operation, wrong_direction,
 *   false_arithmetic, false_comparison, false_rule, negated_claim,
 *   unclear_clause, unreadable, unreadable_number, empty, bad_spec.
 */

const R = require('./rational');
const { readSpec } = require('./read');
const { limitingModel, conversionModel, linearModel, percentModel, percentTarget } = require('./solve');
const { Reject, reject, sentences, reduceSentence, near } = require('./text');
const { ChemAudit } = require('./chemClaims');
const { LinearAudit, PercentAudit } = require('./algebraClaims');

const HALF = R.parse('1/2');
const PARTICLES = new Set(['particles', 'molecules', 'atoms', 'formula units']);

/** Can a number written with `unit` be this trace entry? */
function unitFits(unit, e) {
  if (!unit || unit === e.unit) return true;
  if (unit === 'g') return e.unit === 'g/mol';
  if (unit === 'mol') return e.id.startsWith('share_');
  if (PARTICLES.has(unit)) return e.unit === 'particles/mol' || (unit === 'particles' && PARTICLES.has(e.unit)) || e.role === 'coefficient';
  return false;
}

/** Reads a written number against the trace: exactly equal, or equal once the
 *  trace's value is rounded to the same places (three figures at least, or
 *  cents). → { c, err } with err = how much the rounding may be off. */
function resolver(entries, spec) {
  const chemistry = spec.kind === 'limiting_reactant' || spec.kind === 'mole_conversion';
  const linear = spec.kind === 'linear_equation';
  const match = (n) => {
    let rounded = false;
    let exact = false;
    for (const e of entries) {
      if (!unitFits(n.unit, e)) continue;
      if (chemistry && n.subst && e.substance && n.subst !== e.substance) continue;
      const v = linear ? R.abs(e.v) : e.v;
      if (R.eq(v, n.value)) { exact = true; continue; }
      const cents = n.unit === '$' && R.eq(n.ulp, R.parse('0.01'));
      if ((n.sf >= 3 || cents) && near(v, n.value, R.mul(n.ulp, HALF))) rounded = true;
    }
    // "1.00 mol Cl2" is the coefficient exactly AND 1.0014 mol rounded: the
    // wider reading holds, or the true sum 71.0 / 70.90 = 1.00 is refused.
    if (rounded) return { c: n.value, err: R.mul(n.ulp, HALF) };
    return exact ? { c: n.value, err: R.ZERO } : null;
  };
  return (n) => {
    let r = n.word ? { c: n.value, err: R.ZERO } : match(n);
    if (!r && chemistry && R.eq(n.value, R.ONE) && (!n.unit || n.unit === 'mol' || PARTICLES.has(n.unit))) r = { c: R.ONE, err: R.ZERO };
    if (!r && n.parts && n.parts.every((p) => match(p))) r = { c: n.value, err: R.ZERO };
    if (!r) reject('number_not_in_trace', `${n.unit === '$' ? '$' : ''}${n.text.trim()}${n.unit === '%' ? '%' : n.unit && n.unit !== '$' ? ` ${n.unit}` : ''}${n.subst ? ` ${n.subst}` : ''}`);
    n.err = r.err;
    return n.unit === '%' ? { c: R.div(r.c, R.int(100)), err: R.div(r.err, R.int(100)) } : r;
  };
}

function setUp(spec, solution, text) {
  const trace = solution.trace.map((e) => ({ ...e, v: R.fromKey(e.exact) }));
  const entries = [...trace];
  const base = { value: resolver(entries, spec) };
  if (spec.kind === 'linear_equation') {
    const m = linearModel(spec);
    // "Multiply both sides by -1"
    if (m.k.n < 0n) entries.push({ id: 'one', role: 'intermediate', v: R.ONE, unit: null, substance: null });
    entries.push({ id: 'zero', role: 'intermediate', v: R.ZERO, unit: null, substance: null }); // "5x + 7 = 0"
    return { ctx: { ...base, variable: m.v, solution: m.x, formulas: [] }, audit: new LinearAudit(spec, m, trace) };
  }
  if (spec.kind === 'percent') {
    const m = percentModel(spec);
    // "1 - 0.25 = 0.75"
    if (m.restDec) entries.push({ id: 'one', role: 'intermediate', v: R.ONE, unit: null, substance: null });
    entries.push({ id: 'hundred_plain', role: 'intermediate', v: R.int(100), unit: null, substance: null });
    // "0.70x = 84, so x = 84 ÷ 0.70", with x the unknown whole or original.
    const x = m.method.startsWith('reverse_') && /(?:^|[^a-z])x\s*(?:=|\/|is\b)|\d\s?x\s*=/i.test(text) ? { variable: 'x', solution: m.original || m.whole } : {};
    return { ctx: { ...base, percent: true, formulas: [], ...x }, audit: new PercentAudit(spec, m, trace, percentTarget(spec)) };
  }
  const limiting = spec.kind === 'limiting_reactant';
  const m = limiting ? limitingModel(spec) : conversionModel(spec);
  const formulas = m.eq ? [...m.eq.left, ...m.eq.right].map((x) => x.formula) : [m.A];
  const alias = limiting ? {
    'limiting reactant': m.limiting, 'limiting reagent': m.limiting, 'excess reactant': m.excess, 'excess reagent': m.excess, 'other reactant': null, product: m.products.length === 1 ? m.products[0] : null,
    'each reactant': R.eq(m.given[m.limiting].value, m.given[m.excess].value) && m.given[m.limiting].unit === m.given[m.excess].unit ? m.limiting : null,
  } : {};
  const a = solution.trace.find((e) => e.id === 'answer');
  const answer = a ? { exact: R.fromKey(a.exact), unit: a.unit, substance: a.substance } : { substance: m.limiting };
  const audit = new ChemAudit(spec, m, answer);
  audit.trace = trace;
  return { ctx: { ...base, chemistry: true, formulas, alias, reaction: m.eq }, audit };
}

function auditExplanation(text, rawSpec, solution) {
  const spec = readSpec(rawSpec);
  if (!spec || !solution || !Array.isArray(solution.trace)) return { ok: false, rule: 'bad_spec', found: '' };
  if (typeof text !== 'string' || !text.trim()) return { ok: false, rule: 'empty', found: '' };
  try {
    const { ctx, audit } = setUp(spec, solution, text);
    for (const toks of sentences(text, ctx)) {
      const items = [];
      audit.sentence(reduceSentence(toks, ctx, items), items);
    }
    audit.finish();
    return { ok: true };
  } catch (e) {
    if (e instanceof Reject) return { ok: false, rule: e.rule, found: e.found };
    throw e;
  }
}

/** The fixed facts handed to the model that writes the explanation. */
function factsForPrompt(trace) {
  return [
    'Computed by the server. Use these values as they are, never others, and never change what each one is:',
    ...trace.map((e) => `- ${e.text}`),
    // Words the audit reads: other correct wordings may be refused.
    'Wording: short sentences, one step each. Name the substance or the amount next to every number. Say "divide by" and "multiply by" with the number. Do not use shares such as "about half", and do not give general rules without the numbers of this problem.',
  ].join('\n');
}

/** What the student sees when the explanation is rejected. */
const fallback = (solution) => ({ answer: solution.answer.display, steps: [...solution.steps] });

module.exports = { auditExplanation, factsForPrompt, fallback };
