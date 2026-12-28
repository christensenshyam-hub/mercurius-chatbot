'use strict';

/**
 * Spec R2 fixes, pass 2: the machine-readable problem the model writes beside
 * a numeric practice item, and the reader that turns it into something code can
 * work with. No value is trusted here; spec.js checks it against the question.
 *
 * AUDIT_SPEC_SCHEMA is a fragment for `output_config.format`. It has no
 * nullable field on purpose: a request may hold 16 union-typed fields in all
 * and the practice item already uses 13, so "not there" is "" or "none" here
 * (kind "none" = this item is not one of the audited kinds). readSpec accepts
 * null for them as well.
 */

const R = require('./rational');
const { plain } = require('./chemistry');

const KINDS = Object.freeze(['limiting_reactant', 'mole_conversion', 'linear_equation', 'percent']);
const METHODS = Object.freeze(['of', 'change', 'discount', 'markup', 'reverse_of', 'reverse_discount', 'reverse_markup']);
const UNITS = Object.freeze(['mol', 'g', 'particles', 'molecules', 'atoms', 'formula units', 'g/mol', 'particles/mol', '%', '$']);
const QUANTITIES = Object.freeze(['limiting', 'produced', 'left_over', 'amount', 'value', 'part', 'whole', 'rate', 'original', 'final', 'change']);

const object = (properties, description) => ({ type: 'object', ...(description ? { description } : {}), additionalProperties: false, required: Object.keys(properties), properties });
const string = (description) => ({ type: 'string', description });
const enumOf = (values, description) => ({ type: 'string', enum: [...values], description });

const AUDIT_SPEC_SCHEMA = object({
  kind: enumOf([...KINDS, 'none'], 'What the question is. "none" when it is not exactly one of these.'),
  method: enumOf([...METHODS, 'none'], 'Percent questions only: of (r% of a whole), change (percent change between two values), discount or markup (take r% off or add r% on), reverse_of (the whole from a part and its percent), reverse_discount or reverse_markup (the original from the new value). Otherwise "none".'),
  equation: string('The balanced equation ("N2 + 3 H2 -> 2 NH3") or the linear equation ("3x + 7 = 22"), exactly as in the question. "" when there is none.'),
  givens: {
    type: 'array',
    description: 'Every number the question states, except those inside the equation.',
    items: object({
      quantity: string('The number as the question writes it, digits only: "4", "0.50", "6.022e23".'),
      unit: enumOf([...UNITS, 'none'], 'Its unit.'),
      substance: string('Chemistry: the formula, "H2". Percent: rate, whole, part, original or final. Otherwise "".'),
    }),
  },
  target: object({
    quantity: enumOf(QUANTITIES, 'What is asked for: limiting, produced or left_over (limiting reactant), amount (mole conversion), value (linear equation), part, whole, rate, original, final or change (percent).'),
    unit: enumOf([...UNITS, 'none'], 'The unit the answer is asked in.'),
    substance: string('Chemistry: the formula asked about; for limiting, "". Linear equation: the variable. Otherwise "".'),
  }),
}, 'The same problem for the answer checker.');

const word = (x) => (typeof x === 'string' ? x.trim() : '');
const orNull = (x) => (word(x) && word(x).toLowerCase() !== 'none' ? word(x) : null);
const oneFrom = (list, x) => list.find((v) => v === word(x).toLowerCase()) || null;

/** The spec in one tidy shape with exact values, or null when it is not one. */
function readSpec(raw) {
  if (!raw || typeof raw !== 'object' || !Array.isArray(raw.givens || []) || !raw.target || typeof raw.target !== 'object') return null;
  const kind = oneFrom(KINDS, raw.kind);
  if (!kind || (raw.givens || []).length > 6) return null;
  const chemistry = kind === 'limiting_reactant' || kind === 'mole_conversion';
  const name = (x) => (orNull(x) && (chemistry ? plain(word(x)) : word(x).toLowerCase()));
  const badUnit = (x) => orNull(x) && !oneFrom(UNITS, x);
  const givens = (raw.givens || []).map((g) => {
    if (!g || typeof g !== 'object' || badUnit(g.unit)) return null;
    const quantity = typeof g.quantity === 'number' ? String(g.quantity) : word(g.quantity);
    const value = R.parse(quantity);
    return value && value.n > 0n ? { quantity, unit: oneFrom(UNITS, g.unit), substance: name(g.substance), value } : null;
  });
  const quantity = oneFrom(QUANTITIES, raw.target.quantity);
  if (givens.includes(null) || !quantity || badUnit(raw.target.unit)) return null;
  const equation = orNull(raw.equation);
  if (equation && equation.length > 200) return null;
  return {
    kind, method: kind === 'percent' ? oneFrom(METHODS, raw.method) : null, equation, givens,
    target: { quantity, unit: oneFrom(UNITS, raw.target.unit), substance: name(raw.target.substance) },
  };
}

module.exports = { AUDIT_SPEC_SCHEMA, KINDS, METHODS, readSpec };
