'use strict';

/**
 * R2 fixes, pass 2 (spec section 4, item 3): a card's question worked out in
 * code, without the model's own arithmetic, so that a wrong key is caught
 * even when the arithmetic beside it agrees with it. Used by
 * lib/coach/cardValidators.js. Pure.
 *
 *   workOut(question, answer) → null (code can't tell) or { judge }
 *     judge(label, unit)  → true: the option states the right answer,
 *                           false: it states another one, null: can't read it.
 *     `unit` is the card's answer_unit, for an option that is a bare number.
 *     Covered: amounts and the limiting reactant of a balanced reaction (in
 *     the question or the answer), one percent of one price, equations of
 *     degree one with brackets and pairs of them, an expression at a given x, a
 *     slope, y = mx + b, one-step formulas of physics and chemistry (F = ma,
 *     I = V/R, c = n/V, …), resistors in series or parallel, how many times
 *     more acidic or energetic, the atoms in one molecule, the electrons of a
 *     neutral atom, the chromosomes after mitosis or meiosis, the shares of a
 *     one-gene cross, and the tokens of a text whose words the question splits.
 *   countsTokens(question)   it asks how many tokens a text has, and gives no
 *     count of tokens to work from ("1 token is about 4 characters")
 *   wrongUnits(expression, question, label, unit)   the arithmetic gives
 *     another kind of quantity than the option: 6 kg / 3 m/s² is not newtons
 *   falseMistake(text, { label, question, sources })  a sentence about a wrong
 *     option that is false: a ratio the equation doesn't have, or arithmetic
 *     that doesn't give the option ("that is ½ × 2 × 6" under "12 J"), or
 *     "that is the original pH" for a value stated nowhere (`why`: the card's
 *     reason, which may state it)
 *   falseLimit(text, { question, sources })   names the wrong reactant as the
 *     one that runs out or as the one left over; any one when the amounts match
 *     exactly
 *   strayReactant(label, { question, sources })   an amount with a remark that
 *     names a reactant, other than a true one code can read ("limited by N₂")
 *   limitClaims(text)   the reactants a text calls the limiting one
 *   limitKnown(question, sources)   code knows which one it is
 *
 * Every solver gives up on a question with a number it doesn't use: a wrong
 * reading costs the student a good question.
 */

const { evaluateExpression, toNumber, plainMath, digitsForWords, quantities } = require('./mathClaims');
const { reactionIn, formulaOf, formulasIn, falseRatio, linearAnswer, numbersIn, singleQuantity, leadQuantity, FORMULA_THING: THING } = require('./cardNumbers');
const { molarMass, atomsOf } = require('../practice/audit/chemistry');
const R = require('../practice/audit/rational');

const same = (shown, half, value) => Math.abs(shown - value) <= 1e-9 * Math.max(1, Math.abs(value)) || (Math.abs(shown - value) <= half * (1 + 1e-9) && Math.abs(shown - value) <= 0.02 * Math.abs(value));
/** The sentence that asks: the last one with a question mark, else the last. */
const lastSentence = (q) => { const all = q.split(/(?<=[.?!;])\s+(?=[A-Z])/).filter((s) => s.trim()); return all.filter((s) => s.includes('?')).pop() || all.pop() || q; };

// --- numbers with units -----------------------------------------------------
// [kg, m, s, A, mol] and the size in those units.
const UNITS = [
  [String.raw`kg\s?(?:\*\s?)?m/s(?!\^)|N\s?\*?\s?s`, [1, 1, -1, 0, 0], 1],
  [String.raw`m/s\^2|m/s/s|m/\(s\^2\)|met(?:er|re)s? per second (?:squared|per second)`, [0, 1, -2, 0, 0], 1],
  [String.raw`km/h(?:r|our)?|kph|kilomet(?:er|re)s? per hour`, [0, 1, -1, 0, 0], 1 / 3.6], [String.raw`mi/h|mph|miles? per hour|miles? an hour`, [0, 1, -1, 0, 0], 0.44704],
  [String.raw`km/s`, [0, 1, -1, 0, 0], 1000], [String.raw`cm/s`, [0, 1, -1, 0, 0], 0.01], [String.raw`m/s|met(?:er|re)s? per second`, [0, 1, -1, 0, 0], 1],
  [String.raw`g/mol|grams? per mole`, [1, 0, 0, 0, -1], 1e-3], [String.raw`g/cm\^3|g/mL|grams? per (?:cubic centimet(?:er|re)|millilit(?:er|re))`, [1, -3, 0, 0, 0], 1000], [String.raw`kg/m\^3`, [1, -3, 0, 0, 0], 1], [String.raw`g/L`, [1, -3, 0, 0, 0], 1],
  [String.raw`mol/L|mol/dm\^3|M|moles? per lit(?:er|re)`, [0, -3, 0, 0, 1], 1000],
  [String.raw`cm\^3|mL|ml|millilit(?:er|re)s?`, [0, 3, 0, 0, 0], 1e-6], [String.raw`m\^3`, [0, 3, 0, 0, 0], 1], [String.raw`L|lit(?:er|re)s?`, [0, 3, 0, 0, 0], 1e-3],
  [String.raw`kg|kilograms?`, [1, 0, 0, 0, 0], 1], [String.raw`mg|milligrams?`, [1, 0, 0, 0, 0], 1e-6], [String.raw`g|grams?`, [1, 0, 0, 0, 0], 1e-3],
  [String.raw`km|kilomet(?:er|re)s?`, [0, 1, 0, 0, 0], 1000], [String.raw`cm|centimet(?:er|re)s?`, [0, 1, 0, 0, 0], 0.01], [String.raw`mm|millimet(?:er|re)s?`, [0, 1, 0, 0, 0], 1e-3], [String.raw`mi|miles?`, [0, 1, 0, 0, 0], 1609.344], [String.raw`m|met(?:er|re)s?`, [0, 1, 0, 0, 0], 1],
  [String.raw`h|hrs?|hours?`, [0, 0, 1, 0, 0], 3600], [String.raw`min|minutes?`, [0, 0, 1, 0, 0], 60], [String.raw`ms|milliseconds?`, [0, 0, 1, 0, 0], 1e-3], [String.raw`s|sec|seconds?`, [0, 0, 1, 0, 0], 1],
  [String.raw`kN|kilonewtons?`, [1, 1, -2, 0, 0], 1000], [String.raw`N|newtons?`, [1, 1, -2, 0, 0], 1],
  [String.raw`kJ|kilojoules?`, [1, 2, -2, 0, 0], 1000], [String.raw`J|joules?`, [1, 2, -2, 0, 0], 1], [String.raw`kW|kilowatts?`, [1, 2, -3, 0, 0], 1000], [String.raw`W|watts?`, [1, 2, -3, 0, 0], 1],
  [String.raw`V|volts?`, [1, 2, -3, -1, 0], 1], [String.raw`mA|milliamps?`, [0, 0, 0, 1, 0], 1e-3], [String.raw`A|amps?|amperes?`, [0, 0, 0, 1, 0], 1], [String.raw`Ω|ohms?`, [1, 2, -3, -2, 0], 1],
  [String.raw`mol|moles?`, [0, 0, 0, 0, 1], 1],
];
const UNIT_RES = UNITS.map(([src, dim, size]) => [new RegExp(`^\\s*-?(?:${src})(?![A-Za-z0-9Ω^/]|\\s?[*·]\\s?[a-zA-Z])`), dim, size]);
const NUMBER = String.raw`\d{1,3}(?:,\d{3})+(?!\d)|\d+(?:\.\d+)?|\.\d+`;
const key = (dim) => dim.join(' ');
const halfOf = (n) => 0.5 * 10 ** -((n.split('.')[1] || '').length);

/** Every number in a text → { n, value (in base units), half, dim, src, rest }; dim is null without a readable unit. */
function measures(text) {
  const t = plainMath(text).replace(/(?<=\d)\s+to\s+(?=(?:\d+(?:\.\d+)?)\s*([A-Za-zΩ/^\d]+))/g, ' to ')
    .replace(/(\d+(?:\.\d+)?) to (\d+(?:\.\d+)?)\s*((?:km|m|cm)\/(?:s|h)|mph)(?![\w^/])/g, '$1 $3 to $2 $3'); // "from 0 to 20 m/s"
  const out = [];
  for (const m of t.matchAll(new RegExp(String.raw`(?<![A-Za-z0-9)^.])-?(?:${NUMBER})`, 'g'))) {
    const after = t.slice(m.index + m[0].length);
    const n = Number(m[0].replace(/,/g, ''));
    const half = halfOf(m[0]);
    const hit = UNIT_RES.map(([re, dim, size]) => ({ u: re.exec(after), dim, size })).find((x) => x.u);
    if (hit) out.push({ n, value: n * hit.size, half: half * hit.size, dim: key(hit.dim), src: m[0], rest: after.slice(hit.u[0].length), at: m.index });
    else out.push({ n, value: n, half, dim: null, src: m[0], rest: after, at: m.index });
  }
  return out;
}

/** An option that is one measure ("18 N", "about 3.0 mol of water", "36" with its unit beside it), or null. */
function measureOf(label, unit) {
  const t = plainMath(label).split(/[,;]\s|\s\(|\s(?:because|since|set by|with)\s/)[0].trim().replace(/^(?:[a-zA-Z]\s*=\s*|about |approximately |roughly |only |exactly )+/i, '').replace(/[.!]$/, '');
  const found = measures(t);
  if (found.length !== 1 || found[0].at !== 0) return null;
  const [m] = found;
  if (m.dim) return /^(?:\s+(?:of|to|in|from|net|upward|downward|forward|left)\b.*|\s+[A-Z][\w()]*(?:[\s,;].*)?|\s*[,;(].*)?$/.test(m.rest) ? m : null;
  if (m.rest.trim() || !unit) return m.rest.trim() ? null : m;
  const own = measures(`${m.src} ${plainMath(unit)}`);
  return own.length === 1 && own[0].dim && !own[0].rest.trim() ? own[0] : m;
}

/** Judges options against a value in base units. `loose`: tables differ in the second decimal. */
const judgeMeasure = (value, dim, loose = 0) => ({
  judge: (label, unit) => {
    const m = measureOf(label, unit);
    if (!m || m.dim !== dim) return null;
    if (same(m.value, m.half, value)) return true;
    if (value && m.value === -value) return null; // a sign is the question's to settle
    const off = Math.abs(m.value - value);
    if (off <= loose * Math.abs(value)) return true;
    return off <= 0.03 * Math.abs(value) ? null : false; // a coarse rounding is not called wrong
  },
});
/** Judges options that are one plain number, with `prefix` or `suffix` allowed ("$", "%"). */
const judgeNumber = (value, { money = false, percent = false } = {}) => ({
  judge: (label) => {
    const m = new RegExp(String.raw`^(?:about |only )?(?:[a-z]\s*=\s*)?(-?)(\$?)\s*(-?(?:${NUMBER}))(?:\s*/\s*(\d+))?\s*(%|percent|dollars?)?[.!]?$`, 'i').exec(plainMath(label).trim());
    if (!m || (m[4] && Number(m[4]) === 0)) return null;
    if ((/^[%p]/i.test(m[5] || '')) !== (percent && Boolean(m[5])) || ((m[2] || /^d/i.test(m[5] || '')) && !money)) return null;
    const n = (m[1] ? -1 : 1) * Number(m[3].replace(/,/g, '')) / (m[4] ? Number(m[4]) : 1);
    return same(n, m[4] ? 0 : halfOf(m[3]), value) ? true : Math.abs(n - value) <= 0.005 * Math.abs(value) ? null : false;
  },
});

// --- a balanced reaction -----------------------------------------------------
const MOL = '0 0 0 0 1';
const GRAMS = '1 0 0 0 0';
const USED_UP = /\b(?:runs? out|used up|limiting|limits|gone first|consumed (?:first|completely|entirely))\b/i;
const LEFT = /\b(?:left(?:[ -]?over)?|remain(?:s|ing)?|(?:in )?excess|unreacted|unused)\b/i;
const mass = (f) => R.toNumber(molarMass(f)) / 1000;

/** The amounts of every reactant the question gives, and what follows from them, or null. */
function reactionModel(question, sources) {
  const q = plainMath(question);
  const found = reactionIn(q, ...sources);
  if (!found) return null;
  const body = q.replace(found.src, ' ');
  // "Add 2 mol more H₂", "twice as much": not the amounts it ends up with.
  if (/\b(?:add(?:s|ed|ing)?|more|extra|additional|another|doubl\w+|tripl\w+|twice|half|halv\w+|instead of|each|every|per)\b/i.test(body)) return null;
  const have = new Map();
  for (const m of body.matchAll(new RegExp(String.raw`(\d+(?:\.\d+)?)\s*(mol|moles?|g|grams?)\s+(?:of\s+)?(?:the\s+)?${THING}`, 'g'))) {
    const f = formulaOf(m[3]);
    if (!f || !found.coef.has(f)) return null;
    if (have.has(f)) return null;
    have.set(f, { mol: /^m/.test(m[2]) ? Number(m[1]) : Number(m[1]) / 1000 / mass(f), grams: !/^m/.test(m[2]) });
  }
  const reactants = found.eq.left.map((x) => x.formula);
  if (reactants.length < 2 || have.size !== reactants.length || !reactants.every((f) => have.has(f))) return null;
  const share = (f) => have.get(f).mol / found.coef.get(f);
  const least = Math.min(...reactants.map(share));
  const first = reactants.filter((f) => share(f) <= least * (1 + 1e-9));
  return { body, reactants, products: found.eq.right.map((x) => x.formula), coef: found.coef, have, least, first, tie: first.length > 1, grams: reactants.some((f) => have.get(f).grams) };
}

function reaction(question, answer) {
  const m = reactionModel(question, [answer]);
  if (!m) return null;
  const ask = lastSentence(m.body);
  const amount = new RegExp(String.raw`\b[Hh]ow (?:much|many)\s+(?:(mol|moles?|g|grams?)\b\s*)?(?:of\s+)?(?:the\s+)?${THING}\b(.*)$`).exec(ask)
    || new RegExp(String.raw`\b(?:most|maximum(?: (?:amount|number))?(?: of (mol|moles?|grams?))?(?: of)?)\s+${THING}\b(.*)$`).exec(ask);
  if (amount) {
    const [, unit, thing, rest] = amount;
    const f = formulaOf(thing);
    if (!f || !m.coef.has(f)) return null;
    const used = m.least * m.coef.get(f);
    let mol = null;
    if (m.products.includes(f) && !LEFT.test(rest)) mol = used;
    else if (m.reactants.includes(f) && LEFT.test(rest) && !/\b(?:used|reacts?)\b/i.test(rest)) mol = m.have.get(f).mol - used;
    if (mol === null) return null;
    if (Math.abs(mol) < 1e-9) return { judge: (label) => (/^\s*(?:none|nothing|zero|0)\b/i.test(label) ? true : (measureOf(label, unit) || { value: 0 }).value > 0 ? false : null) };
    const inGrams = /^g/.test(unit || '');
    const loose = inGrams || m.grams ? 0.015 : 0;
    const [mols, grams] = [judgeMeasure(mol, MOL, loose), judgeMeasure(mol * mass(f), GRAMS, 0.015)];
    return { judge: (label, u) => {
      const v = mols.judge(label, u);
      return v === null ? grams.judge(label, u) : v;
    } };
  }
  if (!/\b(?:which|what)\b/i.test(ask) || /\bhow\b/i.test(ask) || /\b(?:not|n't|why)\b/i.test(ask)) return null;
  const [gone, left] = [ask.search(USED_UP), ask.search(LEFT)];
  if (gone === -1 && left === -1) return null;
  const wantsGone = gone !== -1 && (left === -1 || gone < left);
  const right = m.reactants.filter((f) => m.first.includes(f) === wantsGone);
  return { judge: (label) => {
    const named = [...new Set(formulasIn(label))].filter((f) => m.coef.has(f));
    if (/\b(?:both|neither|none|same time|together|equal\w*)\b/i.test(label)) return named.length < 2 || !/\d/.test(plainMath(label).replace(/\b[A-Z][A-Za-z\d()]*/g, ' ')) ? m.tie : null;
    if (named.length !== 1) return null;
    return m.tie ? false : right.includes(named[0]);
  } };
}

// --- one percent of one price -------------------------------------------------
const DOWN = /\b(?:off|discount\w*|mark(?:ed)? ?down|reduc\w*|decreas\w*|drop(?:s|ped)?|falls?|fell)\b/i;
const UP = /\b(?:tax|tip|gratuity|mark(?:ed)?[ -]?up|increas\w*|raised?|raises|rises?|rose|grows?|grew|goes up|went up)\b/i;
function percent(question) {
  const q = plainMath(question);
  if (/\b(?:interest|compound\w*|profit|commission|per year|each|every)\b/i.test(q) || digitsForWords(q) !== q) return null;
  const rates = [...q.matchAll(/(\d+(?:\.\d+)?)\s?(?:%|percent)/g)].map((m) => Number(m[1]) / 100);
  const bare = q.replace(/\d+(?:\.\d+)?\s?(?:%|percent)/g, ' ');
  const amounts = [...bare.matchAll(new RegExp(String.raw`(\$?)\s?(${NUMBER})`, 'g'))].map((m) => ({ money: m[1] === '$', n: Number(m[2].replace(/,/g, '')) }));
  const ask = lastSentence(q);
  const money = amounts.some((a) => a.money);
  if (!rates.length) {
    const change = /\bfrom \$?[\d.,]+\D{0,12} to \$?[\d.,]+/.test(q) && amounts.length === 2 && amounts[0].n;
    return change && /\b(?:percent(?:age)?|%)\s*(?:increase|decrease|change)\b|\b(?:by )?what percent\b/i.test(ask)
      ? judgeNumber((Math.abs(amounts[1].n - amounts[0].n) / amounts[0].n) * 100, { percent: true }) : null;
  }
  const [down, up] = [DOWN.test(q), UP.test(q)];
  if (amounts.length !== 1 || down === up || !money) return null;
  if (rates.length > 1 && !(rates.length === 2 && down && /\b(?:then|another|additional|extra)\b/i.test(q))) return null;
  const n = amounts[0].n;
  const rest = rates.reduce((x, r) => x * (down ? 1 - r : 1 + r), 1);
  if (/\b(?:original|full|regular|starting|list)(?: \w+)? (?:price|cost|amount)\b|\bbefore the (?:discount|sale|tax|tip|increase)\b/i.test(ask)) {
    return /\b(?:after|now|sells? for|sale price (?:is|of)|costs?)\b/i.test(q.replace(ask, '')) ? judgeNumber(n / rest, { money: true }) : null;
  }
  if (/\bafter\b[^.?]*\d\s?(?:%|percent)/i.test(q.replace(ask, '')) || /\b(?:already|was|original\w*|before)\b/i.test(q)) return null;
  const final = /\b(?:sale|final|new|discounted|reduced|total) (?:price|cost|bill|amount|value|total)\b|\btotal\b|\bpay\b|\bprice after\b|\b(?:does|will|would) \w+(?: \w+)? cost\b/i.test(ask);
  const change = /\b(?:save[sd]?|savings)\b|\b(?:how (?:much|big|large) is|what is) the (?:discount|tax|tip|increase|decrease)\b|\bamount (?:off|of the (?:discount|tax|tip|increase))\b/i.test(ask);
  if (final === change || /\bpercent\b|%.*\b(?:of|remain)/i.test(ask.replace(/\d\s?%/g, ''))) return null;
  return final ? judgeNumber(n * rest, { money: true }) : rates.length === 1 ? judgeNumber(n * rates[0], { money: true }) : null;
}

// --- a slope -------------------------------------------------------------------
function slope(question) {
  const q = plainMath(question);
  const points = [...q.matchAll(/\(\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*\)/g)].map((m) => [Number(m[1]), Number(m[2])]);
  if (points.length !== 2 || !/\bslope\b/i.test(lastSentence(q)) || /\b(?:perpendicular|parallel|step|first|formula|expression|setup|set up)\b/i.test(q)) return null;
  const [[a, b], [c, d]] = points;
  return a === c ? null : judgeNumber((d - b) / (c - a));
}

// --- one-step formulas -----------------------------------------------------------
const dim = (name) => key(UNITS.find(([src]) => src.split('|').includes(name))[1]);
const [KG, METER, SEC, SPEED, ACC, NEWTON, JOULE, VOLT, AMP, OHM, LITER, MOLAR, DENSITY, PER_MOL] = ['kg', 'm', 's', 'm/s', 'm/s\\^2', 'N', 'J', 'V', 'A', 'Ω', 'L', 'mol/L', 'kg/m\\^3', 'g/mol'].map(dim);
// [what is asked, the quantities given, the answer's kind, the rule, what else the question must say]
const FORMULAS = [
  [/\bforce\b/i, [KG, ACC], NEWTON, (m, a) => m * a], [/\bweigh(?:s|t)?\b/i, [KG, ACC], NEWTON, (m, a) => m * a, /\bg = /],
  [/\bacceleration\b/i, [NEWTON, KG], ACC, (f, m) => f / m], [/\bacceleration\b/i, [SPEED, SPEED, SEC], ACC, (v, w, t) => (w - v) / t],
  [/\bmass\b/i, [NEWTON, ACC], KG, (f, a) => f / a], [/\bmass\b/i, [DENSITY, LITER], KG, (d, v) => d * v],
  [/\b(?:average )?(?:speed|velocity)\b|\bhow fast\b/i, [METER, SEC], SPEED, (d, t) => d / t], [/\bhow far\b|\bdistance\b/i, [SPEED, SEC], METER, (v, t) => v * t], [/\bhow far\b|\bdistance\b/i, [SPEED, SEC, ACC], METER, (v, t, a) => v * t + 0.5 * a * t * t, /\bfrom rest\b/],
  [/\bhow long\b/i, [SPEED, METER, ACC], SEC, (v, d, a) => Math.sqrt((2 * d) / a), /\bfrom rest\b/],
  [/\bhow long\b|\bhow (?:much|many) (?:time|hours|minutes|seconds)\b/i, [METER, SPEED], SEC, (d, v) => d / v],
  [/\bkinetic energy\b/i, [KG, SPEED], JOULE, (m, v) => 0.5 * m * v * v], [/\bmomentum\b/i, [KG, SPEED], dim('N\\s?\\*?\\s?s'), (m, v) => m * v],
  [/\bpotential energy\b/i, [KG, ACC, METER], JOULE, (m, g, h) => m * g * h], [/\bwork\b/i, [NEWTON, METER], JOULE, (f, d) => f * d],
  [/\bcurrent\b/i, [VOLT, OHM], AMP, (v, r) => v / r], [/\bvoltage\b/i, [AMP, OHM], VOLT, (i, r) => i * r], [/\bresistance\b/i, [VOLT, AMP], OHM, (v, i) => v / i],
  [/\b(?:molarity|concentration)\b/i, [MOL, LITER], MOLAR, (n, v) => n / v], [/\bhow many moles\b|\bnumber of moles\b/i, [MOLAR, LITER], MOL, (c, v) => c * v],
  [/\bhow many moles\b|\bnumber of moles\b/i, [KG, PER_MOL], MOL, (m, w) => m / w], [/\bmass\b|\bhow many grams\b/i, [MOL, PER_MOL], KG, (n, w) => n * w],
  [/\bdensity\b/i, [KG, LITER], DENSITY, (m, v) => m / v],
];
// Another condition, a comparison, or something the rule leaves out.
const NOT_ONE_STEP = /\b(?:instead of|extra|additional|another|more|less|doubl\w+|tripl\w+|twice|half|halv\w+|then|times|second (?:resistor|object|car|box|ball)|series|parallel|together|combined|total|friction|drag|resistance (?:of|from) (?:the )?air|air resistance|push(?:es)? back|against|angle|degrees|uphill|incline\w*|ramp|average of|round trip|stops? for|begins? at|starts? at|starting|initial\w*|diluted?|adding|added|percent|ratio|compared?|error|mistake|wrong|step|normal|tension|friction\w*|gravit\w*|elevator|buoyan\w*|reaction)\b/i;
function formula(question) {
  const q = plainMath(question);
  const ask = lastSentence(q);
  if (NOT_ONE_STEP.test(q) || !/\b(?:what|how|find|calculate)\b/i.test(ask) || /\bhow (?:does|do|would|will|is)\b|\bwhich\b/i.test(ask)) return null;
  const given = measures(q);
  if (/\bfrom rest\b|\bat rest\b/i.test(q)) given.unshift({ value: 0, dim: SPEED });
  if (!given.length || given.some((g) => !g.dim)) return null;
  const asked = ask.replace(new RegExp(String.raw`(?:${NUMBER})\s*[A-Za-z/^\d]+`, 'g'), ' ');
  const hits = FORMULAS.filter(([re, dims, , , when]) => re.test(asked) && (!when || when.test(q)) && [...dims].sort().join('|') === given.map((g) => g.dim).sort().join('|'));
  if (hits.length !== 1) return null;
  const [[, dims, out, rule]] = hits;
  const left = [...given];
  const v = rule(...dims.map((d) => left.splice(left.findIndex((g) => g.dim === d), 1)[0].value));
  return Number.isFinite(v) ? judgeMeasure(v, out) : null;
}

/** Moles and grams of one substance, with our own molar mass. */
function molesOfOne(question) {
  const q = plainMath(question);
  if (NOT_ONE_STEP.test(q) || reactionIn(q)) return null;
  const m = new RegExp(String.raw`^\s*[Hh]ow many (moles?|grams?) (?:are )?(?:in|of (?:it )?(?:are|is)? ?in) (\d+(?:\.\d+)?) (mol|moles?|g|grams?) (?:of )?${THING}\s*(?:\([^)]*\))?\s*\?$`).exec(q);
  const f = m && formulaOf(m[4]);
  if (!f || m[1][0] === m[3][0]) return null;
  return m[1][0] === 'm' ? judgeMeasure(Number(m[2]) / 1000 / mass(f), MOL, 0.015) : judgeMeasure(Number(m[2]) * mass(f), GRAMS, 0.015);
}

function linear(question) {
  const v = linearAnswer(question);
  return v === null ? null : judgeNumber(v);
}

/** "What is the slope of the line y = 4x - 3?", "… the y-intercept …?" */
function line(question) {
  const q = plainMath(question);
  const m = /\by\s*=\s*(-?\s*(?:\d+(?:\.\d+)?)?|-?\s*\(?\d+\s*\/\s*\d+\)?)\s*\*?\s*x(?:\s*([-+])\s*(\d+(?:\.\d+)?))?(?=\s*(?:[?.,;]|$|\b[a-z]{2,}))/.exec(q);
  const ask = lastSentence(q);
  const [slopeAsked, interceptAsked] = [/\bslope\b/i.test(ask), /\by\s?-?\s?intercept\b/i.test(ask)];
  if (!m || slopeAsked === interceptAsked || /\d/.test(q.replace(m[0], ' ')) || !/\b(?:what|find|identify|give)\b/i.test(ask)
    || /\b(?:perpendicular|parallel|changes?|becomes?|steeper|shift\w*|moves?|moved|reflect\w*|not|student|says?|step|first|opposite|reciprocal|negative of|doubl\w+)\b/i.test(q)) return null;
  const k = m[1].replace(/[\s()]/g, '');
  const [n, d] = (k === '' || k === '-' ? `${k}1` : k).split('/').map(Number);
  if (d === 0) return null;
  return judgeNumber(slopeAsked ? n / (d || 1) : (m[2] === '-' ? -1 : 1) * Number(m[3] || 0));
}

/** "What is x² when x = 5?", "If x = 4, what is the value of 2x + 3?" */
function substitute(question) {
  const q = plainMath(question).trim();
  const given = [...q.matchAll(/(?<![A-Za-z\d)*/^+-]|[-+*/^]\s)\b([a-z])\s*=\s*(-?\d+(?:\.\d+)?)(?!\s*[*/^+(\d]|\.\d|\s*-\s*\d|[a-z])/g)];
  if (given.length !== 1 || (q.match(/=/g) || []).length !== 1) return null;
  const [src, v, n] = given[0];
  const [WHEN, WHAT] = [String.raw`(?:when|if|for|at|given(?: that)?)`, String.raw`(?:what is|what's|find|evaluate|calculate|work out)\s+(?:the value of\s+)?`];
  const m = new RegExp(String.raw`^${WHAT}(.+?),?\s+${WHEN}\s+#\s*[?.]?$`, 'i').exec(q.replace(src, '#')) || new RegExp(String.raw`^${WHEN}\s+#,\s*(?:then\s+)?${WHAT}(.+?)\s*[?.]?$`, 'i').exec(q.replace(src, '#'));
  if (!m || !new RegExp(String.raw`(?<![A-Za-z])${v}(?![A-Za-z])`).test(m[1])) return null;
  const put = m[1].replace(new RegExp(String.raw`(?<=[\d)])\s*(?=${v}(?![A-Za-z]))`, 'g'), '*').replace(/(?<=[\d)a-z])\s*(?=\()/g, '*')
    .replace(new RegExp(String.raw`(?<![A-Za-z])${v}(?![A-Za-z])`, 'g'), `(${n})`)
    .replace(/(\(-?[\d.]+\)|(?<![\d.])\d+(?:\.\d+)?)\s*\^\s*([2-4])(?!\d)/g, (_, b, p) => `(${Array(Number(p)).fill(b).join('*')})`);
  const r = evaluateExpression(put);
  return r ? judgeNumber(toNumber(r)) : null;
}

/** "Two 6 Ω resistors are in series. What is the total resistance?" */
function resistors(question) {
  const q = digitsForWords(plainMath(question));
  const [series, parallel] = [/\bin series\b/i.test(q), /\bin parallel\b/i.test(q)];
  const ask = lastSentence(q);
  if (series === parallel || !/\bresistors?\b/i.test(q) || !/\b(?:total|equivalent|combined|overall) resistance\b/i.test(ask) || /\b(?:added|adding|another|removed?|more|each|not|instead|third|battery|volts?|current)\b/i.test(q)) return null;
  const OHMS = String.raw`(\d+(?:\.\d+)?)\s*-?(?:[Ω\u2126]|ohms?\b)`;
  const alike = new RegExp(String.raw`\b([2-9])\s+(?:identical\s+|equal\s+)?${OHMS}\s*resistors\b`, 'i').exec(q);
  const all = alike ? Array(Number(alike[1])).fill(Number(alike[2])) : [...q.matchAll(new RegExp(OHMS, 'gi'))].map((m) => Number(m[1]));
  // "Two resistors, 4 Ω and 12 Ω"
  const counted = !alike && new RegExp(String.raw`\b${all.length}\s+resistors\b`, 'i').test(q);
  const used = alike ? 2 : all.length + (counted ? 1 : 0);
  if (all.length < 2 || all.includes(0) || (q.match(/\d+(?:\.\d+)?/g) || []).length !== used) return null;
  return judgeMeasure(series ? all.reduce((a, b) => a + b, 0) : 1 / all.reduce((a, b) => a + 1 / b, 0), OHM);
}

/** Judges options that are one plain number of times ("4 times larger", "100"). */
const judgeTimes = (value) => ({ judge: (label) => { const m = singleQuantity(label); return m && !m.unit && (!m.rest || m.rest === 'times') ? same(m.value, m.half, value) : null; } });
/** "The pH drops from 5 to 3. How many times more acidic is it?", "Speed doubles. How many times larger is the kinetic energy?" */
function howManyTimes(question) {
  const q = plainMath(question);
  const ask = lastSentence(q);
  if (!/\bhow many times\b/i.test(ask) || /\bnot\b/i.test(q)) return null;
  const ph = /\bpH\b[^?]*?(\d+(?:\.\d+)?)\s*(?:to|and)\s*(?:pH\s*)?(\d+(?:\.\d+)?)/.exec(q);
  if (ph && (q.match(/\d+(?:\.\d+)?/g) || []).length === 2) {
    const [from, to] = [Number(ph[1]), Number(ph[2])];
    const falls = /\b(?:drops?|falls?|goes down|lowered|decreases?|changes?|goes)\b/i.test(q) && to < from;
    return falls && /\bmore acidic\b|\bas acidic\b|\b(?:higher|greater|larger)\b[^?]*(?:\bH\b|\bhydrogen ion)/i.test(ask) ? judgeTimes(10 ** (from - to)) : null;
  }
  const k = /\b(?:speed|velocity)\s+(?:is\s+)?(doubles?d?|triples?d?)\b/i.exec(q) || /\b(doubles|triples)\s+(?:its|the)\s+(?:speed|velocity)\b/i.exec(q);
  return k && /\bkinetic energy\b/i.test(ask) && !/\d|\b(?:mass|weigh\w*|half|halv\w+|momentum|heavier|lighter)\b/i.test(q) ? judgeTimes(/^d/i.test(k[1]) ? 4 : 9) : null;
}

// --- counts --------------------------------------------------------------------------
/** Judges options that start with a whole number ("5 tokens, two for each long word"). */
const judgeCount = (value) => ({
  judge: (label) => {
    const m = /^\s*(?:about |only |exactly )?(\d+)(?![\d.,]*\d|\s*[%/*^=]|\s*(?:percent|to|or)\b)/i.exec(digitsForWords(plainMath(label)));
    return m ? Number(m[1]) === value : null;
  },
});

/** "A cell with 8 chromosomes divides by mitosis. How many … does each daughter cell have?" */
function chromosomes(question) {
  const q = digitsForWords(plainMath(question));
  const [mitosis, meiosis] = [/\bmitosis\b/i.test(q), /\bmeiosis\b/i.test(q)];
  const given = [...q.matchAll(/\b(\d+) chromosomes\b/g)];
  if (mitosis === meiosis || given.length !== 1 || (q.match(/\d+/g) || []).length !== 1 + (/\b1 (?:cell|division|round)\b/.test(q) ? 1 : 0)) return null;
  if (!/\bhow many chromosomes\b/i.test(q) || !/\b(?:each|every)\b[^?]*\bcells?\b/i.test(q.slice(q.search(/\bhow many\b/i)))) return null;
  // Another start than the parent cell, or another thing to count.
  if (/\b(?:haploid|pairs?|chromatids?|sets?|fertili\w*|zygote|nondisjunction|error|fails?|original\w*|did|during|\w+phase|replicat\w*|duplicat\w*)\b/i.test(q) || !/\b(?:cell|parent)\b[^.?]*\b\d+ chromosomes\b/i.test(q)) return null;
  const ask = q.slice(q.search(/\bhow many\b/i));
  // From a sex cell back to a body cell, the number goes up.
  if (/\b(?:body|somatic|parent)\b/i.test(ask) || (meiosis && /\b(?:gametes?|sperm|eggs?|sex|pollen|made|produced)\b/i.test(q.slice(0, q.search(/\d+ chromosomes/))))) return null;
  const n = Number(given[0][1]);
  return mitosis ? judgeCount(n) : n % 2 ? null : judgeCount(n / 2);
}

/** "How many hydrogen atoms are in one CH₄ molecule?", or all of its atoms. */
function atomsInOne(question) {
  const q = plainMath(question);
  const ask = /\bhow many\s+(?:(total)\s+)?(?:([A-Za-z]+)\s+)?atoms\b(?:\s+of\s+([A-Za-z]+))?(.*)$/i.exec(q);
  if (!ask) return null;
  const one = new RegExp(String.raw`\b(?:in|does|make up|has|have|contains?)\s+(?:one|a|an|each|every|a single|1)\s+(?:(?:molecule|formula unit)\s+of\s+${THING}|${THING}\s+(?:molecule|formula unit))`).exec(ask[4]);
  const f = one && formulaOf(one[1] || one[2]);
  const atoms = f && atomsOf(f);
  // Another count in the question, or one part of the molecule.
  if (!atoms || /\d/.test(q.replace(one[0], ' ').replace(/\b[A-Z][A-Za-z\d()]*/g, ' ')) || /\b(?:bond\w*|attached|central|not|other|balanced?|more|fewer)\b/i.test(q)) return null;
  const name = ask[3] || (/^(?:the|total|different|of)$/i.test(ask[2] || '') ? '' : ask[2]);
  if (/^different$/i.test(ask[2] || '')) return null;
  if (!name) return judgeCount(Object.values(atoms).reduce((a, b) => a + b, 0));
  const element = Object.keys(atomsOf(formulaOf(name) || '') || {});
  return element.length === 1 && atoms[element[0]] ? judgeCount(atoms[element[0]]) : null;
}

/** "How many electrons does a neutral atom with 17 protons have?" */
function neutralAtom(question) {
  const q = plainMath(question);
  const ask = /\bhow many (electrons|protons)\b/i.exec(q);
  const given = ask && new RegExp(String.raw`\b(\d+) ${/^e/i.test(ask[1]) ? 'protons' : 'electrons'}\b`, 'i').exec(q);
  if (!given || (q.match(/\d+/g) || []).length !== 1 || !/\bneutral\b/i.test(q) || /\b(?:ions?|gains?|loses?|lost|gained|shells?|outer\w*|levels?|orbitals?|valence|bond\w*|pairs?|unpaired|more|fewer|not|than|must|need\w*)\b/i.test(q)) return null;
  return judgeCount(Number(given[1]));
}

/** Judges options that are a share of a whole: "25%", "1/4", "0.25", "1 in 4", "None". `asPercent`: a bare 25 is 25%. */
const judgeShare = (value, asPercent) => ({
  judge: (label) => {
    const t = digitsForWords(plainMath(label)).trim();
    if (/^(?:none|zero)\b(?: of (?:them|the offspring))?[.!]?$/i.test(t)) return value === 0;
    if (/^all\b(?: of (?:them|the offspring))?[.!]?$/i.test(t)) return value === 1;
    const of = /^(?:about\s+)?(\d+)\s+(?:in|out of|of)\s+(?:every\s+)?(\d+)\b/i.exec(t);
    if (of) return Number(of[2]) ? same(Number(of[1]) / Number(of[2]), 0, value) : null;
    const q = leadQuantity(label);
    if (!q || (q.unit && q.info.dim !== 'percent^1') || (!q.unit && q.rest)) return null;
    const percentage = Boolean(q.unit) || (asPercent && q.value > 1);
    if (!percentage && q.value > 1) return null; // a count, or a ratio
    return same(percentage ? q.value / 100 : q.value, 0, value);
  },
});
/** One gene, complete dominance: "In a cross of Aa and aa, what percent of offspring are expected to be aa?" */
function oneGeneCross(question) {
  const q = plainMath(question).replace(/['"]/g, '');
  const ask = /\bwhat\s+(percent(?:age)?|fraction|proportion)\b(.*)$/i.exec(q) || /\bwhat(?:'s| is)\s+the\s+(?:expected\s+)?(percent(?:age)?|fraction|proportion|probability|chance)\b(.*)$/i.exec(q);
  if (!ask || /\d/.test(q) || /\b(?:linked|incomplete\w*|codominan\w*|co-dominan\w*|among|given|not|or|neither|both traits|carriers?|sons?|daughters?|male|female|boys?|girls?|grandchild\w*|second|next|two|three|gametes?|alleles?|sperm|eggs?|lethal|linkage)\b/i.test(q.replace(/\btwo\s+(?=[A-Za-z]{2}\s+(?:parents|plants|pea|people|animals)\b)/i, ''))) return null;
  // "a", "as", "is" are words; a genotype is one letter twice.
  const isType = (w) => /^[A-Za-z]{2}$/.test(w) && w[0].toLowerCase() === w[1].toLowerCase() && !/^[xy]/i.test(w);
  const words = [...q.matchAll(/[A-Za-z]+|\*/g)].map((m) => ({ w: m[0], at: m.index })).filter((x) => isType(x.w));
  const twice = /\b(?:two|both)\s+(?:parents\s+(?:are|have(?: the)?(?: genotype)?)\s+)?([A-Za-z]{2})\b/i.exec(q);
  let parents;
  let rest;
  if (twice && isType(twice[1])) { parents = [twice[1], twice[1]]; rest = words.filter((x) => x.at !== twice.index + twice[0].length - 2); } else {
    if (words.length < 2 || !/^\s*(?:\*|x|and|with|by)\s*(?:(?:an?|another|one)\s+)?$/i.test(q.slice(words[0].at + 2, words[1].at).replace(/\b(?:parent|plant|individual)\b/i, ' '))) return null;
    parents = [words[0].w, words[1].w];
    rest = words.slice(2);
  }
  const letters = new Set([...parents, ...rest.map((x) => x.w)].map((w) => w[0].toLowerCase()));
  if (letters.size !== 1 || rest.length > 1) return null;
  const doses = (g) => [...g].filter((c) => c === c.toUpperCase()).length;
  // Every pair of one allele from each parent, by its number of dominant alleles.
  const young = [...parents[0]].flatMap((a) => [...parents[1]].map((b) => doses(a + b)));
  const about = rest.length ? ` ${ask[2].replace(rest[0].w, ' ')} ` : ` ${ask[2]} `;
  const [dominant, recessive, homo, hetero] = [/\bdominant\b/i, /\brecessive\b/i, /\bhomozygous\b/i, /\bheterozygous\b/i].map((re) => re.test(about));
  let fits;
  if (rest.length) {
    if (rest[0].at < ask.index || dominant || recessive || homo || hetero) return null;
    fits = (n) => n === doses(rest[0].w);
  } else if (hetero && !dominant && !recessive && !homo) fits = (n) => n === 1;
  else if (homo && !hetero && !(dominant && recessive)) fits = (n) => (dominant ? n === 2 : recessive ? n === 0 : n !== 1);
  else if (!homo && !hetero && dominant !== recessive && /\b(?:trait|phenotype|show\w*|look\w*|display\w*|express\w*)\b/i.test(about)) fits = (n) => (dominant ? n > 0 : n === 0);
  else return null;
  return judgeShare(young.filter(fits).length / 4, /^percent/i.test(ask[1]));
}

const QUOTED = String.raw`(?<![A-Za-z0-9])(?:'([^'"]+)'|"([^'"]+)")(?![A-Za-z0-9])`;
const quotedIn = (t) => [...t.matchAll(new RegExp(QUOTED, 'g'))].map((m) => ({ at: m.index, end: m.index + m[0].length, text: (m[1] || m[2]).trim().toLowerCase() }));
const HOW_MANY_TOKENS = /\bhow many (?:\w+ )?tokens\b/i;
const plainQuotes = (t) => String(t).replace(/[‘’]/g, "'").replace(/[“”]/g, '"');
// "1 token is about 4 characters", "uses 300 tokens", "2 tokens per word"
const GIVES_TOKENS = /(?:\d[\d,.]*|\bone)\s+(?:\w+\s+)?tokens?\b|\b(?:a|each|every|per)\s+token\b[^?.]*\d|\d[^?.]*\b(?:per|each|every|a)\s+token\b/i;
const countsTokens = (question) => HOW_MANY_TOKENS.test(question)
  && (quotedIn(plainQuotes(question)).length > 0 || !GIVES_TOKENS.test(digitsForWords(plainMath(question)).replace(HOW_MANY_TOKENS, ' ')));
/** "It splits 'playfully' into 'play' and 'fully'. How many tokens is 'playfully fully'?" */
function tokenCount(question) {
  if (!HOW_MANY_TOKENS.test(question)) return null;
  const t = plainQuotes(question);
  const found = quotedIn(t);
  const splits = new Map();
  const used = new Set();
  found.forEach((word, i) => {
    if (used.has(i) || !/^\s+(?:\w+\s+){0,3}?(?:into|as)\s+(?:the tokens\s+)?$/.test(t.slice(word.end, (found[i + 1] || {}).at))) return;
    let [joined, n] = ['', 0];
    for (let k = i + 1; k < found.length && joined !== word.text && word.text.startsWith(joined); k += 1) {
      if (k > i + 1 && !/^\s*(?:,|and|,\s*and|\+|\/|\|)\s*$/.test(t.slice(found[k - 1].end, found[k].at))) break;
      joined += found[k].text;
      n += 1;
      used.add(k);
      splits.set(found[k].text, splits.get(found[k].text) || 1);
    }
    if (joined === word.text) { used.add(i); splits.set(word.text, n); }
  });
  const asked = found.filter((_, i) => !used.has(i));
  if (!splits.size || asked.length !== 1) return null;
  const counts = asked[0].text.split(/\s+/).map((w) => splits.get(w));
  return counts.includes(undefined) ? null : judgeCount(counts.reduce((a, b) => a + b, 0));
}

function workOut(question, answer = '') {
  for (const solver of [linear, reaction, percent, slope, line, substitute, molesOfOne, formula, resistors, howManyTimes, atomsInOne, neutralAtom, chromosomes, oneGeneCross, tokenCount]) {
    const r = solver(question, answer);
    if (r) return r;
  }
  return null;
}

// --- the kind of quantity the arithmetic gives -------------------------------------
/** Only for one product or quotient of two of the question's own measures of different kinds. */
function wrongUnits(expression, question, label, unit) {
  const target = measureOf(label, unit);
  const m = /^\s*(\d+(?:\.\d+)?)\s*([*/])\s*(\d+(?:\.\d+)?)\s*$/.exec(expression || '');
  if (!m || !target || !target.dim) return false;
  const given = measures(question);
  const kind = (n) => { const hits = [...new Set(given.filter((g) => g.src.replace(/,/g, '') === n).map((g) => g.dim))]; return hits.length === 1 && hits[0] ? hits[0].split(' ').map(Number) : null; };
  const [a, b] = [kind(m[1]), kind(m[3])];
  return Boolean(a && b) && key(a) !== key(b) && key(a.map((x, k) => x + (m[2] === '/' ? -b[k] : b[k]))) !== target.dim;
}

// --- sentences about an option -------------------------------------------------------
const ASSUMED = /\b(?:assum\w*|treat\w*|think\w*|suppos\w*|imagin\w*|if|would|as if|as though|makes?|not|n't|never|whichever|which|instead|rather|neither|nor|none of|no longer)\b/i;
const LIMITS = [
  new RegExp(String.raw`${THING}\s+(?:(?:is|gets|becomes)\s+)?(?:(?:now|still|then)\s+)?(?:(?:the\s+)?limiting|limits|the\s+limit)\b`),
  new RegExp(String.raw`${THING}\s+(?:is\s+(?:(?:the\s+)?(?:short|scarce)\b(?!er)|in\s+short\s+supply|the\s+bottleneck)|decides\b|caps\b|sets\s+(?:the|how)\b)`),
  new RegExp(String.raw`\b(?:[Ll]imited|[Cc]apped|[Hh]eld\s+back|[Rr]estricted)\s+by\s+(?:the\s+)?(?:amount\s+of\s+)?${THING}`),
  new RegExp(String.raw`\b[Ll]imiting\s+(?:reactant|reagent|one)\s*(?:is|:)\s*(?:the\s+)?${THING}`),
];
const RUNS_OUT = [
  new RegExp(String.raw`${THING}\s+(?:(?:is|gets)\s+)?(?:runs? out|used up)\b`),
  new RegExp(String.raw`\b(?:[Nn]o|[Nn]one\s+of\s+the)\s+${THING}\s+(?:(?:is|are|will\s+be)\s+)?(?:left|remains?|remaining)\b`),
];
// One goes before the other, which it can't when the amounts match exactly.
const FIRST = [new RegExp(String.raw`${THING}\s+(?:(?:is|gets)\s+)?(?:runs?\s+out|used\s+up|gone|consumed|goes|finishes)\s+(?:first|before|sooner)\b`)];
const NOT_NONE = String.raw`(?<!\b(?:[Nn]o|[Zz]ero|0|[Ww]ithout|of\s+the)\s+(?:(?:mol|moles?|g|grams?)\s+(?:of\s+)?)?(?:the\s+)?)(?<![A-Za-z0-9])`;
const IN_EXCESS = [
  new RegExp(String.raw`${NOT_NONE}${THING}\s+(?:(?:is|are|was|stays?|sits?|will\s+be)\s+)?(?:(?:the|also|still|then|now)\s+)?(?:in\s+excess|the\s+excess|(?:in\s+)?surplus|left(?:[ -]?over)?(?!\s+(?:side|hand|of|to)\b)|remains\b|unreacted|unused|to\s+spare)`),
  new RegExp(String.raw`${NOT_NONE}\b(?:[Ee]xcess|[Ll]eftover|[Ll]eft-over|[Ss]urplus|[Uu]nreacted|[Uu]nused)\s+${THING}`),
];
/** The substances a text names that way, clause by clause; none from a clause that only supposes it. */
const namedBy = (text, patterns) => plainMath(text).split(/[.,;:]\s+|\s+(?:so|but|because|since|and|while)\s+/)
  .filter((clause) => !ASSUMED.test(clause))
  .flatMap((clause) => patterns.map((re) => re.exec(clause)).filter(Boolean).map((m) => formulaOf(m[1])).filter(Boolean));
const limitClaims = (text) => namedBy(text, LIMITS);
const limitKnown = (question, sources) => Boolean(reactionModel(question, sources));
function falseLimit(text, { question = '', sources = [] }) {
  const m = reactionModel(question, sources);
  if (!m) return false;
  // Amounts that match exactly: both run out, and neither one is the limit.
  if (m.tie) return namedBy(text, [...LIMITS, ...FIRST, ...IN_EXCESS]).some((f) => m.first.includes(f));
  return namedBy(text, [...LIMITS, ...RUNS_OUT, ...FIRST]).some((f) => m.reactants.includes(f) && !m.first.includes(f))
    || namedBy(text, IN_EXCESS).some((f) => m.first.includes(f));
}
/** "4 mol NH₃, because of the H₂": no code can tell what such a remark claims, and an option is the amount alone. */
function strayReactant(label, { question = '', sources = [] }) {
  const m = reactionModel(question, sources);
  if (!m) return false;
  const remark = plainMath(label).replace(new RegExp(String.raw`^\s*(?:about\s+|only\s+)?[\d.,]+\s*(?:(?:mol|moles?|g|grams?)\b\s*)?(?:of\s+)?(?:the\s+)?(?:${THING})?`), ' ')
    .trim();
  const drop = (t, patterns, right) => patterns.reduce((s, re) => s.replace(re, (all, x) => (right(formulaOf(x)) ? ' ' : all)), t);
  const known = m.tie || ASSUMED.test(remark) ? remark
    : drop(drop(remark, [...LIMITS, ...RUNS_OUT, ...FIRST], (f) => m.first.includes(f)), IN_EXCESS, (f) => m.reactants.includes(f) && !m.first.includes(f));
  return formulasIn(known).some((f) => m.reactants.includes(f));
}

const HALVES = { '½': '0.5', '¼': '0.25', '¾': '0.75' };
const WORD_OP = { minus: '-', times: '*', plus: '+', 'divided by': '/' };
/** The arithmetic behind an option, as the sentence tells it: "½ × 2 × 6" → 6; null when there is none. */
function arithmeticIn(text) {
  const t = plainMath(text).replace(/[½¼¾]/g, (c) => HALVES[c]).replace(/\s(minus|times|plus|divided by)\s(?=[\d.$(])/g, (_, w) => ` ${WORD_OP[w]} `).replace(/\$/g, '')
    .replace(/(\d+(?:\.\d+)?)\s*\^\s*([23])(?!\d)/g, (_, b, p) => `(${Array(Number(p)).fill(b).join('*')})`);
  const units = String.raw`(?:\s?(?:mol|g|kg|N|m/s(?:\^2)?|m|s|J|V|A|Ω)(?![A-Za-z0-9^]))?`;
  const found = [...t.matchAll(new RegExp(String.raw`(?:\(?\d+(?:\.\d+)?${units}\)?)(?:\s*[-+*/]\s*\(?\d+(?:\.\d+)?(?:\s*[-+*/]\s*\d+(?:\.\d+)?)*${units}\)?)+`, 'g'))];
  if (found.length !== 1) return null;
  const v = evaluateExpression(found[0][0].replace(/[A-Za-zΩ]+(?:\/s(?:\^2)?)?/g, '').trim());
  return v ? toNumber(v) : null;
}
const numberOf = (label) => { const q = quantities(label); return q.length === 1 ? q[0] : null; };

function falseMistake(text, { label = '', question = '', sources = [], why = '' } = {}) {
  if (falseRatio(text, [question, ...sources]) || falseLimit(text, { question, sources })) return true;
  const own = numberOf(label);
  if (!own) return false;
  // "That is the original pH" under a value the chat never gave.
  if (/^(?:that|this|it)(?:'s|’s| is) (?:just |only |still )?the (?:original|starting|initial|given|old)\b/i.test(text.trim())
    && ![question, ...sources, why].some((t) => numbersIn(t).some((n) => same(own.value, own.half, n)))) return true;
  // "That is ½ × 2 × 6" has to be the option's own number.
  const says = /^(?:not quite[.:]\s*)?(?:(?:that|this|it)(?:'s|’s| is| comes from| would be)|you get (?:that|this|it) from|comes from)\b/i;
  if (!says.test(text.trim()) || /\b(?:not|only if|the answer (?:for|if|to))\b/i.test(text.split(/[,;]/)[0])) return false;
  const lead = text.split(/[,;]\s|\.\s|\bwhich\b|\bbut\b/i)[0];
  const v = arithmeticIn(lead);
  if (v !== null) return !(same(own.value, own.half, v) || same(own.value, own.half, v * 100) || same(own.value, own.half, Math.abs(v)));
  // "That is the resistance minus the net force": some two of the numbers have to give it.
  const op = /\b(minus|times|plus|divided by)\b/i.exec(lead);
  if (!op || /\d/.test(plainMath(lead))) return false;
  const goal = measureOf(label) || { value: own.value, half: own.half };
  const pool = [question, ...sources].flatMap((t) => measures(t)).slice(0, 24).map((m) => ({ v: m.value, dim: m.dim }));
  // One of the two may have been worked out on the way (a net force).
  const sum = (a, b) => (a && b ? key(a.split(' ').map((x, k) => Number(x) + Number(b.split(' ')[k]))) : null);
  const products = pool.flatMap((a) => pool.map((b) => ({ v: a.v * b.v, dim: sum(a.dim, b.dim) })));
  const adds = /minus|plus/i.test(op[1]);
  const work = { minus: (a, b) => Math.abs(a - b), times: (a, b) => a * b, plus: (a, b) => a + b, 'divided by': (a, b) => (b ? a / b : NaN) }[op[1].toLowerCase()];
  const fits = (a, b) => (!adds || a.dim === b.dim) && (same(goal.value, goal.half, work(a.v, b.v)) || same(goal.value, goal.half, work(b.v, a.v)));
  return !pool.some((a) => [...pool, ...products].some((b) => fits(a, b)));
}

module.exports = Object.freeze({ workOut, countsTokens, wrongUnits, falseMistake, falseLimit, limitClaims, limitKnown, strayReactant, measureOf });
