'use strict';

/**
 * Spec R2 Pass 2: numbers and units for practice grading (spec §7 "Grading",
 * docs/spec-r2/DESIGN.md §6). Deterministic code: nothing here evaluates an
 * expression, and nothing a model wrote is ever run. A student's typed answer
 * is READ as one number with an optional unit; anything that looks like an
 * expression ("2+3", "sqrt(4)", "6/0") is not graded ('unclear'), never
 * guessed.
 *
 *   parse(text)          → { ok: true, value, unit } | { ok: false, reason }
 *                          reasons: 'empty' | 'expression' | 'unparseable' |
 *                          'ambiguous' (two numbers, or a hedge: "4 or 5")
 *   findNumbers(text)    → [numbers] every number written in a text (for
 *                          "does the explanation state the keyed value")
 *   unitInfo(unit)       → { key, dim, factor, offset, ambiguous, rest } the
 *                          unit's dimension signature and scale (g/kg/mg, L/mL,
 *                          m/cm/km, s/min/h, compounds such as g/mol, kJ/mol,
 *                          N/kg), or a literal key for a unit it can't read
 *   compare(resp, key)   → { correct, reason } with reason one of
 *                          'wrong_unit' | 'sign' | 'power_of_ten' | 'close' | 'off'
 *                          (a factual comparison, never a claimed misconception),
 *                          or { correct: false, unclear: true, reason } with reason
 *                          'unit_unclear' | 'formula_unclear' | 'percent_form':
 *                          not graded, never a miss
 *   normalizeTolerance(value, tol) → { abs, rel } within the caps below
 *
 * Accepted number forms: 6, -6, −6, +6, 6.0, .5, 1,000 (thousands groups),
 * 3/4, 1 1/2, 1.2e-3, 1.2E3, 1.2×10^-3, 1.2 x 10^3, 1.2*10^(−3), 1.2×10⁻³,
 * optional "x =" in front, "≈"/"~"/"about" in front. Then an optional unit
 * of letters, digits, °, %, /, ^, ·, superscripts and subscripts.
 */

const { normalizeMath } = require('../homeworkGuard');

const MAX_TEXT = 40;
const REL_CAP = 0.05;
const DEFAULT_REL = 0.01;

const SUPERSCRIPTS = { '⁰': '0', '¹': '1', '²': '2', '³': '3', '⁴': '4', '⁵': '5', '⁶': '6', '⁷': '7', '⁸': '8', '⁹': '9', '⁻': '-', '⁺': '+' };
const SUBSCRIPTS = { '₀': '0', '₁': '1', '₂': '2', '₃': '3', '₄': '4', '₅': '5', '₆': '6', '₇': '7', '₈': '8', '₉': '9' };

function plainScripts(text) {
  return String(text)
    // a run of superscripts is an exponent: "10⁻³" → "10^-3"
    .replace(/[⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺]+/g, (run) => `^${[...run].map((c) => SUPERSCRIPTS[c]).join('')}`)
    .replace(/[₀-₉]/g, (c) => SUBSCRIPTS[c]);
}

function prepare(text) {
  return plainScripts(normalizeMath(text))
    .replace(/[   ]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

// A number at the start: sign, digits (with thousands groups) and decimals.
const NUM = String.raw`[+-]?\s?(?:\d{1,3}(?:,\d{3})+(?!\d)|\d+)(?:\.\d+)?|[+-]?\s?\.\d+`;
const LEAD_RE = new RegExp(String.raw`^(?:(?:about|approximately|approx\.?|roughly|around)\s+|[≈~]\s*)?(?:[a-z]\s*=\s*)?`, 'i');
const MIXED_RE = /^([+-]?)\s?(\d+)\s+(\d+)\s?\/\s?(\d+)(?![\d.])/;
const FRACTION_RE = /^([+-]?)\s?(\d+(?:\.\d+)?)\s?\/\s?(\d+(?:\.\d+)?)(?![\d.])/;
const NUMBER_RE = new RegExp(`^(?:${NUM})`);
const E_RE = /^e([+-]?\d{1,3})(?![\d.])/i;
const TEN_POW_RE = /^\s?[*x]\s?10\s?\^\s?\(?\s?([+-]?\d{1,3})\s?\)?(?![\d.])/i;
const POW_ONLY_RE = /^10\s?\^\s?\(?\s?([+-]?\d{1,3})\s?\)?(?![\d.])/;
const HEDGE_RE = /\b(?:or|and|not|maybe|perhaps|probably|possibly|either|between|than|idk|guess|think|unsure)\b/i;
const UNIT_RE = /^[a-zA-Zµμ°%][a-zA-Z0-9µμ°%/^·*.() ]{0,23}$/;

const toNumber = (s) => Number(String(s).replace(/\s/g, '').replace(/,/g, ''));

/** "$60", "-$4.50" and "60 $" with the unit as a word. "$60/hour" and "$5 million" stay as they are. */
const dollars = (s) => s
  .replace(/^([+-]?)\s?\$\s?([+-]?(?:\d[\d,]*(?:\.\d+)?|\.\d+))$/, '$1$2 dollars')
  .replace(/^([+-]?(?:\d[\d,]*(?:\.\d+)?|\.\d+))\s?\$$/, '$1 dollars');

/** Reads one number + optional unit from the student's text. */
function parse(text) {
  if (typeof text !== 'string') return { ok: false, reason: 'empty' };
  let s = dollars(prepare(text.slice(0, MAX_TEXT * 2)));
  if (!s) return { ok: false, reason: 'empty' };
  s = s.replace(LEAD_RE, '');
  let value;
  let m = POW_ONLY_RE.exec(s);
  if (m) {
    // "10^5" alone
    value = 10 ** Number(m[1]);
    s = s.slice(m[0].length);
  } else if ((m = MIXED_RE.exec(s))) {
    const den = Number(m[4]);
    if (den === 0) return { ok: false, reason: 'expression' };
    value = (Number(m[2]) + Number(m[3]) / den) * (m[1] === '-' ? -1 : 1);
    s = s.slice(m[0].length);
  } else if ((m = FRACTION_RE.exec(s))) {
    const den = Number(m[3]);
    if (den === 0) return { ok: false, reason: 'expression' };
    value = (Number(m[2]) / den) * (m[1] === '-' ? -1 : 1);
    s = s.slice(m[0].length);
  } else if ((m = NUMBER_RE.exec(s))) {
    value = toNumber(m[0]);
    s = s.slice(m[0].length);
    const e = E_RE.exec(s) || TEN_POW_RE.exec(s);
    if (e) {
      value *= 10 ** Number(e[1]);
      s = s.slice(e[0].length);
    }
  } else {
    return { ok: false, reason: 'unparseable' };
  }
  if (!Number.isFinite(value)) return { ok: false, reason: 'unparseable' };
  const unit = s.trim().replace(/[.!]+$/, '').trim();
  if (!unit) return { ok: true, value, unit: '' };
  // Anything after the number that starts like arithmetic is an expression.
  if (/^[+\-*/^=(]|^x\s?\d/i.test(unit) || /[=+]/.test(unit) || /\d\s*[+\-*/]\s*\d/.test(unit)) return { ok: false, reason: 'expression' };
  // A second number ("4 or 5", "6 mol or 7 mol", "-6 sin(3x^2)") or a hedge
  // ("6 maybe", "6 not 7") is more than one answer: never graded. A digit
  // inside a unit or formula ("m/s^2", "cm3", "H2O") is part of it.
  if (/(?:^|[^A-Za-z0-9^.+\-])[+-]?\.?\d/.test(unit) || HEDGE_RE.test(unit)) return { ok: false, reason: 'ambiguous' };
  if (!UNIT_RE.test(unit)) return { ok: false, reason: 'unparseable' };
  return { ok: true, value, unit };
}

// Every number in a text (explanations): plain, decimal, thousands, e-notation,
// ×10^n and a/b fractions. A leading '-' counts as a sign only when it isn't a
// hyphen inside a word ("x-6" keeps 6 positive and also offers -6).
const FIND_RE = /(\d+(?:\.\d+)?)\s?\/\s?(\d+(?:\.\d+)?)(?![\d.])|(-?)((?:\d{1,3}(?:,\d{3})+(?!\d)|\d+)(?:\.\d+)?|\.\d+)(?:(e[+-]?\d{1,3})|\s?[*x]\s?10\s?\^\s?\(?([+-]?\d{1,3})\)?)?/gi;

function findNumbers(text) {
  const s = prepare(String(text || ''));
  const out = [];
  let m;
  FIND_RE.lastIndex = 0;
  while ((m = FIND_RE.exec(s))) {
    if (m[1] !== undefined) {
      const den = Number(m[2]);
      if (den !== 0) out.push(Number(m[1]) / den);
      // a fraction's numerator and denominator are numbers too
      out.push(Number(m[1]), den);
      continue;
    }
    let v = toNumber(m[4]);
    if (m[5]) v *= 10 ** Number(m[5].slice(1));
    else if (m[6]) v *= 10 ** Number(m[6]);
    if (!Number.isFinite(v)) continue;
    out.push(m[3] === '-' ? -v : v);
    if (m[3] === '-') out.push(v);
  }
  return out;
}

// --- units -------------------------------------------------------------------
//
// Every known unit has a dimension SIGNATURE over base quantities (mass in g,
// length in m, time in s, amount in mol) and a factor to that base, so a
// compound the table never listed ("g/mol", "kJ/mol", "meters/second",
// "N/kg" = m/s²) is read by composition. What the table can't read is a
// LITERAL: it matches only the same literal, and is never called a different
// unit (spec §7: don't penalise a student for what grading can't validate).

// alias → { key, sig, factor, offset?, ambiguous? }
const UNITS = new Map();
function def(canonical, sig, factor, aliases, { exactCase = false, offset = 0, ambiguous = false } = {}) {
  // An exact-case canonical ("M", molar) is not registered lowercased, where
  // it would shadow another unit ("m", metres); unitInfo() matches it as is.
  const info = { key: canonical, sig, factor, offset, ambiguous };
  for (const a of exactCase ? aliases : [canonical, ...aliases]) UNITS.set(a.toLowerCase(), info);
}
const AMOUNT = { amount: 1 };
const MASS = { mass: 1 };
const LENGTH = { length: 1 };
const TIME = { time: 1 };
const VOLUME = { length: 3 };
const ENERGY = { mass: 1, length: 2, time: -2 }; // g·m²/s² (1 J = 1000 of them)
const FORCE = { mass: 1, length: 1, time: -2 };
const PRESSURE = { mass: 1, length: -1, time: -2 };
def('mol', AMOUNT, 1, ['mole', 'moles', 'mols']);
def('mmol', AMOUNT, 1e-3, ['millimole', 'millimoles']);
def('kmol', AMOUNT, 1e3, []);
def('g', MASS, 1, ['gram', 'grams', 'gm', 'gms']);
def('kg', MASS, 1e3, ['kilogram', 'kilograms', 'kgs']);
def('mg', MASS, 1e-3, ['milligram', 'milligrams']);
def('µg', MASS, 1e-6, ['ug', 'μg', 'microgram', 'micrograms']);
def('L', VOLUME, 1e-3, ['l', 'liter', 'liters', 'litre', 'litres', 'dm^3', 'dm3']);
def('mL', VOLUME, 1e-6, ['ml', 'milliliter', 'milliliters', 'millilitre', 'millilitres', 'cm^3', 'cm3', 'cc']);
def('m', LENGTH, 1, ['meter', 'meters', 'metre', 'metres']);
def('km', LENGTH, 1e3, ['kilometer', 'kilometers', 'kilometre', 'kilometres']);
def('cm', LENGTH, 1e-2, ['centimeter', 'centimeters', 'centimetre', 'centimetres']);
def('mm', LENGTH, 1e-3, ['millimeter', 'millimeters', 'millimetre', 'millimetres']);
def('nm', LENGTH, 1e-9, ['nanometer', 'nanometers']);
def('s', TIME, 1, ['sec', 'secs', 'second', 'seconds']);
def('ms', TIME, 1e-3, ['millisecond', 'milliseconds']);
def('min', TIME, 60, ['mins', 'minute', 'minutes']);
def('h', TIME, 3600, ['hr', 'hrs', 'hour', 'hours']);
def('J', ENERGY, 1e3, ['joule', 'joules']);
def('kJ', ENERGY, 1e6, ['kilojoule', 'kilojoules']);
def('N', FORCE, 1e3, ['newton', 'newtons']);
def('Pa', PRESSURE, 1e3, ['pascal', 'pascals']);
def('kPa', PRESSURE, 1e6, ['kilopascal', 'kilopascals']);
def('atm', PRESSURE, 101325e3, ['atmosphere', 'atmospheres']);
def('mmHg', PRESSURE, 133.322e3, ['torr']);
// Temperatures convert with an offset (to kelvin): 100 °C ≡ 373.15 K.
def('K', { temperature: 1 }, 1, ['kelvin', 'kelvins']);
def('°C', { temperature: 1 }, 1, ['c', 'degc', 'deg c', 'degrees c', 'degrees celsius', 'celsius', 'oc'], { offset: 273.15 });
def('°F', { temperature: 1 }, 5 / 9, ['f', 'degf', 'deg f', 'degrees f', 'degrees fahrenheit', 'fahrenheit'], { offset: 459.67 * 5 / 9 });
// "degrees" alone could be an angle or a temperature: never a wrong unit.
def('°', { angle: 1 }, 1, ['deg', 'degree', 'degrees'], { ambiguous: true });
def('%', { percent: 1 }, 1, ['percent', 'pct']);
def('M', { amount: 1, length: -3 }, 1e3, ['mol/l', 'mol/dm^3', 'mol/dm3', 'molar'], { exactCase: true });
// Prefixed molar units are case-significant: "mM" is millimolar, never "mm"
// (millimetres). lookup() reads these exact spellings before lowercasing.
const EXACT_CASE = new Map([
  ['M', UNITS.get('molar')],
  ['mM', { key: 'mM', sig: { amount: 1, length: -3 }, factor: 1, offset: 0, ambiguous: false }],
  ['µM', { key: 'µM', sig: { amount: 1, length: -3 }, factor: 1e-3, offset: 0, ambiguous: false }],
  ['uM', { key: 'µM', sig: { amount: 1, length: -3 }, factor: 1e-3, offset: 0, ambiguous: false }],
  ['nM', { key: 'nM', sig: { amount: 1, length: -3 }, factor: 1e-6, offset: 0, ambiguous: false }],
]);
def('m/s', { length: 1, time: -1 }, 1, ['m s^-1', 'meters per second', 'metres per second']);
def('km/h', { length: 1, time: -1 }, 1 / 3.6, ['kph', 'kmh', 'km/hr', 'kilometers per hour']);
def('m/s^2', { length: 1, time: -2 }, 1, ['m/s2', 'm s^-2', 'meters per second squared']);

/** A signature as a stable string: "length^1·time^-2". */
const sigKey = (sig) => Object.keys(sig).filter((k) => sig[k] !== 0).sort().map((k) => `${k}^${sig[k]}`).join('·');

const normUnit = (u) => plainScripts(String(u || ''))
  .replace(/[·*]/g, ' ')
  .replace(/μ/g, 'µ')
  .replace(/\s+/g, ' ')
  .trim()
  .replace(/[.]+$/, '');

function lookup(name) {
  if (EXACT_CASE.has(name)) return EXACT_CASE.get(name);
  return UNITS.get(name.toLowerCase()) || null;
}

// One factor of a compound: a known unit with an optional power ("s^2",
// "s2", "cm3", "s^-1").
const TERM_RE = /^([a-zA-Zµ°%]+)(?:\^\(?([+-]?\d)\)?|(\d))?$/;

/** A compound of known units ("g/mol", "kJ/mol", "N/kg", "m s^-2"), or null. */
function compound(u) {
  const s = u.replace(/\s+per\s+/gi, '/').replace(/\s+squared\b/gi, '^2').replace(/\s+cubed\b/gi, '^3');
  // An explicit quotient or power is a compound. Without one, only a product
  // of whole known units ("N m", "N·s", "kg m") is: "mol H2" is an amount of
  // H₂ (never mol·h²) and "mol N" an amount of nitrogen, so a head that
  // counts a substance (an amount) never starts a product.
  if (!/[/^]/.test(s)) return product(s);
  const parts = s.split('/');
  if (parts.length > 2) return null;
  const sig = {};
  let factor = 1;
  for (const [i, part] of parts.entries()) {
    const words = part.trim().split(/\s+/).filter(Boolean);
    if (!words.length) return null;
    for (const w of words) {
      const m = TERM_RE.exec(w);
      const info = m ? lookup(m[1]) : null;
      if (!info || info.offset || info.ambiguous || info.sig.percent) return null;
      const power = Number(m[2] || m[3] || 1) * (i === 1 ? -1 : 1);
      for (const [k, v] of Object.entries(info.sig)) sig[k] = (sig[k] || 0) + v * power;
      factor *= info.factor ** power;
    }
  }
  return { key: sigKey(sig) ? s : '', sig, factor, offset: 0, ambiguous: false };
}

/** "N m", "N s", "kg m": a product of two or more whole known units, or null. */
function product(s) {
  const words = s.trim().split(/\s+/).filter(Boolean);
  if (words.length < 2) return null;
  const infos = words.map((w) => lookup(w));
  if (infos.some((info) => !info || info.offset || info.ambiguous || info.sig.percent)) return null;
  if (infos[0].sig.amount) return null;
  const sig = {};
  let factor = 1;
  for (const info of infos) {
    for (const [k, v] of Object.entries(info.sig)) sig[k] = (sig[k] || 0) + v;
    factor *= info.factor;
  }
  return { key: s, sig, factor, offset: 0, ambiguous: false };
}

const withDim = (info, rest = '') => ({
  key: info.key, dim: sigKey(info.sig) || 'none', factor: info.factor, offset: info.offset || 0,
  ambiguous: Boolean(info.ambiguous), rest,
});

/**
 * A unit's dimension and scale; an unknown unit is a literal (singularised,
 * lowercase). → { key, dim, factor, offset, ambiguous, rest }
 * `dim` is the signature string ("mass^1", "amount^1·length^-3"), 'none'
 * for no unit and 'literal' for one this code can't read.
 */
function unitInfo(unit) {
  const u = normUnit(unit);
  if (!u) return { key: '', dim: 'none', factor: 1, offset: 0, ambiguous: false, rest: '' };
  const whole = lookup(u);
  if (whole) return withDim(whole);
  const c = compound(u);
  if (c) return withDim(c);
  // A known unit, then what it counts: "mol H2O", "g of NaCl", "mL water".
  const sp = /^(\S+)\s+(?:of\s+)?(.+)$/.exec(u);
  const head = sp ? lookup(sp[1]) || compound(sp[1]) : null;
  if (head) return withDim(head, sp[2].replace(/\s+/g, ''));
  return { key: u.toLowerCase().replace(/(?<=[a-z]{3})s$/, ''), dim: 'literal', factor: 1, offset: 0, ambiguous: false, rest: '' };
}

const FORMULA_RE = /^(?:[A-Z][a-z]?\d*)+$/;
// A few substances by name, so "6 mol of water" reads as mol H₂O.
const NAMED = Object.freeze({
  water: 'H2O', hydrogen: 'H2', oxygen: 'O2', nitrogen: 'N2', chlorine: 'Cl2', carbondioxide: 'CO2',
  ammonia: 'NH3', methane: 'CH4', glucose: 'C6H12O6', salt: 'NaCl', sodiumchloride: 'NaCl',
});
// 0/O and 1/l/I look alike: "H20" for H₂O is a typo, not another substance.
const confusable = (a, b) => {
  const canon = (s) => s.toUpperCase().replace(/0/g, 'O').replace(/[1I]/g, 'L');
  const bare = (s) => s.toUpperCase().replace(/\d/g, '');
  return canon(a) === canon(b) || bare(a) === bare(b);
};

/**
 * What the response counts against the key's ("mol H2O" vs "mol O2"):
 * 'same' | 'different' (a different chemical formula) | 'unclear'.
 */
function sameSubstance(rRest, kRest) {
  if (!rRest || !kRest) return 'same';
  if (rRest === kRest || rRest.toLowerCase() === kRest.toLowerCase()) return 'same';
  const named = NAMED[rRest.toLowerCase().replace(/^of/, '')];
  if (named) return named === kRest ? 'same' : 'unclear';
  if (FORMULA_RE.test(rRest) && FORMULA_RE.test(kRest)) return confusable(rRest, kRest) ? 'unclear' : 'different';
  return 'unclear';
}

/**
 * Converts the response's value into the key's unit, or says why it can't.
 * A bare number is read in the key's unit (the app shows that unit beside
 * the answer field).
 * → { ok: true, value } | { ok: false, reason: 'wrong_unit' }   (a miss)
 *   | { ok: false, unclear: 'unit_unclear' | 'formula_unclear' } (not graded)
 *
 * Only a unit this code positively reads in a DIFFERENT known dimension, or
 * a different chemical formula, is a miss. Anything it can't compare is
 * unclear: never counted, never wrong.
 */
function inKeyUnit(resp, keyUnit) {
  if (!resp.unit) return { ok: true, value: resp.value };
  const r = unitInfo(resp.unit);
  const k = unitInfo(keyUnit);
  if (!k.key) {
    // A unitless key: "25%" is 0.25; any other word after the number is
    // not something this code can read as the same quantity.
    if (r.dim === sigKey({ percent: 1 })) return { ok: true, value: resp.value / 100 };
    return { ok: false, unclear: 'unit_unclear' };
  }
  if (r.dim === 'literal' || k.dim === 'literal') {
    return r.dim === 'literal' && k.dim === 'literal' && r.key === k.key
      ? { ok: true, value: resp.value }
      : { ok: false, unclear: 'unit_unclear' };
  }
  if (r.dim !== k.dim) return r.ambiguous || k.ambiguous ? { ok: false, unclear: 'unit_unclear' } : { ok: false, reason: 'wrong_unit' };
  const substance = sameSubstance(r.rest, k.rest);
  if (substance === 'different') return { ok: false, reason: 'wrong_unit' };
  if (substance === 'unclear') return { ok: false, unclear: FORMULA_RE.test(k.rest) ? 'formula_unclear' : 'unit_unclear' };
  const value = (resp.value * r.factor + r.offset - k.offset) / k.factor;
  // Two temperature scales with different zeros: the key may be a change in
  // temperature (10 K is a 10 °C change), which converts without the offset.
  // compare() never counts that reading as a miss.
  if (r.offset !== k.offset) return { ok: true, value, delta: (resp.value * r.factor) / k.factor };
  return { ok: true, value };
}

function normalizeTolerance(value, tol = {}) {
  const v = Math.abs(Number(value));
  const t = tol && typeof tol === 'object' ? tol : {};
  let rel = Number.isFinite(t.rel) && t.rel >= 0 ? Math.min(t.rel, REL_CAP) : null;
  let abs = Number.isFinite(t.abs) && t.abs >= 0 ? t.abs : null;
  if (abs !== null) abs = Math.min(abs, v > 0 ? v * REL_CAP : 1);
  // No tolerance from the author: a whole-number key (a year, a count, exact
  // arithmetic) is exact; any other value keeps the rounding allowance.
  if (rel === null && abs === null) rel = v > 0 && !Number.isInteger(v) ? DEFAULT_REL : 0;
  return { abs: abs || 0, rel: rel || 0 };
}

function within(a, b, tol) {
  const allowed = Math.max(tol.abs, tol.rel * Math.abs(b), 1e-9 * Math.max(1, Math.abs(b)));
  return Math.abs(a - b) <= allowed;
}

/**
 * Grades one parsed response against a numeric key {value, unit, tolerance}.
 * → { correct: true } | { correct: false, reason }
 *   | { correct: false, unclear: true, reason } — not graded (a unit or form
 *     this code can't compare); decided before the value is looked at, so
 *     it never tells the student anything about the key
 */
function compare(resp, key) {
  const tol = normalizeTolerance(key.value, key.tolerance);
  const conv = inKeyUnit(resp, key.unit || '');
  if (!conv.ok) return conv.unclear ? { correct: false, unclear: true, reason: conv.unclear } : { correct: false, reason: 'wrong_unit' };
  // A percent key and a bare fraction ("0.25" for 25 %): which one they
  // meant is ambiguous. Decided by the form alone, never by the value.
  if (!resp.unit && unitInfo(key.unit || '').dim === sigKey({ percent: 1 })
    && Math.abs(key.value) > 1 && resp.value !== 0 && Math.abs(resp.value) < 1) {
    return { correct: false, unclear: true, reason: 'percent_form' };
  }
  const v = conv.value;
  if (within(v, key.value, tol)) return { correct: true };
  if (conv.delta !== undefined && within(conv.delta, key.value, tol)) return { correct: false, unclear: true, reason: 'unit_unclear' };
  if (key.value !== 0 && within(-v, key.value, tol)) return { correct: false, reason: 'sign' };
  if (key.value !== 0 && v !== 0) {
    const ratio = Math.log10(Math.abs(v / key.value));
    const k = Math.round(ratio);
    if (k !== 0 && Math.abs(k) <= 6 && Math.abs(ratio - k) < 0.005 && Math.sign(v) === Math.sign(key.value)) return { correct: false, reason: 'power_of_ten' };
  }
  if (within(v, key.value, { abs: 0, rel: Math.max(0.05, tol.rel * 5) })) return { correct: false, reason: 'close' };
  return { correct: false, reason: 'off' };
}

/** A number in `text` within the key's tolerance (the explanation states the answer). */
function mentionsValue(text, key) {
  const tol = normalizeTolerance(key.value, key.tolerance);
  return findNumbers(text).some((n) => within(n, key.value, tol));
}

/** The key as the student reads it after grading: "6 mol H₂O". */
function formatKey(key) {
  const v = Number(key.value);
  // Six figures, and never fewer than two decimals ("12345.67 dollars").
  const shown = Number.isInteger(v) ? String(v) : String(Number(v.toPrecision(Math.max(6, Math.floor(Math.log10(Math.abs(v))) + 3))));
  return key.unit ? `${shown} ${key.unit}` : shown;
}

module.exports = Object.freeze({
  parse, findNumbers, unitInfo, inKeyUnit, compare, mentionsValue, normalizeTolerance, within, formatKey,
  MAX_TEXT, REL_CAP, DEFAULT_REL,
});
