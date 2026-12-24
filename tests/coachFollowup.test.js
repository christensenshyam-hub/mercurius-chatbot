'use strict';

// Spec R2 Pass 2 (docs/spec-r2/DESIGN.md §4, §13 Pass 2): a reply to a
// "Merc asks" card responds to what the student actually said (spec §5.4).
// Where the exchange goes is decided in code (lib/coach/frames
// decideFollowup, lib/coach/tap); a tap is answered by code, and the model's
// <merc_outcome> block after a typed reply is read only where the server can't
// know, and clamped. Unit tests first, then the real server with
// ANTHROPIC_MOCK=1 and the synthetic follow-up fixtures
// (tests/fixtures/spec-r2/followup-*.json) scripted through MOCK_SAY_B64.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const token = require('../lib/coach/token');
const frames = require('../lib/coach/frames');
const { parseOutcome } = require('../lib/coach/outcome');
const intent = require('../lib/coach/intent');
const prompt = require('../lib/coach/prompt');
const tap = require('../lib/coach/tap');
const { createQuestionHold } = require('../lib/coach/closingQuestion');
const { spawnServer } = require('./support/spawnServer');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

// ---------------------------------------------------------------------------
// Unit: the decision table
// ---------------------------------------------------------------------------

token.setKey('unit-test-secret-for-coach-followups-0123');
const S = 'followup_unit_session_0123456789';
// What lib/coach/cardCall hands over for a card.
const parsed = {
  status: 'open',
  card: {
    kind: 'single_choice', itemType: 'concept', prompt: 'If you added 3 mol of hydrogen, what happens to the water?',
    choices: [{ id: 'a', label: 'Increase' }, { id: 'b', label: 'Stay the same' }, { id: 'c', label: 'Decrease' }],
  },
  key: 'b',
  misconceptions: { a: 'Forgets that oxygen runs out first.', c: 'Mixes up adding and removing.' },
  why: 'The oxygen is already used up.',
  skill: { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find the yield.' },
};
function openPayload() {
  const f = frames.openCardFrame({ parsed, requestId: null, messageId: 'mid_unit_0001', sessionId: S, question: 'Q', answer: '4 mol', bankEligible: true });
  return { frame: f, payload: token.verify(f.token, { sessionId: S, typ: 'card' }).payload };
}
const outcome = (o) => parseOutcome(JSON.stringify({ v: 1, ...o }));

describe('the card key is sealed, never sent', () => {
  test('the frame has no key; the token carries it sealed (ks), not readable', () => {
    const { frame, payload } = openPayload();
    assert.ok(!JSON.stringify(frame.card).includes('key'));
    assert.equal(payload.key, undefined);
    assert.match(payload.ks, /^s1\./);
    assert.ok(!Buffer.from(frame.token.split('.')[0], 'base64url').toString().includes('"b"}'), 'no plain key in the token body');
    assert.equal(frames.cardKey(payload, S), 'b');
    assert.equal(frames.cardKey(payload, 'another_session_0123456789'), null, 'bound to the session');
    assert.deepEqual(payload.sk.subject, 'Chemistry', 'the skill rides in the token for the practice offer');
  });

  test('a smaller question whose key is not one of its ids loses the key and still works', () => {
    const next = (o) => outcome({ assessment: 'incorrect', outcome: 'continue', prompt: 'Which one runs out first?', choices: [{ id: 'a', label: 'Hydrogen' }, { id: 'b', label: 'Oxygen' }], why: 'The oxygen is used up first.', ...o }).next;
    assert.equal(next({ key: 'b' }).key, 'b');
    assert.equal(next({ key: 'b' }).why, 'The oxygen is used up first.');
    for (const why of [undefined, 'Is it?', 7]) assert.equal(next({ key: 'b', why }).key, null, 'code answers a tap with the reason, so a key without one is not kept');
    for (const key of ['d', 'z', 3, null]) assert.equal(next({ key }).key, null, String(key));
    assert.equal(next({ choices: undefined, key: 'a' }).key, null, 'a typed answer has no key');
  });
});

describe('preAssess: what the server knows before the model writes', () => {
  const { payload } = openPayload();
  test('keyed taps, unsure (tap or typed), typed replies', () => {
    assert.deepEqual(pick(frames.preAssess(payload, { choiceId: 'b', sessionId: S })), ['correct', false, false]);
    assert.deepEqual(pick(frames.preAssess(payload, { choiceId: 'a', sessionId: S })), ['incorrect', false, false]);
    assert.deepEqual(pick(frames.preAssess(payload, { choiceId: 'unsure', sessionId: S })), ['unsure', false, false]);
    assert.deepEqual(pick(frames.preAssess(payload, { unsureText: true, sessionId: S })), ['unsure', false, false]);
    assert.deepEqual(pick(frames.preAssess(payload, { sessionId: S })), [null, false, false]);
    assert.equal(frames.preAssess(payload, { choiceId: 'a', sessionId: S }).keyLabel, 'Stay the same');
    assert.equal(frames.preAssess({ ...payload, ks: undefined }, { choiceId: 'b', sessionId: S }).assessment, null, 'no key: the reply judges it');
  });
  test('the second reply is the last: a miss code can see is explained, any other is the last chance', () => {
    const second = { ...payload, misses: 1, replies: 1, turn: 1 };
    assert.deepEqual(pick(frames.preAssess(second, { choiceId: 'a', sessionId: S })), ['incorrect', true, false]);
    assert.deepEqual(pick(frames.preAssess(second, { choiceId: 'unsure', sessionId: S })), ['unsure', true, false]);
    assert.deepEqual(pick(frames.preAssess(second, { choiceId: 'b', sessionId: S })), ['correct', false, false]);
    assert.deepEqual(pick(frames.preAssess(second, { sessionId: S })), [null, false, true]);
    assert.equal(frames.preAssess({ ...second, misses: 0 }, { sessionId: S }).lastChance, true, 'also after a partly right first reply');
  });
  function pick(p) { return [p.assessment, p.forceExplain, p.lastChance]; }
});

describe('decideFollowup: one row per spec §5.4 branch', () => {
  const p0 = { turn: 0, replies: 0, misses: 0 };
  const d = (p, o) => {
    const r = frames.decideFollowup(p, o);
    return [r.status, r.misses, r.offer, r.invalidated, r.turn];
  };
  test('correct → finished + offer (a model "continue" is clamped)', () => {
    assert.deepEqual(d(p0, { pre: { assessment: 'correct' }, outcome: outcome({ assessment: 'partial', outcome: 'continue', prompt: 'One more question here?' }) }), ['finished', 0, true, false, 1]);
    assert.deepEqual(d(p0, { outcome: outcome({ assessment: 'correct', outcome: 'continue' }) }), ['finished', 0, true, false, 1]);
  });
  test('partial → continue, not a miss; unclear → continue, never a miss', () => {
    assert.deepEqual(d({ ...p0, misses: 1, replies: 1, turn: 1 }, { outcome: outcome({ assessment: 'partial', outcome: 'continue' }) }), ['open', 0, false, false, 2]);
    assert.deepEqual(d({ ...p0, misses: 1, replies: 1, turn: 1 }, { outcome: outcome({ assessment: 'unclear', outcome: 'continue' }) }), ['open', 1, false, false, 2]);
  });
  test('incorrect → continue with the smaller question; the server overrides the model', () => {
    const r = frames.decideFollowup(p0, { pre: { assessment: 'incorrect' }, outcome: outcome({ assessment: 'correct', outcome: 'finish' }) });
    assert.deepEqual([r.status, r.misses, r.offer], ['open', 1, false], 'a model "finish" on a miss the server saw keeps it open, and the miss stands');
    const c = frames.decideFollowup(p0, { pre: { assessment: 'incorrect' }, outcome: outcome({ assessment: 'incorrect', outcome: 'continue', prompt: 'Which reactant is missing afterwards?', choices: [{ id: 'a', label: 'Hydrogen' }, { id: 'b', label: 'Oxygen' }], key: 'b', why: 'The oxygen is used up first.' }) });
    assert.deepEqual([c.status, c.misses, c.next.kind, c.next.choices.length, c.next.key], ['open', 1, 'single_choice', 2, 'b']);
  });
  test('"I don\'t know" → a miss, continue (one clue, a smaller task)', () => {
    assert.deepEqual(d(p0, { pre: { assessment: 'unsure' }, outcome: outcome({ assessment: 'unsure', outcome: 'continue' }) }), ['open', 1, false, false, 1]);
  });
  test('second miss in a row → explained + offer; the 3rd reply → explained; never a loop', () => {
    const p1 = { turn: 1, replies: 1, misses: 1 };
    assert.deepEqual(d(p1, { pre: { lastChance: true }, outcome: outcome({ assessment: 'incorrect', outcome: 'explain' }) }), ['explained', 2, true, false, 2]);
    assert.deepEqual(d({ turn: 2, replies: 2, misses: 0 }, { pre: { forceExplain: true }, outcome: outcome({ assessment: 'partial', outcome: 'explain' }) }), ['explained', 0, true, false, 3]);
    assert.deepEqual(d(p0, { pre: { forceExplain: true }, outcome: { ok: false, reason: 'missing' } }), ['explained', 0, true, false, 1]);
  });
  test('a card stops at two replies; practice feedback keeps its three', () => {
    const partial = { pre: { forceExplain: false }, outcome: outcome({ assessment: 'partial', outcome: 'continue', prompt: 'Which reactant is missing?' }) };
    const p1 = { turn: 1, replies: 1, misses: 0 };
    assert.equal(frames.decideFollowup(p1, { ...partial, limit: frames.MAX_STEPS }).status, 'finished');
    assert.equal(frames.decideFollowup(p1, partial).status, 'open');
  });
  test('review fix: a typed second miss the model did NOT explain closes as finished, never "explained"', () => {
    // The server couldn't judge the typed reply (lastChance); the model said
    // "incorrect" but asked another question instead of explaining.
    const r = frames.decideFollowup({ turn: 1, replies: 1, misses: 1 }, {
      pre: { assessment: null, lastChance: true },
      outcome: outcome({ assessment: 'incorrect', outcome: 'continue', prompt: 'What does 2 mol O2 use?' }),
    });
    assert.deepEqual([r.status, r.misses, r.offer, r.next, r.reason], ['finished', 2, true, null, 'limit']);
    // When the model did explain, the card says so.
    const e = frames.decideFollowup({ turn: 1, replies: 1, misses: 1 }, {
      pre: { assessment: null, lastChance: true }, outcome: outcome({ assessment: 'incorrect', outcome: 'explain' }),
    });
    assert.equal(e.status, 'explained');
  });
  test('review fix: a third reply the server knows is right finishes (not forced into an explanation)', () => {
    const SESSION = 'followup_limit_session_0123456789';
    const ks = token.seal('a', { sessionId: SESSION, purpose: frames.CARD_KEY_PURPOSE });
    const payload = { turn: 2, replies: 2, misses: 1, choices: ['a', 'b', 'c'], card: { prompt: 'Which?', labels: ['x', 'y', 'z'] }, ks };
    const pre = frames.preAssess(payload, { choiceId: 'a', sessionId: SESSION });
    assert.deepEqual([pre.assessment, pre.forceExplain], ['correct', false]);
    const r = frames.decideFollowup(payload, { pre, outcome: outcome({ assessment: 'correct', outcome: 'finish' }) });
    assert.deepEqual([r.status, r.offer, r.reason], ['finished', true, 'correct']);
    const note = prompt.followupNote({ card: payload.card, pre, forceExplain: pre.forceExplain });
    assert.match(note, /it is the defensible answer/);
    assert.doesNotMatch(note, /at its limit/);
    // A wrong third tap is still forced into the explanation.
    const wrong = frames.preAssess(payload, { choiceId: 'b', sessionId: SESSION });
    assert.equal(wrong.forceExplain, true);
  });
  test('Merc was wrong → finished, invalidated, no miss, no offer', () => {
    assert.deepEqual(d({ turn: 1, replies: 1, misses: 1 }, { pre: { assessment: 'incorrect' }, outcome: outcome({ assessment: 'merc_wrong', outcome: 'finish' }) }), ['finished', 1, false, true, 2]);
  });
  test('direct request → explained + offer; refusal/crisis → finished, no offer', () => {
    assert.deepEqual(d(p0, { direct: true }), ['explained', 0, true, false, 1]);
    assert.deepEqual(d(p0, { closed: true, outcome: outcome({ assessment: 'correct', outcome: 'finish' }) }), ['finished', 0, false, false, 1]);
  });
  test('malformed block → finished, no offer; no block → open (Pass 1 behavior)', () => {
    assert.deepEqual(d(p0, { outcome: parseOutcome('{"v":1,"assessment":"great"}') }), ['finished', 0, false, false, 1]);
    assert.deepEqual(d(p0, { outcome: parseOutcome(null) }), ['open', 0, false, false, 1]);
  });
});

describe('parseOutcome', () => {
  test('a bad next question is dropped without failing the outcome', () => {
    const r = outcome({ assessment: 'incorrect', outcome: 'continue', prompt: 'Pick <b>one</b> please?', choices: [{ id: 'a', label: 'x' }, { id: 'b', label: 'y' }] });
    assert.equal(r.ok, true);
    assert.equal(r.next, null);
    const dup = outcome({ assessment: 'incorrect', outcome: 'continue', prompt: 'Which reactant is missing?', choices: [{ id: 'a', label: 'Oxygen' }, { id: 'b', label: 'oxygen' }] });
    assert.equal(dup.next, null);
    const unsureChoice = outcome({ assessment: 'incorrect', outcome: 'continue', prompt: 'Which reactant is missing?', choices: [{ id: 'a', label: 'Oxygen' }, { id: 'b', label: "I'm not sure" }] });
    assert.equal(unsureChoice.next, null);
    assert.equal(outcome({ assessment: 'correct', outcome: 'finish', prompt: 'Ignored on finish?' }).next, null);
  });
  test('choices are shown only when the whole question passes; else it is asked alone, or not at all', () => {
    const next = (o, ctx) => parseOutcome(JSON.stringify({ v: 1, assessment: 'incorrect', outcome: 'continue', ...o }), ctx).next;
    const choices = (...labels) => labels.map((label, i) => ({ id: 'abc'[i], label }));
    const alone = (prompt) => ({ kind: 'short_text', prompt, choices: [], key: null, why: null });
    // No key: whatever is in the options, they are not shown.
    const amount = 'How many moles of O2 react with 8 mol of H2?';
    assert.deepEqual(next({ prompt: amount, choices: choices('All of the above', '4 mol', '4.0 moles') }), alone('How many moles of O₂ react with 8 mol of H₂?'));
    assert.deepEqual(next({ prompt: 'Which gas is used up first?', choices: choices('It is always hydrogen, option B is wrong', '9 < 4 so oxygen'), key: 'd' }), alone('Which gas is used up first?'));
    assert.equal(next({ prompt: 'Which one is right about 2 × 3 = 5?', choices: choices('It holds', 'It fails') }), null);
    assert.equal(next({ prompt: 'Which of these is used up first?', choices: choices('Hydrogen', 'Oxygen') }), null, 'no question without its options');
    // Asked before: not again, question mark or not.
    assert.equal(next({ prompt: 'Solve 3x + 7 = 22 for x.' }, { asked: ['Solve 3x + 7 = 22 for x.'] }), null);
    // A number: its arithmetic decides.
    const how = { prompt: 'How many moles of O2 react with 4 mol of H2?', choices: choices('2 mol', '4 mol', '8 mol'), key: 'a', why: 'Each O₂ takes two H₂, and 4 / 2 = 2.' };
    const kept = next({ ...how, answer_expression: '4 / 2', answer_unit: 'mol' });
    assert.deepEqual([kept.key, kept.itemType, kept.expression, kept.unit, kept.choices.length], ['a', 'numeric', '4 / 2', 'mol', 3]);
    assert.deepEqual(next(how), alone('How many moles of O₂ react with 4 mol of H₂?'));
    assert.deepEqual(next({ ...how, answer_expression: '4 * 2', answer_unit: 'mol' }), alone('How many moles of O₂ react with 4 mol of H₂?'));
    assert.deepEqual(next({ ...how, answer_expression: '4 / 2', answer_unit: 'mol', why: 'It is 8 mol, not 2 mol.' }), alone('How many moles of O₂ react with 4 mol of H₂?'));
  });
  test('unknown fields, other versions, garbage → malformed', () => {
    assert.equal(parseOutcome('{"v":1,"assessment":"correct","outcome":"finish","score":10}').reason, 'malformed');
    assert.equal(parseOutcome('{"v":2,"assessment":"correct","outcome":"finish"}').reason, 'malformed');
    assert.equal(parseOutcome('not json').reason, 'malformed');
    assert.equal(parseOutcome('').reason, 'missing');
  });
});

describe('typed "I don\'t know" and the notes', () => {
  test('unsureReply is whole-message only', () => {
    for (const t of ["I don't know", 'idk', 'not sure.', "I'm stuck", 'no idea 🤷', 'dunno']) assert.equal(intent.unsureReply(t), true, t);
    for (const t of ["I don't know why it doubles, is it the 2?", 'subtract one', 'oxygen', 'not sure but maybe oxygen']) assert.equal(intent.unsureReply(t), false, t);
  });
  test('each branch has its own instruction; every note carries the outcome grammar and forbids a second card', () => {
    const base = { card: { prompt: 'P?', labels: ['Increase', 'Stay the same'] }, src: { q: 'Q', a: 'A' } };
    const notes = {
      correct: prompt.followupNote({ ...base, choiceLabel: 'Stay the same', pre: { assessment: 'correct' } }),
      incorrect: prompt.followupNote({ ...base, choiceLabel: 'Increase', pre: { assessment: 'incorrect', keyLabel: 'Stay the same' } }),
      unsure: prompt.followupNote({ ...base, unsure: true, pre: { assessment: 'unsure' } }),
      typed: prompt.followupNote({ ...base, pre: {} }),
      last: prompt.followupNote({ ...base, pre: { lastChance: true } }),
      limit: prompt.followupNote({ ...base, forceExplain: true }),
      direct: prompt.followupNote({ ...base, directAsk: 'show_steps' }),
    };
    assert.match(notes.correct, /it is the defensible answer/);
    assert.match(notes.correct, /one sentence/);
    assert.match(notes.incorrect, /what their choice would imply/);
    assert.match(notes.incorrect, /don't reveal it yet/);
    assert.match(notes.unsure, /one concrete clue/);
    assert.match(notes.typed, /merc_wrong/);
    assert.match(notes.typed, /never call an unclear reply wrong/);
    assert.match(notes.last, /This is the last reply on this question/);
    assert.match(notes.limit, /short worked explanation/);
    assert.match(notes.direct, /Respect that request now/);
    const distinct = new Set(Object.values(notes));
    assert.equal(distinct.size, Object.keys(notes).length, 'every branch is a different note');
    for (const [k, n] of Object.entries(notes)) {
      assert.match(n, /<merc_outcome>/, k);
      assert.match(n, /never say they have mastered it/, k);
    }
  });
});

describe('a tap, answered from the sealed fields (lib/coach/tap)', () => {
  const { payload } = openPayload();
  const read = (p, choiceId) => tap.readTap(p, { sessionId: S, choiceId });
  const stepTwo = (p) => {
    const frame = frames.followupFrame({
      p, requestId: null, messageId: 'reply_0001', sessionId: S, pick: { choiceId: 'a', result: 'incorrect' },
      decision: tap.tapDecision(p, read(p, 'a'), {
        kind: 'single_choice', itemType: 'concept', prompt: 'Which one is used up?', key: 'a', why: 'Oxygen has the smaller share.',
        choices: [{ id: 'a', label: 'Oxygen' }, { id: 'b', label: 'Hydrogen' }, { id: 'c', label: 'Water' }], misconceptions: { b: 'Hydrogen is left over.' },
      }),
    });
    return { frame, payload: token.verify(frame.token, { sessionId: S, typ: 'card' }).payload };
  };

  test('step one: the reason; the mistake, and what step two needs; a neutral line', () => {
    assert.deepEqual([read(payload, 'b').result, read(payload, 'b').text, read(payload, 'b').stepTwo], ['correct', parsed.why, null]);
    const miss = read(payload, 'a');
    assert.deepEqual([miss.result, miss.text], ['incorrect', 'Not quite: that option forgets that oxygen runs out first.']);
    assert.deepEqual(miss.stepTwo, {
      first: { prompt: parsed.card.prompt, labels: ['Increase', 'Stay the same', 'Decrease'], keyLabel: 'Stay the same', why: parsed.why },
      picked: { label: 'Increase', misconception: 'Forgets that oxygen runs out first.' },
    });
    const unsure = read(payload, 'unsure');
    assert.deepEqual([unsure.result, unsure.text, unsure.stepTwo.picked], ['unsure', tap.UNSURE_LINE, null]);
  });

  test('step two: at most one more question, then both reasons', () => {
    const { frame, payload: p2 } = stepTwo(payload);
    assert.deepEqual([frame.status, frame.step, frame.turn, frame.itemType, frame.resolution], ['open', 2, 1, 'concept', undefined]);
    assert.ok(!Buffer.from(frame.token.split('.')[0], 'base64url').toString().includes('smaller share'), 'its reason is sealed too');
    assert.equal(read(p2, 'a').text, 'Oxygen has the smaller share.');
    for (const id of ['b', 'unsure']) {
      const end = read(p2, id);
      assert.equal(end.stepTwo, null, 'never a third question');
      assert.equal(end.text, `Oxygen has the smaller share.\n\n${parsed.why}`);
      assert.equal(tap.tapDecision(p2, end).status, 'explained');
    }
    assert.deepEqual(frames.resolutionOf(frames.openQuestion(p2, S), { by: 'student', outcome: 'explained' }), {
      by: 'student', outcome: 'explained', correctChoiceId: 'a', correctLabel: 'Oxygen', why: 'Oxygen has the smaller share.', checked: false, firstTry: false,
      first: { correctChoiceId: 'b', correctLabel: 'Stay the same', why: parsed.why },
    });
  });

  test('no step-two card: explained at once, with the first reason', () => {
    const miss = read(payload, 'a');
    assert.equal(tap.tapDecision(payload, miss, null).status, 'explained');
    assert.equal(tap.endText(miss, null), `${miss.text}\n\n${parsed.why}`);
  });

  test('a card sealed before the reason was: not for code', () => {
    const ks = token.seal({ key: 'b', mis: {} }, { sessionId: S, purpose: frames.CARD_KEY_PURPOSE });
    for (const id of ['a', 'b', 'unsure']) assert.equal(read({ ...payload, ks }, id), null);
  });

  test('feedback reads as a sentence, asks nothing, and never gives the right option away', () => {
    const q = frames.openQuestion(payload, S);
    const said = {
      'That is the mass of one mole, not two.': 'Not quite: that is the mass of one mole, not two.',
      'Adding instead of subtracting': 'Not quite: that comes from adding instead of subtracting.',
      'The student thinks mass is moles': 'Not quite: that option assumes mass is moles.',
      'Confusion of mass and moles.': 'Not quite. Confusion of mass and moles.',
      'NaCl is ionic': 'Not quite. NaCl is ionic.',
      'What about the oxygen?': tap.PLAIN_MISS,
      'The amount would stay the same.': tap.PLAIN_MISS,
      'Works out 2 × 3 = 5.': tap.PLAIN_MISS,
      '': tap.PLAIN_MISS,
      // Whole sentences that begin like a note.
      'Boiling point is not the same as heat.': 'Not quite. Boiling point is not the same as heat.',
      'Changes in temperature do not change mass.': 'Not quite. Changes in temperature do not change mass.',
      'They cancel out, but only when the signs differ.': 'Not quite: they cancel out, but only when the signs differ.',
      'Students often forget the coefficient.': 'Not quite. Students often forget the coefficient.',
      'Changes the sign of only one term': 'Not quite: that option changes the sign of only one term.',
    };
    for (const [from, to] of Object.entries(said)) assert.equal(tap.feedback(from, q), to, from);
  });
});

describe('the question a typed reply ends in (lib/coach/closingQuestion)', () => {
  const run = (text, size) => {
    const hold = createQuestionHold();
    let out = '';
    for (let i = 0; i < text.length; i += size) out += hold.push(text.slice(i, i + size));
    out += hold.flush();
    return [out, hold.question()];
  };
  test('is kept back whole, wherever the chunks split', () => {
    const cases = {
      'The ratio matters. Which one runs out?': ['The ratio matters. ', 'Which one runs out?'],
      'So close.\n\nWhich one runs out? Take a guess!': ['So close.\n\n', 'Which one runs out? Take a guess!'],
      'Is it 2.5 g? Yes, it is 2.5 g.': ['Is it 2.5 g? Yes, it is 2.5 g.', ''],
      'What do you mean?': ['', 'What do you mean?'],
      'Good.': ['Good.', ''],
    };
    for (const [text, want] of Object.entries(cases)) for (const size of [1, 4, 400]) assert.deepEqual(run(text, size), want, `${size}: ${text}`);
  });
  test('is dropped when the card has the next question or is over, kept when it is the only one', () => {
    const { payload } = openPayload();
    const drop = (o, p = payload) => frames.dropClosingQuestion({ coachReply: { payload: p, pre: {} }, block: { tag: 'merc_outcome', raw: JSON.stringify({ v: 1, ...o }) }, sessionId: S });
    assert.equal(drop({ assessment: 'unclear', outcome: 'continue' }), null);
    assert.equal(drop({ assessment: 'partial', outcome: 'continue', prompt: 'Which one is used up?' }), "Let's take a smaller step.");
    assert.equal(drop({ assessment: 'correct', outcome: 'finish' }), parsed.why);
  });
});

describe('a typed reply that was to go on, with nothing left to answer', () => {
  const { payload } = openPayload();
  const block = (o) => ({ tag: 'merc_outcome', raw: JSON.stringify({ v: 1, assessment: 'incorrect', outcome: 'continue', ...o }) });
  const coachReply = { payload, pre: {} };
  const frameOf = (b, answer) => frames.buildCoachFrame({ route: { policy: 'coach_followup' }, block: b, answer, question: 'q', requestId: null, messageId: 'm'.repeat(22), sessionId: S, coachReply });
  test('ends the card with its reason, and the call log knows', () => {
    const text = 'That would use more hydrogen than there is.';
    const cs = frameOf(block({}), text);
    assert.deepEqual([cs.status, cs.resolution.by, cs.resolution.outcome, cs.resolution.why, Boolean(cs.practiceOffer)], ['explained', 'student', 'explained', parsed.why, true]);
    assert.equal(frames.validationCode(cs), 'outcome_no_question');
    assert.equal(frames.closingReason({ coachReply, block: block({}), text, sessionId: S }), parsed.why);
  });
  test('stays open with a question in its text or its block, and without a block at all', () => {
    for (const [b, text] of [[block({}), 'Not yet. What did you compare?'], [block({ prompt: 'Which one is used up?' }), 'Not yet.'], [null, 'Not yet.']]) {
      assert.equal(frameOf(b, text).status, 'open', text);
      assert.equal(frames.closingReason({ coachReply, block: b, text, sessionId: S }), '');
    }
  });
});

// ---------------------------------------------------------------------------
// End to end (real server, mock model)
// ---------------------------------------------------------------------------

const COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const sid = () => `fu_${crypto.randomBytes(12).toString('hex')}`;
const rid = () => crypto.randomUUID();

let server;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-followup-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-followup-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const s = spawnServer({
    SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile, USE_UNIFIED_PROMPT: '1',
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
  });
  const { base } = await s.ready;
  server = { base, proc: s.proc, dbPath, captureFile };
});

after(() => {
  try { server.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

function body(sessionId, text, o = {}) {
  return {
    sessionId, responseMode: 'concise', capabilities: COACH, tutoring: 'answer_first', requestId: rid(),
    messages: [...(o.history || []), { role: 'user', content: text }],
    ...o.extra,
  };
}

async function chat(payload) {
  const res = await fetch(`${server.base}/api/chat`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(payload),
  });
  const text = await res.text();
  return text.split('\n\n').filter((l) => l.startsWith('data: ')).map((l) => (l === 'data: [DONE]' ? { type: '[DONE]' } : JSON.parse(l.slice(6))));
}
async function post(route, payload) {
  const res = await fetch(`${server.base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
  return { status: res.status, json: await res.json() };
}
const one = (fr, type) => {
  const list = fr.filter((f) => f.type === type);
  assert.equal(list.length, 1, `exactly one ${type}: ${JSON.stringify(fr.map((f) => f.type))}`);
  return list[0];
};
const deltaText = (fr) => fr.filter((f) => f.type === 'delta').map((f) => f.text).join('');
function captures() {
  if (!fs.existsSync(server.captureFile)) return [];
  return fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
}
const noteFor = (marker) => {
  const c = captures().filter((x) => JSON.stringify(x.messages).includes(marker)).pop();
  return c && c.system[1] ? c.system[1].text : '';
};

/** Opens a card from a fixture; returns the walk state. */
async function openCard(fx, sessionId = sid()) {
  // The step-two script comes first: a token quotes the question's first 600 bytes.
  const q = `${fx.question}${fx.stepTwo ? ` MOCK_STEP2_B64:${b64(JSON.stringify(fx.stepTwo))}` : ''} MOCK_SAY_B64:${b64(fx.card)}`;
  const fr = await chat(body(sessionId, q));
  const coach = one(fr, 'coach');
  assert.equal(coach.status, 'open');
  assert.ok(!JSON.stringify(coach).includes('"key"'), 'the key never reaches the client');
  return {
    sessionId,
    coach,
    choices: coach.card.choices,
    history: [{ role: 'user', content: q }, { role: 'assistant', content: one(fr, 'complete').reply }],
    state: { messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token },
  };
}

/** The id of the option a tap names in its visible text ("I picked A) Increase"): the server orders the card's options. */
function tapped(walk, step) {
  const label = (/^I picked [A-D]\) (.+)$/.exec(step.visible) || [])[1];
  const hit = walk.choices.find((c) => c.label === label);
  return hit && step.reply.choiceId ? { ...step.reply, choiceId: hit.id } : step.reply;
}

/** Sends one reply; `model` is scripted into the visible turn. */
async function sendReply(walk, step, { model = step.model, submissionId = rid(), state = walk.state } = {}) {
  const nonce = crypto.randomBytes(4).toString('hex');
  const visible = `${step.visible} [${nonce}]${model ? ` MOCK_SAY_B64:${b64(model)}` : ''}`;
  const fr = await chat(body(walk.sessionId, visible, {
    history: walk.history,
    extra: { coach: { messageId: state.messageId, cardId: state.cardId, turn: state.turn, submissionId, token: state.token, ...tapped(walk, step) } },
  }));
  return { fr, nonce, visible };
}

function advance(walk, visible, fr) {
  const cs = one(fr, 'coach_state');
  walk.history.push({ role: 'user', content: visible }, { role: 'assistant', content: one(fr, 'complete').reply });
  walk.state = { ...walk.state, turn: cs.turn, token: cs.token };
  if (cs.choices) walk.choices = cs.choices;
  return cs;
}

async function walkFixture(name) {
  const fx = fixture(name);
  const walk = await openCard(fx);
  const states = [];
  for (const step of fx.steps) {
    const { fr, nonce, visible } = await sendReply(walk, step);
    assert.ok(!fr.some((f) => f.type === 'coach'), `${name}: never a second card`);
    const text = deltaText(fr) + one(fr, 'complete').reply;
    assert.ok(!/merc_outcome|merc_asks|"assessment"/.test(text), `${name}: no block reaches the student`);
    const cs = advance(walk, visible, fr);
    const e = step.expect;
    assert.equal(cs.status, e.status, `${name} step ${cs.turn}`);
    assert.equal(cs.turn, e.turn);
    assert.equal(cs.cardId, walk.coach.card.cardId, 'the same card');
    if (e.prompt) assert.equal(cs.prompt, e.prompt);
    if (e.noPrompt) assert.equal(cs.prompt, undefined);
    if (e.kind) assert.equal(cs.kind, e.kind);
    assert.equal(cs.step, e.prompt || cs.prompt ? 2 : undefined);
    if (e.sameChoices) assert.deepEqual(cs.choices.map((c) => c.label).sort(), [...e.sameChoices].sort());
    if (e.pick) {
      assert.equal(cs.pick.result, e.pick);
      assert.equal(noteFor(nonce), '', `${name}: no tutor call for a tap`);
      assert.ok(!text.includes('?'), `${name}: a tap's text asks nothing`);
    } else assert.equal(cs.pick, undefined);
    if (e.answer) assert.equal(one(fr, 'complete').reply, e.answer);
    if (cs.status === 'open' || cs.invalidated) assert.equal(cs.resolution, undefined);
    if (e.resolution) {
      const { correctChoiceId, checked, first, ...rest } = cs.resolution;
      assert.match(correctChoiceId, /^[a-d]$/);
      assert.equal(checked, false);
      assert.deepEqual({ ...rest, ...(first ? { first: { correctLabel: first.correctLabel, why: first.why } } : {}) }, e.resolution);
    }
    if (e.choices) assert.deepEqual((cs.choices || []).map((c) => c.label), e.choices);
    if (e.noteIncludes) assert.ok(noteFor(nonce).includes(e.noteIncludes), `${name}: note has "${e.noteIncludes}"`);
    assert.equal(Boolean(cs.practiceOffer), e.practiceOffer, `${name}: practice offer`);
    if (e.practiceOffer) assert.deepEqual(Object.keys(cs.practiceOffer.skill).sort(), ['objective', 'skill', 'subject', 'topic', 'version']);
    assert.equal(cs.invalidated === true, e.invalidated === true);
    if (e.answerIncludes) assert.ok(one(fr, 'complete').reply.includes(e.answerIncludes));
    states.push(cs);
  }
  return { walk, states, fx };
}

describe('every §5.4 branch, end to end (fixtures)', () => {
  for (const name of ['followup-chemistry.json', 'followup-calculus.json', 'followup-correct.json', 'followup-unsure.json',
    'followup-typed-misses.json', 'followup-partial.json', 'followup-merc-wrong.json', 'followup-second-card.json']) {
    test(name, async () => { await walkFixture(name); });
  }

  test('a correct answer, a misconception and "I don\'t know" get different next steps', async () => {
    const chem = fixture('followup-chemistry.json');
    const outcomes = {};
    for (const [label, reply, visible] of [['correct', { choiceId: 'b' }, 'I picked B) Stay the same'], ['miss', { choiceId: 'a' }, 'I picked A) Increase'], ['unsure', { choiceId: 'unsure' }, "I'm not sure"], ['typed', { text: "I don't know" }, "I don't know"]]) {
      const walk = await openCard(chem);
      const { fr, nonce } = await sendReply(walk, { reply, visible }, { model: null });
      const cs = one(fr, 'coach_state');
      outcomes[label] = { status: cs.status, offer: Boolean(cs.practiceOffer), prompt: cs.prompt || null, text: one(fr, 'complete').reply, pick: cs.pick && cs.pick.result, note: noteFor(nonce) };
    }
    assert.deepEqual([outcomes.correct.status, outcomes.correct.offer, outcomes.correct.pick], ['finished', true, 'correct']);
    assert.deepEqual([outcomes.miss.status, outcomes.miss.offer, outcomes.miss.pick], ['open', false, 'incorrect']);
    assert.deepEqual([outcomes.unsure.status, outcomes.unsure.offer, outcomes.unsure.pick], ['open', false, 'unsure']);
    assert.notEqual(outcomes.miss.text, outcomes.unsure.text);
    assert.equal(outcomes.miss.prompt, chem.stepTwo.prompt);
    assert.equal(outcomes.unsure.prompt, chem.stepTwo.prompt);
    // Typed, the same words go to the model.
    assert.deepEqual([outcomes.typed.status, outcomes.typed.pick], ['open', undefined]);
    assert.match(outcomes.typed.note, /They are not sure/);
  });
});

describe('a typed reply with no question left', () => {
  test('the card is explained, and the reply ends with its reason (stream and JSON)', async () => {
    const fx = fixture('followup-chemistry.json');
    const said = 'That would use more hydrogen than there is.';
    for (const prompt of [undefined, 'Which of these runs out first?']) {
      const walk = await openCard(fx);
      const model = `${said}\n\n<merc_outcome>${JSON.stringify({ v: 1, assessment: 'incorrect', outcome: 'continue', prompt })}</merc_outcome>`;
      const { fr } = await sendReply(walk, { reply: { text: 'it goes up' }, visible: 'it goes up', model });
      const cs = one(fr, 'coach_state');
      assert.deepEqual([cs.status, cs.resolution.outcome], ['explained', 'explained']);
      assert.equal(one(fr, 'complete').reply, `${said}\n\n${cs.resolution.why}`);
    }
  });
});

describe('admission: stale turns, ownership, choice ids, limits (no state change, no model call)', () => {
  test('a stale turn is refused 409-style and the active exchange is untouched', async () => {
    const fx = fixture('followup-chemistry.json');
    const walk = await openCard(fx);
    const before = { ...walk.state };
    const { fr, visible } = await sendReply(walk, fx.steps[0]);
    advance(walk, visible, fr);
    const callsBefore = captures().length;
    // The old turn again (old token), and the new token with the old turn number.
    const stale1 = await sendReply(walk, { reply: { choiceId: 'b' }, visible: 'I picked B) Stay the same' }, { state: before, model: null });
    assert.deepEqual([stale1.fr[0].type, stale1.fr[0].code], ['error', 'stale_turn']);
    const stale2 = await sendReply(walk, { reply: { choiceId: 'b' }, visible: 'I picked B) Oxygen' }, { state: { ...walk.state, turn: 0 }, model: null });
    assert.equal(stale2.fr[0].code, 'stale_turn');
    assert.equal(captures().length, callsBefore, 'no model call for a refused reply');
    // The active turn still takes its reply, exactly as before.
    const ok = await sendReply(walk, fx.steps[1]);
    const cs = one(ok.fr, 'coach_state');
    assert.deepEqual([cs.turn, cs.status], [2, 'finished']);
  });

  test('ownership: another session\'s token, a forged token, ids that don\'t match', async () => {
    const fx = fixture('followup-chemistry.json');
    const walk = await openCard(fx);
    const foreign = await sendReply({ ...walk, sessionId: sid() }, fx.steps[0], { model: null });
    assert.equal(foreign.fr[0].code, 'coach_invalid');
    const forged = await sendReply(walk, fx.steps[0], { state: { ...walk.state, token: `${walk.state.token.slice(0, -4)}AAAA` }, model: null });
    assert.equal(forged.fr[0].code, 'coach_invalid');
    const otherCard = await sendReply(walk, fx.steps[0], { state: { ...walk.state, cardId: 'AAAAAAAAAAAAAAAA' }, model: null });
    assert.equal(otherCard.fr[0].code, 'coach_invalid');
    // Still open for the real reply.
    const ok = await sendReply(walk, fx.steps[0]);
    assert.equal(one(ok.fr, 'coach_state').status, 'open');
  });

  test('choice ids: only the current question\'s ids (or "unsure"); a new smaller question has its own', async () => {
    const fx = fixture('followup-chemistry.json');
    const walk = await openCard(fx);
    const d = await sendReply(walk, { reply: { choiceId: 'd' }, visible: 'I picked D)' }, { model: null });
    assert.equal(d.fr[0].code, 'coach_invalid', 'a 3-choice card has no d');
    const first = await sendReply(walk, fx.steps[0]);
    advance(walk, first.visible, first.fr);
    const c = await sendReply(walk, { reply: { choiceId: 'd' }, visible: 'I picked D)' }, { model: null });
    assert.equal(c.fr[0].code, 'coach_invalid', 'the smaller question has only a, b and c');
  });

  test('two questions at most; a third reply is coach_closed', async () => {
    const fx = fixture('followup-partial.json');
    const walk = await openCard(fx);
    for (const step of fx.steps) {
      const { fr, visible } = await sendReply(walk, step);
      advance(walk, visible, fr);
    }
    const closed = await sendReply(walk, { reply: { choiceId: 'unsure' }, visible: "I'm not sure" }, { model: null });
    assert.equal(closed.fr[0].code, 'coach_closed');
    // Typed twice: the second "I don't know" gets the worked explanation.
    const other = await openCard(fx);
    for (const [turn, status] of [[1, 'open'], [2, 'explained']]) {
      const { fr, nonce, visible } = await sendReply(other, { reply: { text: "I don't know" }, visible: "I don't know" }, { model: null });
      const cs = advance(other, visible, fr);
      assert.deepEqual([cs.turn, cs.status, Boolean(cs.practiceOffer)], [turn, status, turn === 2]);
      if (turn === 2) assert.match(noteFor(nonce), /This exchange is at its limit/);
    }
  });
});

describe('practice after coaching (spec §5.6, §8)', () => {
  test('chemistry: two guided answers + one independent correct = 1/1', async () => {
    const { walk, states } = await walkFixture('followup-chemistry.json');
    const offer = states[states.length - 1].practiceOffer;
    assert.equal(offer.skill.skill, 'Limiting reactants');
    // "Try one on your own": no chat history is sent or needed.
    const items = await post('/api/practice/items', { sessionId: walk.sessionId, skill: offer.skill, count: 1, source: { q: fixture('followup-chemistry.json').question } });
    assert.equal(items.status, 200, JSON.stringify(items.json));
    const item = items.json.items[0];
    assert.equal(item.origin, 'practice');
    assert.match(item.question, /6 mol H₂ react with 5 mol O₂/);
    assert.ok(!JSON.stringify(items.json).includes('hydrogen is limiting'), 'the hidden solution stays hidden');
    // The two guided answers were chat turns: they left nothing to grade.
    const graded = await post('/api/practice/grade', { sessionId: walk.sessionId, submissions: [{ itemToken: item.itemToken, submissionId: rid(), response: { text: '6 mol H2O' } }] });
    const results = graded.json.results;
    const independent = results.filter((r) => r.status === 'graded' && r.eligible);
    assert.equal(independent.length, 1, 'one independent attempt');
    assert.equal(independent.filter((r) => r.correct).length, 1, '1 of 1 correct');
    assert.equal(results[0].solution.text, '6 mol H₂O');
  });

  test('calculus: the fresh item is cos(3x²); −6x sin(3x²) is only marked after grading', async () => {
    const { walk, states } = await walkFixture('followup-calculus.json');
    const offer = states[states.length - 1].practiceOffer;
    const items = await post('/api/practice/items', { sessionId: walk.sessionId, skill: offer.skill, count: 1, source: { q: 'Differentiate sin(x²).' } });
    const item = items.json.items[0];
    assert.equal(item.question, 'What is the derivative of cos(3x²)?');
    assert.equal(item.choices.length, 4);
    assert.ok(!('correctId' in item) && !('explanation' in item) && !('hint' in item));
    const right = item.choices.find((c) => c.label === '−6x sin(3x²)');
    const wrong = item.choices.find((c) => c.label === '6x sin(3x²)');
    const g = await post('/api/practice/grade', { sessionId: walk.sessionId, submissions: [
      { itemToken: item.itemToken, submissionId: rid(), response: { choiceId: wrong.id } },
      { itemToken: item.itemToken, submissionId: rid(), response: { choiceId: right.id }, hintsSeen: true },
    ] });
    const [miss, retry] = g.json.results;
    assert.deepEqual([miss.correct, miss.eligible, miss.reason], [false, true, 'wrong_choice']);
    assert.equal(miss.solution.label, '−6x sin(3x²)');
    assert.deepEqual([retry.correct, retry.eligible, retry.firstAttempt], [true, false, false], 'a first miss stays a miss after a guided retry');
  });
});
