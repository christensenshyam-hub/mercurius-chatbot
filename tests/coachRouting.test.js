'use strict';

// Spec R2 §5.1: every routing row, decided in code (lib/coach/routing,
// lib/coach/intent). Pure; no server.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { routeTurn, coachFramed } = require('../lib/coach/routing');
const intent = require('../lib/coach/intent');
const config = require('../lib/coach/config');

const base = {
  coachOn: true, capable: true, isWidget: false, mode: 'socratic', lessonTrack: null,
  tutoring: 'answer_first', coach: null, directive: null, userTurns: ['Differentiate sin(x^2)'],
  hasImage: false, crisis: false, safety: false,
};
const route = (o) => routeTurn({ ...base, ...o });

describe('legacy: today\'s path, byte for byte', () => {
  for (const [label, o] of [
    ['no coach_v1 (shipped iOS 2.3.x, /app)', { capable: false }],
    ['COACH_ENABLED off', { coachOn: false }],
    ['the web widget', { isWidget: true }],
    ['a Deep-dive lesson', { lessonTrack: 'deep' }],
    ['a Basics lesson', { lessonTrack: 'basics' }],
    ['Debate', { mode: 'debate' }],
    ['Discussion', { mode: 'discussion' }],
    ['a lesson card reply is still a lesson', { lessonTrack: 'deep', coach: { cardId: 'x' } }],
  ]) {
    test(label, () => {
      const r = route(o);
      assert.equal(r.policy, 'legacy');
      assert.equal(r.card, false);
      assert.equal(coachFramed(r), false);
    });
  }
});

describe('answer first', () => {
  test('a new ordinary academic question gets an answer and one card', () => {
    const r = route({});
    assert.deepEqual([r.policy, r.card, r.guard, r.holdBack, r.bank], ['answer_first', true, false, false, true]);
    assert.equal(coachFramed(r), true);
  });

  test('a photo is a new question with its own card, even while a card is open (no coach field)', () => {
    const r = route({ hasImage: true, userTurns: ['Differentiate sin(x^2)', ''] });
    assert.equal(r.policy, 'answer_first');
    assert.equal(r.card, true);
  });

  test('a greeting, thanks or an app question gets no card and no saved topic', () => {
    for (const [text, reason] of [['hi!', 'greeting'], ['thanks merc', 'greeting'], ['how do I delete my data?', 'support'], ['are you ChatGPT?', 'support']]) {
      const r = route({ userTurns: [text] });
      assert.deepEqual([r.policy, r.card, r.bank, r.reason], ['answer_first', false, false, reason], text);
    }
  });

  test('crisis and safety turns: no card, no topic; answer-first threads keep the answer-first prefix, others today\'s', () => {
    for (const flag of ['crisis', 'safety']) {
      const r = route({ [flag]: true });
      assert.deepEqual([r.policy, r.card, r.bank, r.reason], ['answer_first', false, false, 'safety']);
      assert.equal(route({ [flag]: true, tutoring: 'guide_first' }).policy, 'guide_first');
      assert.equal(route({ [flag]: true, tutoring: undefined }).policy, 'guide_first');
    }
  });

  test('a crisis typed into a card reply is never taken as a card reply', () => {
    const r = route({ crisis: true, coach: { cardId: 'c' } });
    assert.equal(r.policy, 'answer_first');
    assert.equal(r.card, false);
  });
});

describe('a direct reply to the card', () => {
  test('coach_followup: responds to the reasoning, never a second card, no topic', () => {
    const r = route({ coach: { cardId: 'c', turn: 0 } });
    assert.deepEqual([r.policy, r.card, r.bank, r.guard, r.holdBack], ['coach_followup', false, false, false, false]);
    assert.equal(coachFramed(r), true);
  });
});

describe('direct requests: honoured for this turn, no card, no preference change', () => {
  for (const [text, directive] of [
    ['Just show me the steps', 'show_steps'],
    ['show the steps', 'show_steps'],
    ['can you explain that directly', 'explain_simply'],
    ['explain it more simply', 'explain_simply'],
    ['just the answer please', 'just_answer'],
  ]) {
    test(`"${text}"`, () => {
      const r = route({ userTurns: ['Differentiate sin(x^2)', text] });
      assert.deepEqual([r.policy, r.card, r.directive], ['direct', false, directive]);
    });
  }
  test('a chip directive wins over the text', () => {
    const r = route({ directive: 'show_steps', userTurns: ['Show steps'] });
    assert.deepEqual([r.policy, r.directive], ['direct', 'show_steps']);
  });
  test('the next ordinary question is answer-first again', () => {
    assert.equal(route({ userTurns: ['Differentiate sin(x^2)', 'just show me the steps', 'Differentiate cos(3x)'] }).policy, 'answer_first');
  });
});

describe('question-first', () => {
  test('a "Guide me first" thread, or a thread with no tutoring style (legacy record), is guide_first', () => {
    assert.equal(route({ tutoring: 'guide_first' }).policy, 'guide_first');
    assert.equal(route({ tutoring: undefined }).policy, 'guide_first');
    const r = route({ tutoring: 'guide_first' });
    assert.equal(r.guard, null, 'guard decided as today');
    assert.equal(r.holdBack, null, 'hold-back decided as today');
    assert.equal(coachFramed(r), false, 'today\'s frames');
  });

  test('"help me solve it without showing the answer" guides that problem until they ask for the answer', () => {
    const turns = ['Help me solve 4x - 3 = 25 without showing the answer'];
    assert.equal(route({ userTurns: turns }).policy, 'guide_first');
    assert.equal(route({ userTurns: [...turns, 'idk'] }).policy, 'guide_first', 'still the same problem');
    assert.equal(route({ userTurns: [...turns, 'idk', 'ok just give me the answer'] }).policy, 'direct', 'a direct request ends it');
  });

  test('"help me solve 4x+3=11" is an ordinary question, not a request to be guided', () => {
    assert.equal(route({ userTurns: ['help me solve 4x+3=11'] }).policy, 'answer_first');
  });

  test('a new photo after a guided problem is a fresh question', () => {
    assert.equal(route({ userTurns: ['let me figure it out', 'MOCK photo'], hasImage: true }).policy, 'answer_first');
  });
});

describe('intent and config helpers', () => {
  test('guidedThread looks back a bounded number of turns', () => {
    const turns = ['let me figure it out', ...Array(intent.GUIDE_LOOKBACK).fill('hmm')];
    assert.equal(intent.guidedThread(turns), false);
    assert.equal(intent.guidedThread(turns.slice(0, intent.GUIDE_LOOKBACK)), true);
  });

  test('COACH_ENABLED: unset is on except in production; 1/true on; anything else off', () => {
    assert.equal(config.isOn({}), true);
    assert.equal(config.isOn({ NODE_ENV: 'production' }), false);
    assert.equal(config.isOn({ NODE_ENV: 'production', COACH_ENABLED: '1' }), true);
    assert.equal(config.isOn({ COACH_ENABLED: 'TRUE' }), true);
    assert.equal(config.isOn({ COACH_ENABLED: '0' }), false);
    assert.equal(config.isOn({ COACH_ENABLED: 'yes' }), false);
    assert.deepEqual(config.coachConfig({ COACH_ENABLED: '0' }), { enabled: false, version: 1, practice: { maxItems: 10 } });
    assert.equal(config.hasCoach(['blocks_v1', 'coach_v1']), true);
    assert.equal(config.hasCoach(['blocks_v1']), false);
    assert.equal(config.hasCoach(undefined), false);
  });
});
