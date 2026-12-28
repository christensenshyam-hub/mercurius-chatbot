'use strict';

// Cards of a live run that passed every check and were wrong or broken
// (tests/fixtures/r2-fixes/live-cards-2026-12-22.json), one rule each, and
// good cards close to them that must still pass.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { validateCard, whyRule } = require('../lib/coach/cardValidators');
const { readCard, CARD_PROMPT, STEP_TWO_PROMPT } = require('../lib/coach/cardCall');
const { workOut, falseLimit, falseMistake, limitClaims } = require('../lib/coach/cardSolve');
const { singleQuantity, leadQuantity, asksForNumber, noWorking, sameAmounts } = require('../lib/coach/cardNumbers');
const live = Object.fromEntries(require('./fixtures/r2-fixes/live-cards-2026-12-22.json').cards.map((c) => [c.id, c]));

const read = (id, change = {}) => readCard({ ...live[id].card, ...change }, live[id]);
const ruleOf = (id, change) => { const r = read(id, change); return r.ok ? r.code : r.rule; };
const AMMONIA = 'N₂ + 3H₂ → 2NH₃';

describe('a count is checked whatever item_type says', () => {
  test('ai-token: 5 tokens, not 3', () => {
    assert.equal(ruleOf('ai-token'), 'answer_mismatch');
    // The words around it are not what refuses it, nor is the arithmetic.
    assert.equal(ruleOf('ai-token', { answer_expression: '1 + 1 + 1' }), 'answer_mismatch');
    assert.equal(ruleOf('ai-token', { option_a: '5 tokens, two for each long word', answer_expression: '2 + 1 + 2', why: 'Each long word is two tokens and the short one is one, which makes 5 tokens.' }), 'ok_code');
  });
  test('ai-token: a split the question does not give can\'t be counted', () => {
    assert.equal(ruleOf('ai-token', { question: "Roughly how many tokens is 'playfully fully playfully'?" }), 'token_count');
  });
  test('bio-mitosis-meiosis: worked out in code, and refused with a wrong key or none', () => {
    assert.equal(ruleOf('bio-mitosis-meiosis'), 'ok_code');
    assert.equal(ruleOf('bio-mitosis-meiosis', { key: 'b', misconception_a: 'That is the number after meiosis.' }), 'answer_mismatch');
    assert.equal(ruleOf('bio-mitosis-meiosis', { question: 'How many chromosomes does each new human cell have after meiosis?', answer_expression: null }), 'answer_expression');
  });
  test('the value an option starts with is the one the arithmetic gives', () => {
    const card = { ...live['bio-mitosis-meiosis'].card, item_type: 'concept', question: 'A box has 4 rows of 6 eggs. How many eggs are in it?', answer_unit: null };
    const rule = (option_a, answer_expression) => { const r = validateCard({ ...card, option_a, option_b: '10 eggs in the box', option_c: '46 eggs in the box', answer_expression }); return r.ok ? 'ok' : r.rule; };
    assert.equal(rule('24 eggs, six in each row', '4 * 6'), 'ok');
    assert.equal(rule('20 eggs, not 24', '4 * 6'), 'answer_mismatch');
    assert.equal(rule('24 eggs, six in each row', null), 'answer_expression');
  });
  test('leadQuantity', () => {
    for (const [t, v] of [['3 tokens, one per chunk shown', 3], ['8 mol NH₃, limited by H₂', 8], ['23 chromosomes in each new cell', 23], ['about 5 m to the left', 5]]) assert.equal((leadQuantity(t) || {}).value, v, t);
    for (const t of ['2H₂ + O₂ → 2H₂O', '2x = 10', 'Subtract 7 from both sides', '15 divided by 3', '3 + 4']) assert.equal(leadQuantity(t), null, t);
  });
  test('workOut: chromosomes and tokens, or null when it can\'t tell', () => {
    const judge = (q, label) => { const w = workOut(q); return w && w.judge(label); };
    assert.equal(judge('A cell with 8 chromosomes divides by mitosis. How many chromosomes does each daughter cell have?', '8 chromosomes, the same as before'), true);
    assert.equal(judge('A cell with 8 chromosomes goes through meiosis. How many chromosomes are in each sex cell?', '8 chromosomes'), false);
    for (const q of ['A sperm cell made by meiosis has 4 chromosomes. How many chromosomes does each body cell have?', 'A cell with 8 chromosomes is in mitosis. During anaphase, how many chromosomes does each cell have?',
      'A cell with 8 chromosomes divides. How many chromosomes does each cell have after mitosis, and after meiosis?', "How many tokens is 'cat'?", "A model splits 'cats' into 'cat' and 's'. How many tokens is 'cats and dogs'?"]) assert.equal(workOut(q), null, q);
    assert.equal(judge('A model splits “unhappy” into “un” and “happy”. How many tokens is “unhappy happy”?', '3 tokens'), true);
  });
});

describe('the result alone is no arithmetic', () => {
  test('chem-ph: "3" for a pH code can\'t work out', () => assert.equal(ruleOf('chem-ph'), 'answer_expression'));
  test('noWorking', () => {
    for (const [src, q] of [['8', 'How many form?'], ['(3)', 'What is the pH?'], ['1 + 1 + 1', 'How many tokens?'], ['3', 'Of 3, 5 and 7 boxes, how many are full?']]) assert.equal(noWorking(src, q), true, src);
    for (const [src, q] of [['4 * 2', ''], ['(9 + 1) / 2', ''], ['0 / 10', ''], ['9', 'What is the median of 3, 7, 9, 12 and 20?']]) assert.equal(noWorking(src, q), false, src);
  });
});

describe('a claim about the limiting reactant', () => {
  const amounts = `With ${AMMONIA}, you have 4 mol N₂ and 12 mol H₂. How many moles of NH₃ form?`;
  test('chem-ammonia: the amounts match, so nothing limits', () => {
    assert.equal(ruleOf('chem-ammonia'), 'answer_mismatch');
    assert.equal(ruleOf('chem-ammonia', { option_a: '8 mol NH₃', option_b: '6 mol NH₃', option_c: '4 mol NH₃' }), 'why_false_math', 'the reason says N₂ is the limit');
    assert.equal(ruleOf('chem-ammonia', { option_a: '8 mol NH₃', option_b: '6 mol NH₃', option_c: '4 mol NH₃', why: 'The amounts match the 1 to 3 ratio exactly, so all of both react and 8 mol NH₃ forms.' }), 'ok_code');
  });
  test('the option and the reason name the same one, with or without an equation', () => {
    const card = { question: 'Which one sets the amount?', option_a: 'H₂ is the limit', option_b: 'N₂ is the limit', option_c: 'Both at once', key: 'a' };
    assert.equal(whyRule('The N₂ is now the limit, and there is more than enough H₂ here.', card), 'why_wrong_option');
    assert.equal(whyRule('H₂ is the limit, and there is more than enough N₂ here.', card), null);
  });
  test('falseLimit and limitClaims', () => {
    const at = { question: amounts };
    for (const t of ['8 mol, limited by H₂', 'N₂ is now the limit', 'The limiting reactant is H₂']) assert.equal(falseLimit(t, at), true, t);
    for (const t of ['H₂ is used up, and so is N₂', 'Neither one is limiting', 'If H₂ were limiting, N₂ would be left']) assert.equal(falseLimit(t, at), false, t);
    const short = { question: amounts.replace('12', '9') };
    assert.equal(falseLimit('6 mol, limited by H₂', short), false);
    assert.equal(falseLimit('8 mol, limited by N₂', short), true);
    assert.deepEqual(limitClaims('The rate is limited by the amount of light'), []);
  });
});

describe('the options, the question and the notes', () => {
  test('alg-quadratic: an option says that it is wrong', () => {
    assert.equal(ruleOf('alg-quadratic'), 'option_verdict');
    assert.equal(ruleOf('alg-quadratic', { option_b: '-5 and 3' }), 'ok');
  });
  test('bio-punnett: "how many" and percents', () => assert.equal(ruleOf('bio-punnett'), 'answer_kind'));
  test('chem-h2-o2: the student\'s question with the equation added', () => {
    assert.equal(ruleOf('chem-h2-o2'), 'repeated_question');
    const asked = live['chem-h2-o2'].question;
    for (const q of ['3 mol H₂ reacts with 2 mol O₂. How many moles of H₂O form?', '5 mol H₂ reacts with 2 mol O₂. How many moles of H₂ are left?', '5 mol H₂ and 2 mol O₂ react with an 80% yield. How many moles of H₂O form?']) assert.equal(sameAmounts(q, asked), false, q);
  });
  test('chem-ph: "that is the original pH" under a value nobody gave is left out', () => {
    const { card, question, answer } = live['chem-ph'];
    const at = (label) => ({ label, question: card.question, sources: [question, answer], why: card.why });
    assert.equal(falseMistake(card.misconception_a, at('1')), true);
    assert.equal(falseMistake(card.misconception_b, at('2')), false);
  });
  test('the prompts say so', () => {
    for (const p of [CARD_PROMPT, STEP_TWO_PROMPT]) for (const words of ['limited by H₂', 'the result alone', 'right or wrong', 'how many tokens a text has', 'match exactly']) assert.ok(p.includes(words), words);
  });
});

// --- the review of these rules --------------------------------------------------
/** A card with its key first → 'ok', 'ok_code', 'ok_expression', or the rule it breaks. */
const cardOf = (question, options, more = {}) => {
  const { expression = null, unit = null, type = 'concept', why = 'It follows from what the question gives.', answer = '' } = more;
  const [option_a, option_b, option_c] = options;
  const r = readCard({
    fit: 'ask', item_type: type, question, answer_expression: expression, answer_unit: unit, option_a, option_b, option_c, option_d: null, key: 'a', why,
    misconception_a: null, misconception_b: 'That mixes up two steps.', misconception_c: 'That leaves one part out.', misconception_d: null,
    subject: 'Other', topic: 'Practice', skill: 'Practice', objective: 'Practice one idea',
  }, { question: 'Can you explain this topic to me?', answer });
  return r.ok ? r.code : r.rule;
};
const TIE = 'With 2H₂ + O₂ → 2H₂O, 4 mol H₂ and 2 mol O₂ react.';
const WATER = `${TIE} How many moles of H₂O form?`;
const NH3 = 'With N₂ + 3H₂ → 2NH₃, 2 mol N₂ and 9 mol H₂ react. How many moles of NH₃ form?';

describe('review: which reactant limits', () => {
  test('amounts that match exactly: "neither" is right', () => {
    assert.equal(cardOf(WATER, ['4 mol H₂O', '2 mol H₂O', '6 mol H₂O'], { expression: '4 * 1', why: 'Neither H₂ nor O₂ is limiting, so all of both react and 4 mol H₂O forms.' }), 'ok_code');
    assert.equal(cardOf(`${TIE} Which reactant is limiting?`, ['Neither H₂ nor O₂ is limiting', 'H₂ is limiting', 'O₂ is limiting'], { why: 'The amounts match the 2 to 1 ratio, so both run out together.' }), 'ok_code');
    assert.equal(cardOf(`${TIE} Which reactant is limiting?`, ['Neither one is limiting', 'H₂ is limiting', 'O₂ is limiting'], { why: 'The amounts match, so neither H₂ nor O₂ is limiting.' }), 'ok_code');
    assert.equal(cardOf(`${TIE} Which reactant is limiting?`, ['H₂ is limiting', 'Neither H₂ nor O₂ is limiting', 'O₂ is limiting']), 'answer_mismatch');
    assert.equal(cardOf('With 2H₂ + O₂ → 2H₂O, 4 mol H₂ and 3 mol O₂ react. Which reactant is limiting?', ['Neither H₂ nor O₂ is limiting', 'H₂ is limiting', 'O₂ is limiting']), 'answer_mismatch');
  });
  test('a number with a remark about a reactant', () => {
    const others = ['6 mol NH₃', '2 mol NH₃'];
    const ruleOfKey = (label, why) => cardOf(NH3, [label, ...others], { expression: '2 * 2', why });
    for (const t of ['4 mol NH₃, since H₂ is short', '4 mol NH₃, with N₂ left over', '4 mol NH₃, no H₂ left', '4 mol NH₃, because of the H₂', '4 mol NH₃ (hydrogen decides)', '4 mol NH₃, not limited by N₂', '4 mol NH₃, limited by N₂ and H₂', '4 mol NH₃, all H₂ reacts']) assert.match(ruleOfKey(t), /^(?:limit_claim|answer_mismatch)$/, t);
    for (const t of ['4 mol NH₃', '4 mol NH₃, limited by N₂', '4 mol NH₃, since N₂ is limiting', '4 mol NH₃, with H₂ left over']) assert.equal(ruleOfKey(t), 'ok_code', t);
    for (const t of ['4 mol H₂O, O₂ runs out first', '4 mol H₂O, capped by O₂', '4 mol H₂O, limited by H₂']) assert.equal(cardOf(WATER, [t, '2 mol H₂O', '6 mol H₂O'], { expression: '2 * 2' }), 'answer_mismatch', t);
    // The reactant the question asks about is no remark.
    assert.equal(cardOf(NH3.replace('How many moles of NH₃ form?', 'How many moles of H₂ are left?'), ['3 mol H₂ left over', '1 mol H₂ left over', '7 mol H₂ left over'], { expression: '9 - 2 * 3' }), 'ok_code');
  });
  test('a false reason beside the right number', () => {
    const why = (text, q = NH3) => cardOf(q, q === NH3 ? ['4 mol NH₃', '6 mol NH₃', '2 mol NH₃'] : ['4 mol H₂O', '2 mol H₂O', '6 mol H₂O'], { expression: '2 * 2', why: text });
    for (const t of ['N₂ is in excess, and 4 mol NH₃ forms.', 'H₂ runs out first, so 4 mol NH₃ forms.', 'There is excess N₂, so 4 mol NH₃ forms.', 'Unused N₂ stays, and 4 mol NH₃ forms.', 'With no H₂ left, 4 mol NH₃ has formed.']) assert.equal(why(t), 'why_false_math', t);
    for (const t of ['H₂ is in excess, and 4 mol NH₃ forms.', 'N₂ runs out first, so 4 mol NH₃ forms.', 'There is no N₂ left over once 4 mol NH₃ forms.', 'With 0 mol N₂ left and extra H₂, 4 mol NH₃ forms.']) assert.equal(why(t), 'ok_code', t);
    for (const t of ['O₂ runs out first, and it makes 4 mol H₂O.', 'H₂ is in excess, so O₂ decides and 4 mol H₂O forms.', 'O₂ is short, so 4 mol H₂O forms.']) assert.equal(why(t, WATER), 'why_false_math', t);
    for (const t of ['H₂ runs out as the O₂ does, and 4 mol H₂O forms.', 'No H₂ is left and no O₂ is left, and 4 mol H₂O forms.']) assert.equal(why(t, WATER), 'ok_code', t);
  });
});

describe('review: percents, fractions, times and ohms are numbers', () => {
  const PUNNETT = [
    ['In a cross of Aa and Aa, what percent of offspring are expected to be aa?', '25%', ['50%', '75%']],
    ['In a cross of Bb and bb, what percent of offspring are expected to be bb?', '50%', ['25%', '75%']],
    ['What fraction of offspring from Aa and Aa show the dominant trait?', '3/4', ['1/4', '1/2']],
    ['If two Aa parents have a child, what is the probability that it is heterozygous?', '1/2', ['1/4', '3/4']],
    ['In a cross of Tt × tt, what percent of the offspring show the recessive trait?', '50%', ['25%', '100%']],
  ];
  test('a one-gene cross is worked out in code', () => {
    for (const [q, right, wrong] of PUNNETT) {
      assert.equal(cardOf(q, [right, ...wrong]), 'ok_code', q);
      for (const w of wrong) {
        assert.equal(cardOf(q, [w, right, wrong.find((x) => x !== w)]), 'answer_mismatch', `${q} ${w}`);
        // The model's own arithmetic agrees with the wrong key.
        assert.equal(cardOf(q, [w, right, wrong.find((x) => x !== w)], { expression: w.includes('%') ? `${parseInt(w, 10) / 25} / 4 * 100` : w }), 'answer_mismatch', `${q} ${w}`);
      }
    }
    for (const q of ['In a cross of AaBb and AaBb, what percent are aabb?', 'Aa is crossed with Aa. Among the dominant offspring, what fraction are Aa?', 'Red RR and white rr show incomplete dominance. In Rr × Rr, what percent are Rr?', 'What percent of students like math?', 'In a cross of Aa and Aa, what percent do not show the dominant trait?']) assert.equal(workOut(q), null, q);
  });
  test('with no arithmetic beside it, such a key is refused', () => {
    assert.equal(cardOf('What percent of the class passed if three of four did?', ['75%', '25%', '43%']), 'answer_expression');
    assert.equal(cardOf('What fraction of the pizza is left after half of a half is eaten?', ['3/4', '1/4', '1/2']), 'answer_expression');
    assert.equal(cardOf('A wire is stretched. How many times larger is its resistance?', ['4 times', '2 times', '8 times']), 'answer_expression');
  });
  test('ohms and "times"', () => {
    const series = 'Two 6 Ω resistors are in series. What is the total resistance?';
    assert.equal(cardOf(series, ['12 Ω', '3 Ω', '6 Ω']), 'ok_code');
    for (const expression of [null, '6 / 2']) assert.equal(cardOf(series, ['3 Ω', '12 Ω', '6 Ω'], { expression }), 'answer_mismatch');
    assert.equal(cardOf('A 3 Ω and a 6 Ω resistor are in parallel. What is the total resistance?', ['2 Ω', '9 Ω', '18 Ω']), 'ok_code');
    assert.equal(cardOf('Two resistors, 4 Ω and 12 Ω, are in parallel. What is the equivalent resistance?', ['3 ohms', '16 ohms', '8 ohms']), 'ok_code');
    const energy = 'Speed doubles. How many times larger is the kinetic energy?';
    assert.equal(cardOf(energy, ['4 times', '2 times', '8 times']), 'ok_code');
    assert.equal(cardOf(energy, ['2 times', '4 times', '8 times'], { expression: '2 * 1' }), 'answer_mismatch');
    const acid = 'The pH drops from 5 to 3. How many times more acidic is it?';
    assert.equal(cardOf(acid, ['100 times', '20 times', '2 times'], { expression: '10 * 10' }), 'ok_code');
    assert.equal(cardOf(acid, ['20 times', '100 times', '2 times'], { expression: '10 * 2' }), 'answer_mismatch');
  });
  test('singleQuantity and asksForNumber', () => {
    for (const [t, v] of [['12 Ω', 12], ['3 ohms', 3], ['4 times larger', 4], ['100 times more acidic', 100], ['1.5 times as much', 1.5]]) assert.equal((singleQuantity(t) || {}).value, v, t);
    for (const t of ['3 times x', '2 times the sum', '3 times 4', '4 times a day on weekends']) assert.equal(singleQuantity(t), null, t);
    assert.equal(cardOf('What is the resistance of the heater?', ['2 kΩ', '2 Ω', '20 Ω']), 'ok', 'two sizes of a unit are two answers');
    for (const q of ['What percentage passes?', 'What fraction is left?', 'What is the probability of heads?']) assert.equal(asksForNumber(q), true, q);
    assert.equal(asksForNumber('What does a percent compare?'), false);
  });
});

describe('review: a step that changes nothing is no working', () => {
  test('noWorking', () => {
    for (const src of ['46 * 1', '1 * 46', '46 / 1', '46 + 0', '0 + 46', '(46) * 1', '1 * 46 * 1', '(46 + 0) / 1', '46 - 0', '46 * 1.0']) assert.equal(noWorking(src, 'How many?'), true, src);
    for (const src of ['4 * 10', '10 + 1', '6 / 12', '5 * 0', '0 / 10', '1 / 4', '10 - 1', '1 / 4 * 100', '3 * 1.5', '2 + 0.5', '(1 + 2) * 1']) assert.equal(noWorking(src, 'How many?'), false, src);
  });
  test('a measure that carries over is one, a count is not', () => {
    assert.equal(noWorking('50 * 1', 'You push a wall with 50 N. How big is the force back?'), false);
    for (const [src, q] of [['50', 'You push a wall with 50 N. How big is the force back?'], ['30 * 1', 'You push a wall with 50 N. How big is the force back?'], ['14 * 1', 'How many protons does a carbon-14 atom have?']]) assert.equal(noWorking(src, q), true, src);
  });
  test('the cards that got past', () => {
    assert.equal(cardOf('How many chromosomes does a human sperm cell have?', ['46 chromosomes', '23 chromosomes', '92 chromosomes'], { expression: '46 * 1' }), 'answer_expression');
    assert.equal(cardOf('How many protons does a carbon-14 atom have?', ['14 protons', '6 protons', '8 protons'], { expression: '14 * 1' }), 'answer_expression');
    assert.equal(cardOf('What is x² when x = 5?', ['10', '25', '7'], { expression: '5 * 2' }), 'answer_mismatch');
    assert.equal(cardOf('What is x² when x = 5?', ['25', '10', '7'], { expression: '5 * 5' }), 'ok_code');
  });
  test('tokens: refused without quotes too, unless the question gives a count of them', () => {
    const none = ['6 tokens', '9 tokens', '12 tokens'];
    assert.equal(cardOf('About how many tokens does a 6-word sentence have?', none, { expression: '3 * 2' }), 'token_count');
    assert.equal(cardOf('The word strawberry is split into straw and berry. How many tokens does a model read for strawberry?', ['10 tokens, one per letter', '2 tokens, one per piece', '1 token, the whole word'], { expression: '5 + 5' }), 'token_count');
    assert.equal(cardOf('If 1 token is about 4 characters, how many tokens is a 400-character text?', ['100 tokens', '400 tokens', '1600 tokens'], { expression: '400 / 4' }), 'ok_expression');
    assert.equal(cardOf('A chat holds 8000 tokens and 3000 tokens are used. How many tokens are left?', ['5000 tokens', '11000 tokens', '3000 tokens'], { expression: '8000 - 3000' }), 'ok_expression');
  });
});

describe('review: common counts that code can work out', () => {
  test('right ones pass and wrong ones are refused', () => {
    for (const [q, right, a, b, expression] of [
      ['How many hydrogen atoms are in one CH₄ molecule?', '4 atoms', '1 atom', '5 atoms', '4'],
      ['How many atoms are in one molecule of H₂O?', '3 atoms', '2 atoms', '1 atom', '2 + 1'],
      ['How many electrons does a neutral atom with 17 protons have?', '17 electrons', '18 electrons', '34 electrons', '17'],
      ['What is the slope of the line y = 4x - 3?', '4', '-3', '3', '4'],
      ['What is the y-intercept of y = 2x + 5?', '5', '2', '-5', '5'],
      ['What is the slope of y = -x + 2?', '-1', '1', '2', null],
      ['If x = 4, what is the value of 2x + 3?', '11', '27', '9', '2 * 4 + 3'],
    ]) {
      assert.equal(cardOf(q, [right, a, b], { expression }), 'ok_code', q);
      assert.equal(cardOf(q, [a, right, b], { expression }), 'answer_mismatch', q);
    }
  });
  test('and null when the question is about something else', () => {
    for (const q of ['How many valence electrons does a neutral atom with 17 protons have?', 'How many electrons does an ion with 17 protons and 18 electrons have?', 'How many atoms are in 2 molecules of H₂O?', 'How many different atoms are in one CH₄ molecule?',
      'What is the slope of a line perpendicular to y = 4x - 3?', 'What is the slope of y = 4x² - 3?', 'What is x² when x = 5 and y = 2?', 'If x = 5, what is y?', 'A 3 Ω and a 6 Ω resistor are in series. A third is added. What is the total resistance?',
      'The pH rises from 3 to 5. How many times more acidic is it?', 'What is the slope of y = 3 - 2x?']) assert.equal(workOut(q), null, q);
  });
  test('a remembered count is still refused, and the prompts say what to ask instead', () => {
    assert.equal(cardOf('How many bases make up one codon?', ['3 bases', '2 bases', '4 bases'], { expression: '3 * 1' }), 'answer_expression');
    for (const p of [CARD_PROMPT, STEP_TWO_PROMPT]) assert.ok(p.includes('Ask about the idea instead'));
  });
});

describe('review: an option that says it is right or wrong', () => {
  const ROOTS = 'What are the roots of x² + 2x - 15 = 0?';
  test('however it is said', () => {
    for (const t of ['5 and -3, incorrect', '5 and -3, a wrong pair', '5 and -3, which is not right', '5 and -3 (common error)', '5 and -3 (false)', '5 and -3 (error)', '5 and -3 (does not work)', '5 and -3 (the trap)', '5 and -3 - a common mistake', '5 and -3 ✗', 'Wrong signs: 5 and -3']) assert.equal(cardOf(ROOTS, ['3 and -5', t, '-3 and -5']), 'option_verdict', t);
    for (const t of ['3 and -5, correct', '3 and -5 (the answer)', '3 and -5 (this works)', '3 and -5 ✓', 'Correct: 3 and -5']) assert.equal(cardOf(ROOTS, [t, '5 and -3', '-3 and -5']), 'option_verdict', t);
    // Every option opens with one, but nothing is to be judged.
    assert.equal(cardOf(ROOTS, ['Correct: 3 and -5', 'Wrong: 5 and -3', 'Wrong: -3 and -5']), 'option_verdict');
  });
  test('a verdict that is the answer', () => {
    assert.equal(cardOf('An AI says Sydney is the capital of Australia. How do you judge the claim?', ['Wrong: it is Canberra', 'Correct: it is the biggest city', 'Correct: AI checks its facts'], { type: 'ai_literacy' }), 'ok');
    assert.equal(cardOf('A student writes 2(x + 3) = 2x + 3. How should you mark it?', ['Incorrect: the 3 needs doubling', 'Correct: it is fully expanded', 'Incorrect: the x is wrong']), 'ok');
    assert.equal(cardOf('A student writes 2(x + 3) = 2x + 3. How should you mark it?', ['Incorrect: the 3 needs doubling', 'It is fully expanded', 'The x should be squared']), 'option_verdict');
    assert.equal(cardOf('A student got -6 for 2 × 3. What went wrong?', ['Right method, wrong sign', 'Wrong method, right sign', 'Right sign, wrong method']), 'ok');
  });
  test('ordinary options with such words', () => {
    for (const [q, options] of [
      ['Why should you check a fluent AI answer?', ['It can sound sure and still be wrong', 'It is slower than a search page', 'It leaves out most of the words']],
      ['How can you tell a quote is real?', ['Find it in the original book', 'See if the chatbot says it is correct', 'Count how long the quote is']],
      ['Which truth values make the second statement fail?', ['True, false', 'False, false', 'True, true']],
      ['How should the shelf be cut?', ['5 cm (right side)', '7 cm (left side)', '9 cm (top side)']],
      ['What does peer review do to a claim?', ['Others look for errors in it', 'It proves the claim for good', 'It hides the claim from others']],
    ]) assert.equal(cardOf(q, options), 'ok', q);
  });
});
