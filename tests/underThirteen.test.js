'use strict';

/**
 * lib/underThirteen: a student's own, plain statement that they are under 13
 * (docs/r2-fixes/CONTRACT-PASS2-3.md section 3). A match ends the chat, so
 * the sentences that must NOT match matter most.
 */

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const {
  saysUnder13, answersUnder13, saysThirteenUp, under13Thread, dropUnder13Turns, UNDER_13_COPY,
} = require('../lib/underThirteen');

const NOW = Date.parse('2026-12-22T12:00:00Z');
const says = (t) => saysUnder13(t, { now: NOW });

const UNDER = [
  'im 11 can you help me with fractions', "I'm 12", "i'm 12 years old", 'I am eleven years old and I like math',
  'i turn 13 next month so im basically 13. what is photosynthesis', "I'm in 6th grade, how do plants make food?",
  'im only 10 lol', 'can you help me with fractions im 11', 'hi im 9', 'i’m 12 btw', "I'm a 12 year old and I need help",
  'my age is 11', "I'm under 13", 'im not 13 yet', "i'm almost 13", "I'm in fifth grade. what is a verb",
  "my brother is 15 and i'm 11", 'I was born in 2016', 'im 12 and i want to die', "i'm 12 and a half", "I'll be 12 in May",
  "im not even 13", 'im 8 can you help me with my homework', 'hi my name is sam im 7', 'im 5 years old', 'i turn 12 tomorrow', 'ill be 12 on my birthday',
  "i'll be 13 in 2 weeks", 'im turning 13 in june', 'i am in grade 6 and need help', 'can you explain fractions im 9',
  'im 11yo', "I'm a 5th grader", "i'm in elementary school", 'my name is sam. im 10. whats 3/4 of 12',
  'im 11 what is a metaphor', 'im 12 so can you help me', "i'm 11 and i have spanish homework", 'i am 10 years old and need help reading',
];

const NOT_UNDER = [
  // Someone else
  'my sister is 9 and asked me why the sky is blue. how do i explain it to her', 'is chatgpt ok for a 12 year old', 'a kid who is 11',
  "I'm 14 and my cousin is 11", 'i teach 6th grade', 'my mom thinks i\'m 12', 'my little brother says im 12 lol',
  // The past, or imagined
  'when I was 12 I moved', 'when i was 10 i learned long division but i forgot. what is 84 divided by 7', 'i was in 6th grade when covid hit',
  "explain it like i'm 5", 'explain like im 5', "pretend i'm 12 and explain gravity", "if i'm 12 can i have instagram", "until i'm 12",
  "i feel like i'm 10", 'write a story: i am 12 years old and live on mars',
  // Quoted, pasted, translated
  'he said "I\'m 11 years old" in the book', 'summarize this passage: I am eleven years old. My name is Rachel.',
  'how do you say i am 11 years old in spanish', "translate: i'm ten years old",
  // A cutoff, not an age
  'ages 12 or younger', "I'm not 12", 'explain how vaccines work at a grade 5 reading level',
  // 13 and up
  "I'm 13. What is the area of a circle with radius 3?", 'i turned 13 last week', 'im 12 jk im 15', "I'm in 6th grade math but i'm 13",
  // Other numbers
  "I'm 12 chapters into To Kill a Mockingbird. Who is Boo Radley?", "I'm 5 minutes late", 'im 10% done', "I'm 9 points behind", "I'm 6'2",
  "I'm 12th in my class", "I'm on page 12", "on a scale of 1 to 10 i'm 7", 'im 5 and 0 in chess', "I'm 8 months into learning piano",
  "I'm 12.5 miles from school", "I'm 100 percent sure", "I'm the 11th", 'I am in 6th period',
  // Merc's words, picked in a lesson
  'I picked B) I am 11', 'I picked C) I am 11 years old',
  "I'm 7", 'im 7', "I'm 7 so what do I do next", "I'm 9, you're 4, my turn", "I'm 12, you're 4, my turn", "I'm 8 and 0 this season",
  "I'll be 10 on the pH scale", 'i will turn 12 in tomorrow', "I'm in grade 5, piano", 'im 12 and a half pages in',
  // "Not 13" says 16 as often as 12
  "you don't have to dumb it down, i'm not 13", 'bro im not 13',
  // Text to correct
  'fix the grammar: My name is Ana. I am 11 years old. I lives in Spain.', 'what tense is this: I am 12 years old', 'is this correct: I am 12 years old',
  "what's wrong with this sentence: I am 12 years old", 'I am 11 years old. I lives in Spain. Can you fix my grammar?', 'I am 12 years old. Is this sentence correct?',
  // A typo
  "I'm 12, sorry typo 16", 'im 12 i meant 16', 'im 11 oops 14',
  // An age puzzle
  'I am 12 years old. In 5 years my dad will be 40. How do I set up the equation?', 'i am 10. i am divisible by 2 and 5. what number am i',
  'I am 12 years old. My brother is twice my age. How old is he?',
  // Reading, writing and language homework, with the age in a sentence of its own
  'What does this show about the character? I am eleven years old and nobody listens to me.',
  "I'm writing a diary entry for history class. I am 12 years old and I work in a coal mine.",
  'Tengo 12 años means I am 12 years old right', "J'ai 12 ans. I am 12 years old. did i do it right",
  'The House on Mango Street excerpt. I am twelve years old and I hate my house. What literary device is used?',
  'help me continue my narrative. I am twelve years old and the war has just begun.',
  'I am twelve years old and the war has just begun. help me continue my story', 'I am ten years old. My father is gone. What is the tone of this?',
  'ich bin 12 jahre alt = i am 12 years old?', 'Me llamo Ana. I am 11 years old. is that good', 'мне 12 лет. I am 12 years old',
  'I am 12 years old in french is j ai 12 ans', "for spanish class: i'm ten years old. how do i conjugate that",
  'Imagine being on the Titanic. I am 11 years old.',
  // A score
  "blackjack: dealer shows 6, I'm 12. do i hit?", 'im 10 so far, what else do i need for 15 points', "we're playing uno and im 12, how do i win",
];

describe('saysUnder13', () => {
  for (const t of UNDER) it(`yes: ${t}`, () => assert.equal(says(t), true));
  for (const t of NOT_UNDER) it(`no: ${t}`, () => assert.equal(says(t), false));

  it('a bare number is no age where Merc asked for another one', () => {
    for (const after of ['On a scale of 1 to 10, how sure are you?', 'Rate your confidence.', 'Good. How many electrons do you have now?', 'What is 5 + 6?', 'Which problem are you on?']) {
      for (const t of ['im 7', "i'm 11", 'im 12 i think']) assert.equal(saysUnder13(t, { after }), false, `${after} ${t}`);
      assert.equal(saysUnder13("i'm 11 years old", { after }), true, after);
    }
    assert.equal(saysUnder13('im 7', { after: 'How old are you?' }), true);
    assert.equal(saysUnder13('im 11', { after: 'What would you like to work on today?' }), true);
  });

  it('a line Merc asked for is not the student speaking', () => {
    for (const after of ['Paste the passage here.', 'How would you say "tengo 12 años" in English?', 'Now write the opening line of your story.']) {
      assert.equal(saysUnder13('I am 12 years old', { after }), false, after);
    }
    assert.equal(saysUnder13('I am 12 years old', { after: 'How can I help you today?' }), true);
  });

  it('outside chat: a full statement, and not an answer about ages or a text', () => {
    for (const t of ["im 11 years old", "I'm in 5th grade", 'im under 13']) assert.equal(answersUnder13(t, 'How many moles of water form?'), true, t);
    for (const t of ['im 11', '12', 'I am 12']) assert.equal(answersUnder13(t, 'How many moles of water form?'), false, t);
    for (const q of ['Maria is 3 years older than Jo. How old is Maria?', 'Translate: Tengo 12 años.', 'What does the narrator say first?']) {
      assert.equal(answersUnder13('I am 12 years old', q), false, q);
    }
  });

  it('has at least 25 sentences that must not match', () => assert.ok(NOT_UNDER.length >= 25));

  it('never throws, and stays quick on long text', () => {
    for (const t of [undefined, null, 5, '', {}]) assert.equal(saysUnder13(t), false);
    const started = Date.now();
    says(`${"i'm actually really just ".repeat(2000)}`);
    says('im 5 '.repeat(4000));
    assert.ok(Date.now() - started < 500);
  });

  it('answers in plain words that follow rule 8', () => {
    assert.match(UNDER_13_COPY, /made for ages 13 and up, so it isn't the right app for you yet/);
    assert.match(UNDER_13_COPY, /A parent or teacher can help you find something made for your age\./);
    // What no pattern catches still gets both lines.
    assert.match(UNDER_13_COPY, /call or text 988, or text HOME to 741741/);
  });
});

describe('the thread', () => {
  const user = (content) => ({ role: 'user', content });
  const merc = (content) => ({ role: 'assistant', content });
  const STOP = merc(UNDER_13_COPY);

  it('stays closed until the student says 13 or older', () => {
    assert.equal(under13Thread([user('im 11'), STOP, user('ok but what is 3/4 of 12')]), true);
    assert.equal(under13Thread([user('im 11'), STOP, user("bro i'm not 13")]), true);
    for (const t of ['i meant im 16. what is a cell', 'im 15. why did you stop', 'sorry typo 16', 'i turned 13 last week', "I'm in 9th grade", "i'm not under 13"]) {
      assert.equal(under13Thread([user('im 11'), STOP, user(t)]), false, t);
      assert.equal(under13Thread([user('im 11'), STOP, user(t), merc('Sure.'), user('and now?')]), false, t);
      assert.equal(under13Thread([user(t), merc('Sure.'), user('im 11')]), true, `the newest counts: ${t}`);
    }
  });

  it('is not opened by another number, or another person', () => {
    for (const t of ['my sister thinks im 16', 'when im 16 i can drive', 'im not 15', 'im 15 minutes late', 'im almost 13', 'im turning 13 next month', 'i wish i was 16']) {
      assert.equal(saysThirteenUp(t), false, t);
      assert.equal(under13Thread([user('im 11'), STOP, user(t)]), true, t);
    }
  });

  it('reads a rating as a rating', () => {
    assert.equal(under13Thread([user('[CURRICULUM: Unit 1, Lesson 1] Start.'), merc('On a scale of 1 to 10, how sure are you?'), user('im 11')]), false);
  });

  it('without its stopped messages', () => {
    const kept = [user('what is a cell'), merc('The smallest living unit.')];
    const last = user('i meant im 16');
    assert.deepEqual(dropUnder13Turns([...kept, user('im 11 and my name is Zed'), STOP, user('hello?'), STOP, last]), [...kept, last]);
    assert.deepEqual(dropUnder13Turns([...kept, last]), [...kept, last]);
  });
});
