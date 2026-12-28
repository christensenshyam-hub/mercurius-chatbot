'use strict';

// Spec R2 Pass 2: numbers and units for practice grading (lib/practice/numeric).
// Deterministic code: the student's text is READ as one number + unit, and
// nothing a model or a student wrote is ever evaluated.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const n = require('../lib/practice/numeric');

describe('parse: one number and an optional unit', () => {
  const cases = [
    ['6', 6, ''],
    ['6 mol', 6, 'mol'],
    ['-6', -6, ''],
    ['−6.0', -6, ''],
    ['+6', 6, ''],
    ['.5 L', 0.5, 'L'],
    ['1,000 g', 1000, 'g'],
    ['3/4', 0.75, ''],
    ['-3/4', -0.75, ''],
    ['1 1/2', 1.5, ''],
    ['1.2e-3', 0.0012, ''],
    ['1.2E3', 1200, ''],
    ['1.2×10^-3 mol', 0.0012, 'mol'],
    ['1.2 x 10^3', 1200, ''],
    ['1.2*10^(-3)', 0.0012, ''],
    ['1.2×10⁻³', 0.0012, ''],
    ['10^5', 100000, ''],
    ['x = 6', 6, ''],
    ['≈ 6 mol H₂O', 6, 'mol H2O'],
    ['about 6 moles of water', 6, 'moles of water'],
    ['6 m/s^2', 6, 'm/s^2'],
    ['45%', 45, '%'],
    ['20 °C', 20, '°C'],
  ];
  for (const [text, value, unit] of cases) {
    test(JSON.stringify(text), () => {
      const p = n.parse(text);
      assert.equal(p.ok, true, JSON.stringify(p));
      assert.ok(Math.abs(p.value - value) < 1e-12, `${p.value} vs ${value}`);
      assert.equal(p.unit, unit);
    });
  }

  test('a price with a dollar sign', () => {
    for (const [text, value] of [['$60', 60], ['$60.00', 60], ['-$4.50', -4.5], ['60 $', 60], ['$1,200', 1200]]) {
      assert.deepEqual(n.parse(text), { ok: true, value, unit: 'dollars' }, text);
      assert.equal(n.compare(n.parse(text), { value, unit: 'dollars', tolerance: { abs: 0.01, rel: null } }).correct, true, text);
    }
    for (const text of ['$', '$5/hour', '$5 million']) assert.equal(n.parse(text).ok, false, text);
  });

  test('expressions and words are not graded, never evaluated', () => {
    for (const t of ['2+3', '6/0', '2^3', '3*4', '6 + 1 mol', 'x = 2 + 4']) assert.equal(n.parse(t).reason, 'expression', t);
    for (const t of ['sqrt(4)', 'six', 'Math.PI', 'process.exit()', '(6)']) assert.equal(n.parse(t).ok, false, t);
    assert.equal(n.parse('').reason, 'empty');
    assert.equal(n.parse('   ').reason, 'empty');
    assert.equal(n.parse(undefined).reason, 'empty');
  });

  test('the module has no eval, Function or vm', () => {
    for (const f of ['numeric.js', 'grade.js', 'item.js', 'routes.js']) {
      const src = fs.readFileSync(path.join(__dirname, '..', 'lib', 'practice', f), 'utf8');
      assert.doesNotMatch(src, /\beval\s*\(|new Function|\bFunction\s*\(|require\(['"]vm['"]\)/, f);
    }
  });
});

describe('units', () => {
  test('dimensions, prefixes and the "M" / "m" clash', () => {
    assert.equal(n.unitInfo('M').dim, 'amount^1·length^-3');
    assert.equal(n.unitInfo('m').dim, 'length^1');
    assert.equal(n.unitInfo('mol/L').key, 'M');
    assert.equal(n.unitInfo('moles per liter').dim, n.unitInfo('M').dim, 'a compound the table never listed');
    assert.deepEqual([n.unitInfo('kg').dim, n.unitInfo('kg').factor], ['mass^1', 1000]);
    assert.equal(n.unitInfo('N/kg').dim, n.unitInfo('m/s^2').dim, 'N/kg is an acceleration');
    assert.equal(n.unitInfo('mol H2').dim, 'amount^1', '"mol H2" is an amount of H2, never mol·h²');
    assert.deepEqual([n.unitInfo('mol H₂O').key, n.unitInfo('mol H₂O').rest], ['mol', 'H2O']);
    assert.equal(n.unitInfo('students').key, 'student');
  });
});

describe('compare: the keyed number, its unit and tolerance', () => {
  const chem = { value: 6, unit: 'mol H₂O', tolerance: { abs: 0.01 } };
  const g = (text, key = chem) => n.compare(n.parse(text), key);

  test('§5.6 chemistry: 6 mol H₂O in its equivalent forms', () => {
    for (const t of ['6', '6 mol', '6 mol H2O', '6 mol H₂O', '6.00 moles', '6000 mmol', '6 moles of water', '0.006 kmol']) {
      assert.deepEqual(g(t), { correct: true }, t);
    }
  });

  test('misses carry a factual reason, never a misconception', () => {
    assert.deepEqual(g('6 mol O2'), { correct: false, reason: 'wrong_unit' }, 'another substance');
    assert.deepEqual(g('6 g'), { correct: false, reason: 'wrong_unit' });
    assert.deepEqual(g('-6'), { correct: false, reason: 'sign' });
    assert.deepEqual(g('60'), { correct: false, reason: 'power_of_ten' });
    assert.deepEqual(g('0.6 mol'), { correct: false, reason: 'power_of_ten' });
    assert.deepEqual(g('6.2'), { correct: false, reason: 'close' });
    assert.deepEqual(g('4 mol'), { correct: false, reason: 'off' });
  });

  test('tolerance: default 1 %, model tolerance capped at 5 %', () => {
    const k = { value: 9.81, unit: 'm/s^2' };
    assert.equal(g('9.8 m/s^2', k).correct, true, 'within the default 1 %');
    assert.equal(g('9.5', k).correct, false);
    const loose = { value: 100, unit: '', tolerance: { rel: 0.5 } };
    assert.equal(g('94', loose).correct, false, 'rel capped at 5 %');
    assert.equal(g('96', loose).correct, true);
    const zero = { value: 0, unit: '' };
    assert.equal(g('0', zero).correct, true);
    assert.equal(g('0.001', zero).correct, false);
  });

  test('fractions and decimals are the same value; a bare number reads in the key unit', () => {
    const k = { value: 0.75, unit: '' };
    assert.equal(g('3/4', k).correct, true);
    assert.equal(g('0.75', k).correct, true);
    const L = { value: 0.25, unit: 'L' };
    assert.equal(g('250 mL', L).correct, true);
    assert.equal(g('0.25', L).correct, true);
    assert.equal(g('250 g', L).correct, false);
  });

  test('mentionsValue / findNumbers read explanations', () => {
    assert.equal(n.mentionsValue('so hydrogen is limiting and 6 mol H₂O form.', chem), true);
    assert.equal(n.mentionsValue('so 4 mol form.', chem), false);
    assert.ok(n.findNumbers('1.2×10^-3 and 3/4 and −6x').includes(-6));
    assert.equal(n.formatKey(chem), '6 mol H₂O');
  });
});

describe('review fixes: what grading cannot validate is unclear, never a miss (spec §5.5, §7)', () => {
  const g = (text, key) => {
    const p = n.parse(text);
    return p.ok ? n.compare(p, key) : { parse: p.reason };
  };
  const unclear = (r) => r.parse !== undefined || r.unclear === true;

  test('equivalent units the table never listed are read by composition', () => {
    const cases = [
      ['58.44 grams/mol', { value: 58.44, unit: 'g/mol' }],
      ['58.44 g per mol', { value: 58.44, unit: 'g/mol' }],
      ['58.44 g/mole', { value: 58.44, unit: 'g/mol' }],
      ['-92000 J/mol', { value: -92, unit: 'kJ/mol' }],
      ['-92 kJ per mole', { value: -92, unit: 'kJ/mol' }],
      ['25 meters/second', { value: 25, unit: 'm/s' }],
      ['90 km/h', { value: 25, unit: 'm/s' }],
      ['9.8 N/kg', { value: 9.8, unit: 'm/s^2' }],
      ['9.8 m/s2', { value: 9.8, unit: 'm/s^2' }],
      ['373.15 K', { value: 100, unit: '°C' }],
      ['212 °F', { value: 100, unit: '°C' }],
      ['25%', { value: 0.25, unit: '' }],
    ];
    for (const [text, key] of cases) assert.deepEqual(g(text, key), { correct: true }, `${text} for ${key.unit}`);
  });

  test('a unit it cannot compare is unclear, not wrong_unit', () => {
    for (const [text, key] of [
      ['100 degrees', { value: 100, unit: '°C' }],
      ['6 people', { value: 6, unit: 'students' }],
      ['6 H2O', { value: 6, unit: 'mol H₂O' }],
      ['6 mol oxygen', { value: 6, unit: 'mol H₂O' }],
      ['6 apples', { value: 6, unit: '' }],
    ]) {
      const r = g(text, key);
      assert.equal(r.correct, false, text);
      assert.ok(unclear(r), `${text} → ${JSON.stringify(r)}`);
    }
  });

  test('a confusable formula ("H20" for H₂O) is unclear; a different formula stays a miss', () => {
    const chem = { value: 6, unit: 'mol H₂O' };
    assert.deepEqual(g('6 mol H20', chem), { correct: false, unclear: true, reason: 'formula_unclear' });
    assert.deepEqual(g('6 mol HO', chem), { correct: false, unclear: true, reason: 'formula_unclear' });
    assert.deepEqual(g('6 mol O2', chem), { correct: false, reason: 'wrong_unit' });
    assert.deepEqual(g('6 g', chem), { correct: false, reason: 'wrong_unit' }, 'a different known dimension');
    assert.deepEqual(g('6 mol h2o', chem), { correct: true });
    assert.deepEqual(g('6 mol of water', chem), { correct: true });
  });

  test('the unclear decision never depends on the value (no answer oracle)', () => {
    const chem = { value: 6, unit: 'mol H₂O' };
    for (const v of ['6', '5', '60']) {
      assert.equal(g(`${v} mol H20`, chem).reason, 'formula_unclear', v);
      assert.equal(g(`${v} H2O`, chem).reason, 'unit_unclear', v);
    }
    const pct = { value: 25, unit: '%' };
    for (const v of ['0.25', '0.3', '0.9']) assert.equal(g(v, pct).reason, 'percent_form', v);
    assert.deepEqual(g('25', pct), { correct: true });
    assert.deepEqual(g('30', pct), { correct: false, reason: 'off' });
  });

  test('hedged or multi-number answers are never graded', () => {
    for (const [text, key] of [
      ['4 or 5', { value: 4, unit: '' }],
      ['6 mol or 7 mol', { value: 6, unit: 'mol H₂O' }],
      ['6 mol H2O or 5', { value: 6, unit: 'mol H₂O' }],
      ['6 not 7', { value: 6, unit: '' }],
      ['6 maybe 12', { value: 6, unit: '' }],
      ['6 maybe', { value: 6, unit: '' }],
      ['6 I think', { value: 6, unit: '' }],
      ['-6 sin(3x^2)', { value: -6, unit: '' }],
      ['-6x', { value: -6, unit: '' }],
    ]) {
      const r = g(text, key);
      assert.notEqual(r.correct, true, `${text} → ${JSON.stringify(r)}`);
      assert.ok(unclear(r), `${text} → ${JSON.stringify(r)}`);
    }
    assert.equal(n.parse('4 or 5').reason, 'ambiguous');
    assert.equal(n.parse('6 mol or 7 mol').reason, 'ambiguous');
  });
});

// Final whole-branch review (server-security F1, F2, F6).
describe('final review: tolerance defaults and unit reading', () => {
  const grade = (text, key) => n.compare(n.parse(text), key);
  const notGraded = (r) => r.correct === false && r.unclear === true;

  test('a whole-number key with no tolerance is exact (years, counts, arithmetic)', () => {
    const year = { value: 1787, unit: '' };
    assert.deepEqual(grade('1787', year), { correct: true });
    assert.equal(grade('1776', year).correct, false);
    assert.equal(grade('1800', year).correct, false);
    const product = { value: 255, unit: '' };
    for (const wrong of ['253', '254', '256', '257']) assert.equal(grade(wrong, product).correct, false, wrong);
    // An equivalent unit still converts exactly.
    assert.deepEqual(grade('0.1 kg', { value: 100, unit: 'g' }), { correct: true });
    assert.deepEqual(n.normalizeTolerance(1787, {}), { abs: 0, rel: 0 });
    // A non-integer key keeps the default rounding allowance; an explicit tolerance always wins.
    assert.deepEqual(n.normalizeTolerance(0.25, {}), { abs: 0, rel: n.DEFAULT_REL });
    assert.deepEqual(grade('18.02', { value: 18, unit: 'g/mol', tolerance: { abs: 0.1 } }), { correct: true });
  });

  test('product units (N·m, N m, N·s) read by their dimensions', () => {
    assert.deepEqual(grade('12 N·m', { value: 12, unit: 'J' }), { correct: true });
    assert.deepEqual(grade('12 N m', { value: 12, unit: 'J' }), { correct: true });
    assert.deepEqual(grade('12 J', { value: 12, unit: 'N·m' }), { correct: true });
    assert.deepEqual(grade('6 kg·m/s', { value: 6, unit: 'N·s' }), { correct: true });
    assert.deepEqual(grade('12 N m', { value: 12, unit: 'N m' }), { correct: true });
    // A dimensionally different answer is not "the same unit with a substance".
    assert.equal(grade('12 N', { value: 12, unit: 'N·m' }).correct, false);
    assert.equal(grade('6 N', { value: 6, unit: 'N·s' }).correct, false);
    // An amount of an element is still an amount of a substance, never mol·N.
    assert.equal(n.unitInfo('mol N').dim, 'amount^1');
    assert.equal(n.unitInfo('mol H2').dim, 'amount^1');
  });

  test('millimolar is not millimetres, and a temperature change is never a counted miss', () => {
    assert.equal(n.unitInfo('mM').dim, 'amount^1·length^-3');
    assert.deepEqual(grade('500 mM', { value: 0.5, unit: 'M' }), { correct: true });
    assert.deepEqual(grade('500 mM', { value: 0.5, unit: 'mol/L' }), { correct: true });
    assert.deepEqual(grade('0.5 M', { value: 500, unit: 'mM' }), { correct: true });
    assert.equal(n.unitInfo('mm').dim, 'length^1');
    // ΔT: 10 K is a 10 °C change. Which one the item meant can't be told: not graded.
    assert.ok(notGraded(grade('10 K', { value: 10, unit: '°C' })));
    // Absolute temperatures still convert.
    assert.deepEqual(grade('373.15 K', { value: 100, unit: '°C' }), { correct: true });
    // A plain wrong temperature in the same unit is still a miss.
    assert.equal(grade('12 °C', { value: 10, unit: '°C' }).correct, false);
    assert.ok(!notGraded(grade('12 °C', { value: 10, unit: '°C' })));
  });
});
