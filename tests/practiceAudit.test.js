'use strict';

// Spec R2 fixes, pass 2 (spec §4 item 2): the compute-first numeric audit.
// lib/practice/audit: exact answer and trace, the spec tied to its question,
// and an explanation accepted only when every number is used in the role the
// computed problem gives it. Problems and wordings: tests/fixtures/practiceAudit.js.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const audit = require('../lib/practice/audit');
const R = require('../lib/practice/audit/rational');
const chem = require('../lib/practice/audit/chemistry');
const { parseSides } = require('../lib/practice/audit/linear');
const { problems, correct, wrong, tooStrict, questions, otherQuestions } = require('./fixtures/practiceAudit');

const second = require('./fixtures/practiceAuditR2');
const DIR = path.join(__dirname, '../lib/practice/audit');
const check = (name, text) => audit.auditExplanation(text, problems[name], audit.solve(problems[name]));
const entry = (name, id) => audit.solve(problems[name]).trace.find((e) => e.id === id);

describe('regression: the ammonia trap', () => {
  test('N2 + 3 H2 -> 2 NH3 with 4 mol N2 and 9 mol H2: "needs 9 mol H2" is rejected because the trace holds 12', () => {
    const need = entry('ammonia', 'need_H2');
    assert.equal(need.role, 'needed');
    assert.equal(need.value, 12);
    // 9 is in the trace too, as what the student HAS: a list of allowed numbers would let it through.
    assert.deepEqual([entry('ammonia', 'given_H2').value, entry('ammonia', 'given_H2').role], [9, 'given']);
    const r = check('ammonia', '4 mol N2 needs 9 mol H2, so H2 is the limiting reactant and 6 mol NH3 forms.');
    assert.equal(r.ok, false);
    assert.equal(r.rule, 'wrong_role');
    assert.match(r.found, /9 mol H2/);
    assert.deepEqual(check('ammonia', '4 mol N2 needs 12 mol H2, so H2 is the limiting reactant and 6 mol NH3 forms.'), { ok: true });
  });

  test('what the student sees instead is the computed answer and steps', () => {
    const shown = audit.fallback(audit.solve(problems.ammonia));
    assert.equal(shown.answer, '6 mol NH3');
    assert.match(shown.steps.join(' '), /= 12 mol H2/);
    assert.match(shown.steps.join(' '), /You have only 9 mol H2, so H2 is the limiting reactant/);
  });
});

describe('explanations', () => {
  const count = (o) => Object.values(o).flat().length;
  test('the lists are as large as the spec asks', () => {
    assert.ok(count(correct) >= 30 && count(wrong) >= 40);
    for (const list of [correct, wrong]) assert.equal(new Set(Object.keys(list).map((k) => problems[k].kind)).size, 4);
  });
  for (const [name, texts] of Object.entries(correct)) {
    test(`${name}: ${texts.length} correct wordings pass`, () => {
      for (const t of texts) assert.deepEqual(check(name, t), { ok: true }, t);
    });
  }
  for (const [name, texts] of Object.entries(wrong)) {
    test(`${name}: ${texts.length} wrong ones are rejected`, () => {
      for (const t of texts) {
        const r = check(name, t);
        assert.equal(r.ok, false, `passed: ${t}`);
        assert.ok(r.rule && typeof r.found === 'string', t);
      }
    });
  }
  test('correct wordings the audit still refuses (a known limit)', () => {
    for (const [name, texts] of Object.entries(tooStrict)) for (const t of texts) assert.equal(check(name, t).ok, false, t);
  });

  test('each kind of mistake is named', () => {
    const rule = (name, t) => check(name, t).rule;
    assert.equal(rule('ammonia', '4 mol N2 needs 13 mol H2.'), 'number_not_in_trace');
    assert.equal(rule('ammonia', 'N2 is the limiting reactant.'), 'wrong_limiting_reactant');
    assert.equal(rule('ammonia', '9 mol H2 is more than 12 mol H2.'), 'false_comparison');
    assert.equal(rule('ammonia', '4 × 3 = 9 mol H2.'), 'false_arithmetic');
    assert.equal(rule('ammonia', 'The equation is N2 + H2 -> NH3.'), 'wrong_equation');
    assert.equal(rule('ammonia', '4 mol N2 does not need 12 mol H2.'), 'negated_claim');
    assert.equal(rule('linear', 'Add 7 to both sides.'), 'wrong_operation');
    assert.equal(rule('linearBothSides', 'Subtract 3 from both sides: 3 = 3x - 9.'), 'wrong_step');
    assert.equal(rule('percentUp', 'The price decreased by 25%.'), 'wrong_direction');
    assert.equal(rule('ammonia', ''), 'empty');
  });

  test('two sentences that contradict each other: the untrue one is caught, in either order', () => {
    for (const t of ['H2 is limiting. N2 is limiting.', 'N2 is limiting. H2 is limiting.', '4 mol N2 needs 12 mol H2. Actually, it needs 9 mol H2.']) assert.equal(check('ammonia', t).ok, false, t);
  });

  test('digits that are not quantities, and the ways a number can be written', () => {
    for (const t of [
      '1. 4 mol N₂ needs 12 mol H₂.\n2. 9 mol H₂ makes 6 mol NH₃.', 'Step 2: four moles of N2 need twelve moles of H2.',
      '4.0 mol N2 needs 12.0 mol H2.', 'The two reactants are N2 and H2, and the limiting one is H2.',
    ]) assert.deepEqual(check('ammonia', t), { ok: true }, t);
    for (const t of ['0.50 mol is 3.011 × 10²³ molecules.', '0.50 mol is 3.011e23 molecules.', '0.50 mol is 3.011 x 10^23 molecules.']) assert.deepEqual(check('molesToMolecules', t), { ok: true }, t);
    for (const t of ['x = 15/3', 'x = five']) assert.equal(check('linear', t).ok, true, t);
    for (const t of ['\\frac{15}{3} = 5', '3x = 1٥', 'x = ⑥']) assert.equal(check('linear', t).ok, false, t);
  });

  test('a rounded value passes, a wrongly rounded or badly rounded one does not', () => {
    assert.equal(check('massToMoles', '36.0 g ÷ 18.02 g/mol = 2.00 mol').ok, true);
    assert.equal(check('massToMoles', '36.0 g ÷ 18.02 g/mol = 1.99 mol').ok, false);
    assert.equal(check('massToMoles', '36.0 g ÷ 18.02 g/mol = 2.1 mol').ok, false);
  });

  test('swapping one number of a correct explanation for another of the same problem is caught', () => {
    let swaps = 0;
    const passed = [];
    for (const [name, texts] of Object.entries(correct)) {
      const pool = [...new Set(audit.solve(problems[name]).trace.map((e) => String(e.value)))].filter((v) => /^\d+(?:\.\d{1,2})?$/.test(v));
      for (const t of texts) {
        for (const m of t.matchAll(/(?<![A-Za-z\d.,^()/])\d+(?:\.\d+)?(?![\d.,]*\d|[/)])/g)) {
          for (const v of pool) {
            if (Number(v) === Number(m[0])) continue;
            swaps++;
            const out = `${t.slice(0, m.index)}${v}${t.slice(m.index + m[0].length)}`;
            if (check(name, out).ok) passed.push(out);
          }
        }
      }
    }
    assert.ok(swaps > 2000, String(swaps));
    // Not zero: a few swaps leave a sentence that is still true ("multiply 1.2 by 50").
    assert.ok(passed.length <= swaps * 0.01, `${passed.length} of ${swaps}\n${passed.join('\n')}`);
  });

  test('long and hostile text is refused quickly', () => {
    for (const part of ['4 mol N2 and ', '((((', '- - ', 'multiply by ', 'N2 + H2 -> ', '4 mol N2 needs ', 'ratio 3 : 1 ']) {
      const started = process.hrtime.bigint();
      check('ammonia', part.repeat(Math.floor(3900 / part.length)));
      assert.ok(Number(process.hrtime.bigint() - started) < 2e9, part);
    }
    assert.equal(check('ammonia', 'H2 '.repeat(5000)).rule, 'unreadable');
  });
});

describe('a clause with no number is shown only in a known form', () => {
  const around = { ammonia: ['9 mol H₂ reacts with 3 mol N₂. ', ' This makes 6 mol NH₃.'], linear: ['', ' So x = 5.'], discount: ['', ' $80 - $20 = $60.'], massToMoles: ['', ' 36.0 g ÷ 18.02 g/mol = 2.00 mol.'] };
  const said = (name, t) => check(name, `${around[name][0]}${t}${around[name][1]}`);
  const untrue = {
    ammonia: ['Hydrogen turns into nitrogen.', 'Hydrogen atoms are destroyed in the reaction.', 'The nitrogen is a catalyst here.', 'Ammonia is an acid.', 'This works because atoms can be created.',
      'The reaction stops when the nitrogen is gone.', 'When the nitrogen is gone, 6 mol NH3 has formed.', 'The nitrogen reacts completely.', 'Use the nitrogen to find the product.', 'The products are N2 and H2.'],
    linear: ['The equation is a parabola.', 'Undo the multiplication first.', 'Start by undoing the multiplication.', 'Undo the subtraction.', 'Undo the division.', 'The equation has no solution.', 'There are two solutions.'],
    discount: ['The discount is a loan.', 'The store keeps the discount.', 'The sale price is what you started with.', 'You pay the discount.'],
    massToMoles: ['Water is an element.', 'Molar mass is a volume.'],
  };
  const fine = {
    ammonia: ['The hydrogen runs out first.', 'The reaction stops when the hydrogen is gone.', 'Look at the balanced equation.', 'Use the hydrogen to find the product.', 'Now find the product.', 'Some nitrogen is left over.', 'Check your answer.'],
    linear: ['Undo the addition first.', 'We need to isolate x.', 'The goal is to get x by itself.'],
    discount: ['You save $20.', 'Find the discount.', 'The sale price is what you pay after the discount.'],
    massToMoles: ['Find the molar mass of water.', 'Divide the mass by the molar mass.'],
  };
  for (const name of Object.keys(around)) {
    test(name, () => {
      for (const t of untrue[name]) assert.equal(said(name, t).ok, false, `passed: ${t}`);
      for (const t of fine[name]) assert.deepEqual(said(name, t), { ok: true }, t);
    });
  }
  test('a name beside an amount has to be that amount', () => {
    const p = second.problems.coat; // $120, now $90
    const says = (t) => audit.auditExplanation(t, p, audit.solve(p)).ok;
    assert.equal(says('Divide $30 by $120, the original price, to get 0.25. That is 25%.'), true);
    assert.equal(says('Divide $30 by $120, the new price, to get 0.25. That is 25%.'), false);
  });
});

describe('second round: what a reviewer got past the audit', () => {
  const check2 = (name, t) => audit.auditExplanation(t, second.problems[name], audit.solve(second.problems[name]));
  for (const [name, texts] of Object.entries(second.wrong)) {
    test(`${name}: ${texts.length} wrong ones are rejected`, () => {
      for (const t of texts) assert.equal(check2(name, t).ok, false, `passed: ${t}`);
    });
  }
  for (const [name, texts] of Object.entries(second.correct)) {
    test(`${name}: ${texts.length} correct wordings pass`, () => {
      for (const t of texts) assert.deepEqual(check2(name, t), { ok: true }, t);
    });
  }
  test('fewer than 15% of these correct wordings are refused', () => {
    const all = [second.correct, second.refused].flatMap((o) => Object.entries(o)).flatMap(([name, texts]) => texts.map((t) => check2(name, t).ok));
    assert.ok(all.length > 120);
    assert.ok(all.filter((ok) => !ok).length / all.length < 0.15);
  });
  test('Mg, K and C next to a number are substances, "mg" and "kg" are units', () => {
    for (const [name, q] of second.questions) {
      const p = second.problems[name];
      assert.deepEqual(audit.validateSpec(p, q).ok, true, `${q} ${JSON.stringify(audit.validateSpec(p, q))}`);
      const s = audit.solve(p);
      assert.deepEqual(audit.auditExplanation(s.steps.join(' '), p, s), { ok: true }, s.steps.join(' '));
      assert.equal(audit.validateSpec(p, q.replace(/(\d) (?:mol|g) (Mg|K|C|O2|N2|Cl2)\b(?!.*\d (?:mol|g) )/, '$1 mg $2')).ok, false);
    }
    assert.equal(check2('mg', '6 mg of Mg makes 6 mol MgO.').ok, false);
  });
  test('an amount that is the coefficient and also a rounded value keeps the wider reading', () => {
    assert.deepEqual(check2('nacl', '71.0 g Cl2 ÷ 70.90 g/mol = 1.00 mol Cl2.'), { ok: true });
    assert.equal(check2('nacl', '71.0 g Cl2 ÷ 70.90 g/mol = 1.02 mol Cl2.').ok, false);
  });
  test('the solver’s own steps pass for every problem here', () => {
    for (const p of Object.values(second.problems)) { const s = audit.solve(p); assert.deepEqual(audit.auditExplanation(s.steps.join(' '), p, s), { ok: true }, s.steps.join(' ')); }
  });
});

describe('solve', () => {
  const display = Object.fromEntries(Object.keys(problems).map((k) => [k, audit.solve(problems[k]).answer.display]));
  test('answers', () => {
    assert.deepEqual(display, {
      ammonia: '6 mol NH3', ammoniaLeft: '1 mol N2', waterLimiting: 'O2', ammoniaGrams: '34.05 g NH3', aluminum: '4 mol AlCl3', methaneLeft: '1 mol CH4',
      massToMoles: '1.998 mol H2O', molesToMolecules: '3.011 × 10^23 molecules of CO2', moleRatio: '6 mol H2O', hydrogenNeeded: '9 mol H2', gramsToGrams: '72.08 g H2O',
      linear: 'x = 5', linearBothSides: 'x = 4', linearFraction: 'x = 32', linearMinus: 'n = 7', linearBothSidesY: 'y = 6',
      percentOf: '20', percentUp: '25%', percentDown: '25%', discount: '$60', discountAmount: '$36', markup: '$60', tip: '$53.10', growth: '420', reverseDiscount: '$80', reverseOf: '150',
    });
  });

  test('the limiting reactant trace: what each reactant needs, product from each, what is left', () => {
    const { trace } = audit.solve(problems.ammonia);
    const get = (role, substance) => trace.filter((e) => e.role === role && e.substance === substance).map((e) => [e.value, e.unit, e.from]);
    assert.deepEqual(get('needed', 'H2'), [[12, 'mol', 'N2']]);
    assert.deepEqual(get('needed', 'N2'), [[3, 'mol', 'H2']]);
    assert.deepEqual(get('produced', 'NH3'), [[8, 'mol', 'N2'], [6, 'mol', 'H2']]);
    assert.deepEqual(get('left_over', 'N2'), [[1, 'mol', undefined]]);
    assert.deepEqual(get('answer', 'NH3'), [[6, 'mol', undefined]]);
    for (const e of trace) assert.deepEqual(Object.keys(e).filter((k) => k !== 'from'), ['id', 'role', 'value', 'exact', 'unit', 'substance', 'text']);
  });

  test('the solution is plain JSON and the facts name every value', () => {
    for (const p of Object.values(problems)) {
      const s = audit.solve(p);
      assert.deepEqual(JSON.parse(JSON.stringify(s)), JSON.parse(JSON.stringify(s)));
      const facts = audit.factsForPrompt(s.trace);
      for (const e of s.trace) assert.ok(facts.includes(e.text));
      assert.deepEqual(audit.fallback(s), { answer: s.answer.display, steps: s.steps });
    }
    assert.match(audit.factsForPrompt(audit.solve(problems.ammonia).trace), /H2 needed to use all of the N2: 12 mol H2/);
  });

  test('the computed steps pass their own audit, on many made-up problems', () => {
    let n = 0;
    const run = (p) => { const s = audit.solve(p); n++; assert.deepEqual(audit.auditExplanation(s.steps.join(' '), p, s), { ok: true }, JSON.stringify([p.equation, p.method, p.givens, s.steps])); return s; };
    for (const p of Object.values(problems)) run(p);
    const given = (quantity, unit, substance) => ({ quantity: String(quantity), unit, substance });
    for (let a = -9; a <= 9; a++) {
      for (const [b, c, d] of [[7, 0, 22], [-4, 2, 11], [3, -5, -8], [0, 0, 9], ['0.5', 3, 2]]) {
        if (a === 0 || a === c) continue;
        const side = (k, v) => `${k ? `${k}x` : ''}${Number(v) || !k ? `${k && Number(v) >= 0 ? ' + ' : ' '}${v}` : ''}`;
        const s = run({ kind: 'linear_equation', equation: `${side(a, b)} = ${side(c, d)}`, givens: [], target: { quantity: 'value', unit: 'none', substance: 'x' } });
        assert.ok(Math.abs(a * s.answer.value + Number(b) - (c * s.answer.value + d)) < 1e-9);
      }
    }
    for (const r of ['5', '12.5', '33', '80']) {
      for (const v of ['$', 'none']) {
        for (const [method, label, target] of [['of', 'whole', 'part'], ['discount', 'original', 'final'], ['discount', 'original', 'change'], ['markup', 'original', 'final'], ['reverse_of', 'part', 'whole'], ['reverse_discount', 'final', 'original'], ['reverse_markup', 'final', 'original']]) {
          run({ kind: 'percent', method, equation: '', givens: [given(r, '%', 'rate'), given('47', v, label)], target: { quantity: target, unit: v, substance: '' } });
        }
      }
    }
    for (const [x, y] of [[4, 9], ['2.5', '3.1'], [28, 9], [1, 30]]) {
      for (const u of ['mol', 'g']) {
        for (const t of ['mol', 'g']) run({ kind: 'limiting_reactant', equation: 'N2 + 3 H2 -> 2 NH3', givens: [given(x, u, 'N2'), given(y, u, 'H2')], target: { quantity: 'produced', unit: t, substance: 'NH3' } });
      }
    }
    assert.ok(n > 150, String(n));
  });

  test('a stated molar mass is used instead of ours', () => {
    const p = { ...problems.massToMoles, givens: [...problems.massToMoles.givens, { quantity: '18.0', unit: 'g/mol', substance: 'H2O' }] };
    assert.equal(audit.validateSpec(p, 'The molar mass of H2O is 18.0 g/mol. How many moles are in 36.0 g of H2O?').ok, true);
    assert.equal(audit.solve(p).answer.display, '2 mol H2O');
  });

  test('refuses what it can\'t read', () => {
    assert.throws(() => audit.solve({ kind: 'geometry' }));
    assert.throws(() => audit.solve(null));
  });
});

describe('validateSpec', () => {
  for (const [name, q] of questions) test(`fits: ${q}`, () => assert.equal(audit.validateSpec(problems[name], q).ok, true, JSON.stringify(audit.validateSpec(problems[name], q))));
  for (const [name, q] of otherQuestions) test(`does not fit (${name}): ${q}`, () => assert.equal(audit.validateSpec(problems[name], q).ok, false));

  const Q = 'For N2 + 3 H2 -> 2 NH3, you have 4 mol N2 and 9 mol H2. How many moles of NH3 can form?';
  const rule = (change, q = Q, base = problems.ammonia) => audit.validateSpec({ ...base, ...change }, q).rule;
  test('names what is wrong', () => {
    assert.equal(rule({ equation: 'N2 + H2 -> NH3' }), 'unbalanced');
    assert.equal(rule({ equation: 'N2 + 3 Hx -> 2 NH3' }), 'equation');
    assert.equal(rule({ equation: '2 H2 + O2 -> 2 H2O' }), 'givens');
    assert.equal(rule({ givens: [problems.ammonia.givens[0]] }), 'givens');
    assert.equal(rule({ givens: [problems.ammonia.givens[0], { quantity: '10', unit: 'mol', substance: 'H2' }] }), 'extra_number');
    assert.equal(rule({}, `${Q} The tank holds 30 mol.`), 'extra_number');
    assert.equal(rule({ target: { quantity: 'left_over', unit: 'mol', substance: 'H2' } }), 'target');
    assert.equal(rule({ givens: [{ quantity: '3', unit: 'mol', substance: 'N2' }, problems.ammonia.givens[1]] }, Q.replace('4 mol', '3 mol')), 'tie');
    assert.equal(rule({ kind: 'none' }), 'shape');
    assert.equal(rule({ givens: [{ quantity: '4 + 1', unit: 'mol', substance: 'N2' }, problems.ammonia.givens[1]] }), 'shape');
    assert.equal(audit.validateSpec(null, Q).rule, 'shape');
    assert.equal(audit.validateSpec(problems.ammonia, '').rule, 'unreadable');
  });
  test('"not there" may be "", "none" or null, and the result is plain JSON', () => {
    const r = audit.validateSpec({ ...problems.percentOf, equation: null, givens: problems.percentOf.givens.map((g) => ({ ...g, unit: g.unit === 'none' ? null : g.unit })), target: { quantity: 'part', unit: null, substance: null } }, 'What is 25% of 80?');
    assert.equal(r.ok, true);
    assert.equal(audit.solve(JSON.parse(JSON.stringify(r.spec))).answer.display, '20');
  });
});

describe('chemistry and numbers', () => {
  test('molar masses round to two decimals like a school table', () => {
    const m = (f) => R.toFixed(chem.molarMass(f), 2);
    assert.deepEqual(['H2O', 'CO2', 'NaCl', 'O2', 'N2', 'H2', 'NH3', 'CH4', 'C6H12O6', 'Ca(OH)2'].map(m), ['18.02', '44.01', '58.44', '32.00', '28.01', '2.02', '17.03', '16.04', '180.16', '74.09']);
    assert.equal(chem.molarMass('Xx2'), null);
  });
  test('equations: balance check, coefficients, subscripts, state symbols', () => {
    assert.equal(chem.parseEquation('N₂(g) + 3 H₂(g) → 2 NH₃(g)').balanced, true);
    assert.equal(chem.parseEquation('2 Al + 3 Cl2 -> 2 AlCl3').balanced, true);
    assert.equal(chem.parseEquation('N2 + H2 -> NH3').balanced, false);
    assert.equal(chem.parseEquation('nitrogen and hydrogen'), null);
  });
  test('linear equations: one x term and one number a side', () => {
    assert.ok(parseSides('3x + 7 = 22') && parseSides('x/4 - 3 = 5') && parseSides('2x + 3 = 5x − 9') && parseSides('7 - 3x = 9'));
    for (const t of ['x^2 = 4', '2(x + 1) = 6', 'x + y = 3', '2x + 3x = 10', '3x + 1 = 3x + 2', '3 = 3', 'x = ']) assert.equal(parseSides(t), null, t);
  });
  test('exact: 0.1 + 0.2 is 0.3, and thirds stay thirds', () => {
    assert.ok(R.eq(R.add(R.parse('0.1'), R.parse('0.2')), R.parse('0.3')));
    assert.equal(R.key(R.div(R.int(10), R.int(3))), '10/3');
    assert.equal(R.show(R.parse('6.022e23')), '6.022 × 10^23');
    assert.equal(R.parse('1/0'), null);
  });
});

describe('safety of the code itself', () => {
  test('nothing in the folder can run text as code', () => {
    const files = fs.readdirSync(DIR);
    assert.ok(files.length >= 10);
    for (const f of files) {
      const src = fs.readFileSync(path.join(DIR, f), 'utf8').replace(/\/\*[\s\S]*?\*\/|^\s*\/\/.*$/gm, '');
      assert.doesNotMatch(src, /\beval\b|\bFunction\b|\bconstructor\s*[[.(]\s*['"`]|\brequire\(\s*['"](?:node:)?(?:vm|child_process|worker_threads|module)['"]|\bimport\(|\bsetTimeout\b|\bprocess\b/, f);
      for (const m of src.matchAll(/require\(([^)]*)\)/g)) assert.match(m[1], /^'\.{1,2}\/[\w./]+'$/, `${f}: ${m[0]}`);
    }
  });
  test('the schema fragment follows the structured output rules', () => {
    let unions = 0;
    const banned = ['minItems', 'maxItems', 'minimum', 'maximum', 'oneOf', 'not', 'pattern', 'minLength', 'maxLength'];
    const walk = (node) => {
      for (const k of banned) assert.equal(Object.hasOwn(node, k), false, k);
      if (Array.isArray(node.type) || node.anyOf) unions++;
      if (node.type === 'object') {
        assert.equal(node.additionalProperties, false);
        assert.deepEqual([...node.required].sort(), Object.keys(node.properties).sort());
        Object.values(node.properties).forEach(walk);
      }
      if (node.type === 'array') walk(node.items);
    };
    walk(audit.AUDIT_SPEC_SCHEMA);
    // A request may hold 16 union-typed fields; the practice item uses 13.
    assert.equal(unions, 0);
    assert.ok(audit.KINDS.every((k) => audit.AUDIT_SPEC_SCHEMA.properties.kind.enum.includes(k)));
  });
});
