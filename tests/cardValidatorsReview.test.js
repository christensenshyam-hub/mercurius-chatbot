'use strict';

// R2 fixes, pass 2: the cards a reviewer got past the validators, or that were
// refused though they are good (lib/coach/cardValidators, cardNumbers,
// mathClaims). All invented. The good ones with plain fields are in
// tests/fixtures/r2-fixes/good-cards.json.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { validateCard, cardRule, RULES, endsWithQuestion, revealsOpenCard, endsAtKey, whyRule } = require('../lib/coach/cardValidators');
const { falseMathClaims } = require('../lib/coach/mathClaims');
const { questionValue, unrelatedNumber } = require('../lib/coach/cardNumbers');
const good = require('./fixtures/r2-fixes/good-cards.json').cards;

const make = (question, [a, b, c, d], more = {}) => ({
  fit: 'ask', item_type: 'concept', question, option_a: a, option_b: b, option_c: c, option_d: d || null, key: 'a',
  misconception_a: null, misconception_b: 'Mixes up the two steps', misconception_c: 'Reads the numbers backwards', misconception_d: d ? 'Guesses from the size' : null,
  answer_expression: null, answer_unit: null, subject: 'Math', topic: 'Review', skill: 'Review', objective: 'Practice the step.', ...more,
});
const ruleOf = (card, ctx) => { const r = validateCard(card, ctx); return r.ok ? 'ok' : r.rule; };
const rejected = (card, ctx, rules) => {
  const rule = ruleOf(card, ctx);
  assert.notEqual(rule, 'ok', `passed: ${card.question} ${card.option_a}`);
  if (rules) assert.ok([rules].flat().includes(rule), `${card.question}: ${rule}`);
};
const passes = (card, ctx) => assert.equal(ruleOf(card, ctx), 'ok', `${card.question} ${card.option_a}`);

describe('a number is checked whatever the card calls itself', () => {
  test('a number as the key needs arithmetic, on any item_type', () => {
    for (const item_type of ['procedural', 'concept']) {
      rejected(make('What is 7 × 8?', ['54', '56', '48'], { item_type }), {}, 'answer_expression');
      rejected(make('You have 4 mol N₂ and 9 mol H₂. How much H₂ would all the N₂ need?', ['9 mol', '12 mol', '4 mol'], { item_type }), {}, 'answer_expression');
      rejected(make('How many mol of H₂O form from 5 mol H₂ and 2 mol O₂?', ['5 mol', '4 mol', '7 mol'], { item_type }), {}, 'answer_expression');
    }
    const kept = validateCard(make('What is 7 × 8?', ['56', '54', '48'], { answer_expression: '7 * 8' }));
    assert.equal(kept.value.answer_expression, '7 * 8');
    assert.equal(kept.checked, 'code');
  });
  test('two options with one value, unless the question is about form', () => {
    rejected(make('Which equals 0.5?', ['1/2', '2/4', '1/4']), {}, 'duplicate_options');
    rejected(make('What is one half as a number?', ['0.5', '50%', '2']), {}, 'duplicate_options');
    passes(make('Which fraction is in simplest form?', ['1/2', '2/4', '3/6']));
  });
  test('arithmetic that agrees with the key but not with the question', () => {
    const n = (q, o, answer_expression, answer_unit = null) => make(q, o, { item_type: 'numeric', answer_expression, answer_unit });
    rejected(n('Solve 3x + 7 = 22. What is x?', ['15', '5', '7.3'], '22 - 7'), {}, 'answer_mismatch');
    rejected(n('You have 4 mol N₂ and 8 mol H₂. How much H₂ would all the N₂ need?', ['9 mol', '12 mol', '4 mol'], '3 * 3', 'mol'));
    rejected(n('What is 6 × 7?', ['48', '42', '13'], '48 * 1'), {}, 'answer_mismatch');
    rejected(n('What is 6 × 7?', ['48', '42', '13'], '48'), {}, 'answer_mismatch');
    rejected(n('A box holds 6 rows of eggs. How many eggs are in it?', ['77', '12', '36'], '77'), {}, 'answer_expression');
    rejected(n('A shelf has 4 books per row and 5 rows. How many books?', ['221', '20', '9'], '13 * 17'), {}, 'answer_expression');
    passes(n('Solve 3x + 7 = 22. What is x?', ['5', '15', '7.3'], '(22 - 7) / 3'));
    passes(n('A shirt costs $36 after 20% off. What was the full price?', ['$45', '$43.20', '$56'], '36 / 0.8', '$'));
  });
  test('the balanced reaction in the question or the answer decides', () => {
    const q = 'You have 4 mol N₂ and 9 mol H₂. How much H₂ would all the N₂ need?';
    const card = make(q, ['8 mol', '12 mol', '4 mol'], { item_type: 'numeric', answer_expression: '4 * 2', answer_unit: 'mol' });
    rejected(card, { answer: 'The reaction is N₂ + 3H₂ → 2NH₃.' }, 'answer_mismatch');
    rejected(card, { answer: '4 mol N₂ needs 12 mol H₂, and you have 9.' }, 'answer_mismatch');
    assert.deepEqual(questionValue('In 2H₂ + O₂ → 2H₂O, how many mol of H₂O form from 5 mol H₂ and 2 mol O₂?'), { value: 4 });
    assert.deepEqual(questionValue('How much H₂ does 4 mol N₂ need?', 'N₂ + 3H₂ → 2NH₃'), { value: 12 });
  });
  test('questionValue: worked out, or null when it can\'t tell', () => {
    const cases = [['What is 7 × 8?', 56], ['What is 15% of 80?', 12], ['What is 2/3 divided by 1/6?', 4], ['Calculate 3² + 1.', 10], ['What is x in 4x + 3 = 31?', 7], ['Now that 3x = 15, what is x?', 5], ['Solve for y: 2y - 4 = 10', 7],
      ['A train goes 60 km in 2 h. What is its speed?', null], ['Solve 3x + 7 = 22. What is the first step?', null], ['If 3x + 7 = 22, what is 2x?', null], ['What is the y-intercept of y = 3x + 2?', null], ['What is x² when x = 3?', null]];
    for (const [q, value] of cases) { const r = questionValue(q); assert.ok(value === null ? r === null : r && Math.abs(r.value - value) < 1e-9, `${q} ${JSON.stringify(r)}`); }
  });
  test('cards only the model\'s own arithmetic supports are marked', () => {
    const r = validateCard(make('A 5 kg box is pushed with 20 N. What is its acceleration?', ['4 m/s²', '100 m/s²', '15 m/s²'], { item_type: 'numeric', answer_expression: '20 / 5', answer_unit: 'm/s²', subject: 'Physics' }));
    assert.equal(r.checked, 'code', 'a = F / m is worked out (lib/coach/cardSolve)');
    const area = validateCard(make('What is the area of a 4 cm by 9 cm rectangle?', ['36 cm²', '13 cm²', '26 cm²'], { item_type: 'numeric', answer_expression: '4 * 9', answer_unit: 'cm²', subject: 'Math' }));
    assert.equal(area.checked, 'expression');
    assert.equal(unrelatedNumber('2 * 18.02', 'How many grams are in 2 mol of water?', ''), false);
  });
});

describe('a question that holds its answer', () => {
  test('rejected only when it states the very amount it asks for', () => {
    const n = (q, o, answer_expression, answer_unit = null) => make(q, o, { item_type: 'numeric', answer_expression, answer_unit });
    rejected(n('Four mol of water forms. How many mol of water form?', ['4 mol', '2 mol', '8 mol'], '4 * 1', 'mol'), {}, 'answer_in_question');
    rejected(n('There are 6 apples in the 2 bags. How many apples are there?', ['6', '3', '12'], '3 * 2'), {}, 'answer_in_question');
    passes(n('You have 4 mol N₂ and 12 mol H₂ for N₂ + 3H₂ → 2NH₃. How much H₂ is needed?', ['12 mol', '4 mol', '3 mol'], '4 * 3', 'mol'));
  });
});

describe('false maths in words', () => {
  test('whole cards', () => {
    rejected(make('Is 2 mol O₂ enough when 2.5 mol is needed?', ['Yes, 2 mol covers the 2.5 mol needed', 'No, it is short by a half', 'It depends on the temperature']), {}, 'false_math');
    rejected(make('Which statement is right?', ['5% of 40 is 8', '10% of 40 is 4, not 5', '40 is a tenth of 400']), {}, 'false_math');
    rejected(make('Which one is right?', ['12 ÷ 4 is 8', '12 ÷ 4 is 3', '12 ÷ 3 is 4']), {}, 'false_math');
    rejected(make('How do you finish 3x + 7 = 22?', ['3x = 29, so x = 9', '3x = 15, so x = 5', '3x = 22, so x = 7']), {}, 'false_math');
    rejected(make('Which one is right?', ['√16 = 8', '√16 = 4', '√16 = 2']), {}, 'false_math');
    rejected(make('Which reaction is balanced?', ['H₂ + O₂ → 2H₂O', '2H₂ + O₂ → 2H₂O', 'H₂ + O₂ → H₂O'], { subject: 'Chemistry' }), {}, 'false_math');
    passes(make('Which reaction is balanced?', ['2H₂ + O₂ → 2H₂O', 'H₂ + O₂ → 2H₂O', 'H₂ + O₂ → H₂O'], { subject: 'Chemistry' }));
  });
  test('the word "round" excuses a rounded quotient, not a false product', () => {
    assert.equal(falseMathClaims('2 × 3 = 7', { context: 'What do you get when you round 6.7?' }).length, 1);
    assert.deepEqual(falseMathClaims('10 / 3 = 3', { context: 'Round to a whole number.' }), []);
  });
  test('claims', () => {
    for (const t of ['2 mol is enough for the 2.5 mol needed', '2 covers 2.5', '2 mol is plenty: it needs 2.5 mol', '2.5 falls below 2', '5% of 40 is 8', '12 ÷ 4 is 8', '7 × 8 gives 54', 'half of 10 is 4', '√16 = 8', '3x = 15, so x = 3']) assert.equal(falseMathClaims(t).length, 1, t);
    for (const t of ['3 mol is enough for the 2.5 mol needed', '3 covers 2.5', '3 mol is plenty: it needs 2.5 mol', '1.5 falls below 2', '20% of 40 is 8', '12 ÷ 4 is 3', '7 × 8 gives 56', 'half of 10 is 5', '√16 = 4', '3x = 15, so x = 5',
      '2 mol O₂ is enough for 4 mol H₂', '√2 is 1.41', '3x = 10, so x = 3.33', '8 - 5 is 3 more than 0', '2x = 6 + 2, so x = 4', 'half of 10 is 5 more than 0']) assert.deepEqual(falseMathClaims(t), [], t);
  });
});

describe('labels', () => {
  const q = 'What happens to the rate when the acid is warmer?';
  const chem = { subject: 'Chemistry' };
  test('meta options and options named by letter', () => {
    for (const o of ['All are correct', 'All three', 'None of the other answers', 'Not sure yet', "I'm not sure about this one"]) rejected(make(q, ['It rises', 'It falls', o], chem), {}, 'meta_option');
    for (const o of ['Same as B', 'A and C are both right', 'The one above this']) rejected(make(q, ['It rises', 'It falls', o], chem), {}, 'letter_reference');
    rejected(make('Why is A right and B wrong here?', ['It rises', 'It falls', 'It stops'], chem), {}, 'letter_reference');
  });
  test('the same option twice, reworded', () => {
    for (const [a, b] of [['Speeds it up', 'Makes it faster'], ['Red blood cells', 'The red blood cells'], ['Glucose and oxygen', 'Oxygen and glucose'], ['Water', 'Wa\u200bter'], ['It goes up', 'It increases']]) rejected(make('What does the catalyst or cell need or do?', [a, b, 'Something else happens'], chem), {}, 'duplicate_options');
  });
  test('one option with an absolute', () => {
    rejected(make('Which is true of many reactions?', ['Some give off heat', 'Every reaction gives off heat', 'Most need a spark'], chem), {}, 'absolute_option');
    rejected(make('How good is the claim?', ['Partly supported', 'Absolutely, completely false each time', 'Not tested yet'], chem), {}, 'absolute_option');
    // A law or a definition may use one, in the key.
    passes(make('What can you say about the total energy of a closed system?', ['It never changes', 'It slowly runs out', 'It grows with time'], { subject: 'Physics' }));
    passes(make('What does probability 0 mean for an event?', ['It is impossible', 'It is certain', 'It is likely']));
    passes(make('What is true of the square of a real number?', ['It is never negative', 'It is larger than the number', 'It is a whole number']));
    passes(make('What did the 19th Amendment do?', ['Guaranteed women the vote', 'Ended slavery', 'Lowered the voting age'], { subject: 'History' }));
  });
  test('misconceptions differ on a three-option card too', () => {
    rejected(make(q, ['It rises', 'It falls', 'It stops'], { ...chem, misconception_c: 'mixes up the two steps.' }), {}, 'misconception');
    passes(make(q, ['It rises', 'It falls', 'It stops'], { ...chem, misconception_a: 'Correct' }));
    passes(make(q, ['It rises', 'It falls', 'It stops'], { ...chem, misconception_a: 'none' }));
  });
  test('a question already asked in other words', () => {
    const card = make('What reactant is used up first?', ['Oxygen', 'Hydrogen', 'Neither one'], chem);
    rejected(card, { answer: 'Compare the ratios. So which runs out first, hydrogen or oxygen?' }, 'repeated_question');
    rejected({ ...card, question: 'Which one is the limiting reactant?' }, { question: 'I have 5 mol H₂ and 2 mol O₂. Which one is the limiting reactant?' }, 'repeated_question');
    passes({ ...card, question: 'Which one is left over at the end?' }, { question: 'I have 5 mol H₂ and 2 mol O₂. Which one is the limiting reactant?' });
  });
  test('good cards the style rules used to refuse', () => {
    passes(make('What is the opportunity cost of a choice?', ['The next option you gave up', 'The money you paid', 'The time it took to decide'], { subject: 'Economics' }));
    const cs = { subject: 'Computer science' };
    passes(make('What does the <b> tag do in HTML?', ['Makes text bold', 'Adds a line break', 'Starts a list'], cs));
    passes(make('Which method runs when a Python object is made?', ['__init__', '__str__', '__del__'], cs));
    passes(make('What does `len("abc")` return in Python?', ['The number of characters', 'The last character', 'An error'], cs));
    passes(make('What is 2**3 in Python?', ['8', '6', '9'], { ...cs, item_type: 'numeric', answer_expression: '2 * 2 * 2' }));
    passes(make('What is 4 - 7?', ['- 3', '3', '11'], { item_type: 'numeric', answer_expression: '4 - 7' }));
    passes(make('Which shows adding fractions wrongly?', ['1/2 + 1/3 = 2/5', '1/2 + 1/3 = 5/6', '1/4 + 1/4 = 1/2']));
    passes(make('Is a whale a mammal or not?', ['Yes, a mammal', 'No, a fish', 'No, an amphibian'], { subject: 'Biology' }));
    passes(make('Momentum is conserved, and it is 8 kg·m/s before the crash. What is the total after?', ['8 kg·m/s', '0 kg·m/s', '16 kg·m/s'], { subject: 'Physics', item_type: 'numeric', answer_expression: '8 * 1', answer_unit: 'kg·m/s' }));
  });
  test('values in other clothes', () => {
    const n = (q2, o, answer_expression, answer_unit = null) => make(q2, o, { item_type: 'numeric', answer_expression, answer_unit });
    passes(n('4 mol H₂ uses 2 mol O₂, and you have 2 mol O₂. How much O₂ is left?', ['None', '2 mol', '4 mol'], '2 - 2', 'mol'));
    passes(n('What is the area of a circle with radius 3?', ['9π', '6π', '3π'], '3 * 3'));
    passes(n('A coin is flipped. What is the chance of 1 head in 1 flip?', ['50%', '25%', '100%'], '1 / 2', '%'));
    passes(n('A mix has 4 cups of flour and 2 cups of sugar. What is the ratio of flour to sugar?', ['2:1', '1:2', '2:2'], '4 / 2'));
  });
});

describe('help and endings', () => {
  test('a direction given away in other words', () => {
    const gas = make('A gas is squeezed into half the space. What happens to its pressure?', ['It rises', 'It falls', 'It stays the same'], { subject: 'Chemistry' });
    for (const t of ['Pressure increases.', 'Pressure goes up when space shrinks.', 'Less space means more pressure.']) assert.equal(revealsOpenCard(t, gas), true, t);
    const cell = make('A cell is placed in very salty water. Which way does the water move?', ['Out of the cell', 'Into the cell', 'It does not move'], { subject: 'Biology' });
    for (const t of ['The water leaves the cell.', 'Water exits, so the cell shrivels.', 'The cell loses water and shrinks.']) assert.equal(revealsOpenCard(t, cell), true, t);
    assert.equal(revealsOpenCard('Think about how often the particles hit the wall.', gas), false);
    assert.equal(revealsOpenCard('Compare how salty each side is.', cell), false);
  });
  const gases = (question, [a, b, c]) => make(question, [a, b, c], { subject: 'Chemistry' });
  test('a substance by its formula or its name, and the other one left over', () => {
    const first = gases('With 5 mol of H2 and 2 mol of O2, which gas is used up first?', ['Oxygen', 'Hydrogen', 'Neither one']);
    const formulas = gases('With 5 mol of H2 and 2 mol of O2, which gas is used up first?', ['O₂', 'H₂', 'Neither one']);
    for (const card of [first, formulas]) {
      for (const t of ['Think of making sandwiches. The limiting reactant is O₂.', 'O₂ is gone before the H₂ is.',
        'Two slices of bread go with one slice of cheese. The limiting reactant is O₂, so the bread is left over.',
        'O2 limits the reaction.', 'There is hydrogen left over at the end.', 'Hydrogen is in excess.', 'There is more than enough H₂.',
        'Look at the oxygen. It runs out first.', 'You run out of O₂ before anything else.']) assert.equal(revealsOpenCard(t, card), true, t);
      for (const t of ['Think of making sandwiches: one ingredient decides how much you can make, and the rest is left over.',
        'Compare how much hydrogen and oxygen the reaction uses each time.', 'Hydrogen and oxygen react until one of them runs out.',
        'The limiting reactant is the one that runs out first.', 'H₂ and O₂ make water: 2H₂ + O₂ → 2H₂O.']) assert.equal(revealsOpenCard(t, card), false, t);
    }
    const left = gases('Which gas is left over at the end?', ['H₂', 'O₂', 'Neither one']);
    for (const t of ['Oxygen runs out first.', 'Some hydrogen is left.']) assert.equal(revealsOpenCard(t, left), true, t);
    assert.equal(revealsOpenCard('Which one is left depends on the ratio.', left), false);
  });
  test('worked steps end at the right option', () => {
    const water = make('With 3 mol of O2 and still 5 mol of H2, how much water forms?', ['5 mol', '6 mol', '8 mol']);
    for (const t of ['Step 1: 5 mol H₂ is available.\nStep 2: 3 mol O₂ would need 6 mol H₂.\nThe result is 6 mol of water.',
      'Start with 5 mol of H₂.\nHalf of 5 mol is 2.5 mol.\nThe answer is 8 mol.', 'The result is 6 mol of water, from 5 mol of H₂.',
      'So it is not 5 mol.', 'Compare the two amounts.']) assert.equal(endsAtKey(t, water), false, t);
    for (const t of ['Hydrogen is the limit.\nThe result is 5 mol.', '3 mol O₂ would need 6 mol H₂, so 5 mol of H₂O forms.', 'So 5 mol of H₂O forms, not 6 mol.']) assert.equal(endsAtKey(t, water), true, t);
    const solve = make('Solve 3x + 7 = 22 for x.', ['5', '15', '9.67']);
    assert.equal(endsAtKey('Subtract 7: 3x = 15.\nDivide by 3: 3x = 15, so x = 5.', solve), true);
    assert.equal(endsAtKey('Subtract 7: 3x = 15.\nx = 15', solve), false);
    const step = make('What do you do first?', ['Subtract 7', 'Divide by 7', 'Add 7']);
    assert.equal(endsAtKey('So subtract 7 from both sides.', step), true);
    assert.equal(endsAtKey('Subtract 7 is one idea.\nSo add 7 to both sides.', step), false);
  });
  test('a question followed by a hint, a note, a rule or a source', () => {
    for (const t of ['Which runs out first? (Hint: compare ratios.)', 'Which runs out first?\nHint: compare the ratios.', 'What do you think?\n\n---\n\n[SOURCE]', 'What do you think?\n\n---\n[SOURCE: lesson 2]', 'Can you find x? Type your answer below and I will check it for you.']) assert.equal(endsWithQuestion(t), true, t);
    for (const t of ['What limits it? Oxygen does (compare the ratios).', 'Why? Because the particles hit the wall more often.', 'Oxygen runs out first.\nHint: compare the ratios.']) assert.equal(endsWithQuestion(t), false, t);
  });
});

describe('the reason under a card', () => {
  const gas = make('With 5 mol of H2 and 2 mol of O2, which gas is used up first?', ['Oxygen', 'Hydrogen', 'Neither one']);
  const amount = make('How much H₂ would 4 mol N₂ need?', ['12 mol', '9 mol', '4 mol']);
  const cells = make('Which process makes egg and sperm cells?', ['Meiosis', 'Mitosis', 'Both']);
  const ctx = { answer: 'The balanced equation is N₂ + 3H₂ → 2NH₃.' };
  test('may not give another option as the answer', () => {
    assert.equal(whyRule('Hydrogen runs out first because the reaction uses two of it for each oxygen.', gas), 'why_wrong_option');
    assert.equal(whyRule('Mitosis makes egg and sperm cells by halving the chromosomes.', cells), 'why_wrong_option');
    assert.equal(whyRule('You need 9 mol, not 12 mol, because of the ratio.', amount, ctx), 'why_false_math');
    assert.equal(whyRule('The result is 9 mol, and 12 mol is what you start with.', amount, ctx), 'why_false_math');
  });
  test('nor when the options count something that is no unit here', () => {
    const miles = make('How far does a train go in 3 hours at 48 miles per hour?', ['144 miles', '51 miles', '16 miles']);
    const students = make('A class of 30 is 40% girls. How many girls is that?', ['12 students', '18 students', '10 students']);
    for (const [w, card] of [
      ['The right answer is 51 miles.', miles], ['Adding the numbers gives 51 miles.', miles], ['It goes 51 miles, not 144 miles.', miles],
      ['40% of 30 comes to 18 students.', students],
    ]) assert.equal(whyRule(w, card), 'why_false_math', w);
    for (const [w, card] of [
      ['Three hours at 48 miles each hour makes 144 miles.', miles], ['It covers 48 miles in each of the 3 hours.', miles],
      ['0.4 × 30 is 12 students, so 18 students are not girls.', students],
    ]) assert.equal(whyRule(w, card), null, w);
  });
  test('a ratio has to fit the balanced equation', () => {
    assert.equal(whyRule('Each mole of N₂ needs 2 mol of H₂, so 12 mol is needed.', amount, ctx), 'why_false_math');
    assert.equal(whyRule('Each mole of N₂ needs 3 mol of H₂, so 12 mol is needed.', amount, ctx), null);
    assert.equal(whyRule('Each mole of N₂ needs 2 mol of H₂, so 12 mol is needed.', amount), null, 'no equation to check it against');
  });
  test('may name another option to say what is wrong with it', () => {
    for (const w of ['Oxygen runs out first, so some hydrogen is left over.', 'The 2 mol of oxygen react with 4 of the 5 mol of hydrogen.',
      'If hydrogen ran out first, some oxygen would be left.', 'The hydrogen is not used up first, because 2 mol of oxygen only takes 4 mol of it.']) assert.equal(whyRule(w, gas), null, w);
    for (const w of ['Unlike mitosis, meiosis makes egg and sperm cells.', 'Mitosis makes identical body cells, while meiosis makes egg and sperm cells.']) assert.equal(whyRule(w, cells), null, w);
    const orbit = make('Which force keeps the Moon in orbit around Earth?', ['Gravity', 'Friction', 'Magnetism']);
    assert.equal(whyRule('Magnetism is far too weak to keep the Moon in orbit.', orbit), null);
    assert.equal(whyRule('Friction keeps the Moon in orbit around Earth.', orbit), 'why_wrong_option');
    assert.equal(whyRule('It is 12 mol, not 9 mol, because each N₂ takes three H₂.', amount, ctx), null);
  });
});

describe('cardRule: the shape lib/coach/cardCall.js hands over', () => {
  const hook = (c) => ({
    itemType: c.item_type, prompt: c.question, key: c.key, answerExpression: c.answer_expression, answerUnit: c.answer_unit, skill: { subject: c.subject },
    choices: ['a', 'b', 'c', 'd'].filter((l) => c[`option_${l}`]).map((l) => ({ id: l, label: c[`option_${l}`] })),
    misconceptions: Object.fromEntries(['a', 'b', 'c', 'd'].filter((l) => c[`misconception_${l}`]).map((l) => [l, c[`misconception_${l}`]])),
  });
  test('good cards give null, bad ones a rule with words for the retry', () => {
    for (const g of good) { assert.equal(cardRule(hook(g.card), g), null, g.name); assert.equal(cardRule(g.card, g), null, g.name); }
    const bad = make('What is 7 × 8?', ['54', '56', '48']);
    assert.equal(cardRule(hook(bad)), 'answer_expression');
    assert.equal(cardRule(bad), 'answer_expression');
    assert.ok(RULES[cardRule(hook(bad))]);
    assert.equal(cardRule(null), 'shape');
  });
});
