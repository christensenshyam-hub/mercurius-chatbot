'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { validateItem } = require('../lib/practice/item');

const item = (question, explanation = 'Divide 12 by 4 to get 3. The answer is 3 m/s.') => ({
  responseType: 'numeric', question, answer: { value: 3, unit: 'm/s', tolerance: {} }, explanation, hint: null,
});

test('a question that corrects itself on the page is refused', () => {
  // Live texts of 2026-12-22, shortened.
  for (const q of [
    'A cart started from rest and travelled 12 m in 4 s. No, instead: what was its average speed?',
    'Let the position be s(t) = 9t for a cart ... instead: a cart travels 12 m in 4 s. What is its average speed?',
    'A cart uses 12 mol of A? No: the cart travels 12 m in 4 s. What is its average speed?',
    'A cart travels 14 m in 4 s. Wait, use 12 m. What is its average speed?',
  ]) assert.deepEqual(validateItem(item(q)), { ok: false, reason: 'draft' }, q);
  assert.equal(validateItem(item('A cart travels 12 m in 4 s. What is its average speed?', '14 / 4 is not whole. Let me redo: 12 / 4 = 3. The answer is 3 m/s.')).reason, 'draft');
});

test('an explanation may ask and answer a question; only one that starts over is refused', () => {
  const of = (explanation) => validateItem(item('A cart travels 12 m in 4 s. What is its average speed?', `${explanation} The answer is 3 m/s.`));
  for (const e of [
    'Is 6 mol enough? No, 9 mol are needed.',
    'Does the ribosome do this? No.',
    'Does the mass matter? No: only distance and time do.',
    'Does the speed change on the way? No, that would need a force.',
  ]) assert.equal(of(e).ok, true, e);
  for (const e of [
    'Is that 14 / 4? No, wait: 12 / 4 = 3.',
    'Is that 14 / 4? No, let me use 12 / 4 = 3.',
    'Is that 14 / 4? No. Instead 12 / 4 = 3.',
    'It takes 14 / 4. No, 12 / 4 = 3.',
    'Is that 14 / 4? Wait, 12 / 4 = 3.',
  ]) assert.deepEqual(of(e), { ok: false, reason: 'draft' }, e);

  const choice = {
    responseType: 'single_choice', question: 'Ice melts in a sealed jar. What happens to the mass of the jar and its contents?',
    choices: [{ id: 'a', label: 'It goes up' }, { id: 'b', label: 'It stays the same' }, { id: 'c', label: 'It goes down' }], correctId: 'b',
    explanation: 'Does melting add matter? No, it stays the same, because no atoms enter or leave.', hint: null,
  };
  assert.equal(validateItem(choice).ok, true);
});

test('ordinary wording is not', () => {
  for (const q of [
    'A cart travels 12 m in 4 s instead of 6 s. What is its average speed?',
    'There is no friction. A cart travels 12 m in 4 s. What is its average speed?',
    'A bus made riders wait 5 minutes. Then it travelled 12 m in 4 s. What was its average speed?',
    'Is the speed constant? No other force acts. A cart travels 12 m in 4 s. What is its average speed?',
    'Mia says it is simpler to use metres. A cart travels 12 m in 4 s. What is its average speed?',
  ]) assert.equal(validateItem(item(q)).ok, true, q);
});
