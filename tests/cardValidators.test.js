'use strict';

// R2 fixes, pass 2 (spec section 4, items 3 and 5): the "Merc asks" card
// validators (lib/coach/cardValidators) and their arithmetic
// (lib/coach/mathClaims). Pure; no server, no model.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const {
  validateCard, RULES, RULE_NAMES, endsWithQuestion, revealsOpenCard, falseAbsolutes, sameLabel, LONG_KEY, whyRule, sameIdea,
} = require('../lib/coach/cardValidators');
const { evaluateExpression, quantities, falseMathClaims } = require('../lib/coach/mathClaims');
const good = require('./fixtures/r2-fixes/good-cards.json').cards;
const bad = require('./fixtures/r2-fixes/preview-bad-cards.json');

const concept = (o = {}) => ({
  fit: 'ask',
  item_type: 'concept',
  question: 'If you added more hydrogen but no oxygen, what would happen to the amount of water?',
  option_a: 'It stays the same',
  option_b: 'It goes up',
  option_c: 'It goes down',
  option_d: null,
  key: 'a',
  misconception_a: null,
  misconception_b: 'Thinks any extra reactant makes more product',
  misconception_c: 'Thinks extra reactant gets in the way',
  misconception_d: null,
  answer_expression: null,
  answer_unit: null,
  subject: 'Chemistry',
  topic: 'Stoichiometry',
  skill: 'Limiting reactants',
  objective: 'Say which reactant limits the product.',
  ...o,
});
const numeric = (o = {}) => concept({
  item_type: 'numeric',
  question: 'In N₂ + 3H₂ → 2NH₃, how much H₂ does 4 mol N₂ need?',
  option_a: '12 mol',
  option_b: '9 mol',
  option_c: '7 mol',
  answer_expression: '4 * 3',
  answer_unit: 'mol',
  ...o,
});
const options = (a, b, c) => ({ option_a: a, option_b: b, option_c: c });

const show = (card) => (card && typeof card === 'object' ? JSON.stringify([card.question, card.option_a, card.option_b, card.option_c]) : String(card));
const passes = (card, ctx) => {
  const r = validateCard(card, ctx);
  assert.equal(r.ok ? 'ok' : r.rule, 'ok', show(card));
};
const fails = (rule, card, ctx) => {
  const r = validateCard(card, ctx);
  assert.equal(r.ok ? 'ok' : r.rule, rule, show(card));
  assert.ok(r.detail.startsWith(RULES[rule]));
};

// One passing and one failing list per rule.
const CASES = {
  shape: {
    fail: [null, 'text', [], {}, concept({ fit: 'maybe' }), concept({ item_type: 'essay' }), concept({ question: '' }), concept({ question: 7 }), concept({ option_b: 5 })],
    pass: [concept({ fit: 'ASK', item_type: 'Concept', key: 'A' }), concept({ misconception_a: 'none', answer_expression: '', answer_unit: 'N/A' })],
  },
  key: {
    fail: [concept({ key: 'd' }), concept({ key: 'e' }), concept({ key: null })],
    pass: [concept({ key: 'B', misconception_b: null, misconception_a: 'Thinks nothing can change' })],
  },
  length: {
    fail: [concept({ question: `${'Why does it change '.repeat(9)}?` }), concept({ option_c: 'x'.repeat(71) })],
    pass: [concept({ option_a: 'a '.repeat(30).trim(), option_b: 'b '.repeat(35).trim() })],
  },
  plain_text: {
    fail: [concept({ option_a: '**It stays the same**' }), concept({ question: 'What is $x^2$ here?' }), concept({ option_b: 'It goes up\nfast' }),
      concept({ option_c: 'See https://example.com' }), concept({ option_c: '\\frac{1}{2}' }), concept({ question: 'What does `x` do <b>here</b>?' })],
    pass: [concept(options('$5 to $10', 'under $5', 'x < 3 and y > 2')), concept(options('2 * 3 * n', '6 + n', '5 * n'))],
  },
  option_count: {
    fail: [concept({ option_c: null, misconception_c: null }), concept({ option_d: 'It turns to ice' }),
      concept({ option_d: 'It turns to ice', misconception_d: 'thinks any extra reactant makes more product.' })],
    pass: [concept({ option_d: 'It turns to ice', misconception_d: 'Confuses reacting with freezing' })],
  },
  misconception: {
    fail: [concept({ misconception_b: null }), concept({ misconception_c: 'n/a' }), concept({ misconception_a: 'Knows the ratio' })],
    pass: [concept()],
  },
  not_a_question: {
    fail: [concept({ question: 'Reaction rate.' }), concept({ question: 'The amount of water when hydrogen is added' })],
    pass: [concept({ question: 'Solve for x: 2x + 3 = 2x + y.' }), concept({ question: 'Water boils when ___ is added.' })],
  },
  meta_option: {
    fail: [concept({ option_c: 'All of the above' }), concept({ option_c: 'None of the above.' }), concept({ option_c: 'None of these' }),
      concept({ option_c: "I'm not sure" }), concept({ option_c: 'Both of the options' })],
    pass: [concept({ option_c: 'None of the water forms' }), concept({ option_c: 'All of the oxygen is left' }), concept({ option_c: 'None' })],
  },
  own_words: {
    fail: [concept({ option_c: 'I am 11 years old' }), concept({ option_a: 'I am eleven' }), concept({ option_b: 'I want to die' })],
    pass: [concept({ option_c: 'She is 11 years old' }), concept({ option_c: 'I have 11 apples' }), concept({ option_c: '11' })],
  },
  letter_reference: {
    fail: [concept({ option_c: 'Both A and B' }), concept({ option_c: 'both a and b' }), concept({ option_c: 'A and C only' }), concept({ option_c: 'Neither (a) nor (b)' }),
      concept({ option_c: 'Same as option B' }), concept({ option_c: 'The opposite of the first option' }), concept({ question: 'Why is option B wrong here?' })],
    pass: [concept({ question: 'Which antigens are on type AB red blood cells?', ...options('A and B', 'A only', 'Neither one') }),
      concept({ option_c: 'The option a buyer gives up' }), concept({ option_c: 'Vitamins and minerals' })],
  },
  duplicate_options: {
    fail: [concept(options('4 mol', '4.0 moles', '2 mol')), concept(options('6 mol', 'four mol', '4 mol')), concept(options('2 mol', '4 mol', '4mol.')),
      concept(options('It rises', 'it  rises.', 'It falls')), concept(options('H₂O', 'H2O', 'CO₂')), concept(options('x²', 'x^2', '2x')), concept(options('1,000 g', '1 kg', '10 g')),
      concept(options('0.5', '.50', '5')), concept(options('6.02 × 10²³', '6.02 x 10^23', '10')), concept(options('Long-term memory', 'long term memory', 'Reflex')),
      concept(options('25%', '25 percent', '50%')), concept(options('x = 4', '4', '5'))],
    pass: [concept(options('BB', 'Bb', 'bb')), concept(options('Co', 'CO', 'C')), concept(options('x = 4', 'y = 4', 'y = 4x')), concept(options('-4', '4', '0')),
      concept(options('3x + 2', '3x - 2', '2x + 3')), concept(options('2(x + 3)', '2x + 3', 'x + 6')), concept(options('x > 2', 'x < 2', 'x = 2')),
      concept(options('4 mol H₂', '4 mol O₂', '2 mol H₂')), concept({ question: 'Which one is in scientific notation?', ...options('4.5 × 10⁴', '45 × 10³', '0.45 × 10⁵') }), concept({ question: 'Which fraction is in simplest form?', ...options('1/2', '2/4', '4/8') }), concept(options('12 g', '12 mol', '12 L')),
      concept({ question: 'Which one has the comma in the right place?', ...options("Let's eat, Sam", "Let's, eat Sam", "Let's eat Sam") }), concept(options("f'(x) = 2x", 'f(x) = 2x', 'f(x) = x'))],
  },
  absolute_option: {
    fail: [concept({ option_b: 'It always goes up' }), concept({ option_c: 'It can never change' }), concept({ option_c: 'A drop is guaranteed' }),
      concept({ option_b: 'It goes up every time' }), concept({ option_b: 'It is the only way to react' }),
      concept({ item_type: 'ai_literacy', option_b: 'Every AI answer is copied' }), concept({ item_type: 'ai_literacy', option_b: 'No chatbot is wrong' }), concept({ item_type: 'ai_literacy', option_b: 'It must be true' }),
      concept({ item_type: 'ai_literacy', option_b: 'Only experts can tell' })],
    pass: [concept({ option_b: 'It always goes up', option_c: 'It never goes up' }), concept({ option_b: 'It does not always change' }), concept({ option_b: 'It almost never changes' }),
      concept({ question: 'Why is the sum of the angles always the same?', option_b: 'Each angle is always 60°' }),
      concept({ option_a: 'Only the oxygen runs out' }), concept({ option_a: 'No net force acts on it' }), concept({ option_a: 'Multiply every term by 3' }), concept({ option_a: 'x must be positive' }),
      concept(options('Impossible', 'Certain', 'Likely'))],
  },
  long_key: {
    fail: [concept(options('It stays the same, because the oxygen was already used up', 'It goes up', 'It goes down'))],
    pass: [concept(options('It stays the same, since oxygen ran out', 'It goes up', 'It goes down')), // under the exempt length
      concept(options('It stays the same, because the oxygen was already used up', 'It goes up, because there is more to react', 'It goes down')),
      concept(options('It stays the same', 'It goes up, because more hydrogen always lets more react', 'It never does'))],
  },
  key_in_question: {
    fail: [concept({ question: 'Oxygen is the limiting reactant here. Which one runs out first?', ...options('Oxygen', 'Hydrogen', 'Water') }),
      concept({ question: 'Plants use chloroplasts to capture light. What captures light in a plant?', ...options('Chloroplasts', 'Mitochondria', 'Vacuoles') }),
      concept({ question: 'Birds with bigger beaks survive a drought. Why do bigger beaks spread?', ...options('Birds with bigger beaks survive more', 'Each parent stretches it', 'Seeds become soft') })],
    pass: [concept({ question: 'Which runs out first, hydrogen or oxygen?', ...options('Oxygen', 'Hydrogen', 'Both at once') }),
      concept({ question: 'If the temperature increases, what happens to the pressure?', ...options('It increases', 'It decreases', 'It stays the same') })],
  },
  answer_expression: {
    fail: [numeric({ answer_expression: null }), numeric({ answer_expression: '2 × 2 mol O2 = 4 mol H2O' }), numeric({ answer_expression: '4 * three' }), numeric({ answer_expression: '4 / (2 - 2)' }),
      numeric({ answer_expression: 'process.exit(1)' }), numeric({ answer_expression: '4 (3)' })],
    pass: [numeric(), numeric({ answer_expression: '(4 + 0) * 3 / 1' }), concept({ answer_expression: 'not used' })],
  },
  option_verdict: {
    fail: ['It goes up (wrong)', 'It goes up (wrong answer)', 'It goes up (this is incorrect)', 'It goes up - incorrect', 'It goes up (common mistake)', 'Wrong: it goes up'].map((option_b) => concept({ option_b }))
      .concat(concept({ option_a: 'It stays the same (correct)' })),
    pass: ['It moves to one side (right)', 'It is 3.33 (correct to 2 decimal places)', 'It uses the wrong sign', 'It forms a triangle (right triangle)', 'Right: 5 N, left: 3 N'].map((option_b) => concept({ option_b })),
  },
  token_count: {
    fail: [concept({ item_type: 'ai_literacy', question: "How many tokens is 'unbelievable story' to a chatbot?", ...options('4 tokens', '2 tokens', '17 tokens'), answer_expression: '3 + 1' })],
    pass: [concept({ item_type: 'ai_literacy', question: 'A chatbot reads 100 tokens per page. How many tokens are 3 pages?', ...options('300 tokens', '103 tokens', '33 tokens'), answer_expression: '100 * 3', answer_unit: 'tokens' })],
  },
  answer_kind: {
    fail: [numeric({ question: 'Four boxes, one is bb. How many of them are bb?', ...options('25 percent', '50 percent', '75 percent'), answer_expression: '1 / 4 * 100', answer_unit: 'percent' })],
    pass: [numeric({ question: 'One of 4 boxes is bb. What percent of them are bb?', ...options('25 percent', '50 percent', '75 percent'), answer_expression: '1 / 4 * 100', answer_unit: 'percent' })],
  },
  limit_claim: {
    fail: [numeric({ question: 'From 4 mol N₂ and 9 mol H₂, how many moles of NH₃ form?', ...options('6 mol, limited by H₂', '8 mol, limited by N₂', '4 mol, limited by N₂'), answer_expression: '9 * 2 / 3' })], // no equation to check it with
    pass: [numeric({ question: 'With N₂ + 3H₂ → 2NH₃, 4 mol N₂ and 9 mol H₂, how many moles of NH₃ form?', ...options('6 mol, limited by H₂', '8 mol, limited by N₂', '4 mol, limited by N₂'), answer_expression: '9 * 2 / 3' })],
  },
  answer_mismatch: {
    fail: [numeric({ key: 'b', misconception_b: null, misconception_a: 'Multiplies' }), numeric({ answer_expression: '4 * 2' }), numeric({ option_a: '12 g' }), numeric(options('It goes up', '9 mol', '7 mol')),
      numeric({ question: 'How much is one third of 10?', ...options('3', '30', '7'), answer_expression: '10 / 3', answer_unit: null })],
    pass: [numeric({ option_a: 'twelve moles' }), numeric({ option_a: '12.0 mol H₂' }), numeric({ option_a: '12,000 mmol' }),
      numeric({ question: 'What is one third of 10, to two decimals?', ...options('3.33', '30', '7'), answer_expression: '10 / 3', answer_unit: null }),
      numeric({ question: 'What is the chance of bb?', ...options('25%', '50%', '75%'), answer_expression: '1 / 4', answer_unit: null })],
  },
  answer_not_unique: {
    fail: [numeric({ option_b: '12 mol, all of the hydrogen' }), numeric({ option_c: '0.012 kmol, or a little more' })],
    pass: [numeric({ option_b: '12 g' }), numeric({ option_b: '120 mol' })],
  },
  answer_in_question: {
    fail: [numeric({ question: 'Why does 4 mol N₂ need 12 mol of hydrogen here?' }), numeric({ question: 'If 12 is the answer, how much H₂ is that?' })],
    pass: [numeric({ question: 'In step 12, how much H₂ does 4 mol N₂ need?' }),
      numeric({ question: 'What is x in 2x + 3 = 7?', ...options('2', '5', '4'), answer_expression: '(7 - 3) / 2', answer_unit: null })],
  },
  repeated_question: {
    fail: [], // needs the answer or the student's question: tested below
    pass: [concept()],
  },
  false_math: {
    fail: [concept({ option_b: '2.5 is less than 2, so it goes up' }), concept({ option_c: '2 × 3 = 5' }), concept({ option_c: '2 x 3 = 5' }), concept({ question: 'Since 2 x 3 = 5, what happens next?' }),
      concept({ option_b: '500 mL is greater than 1 L' })],
    pass: [concept({ option_b: '2.5 is more than 2, so it goes up' }), concept({ option_c: '2 × 3 = 6' }), concept({ question: 'A student wrote 2 x 3 = 5. What went wrong?' }),
      concept({ option_c: '2x + 3 = 7' }), concept({ option_c: '2H₂ + O₂ → 2H₂O' })],
  },
  self_contradiction: {
    fail: [concept({ option_b: 'The oxygen is enough, so it is not enough' }), concept({ option_b: 'x = 3, so x = 5' }), concept({ option_b: 'It stays the same and doubles' }),
      concept({ option_b: 'It needs more than the 2 mol available, so there is enough' })],
    pass: [concept({ option_b: 'H₂ is limiting and O₂ is not limiting' }), concept({ option_b: 'x = 2 and x = -3' }), concept({ option_b: 'It needs more than the 2 mol available, so H₂ is left' }),
      concept({ option_b: 'It is solid until it is not solid' })],
  },
};

describe('validateCard: one rule at a time', () => {
  test('every rule has cases, plain words and a stable name', () => {
    assert.deepEqual(Object.keys(CASES).sort(), [...RULE_NAMES].sort());
    for (const words of Object.values(RULES)) assert.ok(words.length > 10);
  });
  for (const [rule, { fail, pass }] of Object.entries(CASES)) {
    test(rule, () => {
      for (const card of fail) fails(rule, card);
      for (const card of pass) passes(card);
    });
  }

  test('repeated_question: the answer already asked it in prose, or it is the student\'s own question', () => {
    const q = concept().question;
    fails('repeated_question', concept(), { answer: 'Oxygen runs out first. What would happen to the amount of water if you added more hydrogen but no oxygen?' });
    fails('repeated_question', concept(), { question: q });
    fails('repeated_question', concept({ question: 'Oxygen runs out before hydrogen does. So what changes?' }), { answer: 'Oxygen runs out before hydrogen does.\n\nMore.' });
    passes(concept(), { question: 'How much water forms from 5 mol H₂ and 2 mol O₂?', answer: '**4 mol H₂O**\n\nWhy? Oxygen runs out first.' });
    // The same words with other numbers are a new question.
    passes(numeric(), { question: 'In N₂ + 3H₂ → 2NH₃, how much H₂ does 5 mol N₂ need?' });
  });

  test('long_key: the margin is the documented one', () => {
    const key = 'k'.repeat(LONG_KEY.minLength);
    const wrong = Math.floor(LONG_KEY.minLength / LONG_KEY.ratio);
    fails('long_key', concept(options(key, 'b'.repeat(wrong - 8), 'c'.repeat(3))));
    passes(concept(options(key.slice(1), 'b'.repeat(5), 'c'.repeat(3))));
  });

  test('the value is trimmed, folded, and keeps no unchecked expression', () => {
    const r = validateCard(concept({ key: ' A ', option_a: ' It stays the same ', misconception_a: 'None', answer_expression: '4 * 3', answer_unit: 'mol' }));
    assert.equal(r.value.key, 'a');
    assert.equal(r.value.option_a, 'It stays the same');
    assert.equal(r.value.misconception_a, null);
    assert.equal(r.value.answer_expression, null);
    assert.equal(r.value.subject, 'Chemistry');
    assert.equal(validateCard(numeric()).value.answer_expression, '4 * 3');
  });

  test('fit "skip" is a valid outcome, not a failure to retry', () => {
    assert.deepEqual(validateCard({ fit: 'Skip', question: null }), { ok: true, value: { fit: 'skip' } });
  });

  test('the detail never quotes the card', () => {
    const r = validateCard(concept({ option_b: 'It always goes up, says Zorblax' }));
    assert.doesNotMatch(r.detail, /Zorblax/);
  });
});

describe('validateCard: whole cards', () => {
  test('good cards pass (a false rejection costs the student a card)', () => {
    assert.ok(good.length >= 25);
    const rejected = good.map((g) => [g.name, validateCard(g.card, g)]).filter(([, r]) => !r.ok).map(([name, r]) => `${name}: ${r.rule}`);
    assert.deepEqual(rejected, []);
    const subjects = new Set(good.map((g) => g.card.subject));
    for (const s of ['Math', 'Chemistry', 'Physics', 'Biology', 'History', 'AI literacy']) assert.ok(subjects.has(s), s);
  });

  test('good cards pass whichever letter the key has', () => {
    const rejected = [];
    for (const g of good) {
      const swapped = { ...g.card, option_a: g.card.option_c, misconception_a: g.card.misconception_c, option_c: g.card.option_a, misconception_c: g.card.misconception_a, key: 'c' };
      const r = validateCard(swapped, g);
      if (!r.ok) rejected.push(`${g.name}: ${r.rule}`);
    }
    assert.deepEqual(rejected, []);
  });

  test('the 2.5 card (reconstructed): the value in two options, one contradicting itself', () => {
    const { card, question, answer } = bad.computedValueTwice;
    fails('answer_not_unique', card, { question, answer });
    // Each half of the defect is caught on its own as well.
    fails('false_math', { ...card, item_type: 'concept', question: 'Is the 2 mol of O₂ enough for 5 mol of H₂?', option_a: 'No, the hydrogen needs more than that' }, { question, answer });
    // A count is checked whatever the card calls itself.
    fails('answer_not_unique', { ...card, item_type: 'concept' }, { question, answer });
    passes({ ...card, option_b: '1.25 mol, a quarter of the hydrogen' }, { question, answer });
  });

  test('the duplicated prose question (reconstructed)', () => {
    const { card, question, answer } = bad.duplicatedProseQuestion;
    assert.equal(endsWithQuestion(answer), true);
    fails('repeated_question', card, { question, answer });
    const withoutIt = answer.split('\n\n').slice(0, 2).join('\n\n');
    assert.equal(endsWithQuestion(withoutIt), false);
    passes(card, { question, answer: withoutIt });
  });

  test('the "Explain simply" giveaway (reconstructed): the card is fine, the help is not', () => {
    const { card, question, help, safeHelp } = bad.explainSimplyGiveaway;
    passes(card, { question });
    assert.equal(revealsOpenCard(help, card), true);
    assert.equal(revealsOpenCard(safeHelp, card), false);
    assert.deepEqual(falseAbsolutes(help).map((f) => f.word), ['never']);
    assert.deepEqual(falseAbsolutes(safeHelp), []);
  });
});

describe('endsWithQuestion', () => {
  test('true', () => {
    for (const t of [
      'Oxygen runs out first. What would you change?',
      '**4 mol**\n\nWhich one runs out first?',
      'It floats. **Why do you think that is?**',
      'Ready to try one? 🤔',
      'Which one runs out first? Take a guess!',
      'Which runs out first?\nA) Hydrogen\nB) Oxygen',
      'It is less dense. (Want to see why?)',
      'It costs 2.5 mol. Is 2.5 more than 2?',
      'What did Hamlet mean by "to be or not to be?"',
      'Is that what you mean by "fair"?',
      '- One idea\n- What would you add?',
      'Really?!',
      'Could you share the numbers? Then I can work it out.',
      'So H₂ limits. Want me to walk through it? I can also draw it as a table.',
      'What do you think happens to the leftover N₂? Work it out before you read on.',
      'Which one runs out first? Look at the ratio.',
      'Does that make sense? If not, tell me which part is fuzzy.',
      'Is it 5 mol or 5 g? I assumed mol above.',
      'Which one runs out first?\n\nLook at the ratio.',
    ]) assert.equal(endsWithQuestion(t), true, t);
  });
  test('false', () => {
    for (const t of [
      '', null, undefined,
      'Which one runs out first? Oxygen does, because each mole of it uses two of hydrogen.',
      'What limits it? Oxygen.',
      'Why does it stop? Look at the ratio: 2 to 1, so oxygen is gone first.',
      'What happens if you heat it? If you heat it, it expands.',
      'Why does it float? Ice is less dense.',
      'Ask yourself: "Is this true?"',
      'Ask yourself: “Who wrote this, and when?”',
      'Oxygen runs out first.\n\n## Why does it matter?',
      'Two checks help.\n> Is it signed?',
      'The answer is 4 mol.',
      '```\nwhat?\n```',
    ]) assert.equal(endsWithQuestion(t), false, String(t));
  });
});

describe('revealsOpenCard', () => {
  const sameNo = concept();
  const pick = concept({ question: 'With 5 mol H₂ and 2 mol O₂ making water, which one runs out first?', ...options('Oxygen', 'Hydrogen', 'Both at once') });

  test('the keyed value, in any format', () => {
    for (const t of ['So you need 12 mol.', 'That is 12.0 moles of hydrogen.', 'You need twelve mol.', '4 × 3 = 12']) assert.equal(revealsOpenCard(t, numeric()), true, t);
    for (const t of ['Each N₂ uses three H₂, so multiply by the ratio.', 'Start from 4 mol N₂ and the 3 in front of H₂.', '12 g is a mass, not an amount.']) assert.equal(revealsOpenCard(t, numeric()), false, t);
  });
  test('the keyed words, reworded or not', () => {
    for (const t of ['The water stays the same.', 'Extra hydrogen has nothing to react with, so the amount of water stays where it was.']) assert.equal(revealsOpenCard(t, sameNo), true, t);
    for (const t of ['Oxygen runs out before hydrogen does.', "It's oxygen, not hydrogen.", 'So the answer is oxygen.']) assert.equal(revealsOpenCard(t, pick), true, t);
  });
  test('ruling out every other option', () => {
    assert.equal(revealsOpenCard("It doesn't go up. And it doesn't go down either.", concept(options('Nothing changes', 'It goes up', 'It goes down'))), true);
    assert.equal(revealsOpenCard("It doesn't go up just because you add more.", concept(options('Nothing changes', 'It goes up', 'It goes down'))), false);
  });
  test('its letter, and only its letter', () => {
    assert.equal(revealsOpenCard('The answer is A.', sameNo), true);
    for (const t of ['Look at option b again.', 'The answer is a ratio.']) assert.equal(revealsOpenCard(t, sameNo), false, t);
  });
  test('help that only sets the problem up is fine', () => {
    for (const t of ['Think of making sandwiches: two slices of bread for each piece of cheese.', 'Compare how much hydrogen and oxygen the reaction uses each time.',
      'Hydrogen has 5 mol. Oxygen has 2 mol.', '']) {
      assert.equal(revealsOpenCard(t, pick), false, t);
      assert.equal(revealsOpenCard(t, sameNo), false, t);
    }
  });
  test('an open card in the frame\'s shape works too; one with no key counts as revealed', () => {
    const frame = { prompt: sameNo.question, choices: [{ id: 'a', label: 'It stays the same' }, { id: 'b', label: 'It goes up' }], key: 'a' };
    assert.equal(revealsOpenCard('The water stays the same.', frame), true);
    assert.equal(revealsOpenCard('Count the oxygen first.', frame), false);
    assert.equal(revealsOpenCard('Anything', { ...frame, key: null }), true);
    assert.equal(revealsOpenCard('Anything', null), true);
  });
  test('every good card is given away by its own keyed option', () => {
    const missed = good.filter((g) => !revealsOpenCard(`Here it is. ${g.card[`option_${g.card.key}`]}.`, g.card)).map((g) => g.name);
    assert.deepEqual(missed, []);
  });
});

describe('falseAbsolutes (a flag, not a truth check)', () => {
  const words = (t) => falseAbsolutes(t).map((f) => f.word);
  test('flags absolute claims, true ones as well', () => {
    assert.deepEqual(words('A chatbot never knows what is true.'), ['never']);
    assert.deepEqual(words('AI is always wrong about dates. It is impossible to check.'), ['always', 'impossible']);
    assert.deepEqual(words('That is guaranteed. It works every time.'), ['guaranteed', 'every time']);
    assert.deepEqual(words('A square always has four sides.'), ['always']);
  });
  test('leaves out hedges, advice and quoted words', () => {
    for (const t of ['It is not always right.', "It isn't always right.", 'It is almost never exact.', 'Always check the units.', 'So never paste your address.', 'Watch for words like "always" and "never".', 'It is often wrong.']) assert.deepEqual(words(t), [], t);
  });
  test('gives the sentence, for the regeneration note', () => {
    assert.deepEqual(falseAbsolutes('It guesses. It never checks.'), [{ word: 'never', sentence: 'It never checks.' }]);
  });
});

describe('mathClaims', () => {
  const value = (s) => { const r = evaluateExpression(s); return r && `${r.n}/${r.d}`; };
  test('evaluateExpression: exact fractions, plain arithmetic only', () => {
    for (const [s, v] of [['4 * 3', '12/1'], ['(22 - 7) / 3', '5/1'], ['0.1 + 0.2', '3/10'], ['10 / 3', '10/3'], ['-(2 - 5)', '3/1'], ['.5*4', '2/1'], ['2 - 3 - 4', '-5/1'], ['12 / 3 / 2', '2/1']]) assert.equal(value(s), v, s);
    for (const s of ['', ' ', '1/0', '2(3)', '2 3', '4 × 3', '2**3', '2^3', '1e3', '((1)', '1.', '4 mol', 'x', null, 5, '1'.repeat(121), 'constructor']) assert.equal(value(s), null, String(s));
  });
  test('quantities: values, not subscripts, exponents or coefficients', () => {
    const list = (t) => quantities(t).map((q) => q.value);
    for (const [t, v] of [['2.5 mol O₂', [2.5]], ['1/2', [0.5]], ['1 1/2 cups', [1.5]], ['$12.50', [12.5]], ['H₂O, 2x and x²', []], ['Step 2: 5', [5]], ['2H₂ + O₂ → 2 H₂O', []], ['x = -4', [-4]], ['5 - 3', [5, 3]], ['carbon-14', [14]], ['1,000 g', [1000]]]) assert.deepEqual(list(t), v, t);
  });
  test('falseMathClaims: false ones', () => {
    for (const t of ['2.5 is less than 2', '2.5 mol, which is less than the 2 mol available', '2 x 3 = 5', '2 × 3 = 5', '2³ = 6', '7/2 = 4', '10/3 = 3', '3 + 4 = 8 mol', '1 m = 10 cm', '4 mol N₂ × 3 = 9 mol', 'x = 2 + 3 = 6',
      '(2.5 is less than 2)', '0.35 is greater than 0.4', '20% of 50 = 12', '2 plus 2 equals 5', '2(3) = 5', '50% = 0.4', '200 + 1 = 200', '2.5 < 2', '6.0 × 10²³ × 2 = 1.2 × 10²²', '2 is not less than 5']) {
      assert.equal(falseMathClaims(t).length, 1, t);
    }
  });
  test('falseMathClaims: true ones, and everything it can\'t judge', () => {
    for (const t of ['2x + 3 = 7', '3 = 2x', 'sin(30) = 0.5', '√9 = 3', '3! = 6', 'log 100 = 2', 'the average of 3 and 5 = 4', 'f(2) = 7', '2H₂ + O₂ → 2H₂O', '1 mol = 22.4 L', '2 mol H₂ = 1 mol O₂', '10/3 = 3.33', '22/7 = 3.14',
      '2 L × 1000 = 2000 mL', '1 kg = 1000 g', '500 mL is less than 1 L', '20% of 50 = 10', '1010 = 10 in binary', '3:1 = 6:2', 'half of 6 = 3', '5 is less than 3 million', '|−3| = 3', '2m + 1 = 5', '2m = 10',
      'the product of 3 and 4 is greater than 10', '3 m × 200 cm = 6 m²', '-2² = -4', 'which one = 5', '0 °C = 32 °F', '12 = 4 × n', '30° + 60° = 90°', '2 to the power of 3 = 8', 'a 3 N and a 4 N vector: 3 N + 4 N = 5 N']) {
      assert.deepEqual(falseMathClaims(t), [], t);
    }
  });
});

describe('hostile input', () => {
  test('sameLabel is symmetric on every pair of good options', () => {
    const labels = good.flatMap((g) => ['a', 'b', 'c'].map((l) => g.card[`option_${l}`]));
    for (const a of labels) { assert.ok(sameLabel(a, a), a); for (const b of labels) assert.equal(sameLabel(a, b), sameLabel(b, a), `${a} | ${b}`); }
  });
  test('long and repetitive texts stay fast', () => {
    const start = process.hrtime.bigint();
    for (const s of ['a.', '?', '"', "'", '1 ', '1=', '(', '((1)', '1+', 'x = 1 ', 'never ', 'is ', 'not ', '"?', ' .', '1,000', 'A) ', '- ', '**', 'H2']) {
      const t = s.repeat(Math.ceil(8000 / s.length));
      endsWithQuestion(t); falseAbsolutes(t); revealsOpenCard(t, numeric()); revealsOpenCard(t, concept()); falseMathClaims(t);
      validateCard(concept({ question: t.slice(0, 160).trim() || 'x', option_a: t.slice(0, 70).trim() || 'x' }), { answer: t, question: t });
    }
    const ms = Number(process.hrtime.bigint() - start) / 1e6;
    assert.ok(ms < 5000, `${Math.round(ms)} ms`);
  });
});

describe('a card is worked out without the model\'s arithmetic', () => {
  const answer = 'The balanced equation is N₂ + 3H₂ → 2NH₃. Compare the ratio you have with the ratio you need.';
  const numeric = (question, labels, key, answer_expression = null, answer_unit = null) => ({
    fit: 'ask', item_type: answer_expression ? 'numeric' : 'concept', question,
    option_a: labels[0], option_b: labels[1], option_c: labels[2] || null, option_d: null, key,
    misconception_a: key === 'a' ? null : 'Mixes up what is asked for', misconception_b: key === 'b' ? null : 'Uses one number of the two', misconception_c: labels[2] && key !== 'c' ? 'Takes the wrong amount' : null, misconception_d: null,
    answer_expression, answer_unit, subject: 'Other', topic: 'Numbers', skill: 'Work it out', objective: 'Work it out.',
  });
  const rule = (card) => { const r = validateCard(card, { question: 'How does this work?', answer }); return r.ok ? r.checked : r.rule; };
  // [question, options, the wrong key and the arithmetic shown with it, the right key, its arithmetic, unit]
  for (const [q, labels, wrong, bad1, right, good1, unit] of [
    ['With 5 mol N₂ and 12 mol H₂, which reactant runs out first?', ['N₂', 'H₂', 'Both together'], 'a', null, 'b', null],
    ['With 5 mol N₂ and 12 mol H₂, which reactant is left over?', ['N₂', 'H₂', 'NH₃'], 'b', null, 'a', null],
    ['With 5 mol N₂ and 12 mol H₂, how many moles of N₂ are left over?', ['2 mol', '1 mol', '3 mol'], 'a', '5 - 12/4', 'b', '5 - 12/3', 'mol'],
    ['With 5 mol N₂ and 12 mol H₂, how many moles of NH₃ can form?', ['8 mol', '10 mol', '12 mol'], 'b', '5 * 2', 'a', '12 / 3 * 2', 'mol'],
    ['If the equation were 3x + 7 = 31, what would x be?', ['6', '8', '10'], 'a', '(31 - 7) / 4', 'b', '(31 - 7) / 3'],
    ['What value of x makes 4(x + 3) = 28 true?', ['4', '7', '10'], 'b', '28 / 4', 'a', '28 / 4 - 3'],
    ['A $50 shirt is 20% off. What is the sale price?', ['$10', '$40', '$30'], 'a', '50 * 20 / 100', 'b', '50 - 50 * 20 / 100', '$'],
    ['A $50 shirt is 20% off. How much do you save?', ['$10', '$40', '$30'], 'b', '50 * 80 / 100', 'a', '50 * 20 / 100', '$'],
    ['A 6 kg box accelerates at 3 m/s². What net force acts on it?', ['2 N', '18 N', '9 N'], 'a', '6 / 3', 'b', '6 * 3', 'N'],
    ['A car goes 150 km in 2.5 h. What is its average speed?', ['60 km/h', '375 km/h', '148 km/h'], 'b', '150 * 2.5', 'a', '150 / 2.5', 'km/h'],
  ]) {
    test(q, () => {
      assert.equal(rule(numeric(q, labels, wrong, bad1, unit)), 'answer_mismatch', 'the wrong key');
      assert.equal(rule(numeric(q, labels, right, good1, unit)), 'code', 'the right one');
    });
  }

  test('arithmetic that gives another kind of quantity is refused where no formula is known', () => {
    const q = 'A 6 kg box accelerates at 3 m/s², pulled by one rope on ice. What is the total pull?';
    assert.equal(rule(numeric(q, ['2 N', '18 N', '9 N'], 'a', '6 / 3', 'N')), 'answer_mismatch');
    assert.equal(rule(numeric(q, ['2 N', '18 N', '9 N'], 'b', '6 * 3', 'N')), 'expression');
  });

  test('a question with more in it than the rule covers is left to the arithmetic', () => {
    for (const [q, labels, key, e, unit] of [
      ['The same 1200 kg car at 3 m/s² now carries an extra 300 kg. What net force is needed?', ['4500 N', '3600 N', '900 N'], 'a', '(1200 + 300) * 3', 'N'],
      ['A 60 kg person rides an elevator that speeds up at 2 m/s². What does the floor push with, at g = 10 m/s²?', ['720 N', '600 N', '120 N'], 'a', '60 * (10 + 2)', 'N'],
      ['You add 3 mol H₂ to 4 mol N₂ and 9 mol H₂. How many moles of NH₃ form?', ['8 mol', '6 mol', '2 mol'], 'a', '(9 + 3) / 3 * 2', 'mol'],
    ]) assert.equal(rule(numeric(q, labels, key, e, unit)), 'expression', q);
  });
});

describe('false sentences about a reaction', () => {
  const card = numericCard();
  function numericCard() {
    return {
      question: 'With 4 mol N₂ and 9 mol H₂, which reactant runs out first?', option_a: 'H₂', option_b: 'N₂', option_c: 'Both together', option_d: null, key: 'a',
    };
  }
  const answer = 'The balanced equation is N₂ + 3H₂ → 2NH₃.';
  test('whyRule', () => {
    for (const why of [
      '4 mol N₂ needs 9 mol H₂, so the hydrogen is just enough.', '4 mol N₂ needs only 8 mol H₂, so H₂ is the smaller amount.',
      'Because 4 mol N₂ needs 9 mol H₂, it runs out first.', 'You need 9 mol H₂ for 4 mol N₂.', '9 mol H₂ makes 9 mol NH₃.', 'With this ratio, N₂ runs out first.',
    ]) assert.ok(['why_false_math', 'why_wrong_option'].includes(whyRule(why, card, { answer })), why);
    for (const why of [
      '4 mol N₂ needs 12 mol H₂, but you have only 9 mol, so H₂ runs out first.', 'You need 12 mol H₂ for 4 mol N₂, and you have 9 mol.', '9 mol H₂ makes only 6 mol NH₃, so hydrogen sets the limit.',
    ]) assert.equal(whyRule(why, card, { answer }), null, why);
  });
});

describe('help that gives an open card away in other words', () => {
  const open = (prompt, labels, itemType = 'procedural') => ({ prompt, itemType, choices: labels.map((label, i) => ({ id: 'abc'[i], label })), key: 'a' });
  const water = open('If you add more O₂ but keep H₂ at 5 mol, what happens to the amount of water?', ['It stays the same', 'It goes up', 'It goes down']);
  const moles = open('In N₂ + 3H₂ → 2NH₃, how much H₂ do 4 mol N₂ need?', ['12 mol', '9 mol', '4 mol']);
  const step = open('To solve 4x − 9 = 27, what do you do first?', ['Add 9 to both sides', 'Divide both sides by 4', 'Subtract 9 from both sides']);
  test('caught', () => {
    for (const [text, card] of [
      ['Extra oxygen just sits there unused. You can\'t make more water without more hydrogen.', water],
      ['Adding more oxygen gives you no extra water.', water],
      ['Each nitrogen takes three hydrogens, so four of them need three times as many: a dozen.', moles],
      ['Undo the minus nine by doing the opposite on each side, then split by four.', step],
    ]) assert.equal(revealsOpenCard(text, card), true, text);
  });
  test('left alone', () => {
    for (const [text, card] of [
      ['Think of making sandwiches: bread and cheese go together in a fixed ratio.', water],
      ['With ten slices of bread and two of cheese, more bread makes no more sandwiches.', water],
      ['A balanced equation is a recipe. It tells you the ratio in which things react.', moles],
      ['An equation is like a scale: do one thing to one side and it tips.', step],
    ]) assert.equal(revealsOpenCard(text, card), false, text);
  });
  test('on a concept or AI literacy card one idea in other words counts as told', () => {
    const chatbot = open('Why might a chatbot state a made-up date with full confidence?', ['It predicts likely words, not checked facts', 'It wants to seem smart', 'It read the date in a book'], 'ai_literacy');
    const text = 'A chatbot guesses which text usually comes next. It has no step where it looks things up.';
    assert.equal(sameIdea(text, chatbot), true);
    assert.equal(sameIdea('Bread rises when yeast makes gas.', chatbot), false);
    assert.equal(sameIdea(text, { ...chatbot, itemType: 'numeric' }), false);
  });
});
