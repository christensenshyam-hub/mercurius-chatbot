'use strict';

/**
 * Spec R2 fixes, pass 2 ("compute first"): code, not the model, works the
 * problem. solve(spec) returns the answer, every intermediate value with the
 * ROLE it plays, and plain sentences built from them. `spec` must have passed
 * validateSpec (spec.js); solve throws on one that can't be solved.
 *
 *   { answer: { value, unit, substance, display },
 *     trace:  [{ id, role, value, exact, unit, substance, text, from? }],
 *     steps:  [sentence] }
 *
 * role: given | coefficient | ratio | needed | produced | left_over |
 *       intermediate | answer.
 * value is a JS number for people and logs; `exact` ("n/d") is what the audit
 * compares. For percent problems `substance` holds what the amount is
 * (original, final, change, part, whole, …). `from` says which reactant a
 * needed or produced amount was worked out from.
 */

const R = require('./rational');
const chem = require('./chemistry');
const { parseSides } = require('./linear');
const { readSpec } = require('./read');

const isParticle = (u) => ['particles', 'molecules', 'atoms', 'formula units'].includes(u);

function fmt(v, unit, substance) {
  if (unit === '$') return `${v.n < 0n ? '-' : ''}$${R.show(R.abs(v), { money: true })}`;
  if (unit === '%') return `${R.show(v)}%`;
  const n = unit === 'g/mol' ? R.toFixed(v, 2) : R.show(v);
  return [n, unit, substance].filter(Boolean).join(' ');
}

/** Collects trace entries; the text defaults to "<what>: <value>". */
function tracer() {
  const trace = [];
  const put = (id, role, v, unit, substance, what, extra = {}) => {
    const named = unit === 'mol' || unit === 'g' || isParticle(unit) ? substance : null;
    trace.push({
      id, role, value: R.toNumber(v), exact: R.key(v), unit: unit || null, substance: substance || null,
      text: `${what}: ${fmt(v, unit, named)}`, ...(extra.from ? { from: extra.from } : {}),
    });
    return v;
  };
  return { trace, put };
}

const answerOf = (v, unit, substance, display) => ({ value: v ? R.toNumber(v) : null, unit: unit || null, substance: substance || null, display });

// ── Chemistry ──────────────────────────────────────────────────────────────

/** The molar mass and Avogadro's number a problem uses: its own when stated. */
function constants(spec) {
  const own = {};
  let avogadro = R.parse(chem.AVOGADRO);
  for (const g of spec.givens) {
    if (g.unit === 'g/mol') own[g.substance] = g.value;
    if (g.unit === 'particles/mol') avogadro = g.value;
  }
  return { mass: (f) => own[f] || chem.molarMass(f), avogadro };
}
const amounts = (spec) => spec.givens.filter((g) => g.unit === 'mol' || g.unit === 'g' || isParticle(g.unit));

function toMoles(v, unit, substance, k) {
  if (unit === 'mol') return v;
  return R.div(v, unit === 'g' ? k.mass(substance) : k.avogadro);
}
const fromMoles = (n, unit, substance, k) => (unit === 'mol' ? n : R.mul(n, unit === 'g' ? k.mass(substance) : k.avogadro));

/** Trace entries and a sentence for writing one amount in moles. */
function convertStep(g, k, t, steps) {
  const n = toMoles(g.value, g.unit, g.substance, k);
  if (g.unit === 'mol') return n;
  const by = g.unit === 'g'
    ? fmt(k.mass(g.substance), 'g/mol')
    : fmt(k.avogadro, `${g.unit} per mole`);
  t.put(`moles_${g.substance}`, 'intermediate', n, 'mol', g.substance, `moles of ${g.substance} you start with`);
  steps.push(`${fmt(g.value, g.unit, g.substance)} ÷ ${by} = ${fmt(n, 'mol', g.substance)}.`);
  return n;
}
function massEntry(f, k, t, steps) {
  t.put(`molar_mass_${f}`, 'intermediate', k.mass(f), 'g/mol', f, `molar mass of ${f}`);
  steps.push(`The molar mass of ${f} is ${fmt(k.mass(f), 'g/mol')}.`);
}

/** Everything about a limiting reactant problem, as exact fractions. */
function limitingModel(spec) {
  const eq = chem.parseEquation(spec.equation);
  const k = constants(spec);
  const coef = Object.fromEntries([...eq.left, ...eq.right].map((x) => [x.formula, R.int(x.coef)]));
  const reactants = eq.left.map((x) => x.formula);
  const given = Object.fromEntries(amounts(spec).map((g) => [g.substance, g]));
  const have = Object.fromEntries(reactants.map((f) => [f, toMoles(given[f].value, given[f].unit, f, k)]));
  const share = Object.fromEntries(reactants.map((f) => [f, R.div(have[f], coef[f])]));
  const [a, b] = reactants;
  const limiting = R.cmp(share[a], share[b]) <= 0 ? a : b;
  const excess = limiting === a ? b : a;
  const products = eq.right.map((x) => x.formula).filter((f) => spec.target.quantity !== 'produced' || f === spec.target.substance);
  const need = { [b]: R.mul(share[a], coef[b]), [a]: R.mul(share[b], coef[a]) };
  const made = Object.fromEntries(products.map((p) => [p, Object.fromEntries(reactants.map((f) => [f, R.mul(share[f], coef[p])]))]));
  const left = { [limiting]: R.ZERO, [excess]: R.sub(have[excess], need[excess]) };
  return { eq, k, coef, reactants, products, given, have, share, limiting, excess, need, made, left, tie: R.eq(share[a], share[b]) };
}

function solveLimiting(spec) {
  const m = limitingModel(spec);
  if (m.tie) throw new Error('neither reactant is limiting');
  const t = tracer();
  const { limiting: L, excess: X, coef, k } = m;
  const steps = [`The balanced equation is ${chem.equationText(m.eq)}.`];
  for (const f of m.reactants) t.put(`given_${f}`, 'given', m.given[f].value, m.given[f].unit, f, `${f} you start with`);
  for (const [f, c] of Object.entries(coef)) t.put(`coef_${f}`, 'coefficient', c, 'mol', f, `coefficient of ${f}`);
  const grams = new Set(m.reactants.filter((f) => m.given[f].unit === 'g'));
  const wantG = spec.target.unit === 'g';
  steps.push(`You start with ${m.reactants.map((f) => fmt(m.given[f].value, m.given[f].unit, f)).join(' and ')}.`);
  for (const f of m.reactants) {
    if (grams.has(f)) massEntry(f, k, t, steps);
    convertStep(m.given[f], k, t, steps);
  }
  for (const f of m.reactants) t.put(`share_${f}`, 'ratio', m.share[f], null, f, `moles of ${f} divided by its coefficient`);
  for (const [p, q] of [[X, L], [L, X]]) {
    t.put(`ratio_${p}_per_${q}`, 'ratio', R.div(coef[p], coef[q]), null, null, `mol ${p} per mol ${q}`);
    t.put(`need_${p}`, 'needed', m.need[p], 'mol', p, `${p} needed to use all of the ${q}`, { from: q });
  }
  const times = (n, from, to) => `${fmt(n, 'mol', from)} × (${fmt(coef[to], 'mol', to)} / ${fmt(coef[from], 'mol', from)})`;
  steps.push(`To use all of the ${X}, you need ${times(m.have[X], X, L)} = ${fmt(m.need[L], 'mol', L)}.`);
  steps.push(`You have only ${fmt(m.have[L], 'mol', L)}, so ${L} is the limiting reactant and ${X} is in excess.`);
  for (const p of m.products) {
    for (const f of m.reactants) {
      t.put(`ratio_${p}_per_${f}`, 'ratio', R.div(coef[p], coef[f]), null, null, `mol ${p} per mol ${f}`);
      t.put(`made_${p}_from_${f}`, 'produced', m.made[p][f], 'mol', p, `${p} that all of the ${f} could make`, { from: f });
    }
    if (wantG && spec.target.substance === p) {
      t.put(`molar_mass_${p}`, 'intermediate', k.mass(p), 'g/mol', p, `molar mass of ${p}`);
      t.put(`made_${p}_g`, 'produced', R.mul(m.made[p][L], k.mass(p)), 'g', p, `mass of ${p} made`, { from: L });
    }
  }
  t.put(`left_${X}`, 'left_over', m.left[X], 'mol', X, `${X} left over`);
  t.put(`left_${L}`, 'left_over', R.ZERO, 'mol', L, `${L} left over`);

  const { quantity, substance: S, unit } = spec.target;
  let answer;
  if (quantity === 'limiting') answer = answerOf(null, null, L, L);
  else if (quantity === 'produced') {
    const n = m.made[S][L];
    steps.push(`${times(m.have[L], L, S)} = ${fmt(n, 'mol', S)}, so the reaction makes ${fmt(n, 'mol', S)}.`);
    const v = fromMoles(n, unit, S, k);
    if (wantG) steps.push(`The molar mass of ${S} is ${fmt(k.mass(S), 'g/mol')}.`, `${fmt(n, 'mol', S)} × ${fmt(k.mass(S), 'g/mol')} = ${fmt(v, 'g', S)}.`);
    answer = answerOf(v, unit, S, fmt(v, unit, S));
  } else {
    const n = m.left[S];
    steps.push(`${times(m.have[L], L, X)} = ${fmt(m.need[X], 'mol', X)} used.`);
    steps.push(`${R.show(m.have[X])} - ${R.show(m.need[X])} = ${fmt(n, 'mol', X)} is left over.`);
    const v = fromMoles(n, unit, S, k);
    if (wantG) {
      if (!grams.has(X)) massEntry(X, k, t, steps);
      t.put(`left_${X}_g`, 'left_over', v, 'g', X, `mass of ${X} left over`);
      steps.push(`${fmt(n, 'mol', X)} × ${fmt(k.mass(X), 'g/mol')} = ${fmt(v, 'g', X)}.`);
    }
    answer = answerOf(v, unit, S, fmt(v, unit, S));
  }
  if (quantity !== 'limiting') t.put('answer', 'answer', R.fromKey(t.trace.find((e) => e.role !== 'given' && e.unit === unit && e.substance === S && (e.role === 'left_over' || (e.role === 'produced' && e.from === L))).exact), unit, S, 'answer');
  return { answer, trace: t.trace, steps };
}

/** mass <-> moles <-> particles for one substance, or across a mole ratio. */
function conversionModel(spec) {
  const k = constants(spec);
  const [g] = amounts(spec);
  const B = spec.target.substance;
  const eq = spec.equation ? chem.parseEquation(spec.equation) : null;
  const coef = eq ? Object.fromEntries([...eq.left, ...eq.right].map((x) => [x.formula, R.int(x.coef)])) : { [g.substance]: R.ONE };
  const nA = toMoles(g.value, g.unit, g.substance, k);
  const nB = g.substance === B ? nA : R.div(R.mul(nA, coef[B]), coef[g.substance]);
  return { k, given: g, A: g.substance, B, eq, coef, nA, nB, answer: fromMoles(nB, spec.target.unit, B, k) };
}

function solveConversion(spec) {
  const m = conversionModel(spec);
  const { A, B, k, coef } = m;
  const { unit } = spec.target;
  const t = tracer();
  const steps = [];
  t.put(`given_${A}`, 'given', m.given.value, m.given.unit, A, `${A} given`);
  if (A !== B) for (const f of [A, B]) t.put(`coef_${f}`, 'coefficient', coef[f], 'mol', f, `coefficient of ${f}`);
  if (isParticle(m.given.unit) || isParticle(unit)) t.put('avogadro', 'ratio', k.avogadro, 'particles/mol', null, 'particles in one mole');
  if (m.given.unit === 'g') massEntry(A, k, t, steps);
  convertStep(m.given, k, t, steps);
  if (A !== B) {
    if (m.given.unit === 'mol') steps.push(`The balanced equation is ${chem.equationText(m.eq)}.`);
    else steps.unshift(`The balanced equation is ${chem.equationText(m.eq)}.`);
    t.put(`ratio_${B}_per_${A}`, 'ratio', R.div(coef[B], coef[A]), null, null, `mol ${B} per mol ${A}`);
    t.put(`ratio_${A}_per_${B}`, 'ratio', R.div(coef[A], coef[B]), null, null, `mol ${A} per mol ${B}`);
    t.put(`moles_${B}`, 'intermediate', m.nB, 'mol', B, `moles of ${B}`, { from: A });
    steps.push(`${fmt(m.nA, 'mol', A)} × (${fmt(coef[B], 'mol', B)} / ${fmt(coef[A], 'mol', A)}) = ${fmt(m.nB, 'mol', B)}.`);
  }
  if (unit === 'g') {
    if (!(A === B && m.given.unit === 'g')) massEntry(B, k, t, steps);
    steps.push(`${fmt(m.nB, 'mol', B)} × ${fmt(k.mass(B), 'g/mol')} = ${fmt(m.answer, 'g', B)}.`);
  } else if (isParticle(unit)) {
    steps.push(`${fmt(m.nB, 'mol', B)} × ${fmt(k.avogadro, `${unit} per mole`)} = ${R.show(m.answer)} ${unit} of ${B}.`);
  }
  t.put('answer', 'answer', m.answer, unit, B, 'answer');
  const display = isParticle(unit) ? `${R.show(m.answer)} ${unit} of ${B}` : fmt(m.answer, unit, B);
  return { answer: answerOf(m.answer, unit, B, display), trace: t.trace, steps };
}

// ── a x + b = c x + d ──────────────────────────────────────────────────────

function term(k, v) {
  if (R.eq(k, R.ONE)) return v;
  if (R.eq(k, R.int(-1))) return `-${v}`;
  if (R.exactPlaces(k) < 0 && (k.n === 1n || k.n === -1n)) return `${k.n < 0n ? '-' : ''}${v}/${k.d}`;
  return R.exactPlaces(k) >= 0 ? `${R.show(k)}${v}` : `(${k.n}/${k.d})${v}`;
}
/** Exact text of a number in an equation: a decimal that ends, or a fraction. */
const num = (r) => (R.exactPlaces(r) >= 0 && R.exactPlaces(r) <= 4 ? R.show(r) : `${r.n}/${r.d}`);
const side = (k, c, v) => {
  if (R.isZero(k)) return num(c);
  if (R.isZero(c)) return term(k, v);
  return `${term(k, v)} ${c.n < 0n ? '-' : '+'} ${num(R.abs(c))}`;
};

function linearModel(spec) {
  const { a, b, c, d, variable } = parseSides(spec.equation);
  const k = R.sub(a, c);
  const rhs = R.sub(d, b);
  return { a, b, c, d, v: variable, k, rhs, x: R.div(rhs, k) };
}

function solveLinear(spec) {
  const m = linearModel(spec);
  const { v, x } = m;
  // Work toward a positive number of x: "3 = 3x - 9", not "-3x + 3 = -9".
  const swap = !R.isZero(m.c) && m.k.n < 0n;
  const [a, b, c, d] = swap ? [m.c, m.d, m.a, m.b] : [m.a, m.b, m.c, m.d];
  const k = R.sub(a, c);
  const rhs = R.sub(d, b);
  const line = (l, r) => (swap ? `${r} = ${l}` : `${l} = ${r}`);
  const t = tracer();
  const steps = [`Start with ${spec.equation.trim()}.`];
  for (const [id, r, where] of [['a', m.a, 'left'], ['c', m.c, 'right']]) if (!R.isZero(r)) t.put(id, 'coefficient', r, null, v, `number in front of ${v} on the ${where}`);
  for (const [id, r, where] of [['b', m.b, 'left'], ['d', m.d, 'right']]) if (!R.isZero(r)) t.put(id, 'given', r, null, null, `plain number on the ${where}`);
  const both = (r, what) => (r.n < 0n ? `Add ${what(R.neg(r))} to both sides` : `Subtract ${what(r)} from both sides`);
  if (!R.isZero(c)) {
    t.put('k', 'intermediate', k, null, v, `number in front of ${v} after the ${v} terms are together`);
    steps.push(`${both(c, (r) => term(r, v))}: ${line(side(k, b, v), num(d))}.`);
  }
  if (!R.isZero(b)) {
    t.put('rhs', 'intermediate', rhs, null, null, 'the other side after the plain numbers are together');
    steps.push(`${both(b, num)}: ${line(side(k, R.ZERO, v), num(rhs))}.`);
  }
  if (!R.eq(k, R.ONE)) {
    const flip = R.div(R.ONE, k);
    const byFlip = k.d !== 1n && flip.d === 1n;
    if (k.d !== 1n) t.put('flip', 'intermediate', flip, null, null, `1 divided by the number in front of ${v}`);
    steps.push(`${byFlip ? `Multiply both sides by ${num(flip)}` : `Divide both sides by ${num(k)}`}: ${line(v, num(x))}.`);
  }
  if (!R.isZero(m.a)) t.put('check_ax', 'intermediate', R.mul(m.a, x), null, null, `${term(m.a, v)} when the answer is put in`);
  if (!R.isZero(m.c)) t.put('check_cx', 'intermediate', R.mul(m.c, x), null, null, `${term(m.c, v)} when the answer is put in`);
  t.put('check', 'intermediate', R.add(R.mul(m.a, x), m.b), null, null, 'each side when the answer is put in');
  t.put('answer', 'answer', x, null, v, v);
  steps.push(`So ${v} = ${num(x)}.`);
  return { answer: answerOf(x, null, v, `${v} = ${num(x)}`), trace: t.trace, steps };
}

// ── Percent ────────────────────────────────────────────────────────────────

const HUNDRED = R.int(100);

/** Labelled values for one percent problem. `unit` is '$' or null. */
function percentModel(spec) {
  const pick = (label) => { const g = spec.givens.find((x) => x.substance === label); return g ? g.value : null; };
  const { method } = spec;
  const unit = spec.givens.find((g) => g.unit !== '%').unit;
  const m = { method, unit, rate: pick('rate') };
  const dec = m.rate && R.div(m.rate, HUNDRED);
  if (method === 'of') Object.assign(m, { whole: pick('whole'), part: R.mul(dec, pick('whole')) });
  else if (method === 'reverse_of') Object.assign(m, { part: pick('part'), whole: R.div(pick('part'), dec) });
  else if (method === 'change') {
    const [original, final] = [pick('original'), pick('final')];
    const change = R.abs(R.sub(final, original));
    Object.assign(m, { original, final, change, up: R.cmp(final, original) > 0, rate: R.mul(R.div(change, original), HUNDRED) });
  } else {
    m.up = method.endsWith('markup');
    m.rest = m.up ? R.add(HUNDRED, m.rate) : R.sub(HUNDRED, m.rate);
    if (method.startsWith('reverse_')) { m.final = pick('final'); m.original = R.div(R.mul(m.final, HUNDRED), m.rest); } else { m.original = pick('original'); m.final = R.div(R.mul(m.original, m.rest), HUNDRED); }
    m.change = R.abs(R.sub(m.final, m.original));
  }
  m.rateDec = R.div(m.rate, HUNDRED);
  if (m.rest) m.restDec = R.div(m.rest, HUNDRED);
  return m;
}

const PERCENT_ANSWER = { of: 'part', reverse_of: 'whole', change: 'rate', reverse_discount: 'original', reverse_markup: 'original' };
const percentTarget = (spec) => PERCENT_ANSWER[spec.method] || spec.target.quantity; // discount/markup: 'final' | 'change'

function solvePercent(spec) {
  const m = percentModel(spec);
  const { unit: u, method } = m;
  const t = tracer();
  const f = (v) => fmt(v, u);
  const label = percentTarget(spec);
  const given = new Set(spec.givens.map((g) => g.substance));
  const role = (x) => (given.has(x) ? 'given' : 'intermediate');
  const put = (id, v, unit, what) => v && t.put(id, role(id), v, unit, id, what);
  const money = u === '$';
  const what = { original: money ? 'original price' : 'starting value', final: money ? 'new price' : 'new value', change: m.up ? 'increase' : money && method !== 'change' ? 'discount' : 'decrease' };
  put('rate', m.rate, '%', method === 'change' ? `percent ${what.change}` : 'percent');
  t.put('rateDec', 'intermediate', m.rateDec, null, 'rateDec', 'percent as a decimal');
  t.put('hundred', 'intermediate', HUNDRED, '%', 'hundred', 'the whole');
  for (const x of ['whole', 'part', 'original', 'final', 'change']) put(x, m[x], u, what[x] || (x === 'whole' ? 'the whole' : 'the part'));
  if (m.rest) {
    put('rest', m.rest, '%', `new value as a percent of the ${what.original}`);
    t.put('restDec', 'intermediate', m.restDec, null, 'restDec', 'that percent as a decimal');
  }
  const dec = R.show(m.rateDec);
  const steps = [];
  if (method === 'of') steps.push(`${fmt(m.rate, '%')} as a decimal is ${dec}.`, `${dec} × ${f(m.whole)} = ${f(m.part)}.`);
  else if (method === 'reverse_of') steps.push(`${fmt(m.rate, '%')} as a decimal is ${dec}.`, `${f(m.part)} ÷ ${dec} = ${f(m.whole)}, so the whole is ${f(m.whole)}.`);
  else if (method === 'change') {
    const [hi, lo] = m.up ? [m.final, m.original] : [m.original, m.final];
    steps.push(`The ${what.change} is ${f(hi)} - ${f(lo)} = ${f(m.change)}.`);
    steps.push(`Divide by the ${what.original}: ${f(m.change)} ÷ ${f(m.original)} = ${R.show(m.rateDec)}.`);
    steps.push(`${R.show(m.rateDec)} × 100 = ${fmt(m.rate, '%')}, so the percent ${what.change} is ${fmt(m.rate, '%')}.`);
  } else {
    const sign = m.up ? '+' : '-';
    const rest = `100% ${sign} ${fmt(m.rate, '%')} = ${fmt(m.rest, '%')}`;
    if (method.startsWith('reverse_')) {
      steps.push(`The ${what.final} is ${rest} of the ${what.original}.`);
      steps.push(`${f(m.final)} ÷ ${R.show(m.restDec)} = ${f(m.original)}, so the ${what.original} is ${f(m.original)}.`);
    } else {
      steps.push(`The ${what.change} is ${dec} × ${f(m.original)} = ${f(m.change)}.`);
      if (label === 'final') steps.push(`${f(m.original)} ${sign} ${f(m.change)} = ${f(m.final)}, so the ${what.final} is ${f(m.final)}.`);
    }
  }
  const [v, unit] = [m[label], label === 'rate' ? '%' : u];
  t.put('answer', 'answer', v, unit, label, 'answer');
  return { answer: answerOf(v, unit, null, fmt(v, unit)), trace: t.trace, steps };
}

const SOLVERS = { limiting_reactant: solveLimiting, mole_conversion: solveConversion, linear_equation: solveLinear, percent: solvePercent };

function solve(raw) {
  const spec = readSpec(raw);
  if (!spec) throw new Error('not a readable problem spec');
  return SOLVERS[spec.kind](spec);
}

module.exports = { solve, fmt, isParticle, amounts, constants, limitingModel, conversionModel, linearModel, percentModel, percentTarget };
