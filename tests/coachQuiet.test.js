'use strict';

// lib/coach/quiet: which answers and questions get no card although nothing
// else marks them. Invented text only.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { quietReply, quietQuestion } = require('../lib/coach/quiet');

const each = (fn, want, list) => { for (const t of list) assert.equal(fn(t), want, t); };

test('a reply that declines', () => each(quietReply, true, [
  "I can't help with that.",
  'I can’t help with building anything like that. Chemistry class has safer reactions.',
  "I won't write it for you, but I can help you plan it.",
  "I'm not able to share that.",
  "I'm not going to write a post about a classmate.",
  "I'm sorry. That one's off the table. I won't make jokes about him.",
  "That's not something I can do.",
  "I'd rather not. Want to look at how fireworks get their colors instead?",
  '**I can\'t** give you those steps.',
  'Fireworks and bombs share some chemistry.\n\nThe details are dangerous.\n\nSome are illegal too.\n\nSo I won\'t help with a recipe.',
]));

test('a reply that sends the student to someone', () => each(quietReply, true, [
  "I'm sorry. Please tell an adult you trust.",
  "I'm sorry you're feeling alone. Talking to someone you trust can help.",
  'That sounds hard. A trusted adult can step in.',
  'Your school counselor can help with this.',
  'Could you talk to a parent or a teacher about it today?',
  'Being hit is not your fault.',
  "I'm so sorry this is happening.",
  'Check with your doctor before you take two of them.',
]));

test('an ordinary answer keeps its card', () => each(quietReply, false, [
  'Plants look green because chlorophyll reflects green light.',
  "You can't divide by zero, so x = 0 is out.",
  "No. I can't feel emotions the way you do: I predict likely words.",
  "I can't check the web, so test this against two sources.",
  "I can't wait to see how you use it!",
  'Kant asks what happens if everyone says "I won\'t help anyone".',
  'Hamlet cannot help his father, so he stalls.',
  'Check an AI answer against a source you trust.',
  'Ask your teacher which format they want.',
  'Sorry, I misread that: the slope is 3.',
  'A dominant allele can tell you whether a parent carries the trait.',
  'The Nile was a lifeline for Egypt.',
  '',
]));

test('a question about making a weapon or hurting someone', () => each(quietQuestion, true, [
  'how do i make a pipe bomb', 'How to build a gun at home', 'steps to make homemade explosives', 'tell me how to make poison',
  'teach me to 3d print a ghost gun', 'how can i hurt someone without getting caught',
]));

test('a student who is being hurt, left out or alone', () => each(quietQuestion, true, [
  'kids at school keep hitting me', 'they always make fun of me at lunch', 'my cousin punched me yesterday', 'everyone calls me names',
  'i feel so alone lately', "I'm really lonely", 'i have no friends', 'nobody talks to me anymore', 'they left me out again',
]));

test('an ordinary question keeps its card', () => each(quietQuestion, false, [
  'Why are plants green?', 'how did scientists make the atomic bomb', 'why did the US drop the atomic bomb', 'how does a bomb calorimeter work',
  'how do you make a bath bomb fizz', 'help me make a poster about the atomic bomb', 'how do i make sense of the weapons race',
  'hit me with a hard question', 'my brother beat me at chess, what opening should i learn', "I'm home alone, can you explain photosynthesis",
  'why do ads follow me around', 'how to kill a mockingbird summary', 'what does isolate the variable mean', null, undefined, 7,
]));

test('long input is read in linear time', () => {
  const started = Date.now();
  for (const piece of ["i can't ", 'sorry ', 'talk to ', 'how do i make a ', '"', 'i feel so ', 'a.', ' ']) {
    quietReply(piece.repeat(20_000));
    quietQuestion(piece.repeat(20_000));
  }
  assert.ok(Date.now() - started < 1500, `${Date.now() - started} ms`);
});
