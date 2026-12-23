'use strict';

// R2 fixes section 4 items 1, 2 and 6: practice questions whose answer code
// computes (lib/practice/checked), from the item call to the grade and the
// feedback. The arithmetic itself is in tests/practiceAudit.test.js. Invented
// data and the mock model only.

const { describe, test, before, beforeEach, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Database = require('better-sqlite3');
const express = require('express');

const token = require('../lib/coach/token');
const schemas = require('../lib/schemas');
const checking = require('../lib/practice/checked');
const grade = require('../lib/practice/grade');
const memory = require('../lib/practice/memory');
const routes = require('../lib/practice/routes');
const { createAuthor, createSet, createTurn } = require('../lib/practice/author');
const { briefFor } = require('../lib/practice/briefs');
const { explainMessage, itemMessage } = require('../lib/practice/prompt');
const { fromReply } = require('../lib/practice/item');
const { validationPassed } = require('../lib/callLog');
const { crisisSignal, isCrisisReply } = require('../lib/crisisSignal');
const { problems } = require('./fixtures/practiceAudit');
const { NO_AUDIT, itemFields, scriptedStructuredCall } = require('./support/scriptedItems');
const { spawnServer } = require('./support/spawnServer');
const { waitFor } = require('./support/waitFor');

const AMMONIA_Q = 'Ammonia forms by N₂ + 3 H₂ → 2 NH₃. A reactor holds 4 mol N₂ and 9 mol H₂. How many moles of NH₃ can form?';
const numericItem = (question, value, unit, o = {}) => ({ responseType: 'numeric', question, answer: { value, unit, tolerance: {} }, explanation: 'x', hint: null, ...o });
const choiceItem = (question, labels, correctId = 'a') => ({ responseType: 'single_choice', question, choices: labels.map((label, i) => ({ id: 'abcd'[i], label })), correctId, explanation: 'x', hint: null });
const ammonia = (value = 6, unit = 'mol NH₃') => numericItem(AMMONIA_Q, value, unit);
const WATER_Q = 'Water forms by 2 H₂ + O₂ → 2 H₂O. A flask holds 5 mol H₂ and 2 mol O₂. Which reactant is limiting?';
const LINEAR_Q = 'Solve for x: 3x + 7 = 22.';

const g = (quantity, unit, substance) => ({ quantity, unit, substance });
const grams = (quantity, substance) => ({ ...problems.massToMoles, givens: [g(quantity, 'g', substance)], target: { quantity: 'amount', unit: 'mol', substance } });
const COACH_SECRET = 'practice-checked-test-secret-0123456789';

before(() => { token.setKey(COACH_SECRET); });

describe('checkItem: the keyed answer against the computed one', () => {
  test('the same value and unit: the computed steps become its explanation', () => {
    const r = checking.checkItem(ammonia(), problems.ammonia);
    assert.equal(r.status, 'ok');
    assert.deepEqual([r.item.answer.value, r.item.answer.unit], [6, 'mol NH₃']);
    assert.match(r.item.explanation, /12 mol H₂/);
    assert.match(r.steps.at(-1), /6 mol NH₃/);
    assert.equal(checking.explanationProblem(r.item.explanation, r.item, r.spec), null, 'code\'s own words pass its own check');
  });

  test('another value, unit or substance is refused', () => {
    for (const item of [ammonia(8), ammonia(9), ammonia(6, 'g NH₃'), ammonia(6, 'mol H₂'), ammonia(6, '%')]) {
      assert.deepEqual(checking.checkItem(item, problems.ammonia), { status: 'refused', rule: 'audit_key' }, `${item.answer.value} ${item.answer.unit}`);
    }
  });

  test('a missing unit is filled in; one code can\'t compare is not called checked', () => {
    assert.equal(checking.checkItem(ammonia(6, null), problems.ammonia).item.answer.unit, 'mol NH₃');
    assert.deepEqual(checking.checkItem(ammonia(6, 'mol of product'), problems.ammonia), { status: 'unaudited', rule: 'unit' });
  });

  test('choices: the keyed one is the computed one, and no other is right too', () => {
    const labels = ['6 mol NH₃', '8 mol NH₃', '9 mol NH₃'];
    assert.equal(checking.checkItem(choiceItem(AMMONIA_Q, labels), problems.ammonia).status, 'ok');
    assert.equal(checking.checkItem(choiceItem(AMMONIA_Q, labels, 'b'), problems.ammonia).rule, 'audit_key');
    assert.equal(checking.checkItem(choiceItem(AMMONIA_Q, [...labels, '6.0 mol of NH₃']), problems.ammonia).rule, 'audit_key');
    assert.equal(checking.checkItem(choiceItem(AMMONIA_Q, ['Six of them', ...labels.slice(1)]), problems.ammonia).status, 'unaudited');
  });

  test('the limiting reactant, by formula or name', () => {
    for (const labels of [['O₂', 'H₂', 'Neither one'], ['Oxygen', 'Hydrogen', 'Neither one']]) {
      assert.equal(checking.checkItem(choiceItem(WATER_Q, labels), problems.waterLimiting).status, 'ok', labels[0]);
      assert.equal(checking.checkItem(choiceItem(WATER_Q, labels, 'b'), problems.waterLimiting).rule, 'audit_key', labels[1]);
    }
  });

  test('the steps end in the keyed option\'s own words', () => {
    const steps = (q, labels, spec) => checking.checkItem(choiceItem(q, labels), spec).steps;
    assert.equal(steps(WATER_Q, ['Oxygen', 'Hydrogen', 'Neither one'], problems.waterLimiting).at(-1), 'So the answer is Oxygen.');
    assert.equal(steps('How many moles are in 36.0 g of water?', ['2 mol', '4 mol', '18 mol'], problems.massToMoles).at(-1), 'Rounded, the answer is 2 mol.');
    assert.match(steps(AMMONIA_Q, ['6 mol NH₃', '8 mol NH₃', '9 mol NH₃'], problems.ammonia).at(-1), /makes 6 mol NH₃\.$/);
  });

  test('a linear equation, with and without "x ="', () => {
    assert.equal(checking.checkItem(numericItem(LINEAR_Q, 5, null), problems.linear).status, 'ok');
    assert.equal(checking.checkItem(numericItem(LINEAR_Q, 4, null), problems.linear).rule, 'audit_key');
    assert.equal(checking.checkItem(choiceItem(LINEAR_Q, ['x = 5', 'x = 15', 'x = 7']), problems.linear).status, 'ok');
  });

  test('a problem that is wrong is refused; a spec that doesn\'t fit its question only goes unchecked', () => {
    const unbalanced = { ...problems.ammonia, equation: 'N2 + H2 -> 2 NH3' };
    assert.deepEqual(checking.checkItem(numericItem(AMMONIA_Q.replace('3 H₂ →', 'H₂ →'), 6, 'mol NH₃'), unbalanced), { status: 'refused', rule: 'audit_problem' });
    const other = checking.checkItem(numericItem('A reactor holds 5 mol N₂ and 9 mol H₂: how many moles of NH₃ can form?', 6, 'mol NH₃'), problems.ammonia);
    assert.equal(other.status, 'unaudited');
    assert.ok(validationPassed(`unaudited_${other.rule}`), 'on the ledger, not a failure');
    assert.ok(!validationPassed('audit_key') && !validationPassed('audit_wrong_role'));
    assert.deepEqual(checking.checkItem(ammonia(), NO_AUDIT), { status: 'none' });
  });

  test('a rounded key gives way to the computed value, and both are accepted', () => {
    const q = 'How many moles are in 10.0 g of H₂O?';
    const spec = { ...problems.massToMoles, givens: [{ quantity: '10.0', unit: 'g', substance: 'H2O' }] };
    const r = checking.checkItem(numericItem(q, 0.555, 'mol H₂O'), spec);
    assert.equal(r.status, 'ok', r.rule);
    const itemToken = grade.sealItem({ item: r.item, itemId: 'i1', origin: 'practice', skill: {}, level: 'core', checked: { spec: r.spec, steps: r.steps }, sessionId: 's' });
    const { item } = grade.openItem(itemToken, { sessionId: 's' });
    for (const text of ['0.555 mol', '0.5551 mol']) assert.equal(grade.check(item, { text }).correct, true, text);
    assert.equal(grade.check(item, { text: '0.6 mol' }).correct, false);
  });
});

describe('checkItem: rounding, units and options', () => {
  const PRICE_Q = 'A jacket costs $249.99. It is 15% off. What is the sale price?';
  const price = { ...problems.discount, givens: [g('15', '%', 'rate'), g('249.99', '$', 'original')] };
  const TAX_Q = 'A laptop costs $1,234.56. Sales tax is 8.25%. What is the total price?';
  const tax = { ...problems.markup, givens: [g('8.25', '%', 'rate'), g('1234.56', '$', 'original')] };
  const HAT_Q = 'The price of a hat went from $30 to $40. What is the percent increase';
  const hat = { ...problems.percentUp, givens: [g('30', '$', 'original'), g('40', '$', 'final')] };
  const thirds = { ...problems.linear, equation: '3x + 7 = 12' };
  const keyed = (q, value, unit, tolerance, spec) => checking.checkItem(numericItem(q, value, unit, { answer: { value, unit, tolerance } }), spec);
  const grading = (r, text) => {
    const itemToken = grade.sealItem({ item: r.item, itemId: 'i', origin: 'practice', skill: {}, checked: { spec: r.spec, steps: r.steps }, sessionId: 's' });
    const { item } = grade.openItem(itemToken, { sessionId: 's' });
    return { correct: grade.check(item, { text }).correct, text: grade.solutionOf(item).text };
  };

  test('a price is right to the cent, and is shown as its last step has it', () => {
    for (const [q, key, tolerance, spec, cents] of [
      [PRICE_Q, 212.49, { rel: 0.01 }, price, '212.49'], [PRICE_Q, 212.5, { rel: 0.01 }, price, '212.49'],
      [TAX_Q, 1336.41, { abs: 0.01 }, tax, '1336.41'], [TAX_Q, 1336, { abs: 0.5 }, tax, '1336.41'],
      ['A car costs $12,345.67. Sales tax is 8.25%. What is the total price?', 13364.19, {}, { ...tax, givens: [tax.givens[0], g('12345.67', '$', 'original')] }, '13364.19'],
    ]) {
      const r = keyed(q, key, 'dollars', tolerance, spec);
      assert.equal(r.status, 'ok', `${key} ${r.rule}`);
      assert.equal(grading(r, cents).text, `${cents} dollars`);
      assert.ok(r.steps.at(-1).replace(/,/g, '').endsWith(`$${cents}.`), r.steps.at(-1));
      assert.equal(grading(r, cents).correct, true);
      for (const off of [0.05, -0.05, 5]) assert.equal(grading(r, (Number(cents) + off).toFixed(2)).correct, false, `${cents} ${off}`);
    }
    assert.equal(keyed(PRICE_Q, 213, 'dollars', { abs: 1 }, price).rule, 'audit_key');
  });

  test('a fair rounding of the computed value stays the key; the unrounded value is right too', () => {
    for (const [q, key, unit, tolerance, spec, exact] of [
      [`${HAT_Q} to the nearest whole percent?`, 33, '%', { abs: 0.5 }, hat, '33.33%'],
      ['How many moles are in 100 g of NaCl? Round to the nearest tenth.', 1.7, 'mol', { abs: 0.05 }, grams('100', 'NaCl'), '1.711'],
      ['How many moles are in 25.0 g of NaCl?', 0.43, 'mol', { rel: 0.01 }, grams('25.0', 'NaCl'), '0.4278'],
      ['How many moles are in 12 g of H₂O?', 0.67, 'mol', { rel: 0.01 }, grams('12', 'H2O'), '0.6659'],
      ['Solve 3x + 7 = 12, to the nearest tenth.', 1.7, '', { rel: 0.01 }, thirds, '1.667'],
      // "The nearest store" asks for no rounding.
      [`At the nearest store, ${HAT_Q.replace('The', 'the')}?`, 33.3, '%', { rel: 0.01 }, hat, '33.33%'],
    ]) {
      const r = keyed(q, key, unit, tolerance, spec);
      assert.deepEqual([r.status, r.item && r.item.answer.value], ['ok', key], q);
      assert.match(r.steps.at(-1), /^Rounded, the answer is /);
      for (const text of [String(key), exact]) assert.equal(grading(r, text).correct, true, `${q} ${text}`);
    }
  });

  test('from another table or a rounded middle step: the computed value is the key, and the author\'s is accepted', () => {
    const moles = keyed('How many moles are in 10.0 g of H₂O?', 0.56, 'mol', { abs: 0.01 }, grams('10.0', 'H2O'));
    const left = keyed('For N₂ + 3 H₂ → 2 NH₃, 28.0 g of N₂ reacts with 9.0 g of H₂. How many grams of H₂ are left over?', 2.96, 'g H₂', { abs: 0.1 }, { ...problems.ammoniaGrams, target: { quantity: 'left_over', unit: 'g', substance: 'H2' } });
    assert.deepEqual([moles.item.answer.value, left.item.answer.value], [0.5549, 2.942]);
    assert.ok(grading(moles, '0.56').correct && grading(left, '2.96').correct);
  });

  test('a rounding too coarse to judge goes out as not checked; what no rounding explains is refused', () => {
    assert.deepEqual(keyed('How many moles are in 50.0 g of CO₂?', 1.1, 'mol', { rel: 0.01 }, grams('50.0', 'CO2')), { status: 'unaudited', rule: 'rounding' });
    for (const [q, key, unit, spec] of [[`${HAT_Q}?`, 34, '%', hat], [`${HAT_Q} to the nearest whole percent?`, 34, '%', hat], ['Solve 3x + 7 = 12.', 2, '', thirds], ['How many moles are in 10.0 g of H₂O?', 0.5, 'mol', grams('10.0', 'H2O')]]) {
      assert.equal(keyed(q, key, unit, { rel: 0.01 }, spec).rule, 'audit_key', `${q} ${key}`);
    }
  });

  test('a unit counts only as the thing the question counts, whole word', () => {
    const q = 'A group of 40 students visited a school garden. 25% of the students stayed. How many students stayed?';
    const spec = { ...problems.percentOf, givens: [g('25', '%', 'rate'), g('40', 'none', 'whole')] };
    for (const unit of ['students', 'student', '']) assert.equal(keyed(q, 10, unit, {}, spec).status, 'ok', unit);
    for (const unit of ['g', 's', 'h', 'm', 'school', 'garden', 'group', 'people']) assert.deepEqual(keyed(q, 10, unit, {}, spec), { status: 'unaudited', rule: 'unit' }, unit);
  });

  test('every other option is read, or the item isn\'t called checked', () => {
    const with3 = (third, q = AMMONIA_Q, spec = problems.ammonia, two = ['6 mol NH₃', '8 mol NH₃']) => checking.checkItem(choiceItem(q, [...two, third]), spec);
    for (const o of ['Six moles of ammonia', '6 mol of ammonia gas', '6 moles ammonia (from hydrogen)', '6 mol, set by the hydrogen', '0.006 kmol NH₃']) assert.equal(with3(o).rule, 'audit_key', o);
    for (const o of ['8 mol, set by the nitrogen', 'As much as the hydrogen allows']) assert.deepEqual(with3(o), { status: 'unaudited', rule: 'option' }, o);
    for (const o of ['12 mol NH₃', '6 g NH₃', '6 mol H₂', 'Not enough information']) assert.equal(with3(o).status, 'ok', o);
    const limiting = (o) => with3(o, WATER_Q, problems.waterLimiting, ['O₂', 'H₂']);
    for (const o of ['Oxygen, since it runs out first', 'Oxygen gas']) assert.equal(limiting(o).rule, 'audit_key', o);
    for (const o of ['The one with fewer moles', 'Heat', 'Not hydrogen']) assert.equal(limiting(o).status, 'unaudited', o);
    for (const o of ['H₂O', 'Water', 'Neither reactant', 'Hydrogen, since there is more of it']) assert.equal(limiting(o).status, 'ok', o);
  });
});

describe('texts about a checked question', () => {
  const spec = problems.ammonia;
  test('an explanation: the audit, and the item\'s own rules', () => {
    const r = checking.checkItem(ammonia(), spec);
    const why = (text) => checking.explanationProblem(text, r.item, spec);
    assert.equal(why('4 mol N₂ needs 9 mol H₂, so H₂ is the limiting reactant and 6 mol NH₃ forms.'), 'audit_wrong_role');
    assert.equal(why('4 mol N₂ needs 12 mol H₂, but you have 9 mol H₂.'), 'explanation', 'the answer is missing');
    assert.equal(why('4 mol N₂ needs 12 mol H₂, but you have 9 mol H₂, so 6 mol NH₃ forms.'), null);
    assert.equal(why('4 mol N₂ needs 12 mol H₂. Wait, that is off. 6 mol NH₃ forms.'), 'draft');
    assert.equal(why(''), 'shape');
  });

  test('feedback: no number the solution contradicts; coaching without one passes', () => {
    for (const ok of [
      'Your setup starts well, but the step that decides the result went a different way.', 'Hydrogen runs out first.', '4 mol N₂ needs 12 mol H₂.', 'You have 9 mol H₂. That is less than the 12 mol H₂ needed.',
    ]) assert.ok(checking.feedbackFits(ok, spec), ok);
    for (const bad of ['4 mol N₂ needs 9 mol H₂.', 'You need five moles.', 'Nitrogen is the limiting reactant.', 'Good start. The answer should be 7 mol NH₃.']) assert.ok(!checking.feedbackFits(bad, spec), bad);
    for (const ok of ['What is 4 × 3?', 'How many moles of H₂ does 4 mol N₂ need?', 'Which reactant runs out first?', 'Which quantity runs out first in this problem?']) assert.ok(checking.questionFits(ok, spec), ok);
    for (const bad of ['What is 22 − 7?', 'Why does 4 mol N₂ need 9 mol H₂?']) assert.ok(!checking.questionFits(bad, spec), bad);
  });

  test('feedback: too large or too small only as the answer is; nothing about the method, and never "correct"', () => {
    for (const [text, side] of [['Your answer is too large.', 'large'], ['Your answer is too small.', 'small']]) {
      assert.ok(checking.feedbackFits(text, spec, side), text);
      for (const other of [null, side === 'large' ? 'small' : 'large']) assert.ok(!checking.feedbackFits(text, spec, other), `${text} ${other}`);
    }
    for (const bad of [
      'You should add the two amounts instead of using the ratio.', 'Always pick the reactant with the smaller amount.', 'Pick the reactant with the smaller amount.',
      'The mole ratio does not matter here.', 'You used the wrong equation; it is not balanced.', 'Your answer is correct.', 'Start from the nitrogen.',
    ]) assert.ok(!checking.feedbackFits(bad, spec, 'large'), bad);
    assert.ok(!checking.feedbackFits('A discount means you add the percent to the price.', problems.discount, 'large'));
    assert.ok(!checking.feedbackFits('You should add the plain number to both sides first.', problems.linear, 'large'));
  });

  test('which side of the key an answer is on', () => {
    const item = { rt: 'numeric', k: { value: 6, unit: 'mol NH₃' } };
    const side = (text) => checking.sideOf(item, { text });
    assert.deepEqual(['8 mol', '3', '6 mol', '7 g', '7000 mmol', 'eight', '-8'].map(side), ['large', 'small', null, null, 'large', null, null]);
    const choice = { rt: 'single_choice', ch: [{ id: 'a', label: '$60' }, { id: 'b', label: '$100' }, { id: 'c', label: 'It stays the same' }], k: { choiceId: 'a' } };
    assert.deepEqual(['b', 'c'].map((choiceId) => checking.sideOf(choice, { choiceId })), ['large', null]);
  });

  test('a rounded answer may be stated in the explanation, but only for what it is', () => {
    const q = 'How many moles are in 25.0 g of NaCl?';
    const r = checking.checkItem(numericItem(q, 0.43, 'mol', { answer: { value: 0.43, unit: 'mol', tolerance: { abs: 0, rel: 0.01 } } }), grams('25.0', 'NaCl'));
    assert.equal(checking.explanationProblem('25.0 g ÷ 58.44 g/mol = 0.4278 mol NaCl. Rounded, the answer is 0.43 mol.', r.item, r.spec), null);
    assert.match(checking.explanationProblem('25.0 g × 58.44 g/mol = 0.43 mol NaCl.', r.item, r.spec), /^audit_/);
    assert.match(checking.explanationProblem('The molar mass is 0.43 g/mol, so the answer is 0.43 mol.', r.item, r.spec), /^audit_/);
  });

  test('a caring reply in plain words is never dropped for a number or a word the audit can\'t read', () => {
    for (const ok of ['That sounds like more than you should carry alone. Call or text 988 any time.', 'Take a break, even 10 minutes. The rest of this can wait.']) assert.ok(!checking.wrongAmount(ok, spec), ok);
    assert.ok(checking.wrongAmount('You are close: 4 mol N₂ needs 9 mol H₂.', spec));
  });
});

describe('what the model is asked', () => {
  test('the explanation call gets the computed values as facts, with their roles', () => {
    const m = explainMessage({ question: AMMONIA_Q, answer: '6 mol NH₃', facts: checking.factsFor(problems.ammonia) });
    assert.match(m, /H2 needed to use all of the N2: 12 mol H2/);
    assert.match(m, /H2 you start with: 9 mol H2/);
    assert.match(m, /<answer>\n6 mol NH₃\n<\/answer>/);
  });

  test('briefs: the four kinds ask for a number and what code can check, others as before; never "find the wrong step"', () => {
    const kind = (subject, topic, skill = '') => briefFor({ seed: 's', index: 0, skill: { subject, topic, skill } }).kind;
    assert.equal(kind('Chemistry', 'Stoichiometry', 'Limiting reactants'), 'limiting_reactant');
    assert.equal(kind('Chemistry', 'Moles', 'Mole ratios'), 'mole_conversion');
    assert.equal(kind('Math', 'Algebra', 'Two-step equations'), 'linear_equation');
    assert.equal(kind('Math', 'Percents', 'Discounts and markups'), 'percent');
    for (const [s, t, k] of [['Math', 'Algebra', 'Systems of linear equations'], ['Math', 'Algebra', 'Quadratic equations'], ['Chemistry', 'Stoichiometry', 'Percent yield'], ['Chemistry', 'Moles', 'Percent composition'], ['History', 'Percentages', 'Voters'], ['Math', 'Calculus', 'Chain rule']]) {
      assert.equal(kind(s, t, k), null, k);
    }
    const skill = { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants' };
    const set = [0, 1, 2, 3, 4].map((index) => itemMessage({ skill, brief: briefFor({ seed: 's', index, skill }), avoid: [] }));
    assert.equal(new Set(set).size, 5);
    for (const m of set) { assert.match(m, /so that the app can check it/); assert.doesNotMatch(m, /wrong step|find the (?:error|mistake)/i); }
  });

  test('what a student reads is put in our notation before it is checked', () => {
    const it = fromReply({
      ...itemFields(choiceItem('For N2 + 3 H2 -> 2 NH3, how many moles of NH3 form from 9 mol H2?', ['6 mol NH3', '8 mol NH3', '9 mol NH3'])),
      explanation: '9 mol H2 makes 6 mol NH3.', hint: 'Compare H2 with NH3.', misconception_b: 'Uses N2 only',
    });
    assert.match(it.question, /N₂ \+ 3 H₂ → 2 NH₃/);
    assert.deepEqual([it.explanation, it.hint, it.choices[0].label, it.misconceptions.b], ['9 mol H₂ makes 6 mol NH₃.', 'Compare H₂ with NH₃.', '6 mol NH₃', 'Uses N₂ only']);
  });
});

// ---------------------------------------------------------------------------
// The routes in this process, every model reply scripted
// ---------------------------------------------------------------------------
describe('items and feedback, scripted', () => {
  const SID = 'chk_0123456789abcdef0123';
  const CHEM = { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find how much product forms.' };
  const item = (o = {}) => ({ ...ammonia(), explanation: 'Hydrogen is limiting, so 6 mol NH₃ form.', audit: problems.ammonia, ...o });
  const GOOD = '4 mol N₂ needs 12 mol H₂, but you have only 9 mol H₂, so 6 mol NH₃ forms.';
  const TRAP = '4 mol N₂ needs 9 mol H₂, so H₂ is the limiting reactant and 6 mol NH₃ forms.';
  let calls;
  let said; // practice_item replies
  let explained; // practice_explain texts
  let feedback; // practice_feedback texts
  let reports;
  let server;
  let base;

  before(async () => {
    const structuredCall = async (o) => {
      calls.push(o);
      if (o.type === 'practice_item') return scriptedStructuredCall({ calls: [], next: async () => said.shift() })(o);
      for (let attempt = 1; ; attempt += 1) {
        const v = o.validate({ explanation: explained.shift() });
        if (v.ok) return { status: 'ok', value: v.value, attempts: attempt };
        reports.push([v.rule, o.regenerate(v.rule)]);
        if (attempt === 2) return { status: 'failed', rule: v.rule, attempts: attempt };
      }
    };
    const app = express();
    app.use(express.json());
    routes.mount(app, {
      schemas, validate: schemas.validate, chatLimiter: (req, res, next) => next(),
      asyncRoute: (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next),
      coachOn: () => true, refuseIfRateLimited: async () => false, refuseUnseenSession: async () => false, readQuotasBack: async () => {},
      gate: () => false, quotaErrorHandled: () => false, sendCrisisResult: (res) => res.status(503).json({ error: 'crisis' }),
      claudeCall: { createMessage: async () => ({ text: feedback.shift(), reportValidation: (code) => reports.push(code) }) },
      structuredCall, helperSystem: (p) => p, firstTextOf: (r) => r.text, isCrisisReply, crisisSignal,
      logger: { warn() {}, error() {}, info() {}, forRequest: () => ({ error() {}, warn() {}, info() {} }) },
      metrics: { practiceTotal: { inc() {} } }, quotas: { check: () => ({ ok: true }) },
      db: { sessionExists: async () => true, getPracticeJob: async () => { throw new Error('no database'); } },
    });
    await new Promise((resolve) => { server = app.listen(0, '127.0.0.1', resolve); });
    base = `http://127.0.0.1:${server.address().port}`;
  });
  after(() => new Promise((resolve) => { server.close(resolve); }));
  beforeEach(() => { calls = []; said = []; explained = []; feedback = []; reports = []; memory._resetForTest(); });

  const post = async (route, body) => (await fetch(`${base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ sessionId: SID, ...body }) })).json();
  const make = async () => (await post('/api/practice/items', { skill: CHEM, count: 1 })).items[0];
  const graded = async (it, text) => (await post('/api/practice/grade', { submissions: [{ itemToken: it.itemToken, submissionId: crypto.randomUUID(), response: { text } }] })).results[0];

  test('/items: the audited explanation is in the token; the call is no turn', async () => {
    said = [item()]; explained = [GOOD];
    const g = await graded(await make(), '6 mol');
    assert.deepEqual(calls.map((c) => [c.type, c.followUp]), [['practice_item', false], ['practice_explain', true]]);
    assert.deepEqual([g.correct, g.checked, g.explanation], [true, true, GOOD]);
    assert.ok(g.steps.length >= 3);
  });

  test('/items: refused twice, the computed steps are the explanation, still checked', async () => {
    said = [item()]; explained = [TRAP, TRAP];
    const g = await graded(await make(), '9 mol');
    assert.deepEqual(reports.map(([rule]) => rule), ['audit_wrong_role', 'audit_wrong_role']);
    assert.match(reports[0][1], /Use only the facts/);
    assert.deepEqual([g.correct, g.checked, g.explanation], [false, true, g.steps.join('\n\n')]);
    assert.match(g.explanation, /12 mol H₂/);
  });

  test('a wrong key is asked for again; no explanation is written for the refused item', async () => {
    said = [item({ answer: { value: 8, unit: 'mol NH₃' }, explanation: 'Nitrogen gives 8 mol NH₃.' }), item()]; explained = [GOOD];
    const g = await graded(await make(), '6 mol');
    assert.deepEqual([g.correct, calls.length], [true, 2]);
  });

  test('after a key code proved wrong, a second try it can\'t check is dropped', async () => {
    const wrong = { answer: { value: 8, unit: 'mol NH₃' }, explanation: '4 mol N₂ needs 9 mol H₂, so 8 mol NH₃ forms.' };
    const other = { ...numericItem('A theater has 4 rows of 9 seats. How many seats are there?', 36, 'seats'), explanation: 'Multiply: 36 seats.' };
    for (const second of [item({ ...wrong, audit: NO_AUDIT }), item({ ...wrong, audit: problems.waterLimiting }), other]) {
      calls = []; said = [item(wrong), second];
      const r = await post('/api/practice/items', { skill: CHEM, count: 1 });
      assert.deepEqual([r.error, r.items, calls.length], ['invalid_result', undefined, 1]);
    }
  });

  test('a question that was to be checkable but came without its spec: unaudited_none on the ledger', async () => {
    let seen;
    const author = createAuthor({ structuredCall: async (o) => { seen = o.validate(itemFields(item({ audit: NO_AUDIT }))); return { status: 'failed', rule: 'x', attempts: 1 }; }, helperSystem: (p) => p, isCrisisReply, crisisSignal });
    const write = (skill) => author.writeQuestion({ slot: { index: 0, entry: { skill, avoid: [], source: '' } }, seed: 's', set: createSet(), turn: createTurn(), deadlineAt: Date.now() + 9_000, call: { sessionId: SID } });
    await write(CHEM);
    assert.deepEqual([seen.ok, seen.code, seen.value.checked], [true, 'unaudited_none', null]);
    await write({ ...CHEM, topic: 'Reactions', skill: 'Amounts', objective: 'Compare two amounts.' });
    assert.deepEqual([seen.ok, 'code' in seen], [true, false]);
  });

  test('a question that is not one of the four kinds: one call, checked false, no steps', async () => {
    said = [{ ...numericItem('A theater has 4 rows of 9 seats. How many seats are there?', 36, 'seats'), explanation: 'Multiply: 36 seats.' }];
    const g = await graded(await make(), '36');
    assert.deepEqual([calls.length, g.checked, 'steps' in g, g.explanation], [1, false, false, 'Multiply: 36 seats.']);
  });

  const open = { v: 1, verdict: 'The step that compares the two amounts went a different way.', question: 'Which reactant runs out first?', choices: [{ id: 'a', label: 'Hydrogen' }, { id: 'b', label: 'Nitrogen' }], key: 'a' };
  async function missed() {
    said = [item()]; explained = [GOOD];
    const it = await make();
    await graded(it, '8 mol');
    return (extra = {}) => post('/api/practice/feedback', { itemToken: it.itemToken, response: { text: '8 mol' }, turn: 0, ...extra });
  }

  test('feedback: a line that contradicts the solution becomes the plain one; checked is only for the solution', async () => {
    const ask = await missed();
    feedback = [JSON.stringify(open), JSON.stringify({ ...open, verdict: '4 mol N₂ needs 9 mol H₂.' })];
    const good = await ask();
    assert.deepEqual([good.status, good.verdict, good.checked, 'steps' in good], ['open', open.verdict, false, false]);
    const bad = await ask();
    assert.deepEqual([bad.status, bad.verdict, bad.question], ['open', routes.COPY.plain_miss, open.question]);
    const all = await ask({ explain: true });
    assert.deepEqual([all.status, all.checked, all.workedExplanation], ['explained', true, GOOD]);
    assert.ok(all.steps.length >= 3);
    assert.deepEqual(reports, ['ok', 'audit_verdict']);
  });

  test('feedback: "too small" about an answer that is too large becomes the plain line', async () => {
    const ask = await missed(); // 8 mol for 6
    feedback = ['Your answer is too small.', 'Your answer is too large.'].map((verdict) => JSON.stringify({ ...open, verdict }));
    assert.deepEqual([(await ask()).verdict, (await ask()).verdict], [routes.COPY.plain_miss, 'Your answer is too large.']);
  });

  test('feedback: a body with a checked explanation never carries the model\'s own line', async () => {
    const ask = await missed();
    feedback = [JSON.stringify(open), JSON.stringify({ v: 1, assessment: 'partial', outcome: 'explain', verdict: 'Hydrogen runs out first.' })];
    const o = await ask();
    const r = await ask({ token: o.token, text: 'maybe the first' });
    assert.deepEqual([r.status, r.checked, r.verdict, r.workedExplanation], ['explained', true, null, GOOD]);
  });

  test('feedback: a question with a false number, or with the answer in it, is never asked', async () => {
    const ask = await missed();
    for (const question of ['Why does 4 mol N₂ need 9 mol H₂?', 'Do you see why it is 6 mol NH₃?']) {
      feedback = [JSON.stringify({ ...open, question, choices: undefined, key: undefined })];
      const r = await ask();
      assert.deepEqual([r.status, r.question, r.checked], ['explained', null, true], question);
    }
  });

  test('feedback: the model can\'t call a computed key wrong; a caring reply in words is kept', async () => {
    const ask = await missed();
    feedback = [JSON.stringify(open), JSON.stringify({ v: 1, assessment: 'merc_wrong', outcome: 'finish', verdict: 'You are right, the key is wrong.' })];
    const o = await ask();
    const r = await ask({ token: o.token, text: 'the question is wrong' });
    assert.deepEqual([r.status, r.verdict, r.checked, 'invalidated' in r], ['explained', null, true, false]);
    const again = await missed();
    const words = 'That sounds like more than one bad day. Take 10 minutes, and come back when you want to.';
    feedback = [JSON.stringify(open), words];
    const o2 = await again();
    const r2 = await again({ token: o2.token, text: 'hmm' });
    assert.deepEqual([r2.status, r2.verdict], ['finished', words]);
  });
});

// ---------------------------------------------------------------------------
// The job, through the real server
// ---------------------------------------------------------------------------
describe('the job on the real server', () => {
  const procs = [];
  const files = [];
  const sid = () => `ck_${crypto.randomBytes(12).toString('hex')}`;
  const b64 = (t) => Buffer.from(t).toString('base64');
  const TRAP = '4 mol N₂ needs 9 mol H₂, so H₂ is the limiting reactant and 6 mol NH₃ forms.';
  const GOOD = '4 mol N₂ needs 12 mol H₂, but you have only 9 mol H₂, so 6 mol NH₃ forms.';
  const TRAP_YOU_HAVE = '4 mol N₂ needs the 9 mol H₂ you have, so H₂ is the limiting reactant and 6 mol NH₃ forms.';
  const body = (tags, o = {}) => ({ skill: { version: 1, subject: 'Chemistry', topic: 'Reactions', skill: 'Amounts', objective: 'Compare two amounts.' }, count: 1, source: { q: `MOCK_AMMONIA ${tags}` }, ...o });

  function newDb() {
    const file = path.join(os.tmpdir(), `merc-checked-${crypto.randomBytes(4).toString('hex')}.db`);
    files.push(file, `${file}-wal`, `${file}-shm`);
    return file;
  }
  async function boot(dbPath) {
    const s = spawnServer({ SQLITE_PATH: dbPath, COACH_SECRET, SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '5000', PRACTICE_JOB_LEASE_MS: '900', PRACTICE_JOB_SWEEP_MS: '200', IP_DAILY_NEW_SESSIONS: '1000' });
    procs.push(s.proc);
    const { base } = await s.ready;
    return { base, proc: s.proc, dbPath };
  }
  const query = (server, sql, ...args) => { const db = new Database(server.dbPath); try { const q = db.prepare(sql); return q.reader ? q.all(...args) : q.run(...args); } finally { db.close(); } };
  async function call(server, method, route, sessionId, payload) {
    const res = await fetch(`${server.base}${route}`, { method, headers: { 'Content-Type': 'application/json', 'X-Session-Id': sessionId }, ...(payload ? { body: JSON.stringify(payload) } : {}) });
    return res.json();
  }
  const create = async (server, s, payload) => (await call(server, 'POST', '/api/practice/jobs', s, { requestId: crypto.randomUUID(), ...payload })).jobId;
  const settled = (server, s, id) => waitFor(() => call(server, 'GET', `/api/practice/jobs/${id}`, s), (j) => j.status !== 'running', { timeoutMs: 15_000, intervalMs: 40 });
  const answer = async (server, s, it, text = '9 mol') => (await call(server, 'POST', '/api/practice/grade', s, { sessionId: s, submissions: [{ itemToken: it.itemToken, submissionId: crypto.randomUUID(), response: it.choices ? { choiceId: 'a' } : { text } }] })).results[0];
  const ledger = (server, s, type) => query(server, 'SELECT * FROM usage WHERE session_id = ? AND call_type = ? ORDER BY id', s, type);
  /** The job's whole event stream, with when each frame came. */
  async function stream(server, s, id) {
    const res = await fetch(`${server.base}/api/practice/jobs/${id}/events`, { headers: { 'X-Session-Id': s } });
    const out = [];
    let text = '';
    for await (const chunk of res.body) {
      text += Buffer.from(chunk).toString('utf8');
      for (let i = text.indexOf('\n\n'); i !== -1; i = text.indexOf('\n\n')) {
        const data = text.slice(6, i);
        text = text.slice(i + 2);
        if (data !== '[DONE]') out.push({ at: Date.now(), ...JSON.parse(data) });
      }
    }
    return out.filter((f) => f.type !== 'heartbeat');
  }

  let main;
  before(async () => { main = await boot(newDb()); });
  after(() => { for (const p of procs) p.kill('SIGKILL'); for (const f of files) fs.rmSync(f, { force: true }); });

  test('N₂ + 3 H₂ → 2 NH₃ with 4 mol N₂ and 9 mol H₂: "needs 9 mol H₂" is rejected, the student gets the computed steps', async () => {
    const s = sid();
    const id = await create(main, s, body(`MOCK_EXPLAIN_B64:${b64(TRAP)} MOCK_EXPLAIN_RETRY_B64:${b64(TRAP)}`));
    const v = await settled(main, s, id);
    assert.deepEqual([v.status, v.items.length], ['done', 1]);
    const g = await answer(main, s, v.items[0]);
    assert.deepEqual([g.correct, g.checked, g.solution.text], [false, true, '6 mol NH₃']);
    assert.doesNotMatch(g.explanation, /needs 9 mol/);
    assert.match(g.explanation, /4 mol N₂ × \(3 mol H₂ \/ 1 mol N₂\) = 12 mol H₂/);
    assert.equal(g.explanation, g.steps.join('\n\n'));
    const calls = await waitFor(() => ledger(main, s, 'practice_explain'), (r) => r.length === 2);
    assert.deepEqual(calls.map((r) => [r.validation, r.retry_count, r.answered, r.model, r.thinking, r.route]),
      [['audit_wrong_role', 0, 0, 'claude-haiku-5-5', 'disabled', '/api/practice/jobs'], ['audit_wrong_role', 1, 0, 'claude-haiku-5-5', 'disabled', '/api/practice/jobs']]);
    assert.match(calls[0].prompt_version, /^practice-explain-1\./);
  });

  test('"needs the 9 mol H₂ you have" is rejected too', async () => {
    const s = sid();
    const id = await create(main, s, body(`MOCK_EXPLAIN_B64:${b64(TRAP_YOU_HAVE)} MOCK_EXPLAIN_RETRY_B64:${b64(TRAP_YOU_HAVE)}`));
    const r = await answer(main, s, (await settled(main, s, id)).items[0]);
    assert.deepEqual([r.checked, r.explanation], [true, r.steps.join('\n\n')]);
    assert.doesNotMatch(r.explanation, /9 mol H₂ you have/);
    assert.deepEqual(ledger(main, s, 'practice_explain').map((c) => c.validation), ['audit_wrong_role', 'audit_wrong_role']);
  });

  test('a test of ten checked questions, each as long as a question can be, is graded in one request', async () => {
    const s = sid();
    const checked = checking.checkItem(ammonia(), problems.ammonia);
    const long = (n) => 'é'.repeat(n);
    const sealed = (item, i) => grade.sealItem({
      item, itemId: `long-${i}`, origin: 'test', skill: { version: 1, subject: long(120), topic: long(120), skill: long(120), objective: long(300) }, checked: { spec: checked.spec, steps: checked.steps }, sessionId: s,
    });
    const labels = [0, 1, 2, 3].map((n) => ({ id: 'abcd'[n], label: `${n}${long(119)}` }));
    const big = { responseType: 'single_choice', question: long(600), choices: labels, correctId: 'a', explanation: long(1200), hint: long(300), misconceptions: { b: long(160), c: long(160), d: long(160) } };
    const submissions = Array.from({ length: 10 }, (_, i) => ({ itemToken: sealed(big, i), submissionId: crypto.randomUUID(), response: { choiceId: 'a' } }));
    for (const { itemToken } of submissions) assert.ok(itemToken.length <= token.SEAL_MAX_CHARS);
    assert.ok(JSON.stringify(submissions).length > 100_000);
    const r = await call(main, 'POST', '/api/practice/grade', s, { sessionId: s, submissions });
    assert.deepEqual(r.results && r.results.map((x) => [x.status, x.correct]), submissions.map(() => ['graded', true]));
    // Every other route keeps the small limit.
    const res = await fetch(`${main.base}/api/practice/feedback`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ sessionId: s, pad: 'x'.repeat(40_000) }) });
    assert.equal(res.status, 413);
  });

  test('the computed steps are sealed once', () => {
    const { item, spec, steps } = checking.checkItem(ammonia(), problems.ammonia);
    const seal = (o) => grade.sealItem({ item: o, itemId: 'i', origin: 'practice', skill: {}, checked: { spec, steps }, sessionId: 's' });
    const once = seal(item);
    assert.equal(grade.openItem(once, { sessionId: 's' }).item.ex, item.explanation);
    assert.ok(seal({ ...item, explanation: `${item.explanation} ` }).length - once.length > item.explanation.length);
    const written = grade.withExplanation(once, GOOD, 's');
    assert.deepEqual([grade.openItem(written, { sessionId: 's' }).item.ex, grade.openItem(written, { sessionId: 's' }).item.st], [GOOD, steps]);
  });

  test('refused once, then right: the second one is shown', async () => {
    const s = sid();
    const id = await create(main, s, body(`MOCK_EXPLAIN_B64:${b64(TRAP)} MOCK_EXPLAIN_RETRY_B64:${b64(GOOD)}`));
    const g = await answer(main, s, (await settled(main, s, id)).items[0]);
    assert.deepEqual([g.checked, g.explanation], [true, GOOD]);
    assert.deepEqual(ledger(main, s, 'practice_explain').map((r) => r.validation), ['audit_wrong_role', 'ok']);
  });

  test('the question doesn\'t wait for its explanation; "checking" is there exactly while one is written', async () => {
    const s = sid();
    const id = await create(main, s, body('MOCK_EXPLAIN:ok+delay=900'));
    const following = stream(main, s, id);
    const early = await waitFor(() => call(main, 'GET', `/api/practice/jobs/${id}`, s), (j) => j.items.length === 1, { intervalMs: 20 });
    assert.equal(early.status, 'running');
    const g = await answer(main, s, early.items[0], '6 mol');
    assert.deepEqual([g.correct, g.checked, g.explanation], [true, true, g.steps.join('\n\n')], 'graded meanwhile: the computed steps');
    const frames = await following;
    assert.deepEqual(frames.map((f) => f.type).filter((t) => t !== 'snapshot' && t !== 'item'), ['checking', 'checking_done', 'done']);
    const [on, off] = frames.filter((f) => /^checking/.test(f.type));
    assert.deepEqual([on.index, off.index], [0, 0]);
    assert.ok(off.at - on.at >= 700);
    assert.ok(frames.findIndex((f) => f.type === 'item' || f.items?.length) < frames.indexOf(on));
    assert.match((await answer(main, s, early.items[0], '6 mol')).explanation, /The answer is 6 mol NH₃\./, 'then the written one');
  });

  test('no "checking" for a question code can\'t check', async () => {
    const s = sid();
    const id = await create(main, s, { skill: { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Products', objective: 'Multiply two whole numbers.' }, count: 2 });
    const frames = await stream(main, s, id);
    assert.ok(!frames.some((f) => /^checking/.test(f.type)));
    const g = await answer(main, s, frames.at(-1).items[0], '1');
    assert.deepEqual([g.checked, 'steps' in g], [false, false]);
    assert.equal(ledger(main, s, 'practice_explain').length, 0);
  });

  test('graded on another instance, after a restart, and without the job\'s row', async () => {
    const dbPath = newDb();
    const one = await boot(dbPath);
    const s = sid();
    const id = await create(one, s, body(`MOCK_EXPLAIN_B64:${b64(GOOD)}`));
    const [it] = (await settled(one, s, id)).items;
    assert.ok(!JSON.stringify(query(one, 'SELECT items FROM practice_jobs')).includes('needs 12'), 'sealed in the row');
    one.proc.kill('SIGKILL');
    const two = await boot(dbPath);
    assert.equal((await answer(two, s, it)).explanation, GOOD);
    query(two, 'DELETE FROM practice_jobs WHERE job_id = ?', id);
    const g = await answer(two, s, it);
    assert.deepEqual([g.checked, g.explanation, g.solution.text], [true, g.steps.join('\n\n'), '6 mol NH₃']);
  });

  test('killed while the explanation is being written: the next process has it written, the question is not asked for again', async () => {
    const dbPath = newDb();
    const one = await boot(dbPath);
    const s = sid();
    const id = await create(one, s, body('MOCK_EXPLAIN:ok+delay=3000'));
    const [it] = (await waitFor(() => call(one, 'GET', `/api/practice/jobs/${id}`, s), (j) => j.items.length === 1, { intervalMs: 20 })).items;
    one.proc.kill('SIGKILL');
    const two = await boot(dbPath);
    const v = await settled(two, s, id);
    assert.deepEqual([v.status, v.items[0].itemToken], ['done', it.itemToken]);
    assert.equal(ledger(two, s, 'practice_item').length, 1);
    assert.deepEqual(ledger(two, s, 'practice_explain').map((r) => [r.validation, r.answered]), [['ok', 0]]);
    assert.equal((await answer(two, s, it)).explanation, 'The answer is 6 mol NH₃.', 'this process\'s mock doesn\'t know the question');
  });

  test('cancel stops the explanation too', async () => {
    const s = sid();
    const id = await create(main, s, body('MOCK_EXPLAIN:ok+delay=3000'));
    await waitFor(() => call(main, 'GET', `/api/practice/jobs/${id}`, s), (j) => j.items.length === 1, { intervalMs: 20 });
    const at = Date.now();
    await call(main, 'POST', `/api/practice/jobs/${id}/cancel`, s, {});
    assert.notEqual((await settled(main, s, id)).status, 'running');
    assert.ok(Date.now() - at < 2000);
  });
});
