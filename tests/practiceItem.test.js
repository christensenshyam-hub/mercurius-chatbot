'use strict';

// Spec R2 Pass 2: validation of a model-authored practice item
// (lib/practice/item). Synthetic fixtures only (tests/fixtures/spec-r2).

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');

const { validateItem, fromReply, nearCopy } = require('../lib/practice/item');
const { shuffleItem, publicItem } = require('../lib/practice/routes');
const { itemFields } = require('./support/scriptedItems');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));
const CHEM = fixture('practice-chem-6h2-5o2.json');
const CALC = fixture('practice-calc-cos3x2.json');
const chem = () => JSON.parse(JSON.stringify(CHEM.item));
const calc = () => JSON.parse(JSON.stringify(CALC.item));

describe('valid items (§5.6 fixtures)', () => {
  test('chemistry: 6 mol H₂ + 5 mol O₂ → key 6 mol H₂O, hydrogen limiting', () => {
    const r = validateItem(chem(), { source: CHEM.source });
    assert.equal(r.ok, true, JSON.stringify(r));
    assert.equal(r.item.answer.value, 6);
    assert.equal(r.item.answer.unit, 'mol H₂O');
    assert.deepEqual(r.item.answer.tolerance, { abs: 0.01, rel: 0 });
    assert.ok(r.item.hint);
  });

  test('calculus: cos(3x²) → key −6x sin(3x²)', () => {
    const r = validateItem(calc(), { source: CALC.source });
    assert.equal(r.ok, true, JSON.stringify(r));
    assert.equal(r.item.choices.find((c) => c.id === r.item.correctId).label, '−6x sin(3x²)');
  });
});

describe('rejected items', () => {
  test('shape: unknown fields, too few choices, missing explanation, markup', () => {
    assert.equal(validateItem({ ...calc(), extra: 1 }).reason, 'shape');
    assert.equal(validateItem({ ...calc(), choices: calc().choices.slice(0, 2) }).reason, 'shape');
    const { explanation, ...noEx } = calc(); void explanation;
    assert.equal(validateItem(noEx).reason, 'shape');
    assert.equal(validateItem({ ...calc(), question: 'See <b>this</b> derivative of cos(3x²)?' }).reason, 'shape');
    assert.equal(validateItem({ ...calc(), question: 'Visit https://example.com for the derivative?' }).reason, 'shape');
    assert.equal(validateItem(null).reason, 'shape');
    assert.equal(validateItem({ responseType: 'essay', question: 'Write about it.' }).reason, 'shape');
  });

  test('choices: duplicate ids or labels, no or two keys, positional options', () => {
    const dupId = calc(); dupId.choices[1].id = 'a';
    assert.equal(validateItem(dupId).reason, 'choices');
    const dupLabel = calc(); dupLabel.choices[1].label = '−6x  SIN(3x²)';
    assert.equal(validateItem(dupLabel).reason, 'choices');
    assert.equal(validateItem({ ...calc(), correctId: 'e' }).reason, 'choices');
    for (const label of ['All of the above', 'None of these', 'Both A and B', 'Option C']) {
      const it = calc(); it.choices[3].label = label;
      assert.equal(validateItem(it).reason, 'choices', label);
    }
    assert.equal(validateItem({ ...calc(), explanation: 'Option A is right: the chain rule gives −6x sin(3x²).' }).reason, 'choices');
  });

  test('numeric value must be a JSON number, never an expression or a string', () => {
    for (const value of ['6', '2*3', null, 'Infinity']) {
      const it = chem(); it.answer.value = value;
      assert.equal(validateItem(it).reason, 'value', String(value));
    }
    const nan = chem(); nan.answer.value = Number.NaN;
    assert.equal(validateItem(nan).ok, false);
  });

  test('unit the answer reader can\'t read', () => {
    const it = chem(); it.answer.unit = '= 2 + mol';
    assert.equal(validateItem(it).reason, 'unit');
  });

  test('"$" as a unit is kept as dollars', () => {
    const it = { ...chem(), question: 'A $120 jacket is 40% off. How much do you pay?', explanation: '40% of 120 is 48, and 120 - 48 = 72, so you pay 72 dollars.' };
    delete it.hint;
    it.answer = { value: 72, unit: '$', tolerance: { abs: 0.01 } };
    const v = validateItem(it);
    assert.equal(v.ok, true, v.reason);
    assert.equal(v.item.answer.unit, 'dollars');
    assert.equal(validateItem({ ...it, question: 'A $120 jacket now costs $72. How much do you pay?' }).reason, 'leak');
  });

  test('a false equation in the explanation is refused', () => {
    assert.equal(validateItem({ ...chem(), explanation: `${chem().explanation} 2 × 3 = 7.` }).reason, 'false_math');
  });

  test('the explanation must state the keyed answer', () => {
    assert.equal(validateItem({ ...chem(), explanation: 'Oxygen is limiting, so 5 mol of water form.' }).reason, 'explanation');
    assert.equal(validateItem({ ...calc(), explanation: 'Use the chain rule: outside, then inside.' }).reason, 'explanation');
  });

  test('a stem that states its own answer is a leak', () => {
    assert.equal(validateItem({ ...chem(), question: 'Since 6 mol H₂O form, how many moles of water form when 6 mol H₂ react with 5 mol O₂?' }).reason, 'leak');
    assert.equal(validateItem({ ...calc(), question: 'Is −6x sin(3x²) the derivative of cos(3x²)? Which is the derivative?' }).reason, 'leak');
    // Given data that merely shares the number is not a leak (6 mol H₂ ≠ 6 mol H₂O).
    assert.equal(validateItem(chem()).ok, true);
  });

  test('never the student\'s own problem, never an earlier question reworded', () => {
    const own = { ...chem(), question: 'If 5 mol H2 react with 2 mol O2 to form water, how much water forms?', answer: { value: 4, unit: 'mol H₂O' }, explanation: 'Oxygen is limiting: 4 mol H₂O form.' };
    assert.equal(validateItem(own, { source: CHEM.source }).reason, 'source');
    const reordered = { ...chem(), question: 'How many moles of water form if 5 mol O₂ react with 6 mol H₂ to form water?' };
    assert.equal(validateItem(reordered, { avoid: [CHEM.item.question] }).reason, 'source');
    assert.ok(nearCopy('Differentiate sin(x²).', 'sin(x²) differentiate'));
    // The algebra problem 3(x − 2) = 12 (x = 6): an item quizzing that equation is dropped.
    const alg = { responseType: 'numeric', question: 'Solve 3(x − 2) = 12 for x.', answer: { value: 6, unit: '' }, explanation: 'Divide by 3 to get x − 2 = 4, so x = 6.', hint: 'Undo the multiplication first.' };
    assert.equal(validateItem(alg, { source: 'Solve 3(x − 2) = 12' }).reason, 'source');
  });

  test('a hint that gives the answer away is dropped, the item kept', () => {
    const r = validateItem({ ...chem(), hint: 'It comes to 6 mol H₂O.' });
    assert.equal(r.ok, true);
    assert.equal(r.item.hint, null);
    const c = validateItem({ ...calc(), hint: 'The answer is −6x sin(3x²).' });
    assert.equal(c.item.hint, null);
  });
});

describe('the model reply and the wire shape', () => {
  test('fromReply: the model\'s fields → the item validateItem takes', () => {
    assert.deepEqual(fromReply(itemFields(chem())), { ...chem(), answer: { ...chem().answer, tolerance: chem().answer.tolerance } });
    assert.deepEqual(fromReply(itemFields(calc())), { ...calc(), misconceptions: {} });
    assert.equal(validateItem(fromReply(itemFields(chem()))).ok, true);
    assert.equal(validateItem(fromReply(itemFields(calc()))).ok, true);
    // An empty hint is no hint; a missing number or key is refused, never guessed.
    assert.equal(validateItem(fromReply({ ...itemFields(chem()), hint: ' ' })).item.hint, null);
    assert.equal(validateItem(fromReply({ ...itemFields(chem()), numeric_value: null })).reason, 'value');
    assert.equal(validateItem(fromReply({ ...itemFields(calc()), key: null })).ok, false);
    assert.equal(validateItem(fromReply({ ...itemFields(calc()), option_c: null, option_d: null })).ok, false, 'two options');
    assert.equal(validateItem(fromReply({ ...itemFields(calc()), option_c: null })).item.choices.length, 3, 'a gap closes up');
  });

  test('misconceptions: only for wrong options, no markup, and they follow their option through the shuffle', () => {
    const wrong = ['a', 'b', 'c', 'd'].filter((id) => id !== calc().correctId);
    const fields = { ...itemFields(calc()), [`misconception_${calc().correctId}`]: 'not for the key', [`misconception_${wrong[0]}`]: 'Forgets the inside', [`misconception_${wrong[1]}`]: '<b>x</b>' };
    const v = validateItem(fromReply(fields)).item;
    assert.deepEqual(v.misconceptions, { [wrong[0]]: 'Forgets the inside' });
    const s = shuffleItem(v);
    const [[id, why]] = Object.entries(s.misconceptions);
    assert.equal(why, 'Forgets the inside');
    assert.equal(s.choices.find((c) => c.id === id).label, v.choices.find((c) => c.id === wrong[0]).label);
    assert.ok(!('misconceptions' in publicItem({ itemToken: 't', itemId: 'i', origin: 'practice', item: s, skill: CALC.skill })));
  });

  test('choices are shuffled server-side and re-lettered; the key follows its label', () => {
    const v = validateItem(calc()).item;
    const s = shuffleItem(v);
    assert.deepEqual(s.choices.map((c) => c.id), ['a', 'b', 'c', 'd']);
    assert.equal(s.choices.find((c) => c.id === s.correctId).label, '−6x sin(3x²)');
    assert.deepEqual(shuffleItem(v), s, 'deterministic');
  });

  test('the public item never carries the key, the explanation or the hint', () => {
    const v = shuffleItem(validateItem(calc()).item);
    const pub = publicItem({ itemToken: 's1.x', itemId: 'id', origin: 'practice', item: v, skill: CALC.skill });
    assert.deepEqual(Object.keys(pub).sort(), ['choices', 'genVersion', 'itemId', 'itemToken', 'origin', 'question', 'responseType', 'skill']);
    const num = validateItem(chem()).item;
    const pn = publicItem({ itemToken: 's1.x', itemId: 'id', origin: 'practice', item: num, skill: CHEM.skill });
    assert.equal(pn.unit, 'mol H₂O');
    assert.ok(!JSON.stringify(pn).includes('explanation') && !JSON.stringify(pn).includes('"answer"'));
  });
});

// 2026-12-20 real-model run (claude-haiku-4-5, "Biology, cell organelles"):
// 3 of 5 items were rejected as 'explanation' only because the explanation
// used the plural of a one-word label ("Lysosomes contain…" for "Lysosome").
describe('explanation names the label in the plural', () => {
  const { statesLabel } = require('../lib/practice/item');
  const organelle = (label, explanation) => ({
    responseType: 'single_choice',
    question: 'A plant cell is unable to break down waste proteins and damaged organelles. Which organelle is most likely not working?',
    choices: [{ id: 'a', label: 'Ribosome' }, { id: 'b', label }, { id: 'c', label: 'Golgi apparatus' }, { id: 'd', label: 'Smooth endoplasmic reticulum' }],
    correctId: 'b',
    explanation,
  });

  test('a plural (or -ies) explanation states a singular label', () => {
    assert.equal(statesLabel('Lysosomes contain digestive enzymes that break down waste.', 'Lysosome'), true);
    assert.equal(statesLabel('Centrioles organize the spindle fibers.', 'Centriole'), true);
    assert.equal(statesLabel('Golgi bodies package proteins.', 'Golgi body'), true);
    assert.equal(statesLabel('Mitochondria make ATP.', 'Lysosome'), false);
    const r = validateItem(organelle('Lysosome', 'Lysosomes contain digestive enzymes that break down waste materials, damaged proteins, and old organelles.'));
    assert.equal(r.ok, true, JSON.stringify(r));
  });

  test('a hint that names the plural of the answer is still dropped', () => {
    const r = validateItem({ ...organelle('Lysosome', 'Lysosomes contain digestive enzymes that break down waste materials.'), hint: 'Think about lysosomes.' });
    assert.equal(r.ok, true, JSON.stringify(r));
    assert.equal(r.item.hint, null);
  });
});
