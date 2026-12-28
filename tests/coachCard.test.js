'use strict';

// Spec R2: the question rules (lib/coach/card), the signed card token
// (lib/coach/token), the submission dedupe (lib/coach/dedupe) and the frame
// builder (lib/coach/frames). Pure; no server. The card call that writes the
// question: tests/coachCardCall.test.js.

const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const { checkTurn, parseSkill } = require('../lib/coach/card');
const token = require('../lib/coach/token');
const dedupe = require('../lib/coach/dedupe');
const frames = require('../lib/coach/frames');
const { cutCoachText } = require('../lib/coach/cutStage');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

const prompt = 'If you added 3 mol more hydrogen, what would happen to the water?';
const choices = [{ id: 'a', label: 'Increase' }, { id: 'b', label: 'Stay the same' }, { id: 'c', label: 'Decrease' }];
const skill = { subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find product yield from two reactant amounts.' };
const turn = (o = {}) => ({ kind: 'single_choice', prompt, choices, ...o });
// What lib/coach/cardCall hands the frame builder.
const openCard = { status: 'open', card: { kind: 'single_choice', prompt, choices, itemType: 'concept' }, key: 'a', misconceptions: { c: 'Mixes up the excess reactant.' }, skill: { version: 1, ...skill } };

describe('the question rules', () => {
  test('a good question passes, of every kind', () => {
    assert.equal(checkTurn(turn(), { answer: '**4 mol H₂O**' }), null);
    assert.equal(checkTurn(turn({ kind: 'short_text', choices: [] })), null);
    assert.equal(checkTurn(turn({ kind: 'two_interpretations', choices: [{ id: 'a', label: 'Time away' }, { id: 'b', label: 'Secrecy' }] })), null);
  });

  test('choice counts per kind, ids in order, distinct labels, "I\'m not sure", prompt length', () => {
    const bad = [
      turn({ choices: [{ id: 'a', label: 'Only one' }] }),
      turn({ choices: [{ id: 'b', label: 'x' }, { id: 'a', label: 'y' }] }),
      turn({ choices: [{ id: 'a', label: 'Same' }, { id: 'b', label: 'same' }] }),
      turn({ choices: [{ id: 'a', label: 'Increase' }, { id: 'b', label: "I'm not sure" }] }),
      turn({ kind: 'two_interpretations' }),
      turn({ kind: 'short_text' }),
    ];
    for (const t of bad) assert.equal(checkTurn(t), 'malformed', JSON.stringify(t));
  });

  test('markup, links and tags are unsafe; so is a prompt repeating the answer line', () => {
    assert.equal(checkTurn(turn({ prompt: 'See https://example.com — what changes here?' })), 'unsafe');
    assert.equal(checkTurn(turn({ prompt: 'What does <b>this</b> change, if anything?' })), 'unsafe');
    assert.equal(checkTurn(turn({ choices: [{ id: 'a', label: '[KEY] x' }, { id: 'b', label: 'y' }] })), 'unsafe');
    assert.equal(checkTurn(turn({ prompt: 'Why is the answer 4 mol H₂O and not more?' }), { answer: '**4 mol H₂O**\n\nOxygen runs out.' }), 'unsafe');
  });

  test('a skill with a field too long is null', () => {
    assert.deepEqual(parseSkill(skill), { version: 1, ...skill });
    assert.equal(parseSkill({ ...skill, topic: 'x'.repeat(200) }), null);
    assert.equal(parseSkill(undefined), null);
  });
});

test('the scripted answers of the §5.6 fixtures: a stray block never stays in the answer', () => {
  // The follow-up and practice fixtures have their own shapes and tests.
  for (const name of fs.readdirSync(FIX).filter((f) => f.endsWith('.json') && f !== 'prompt-golden.json' && f !== 'moving-on.json'
    && !f.startsWith('followup-') && !f.startsWith('practice-'))) {
    const f = fixture(name);
    const { text } = cutCoachText(f.model);
    for (const s of f.expect.answerIncludes || []) assert.ok(text.includes(s), `${name}: ${s}`);
    assert.ok(!/merc_asks|"kind"/.test(text), `${name}: no block in the answer`);
  }
});

describe('card token', () => {
  beforeEach(() => { token._resetForTest(); token.setKey('k'.repeat(32)); });

  test('sign → verify round trip, bound to the session', () => {
    const t = token.sign({ typ: 'card', mid: 'm1', cid: 'c1', turn: 0, status: 'open', choices: ['a', 'b'] }, { sessionId: 'sess_1' });
    const v = token.verify(t, { sessionId: 'sess_1', typ: 'card' });
    assert.equal(v.ok, true);
    assert.equal(v.payload.cid, 'c1');
    assert.equal(v.payload.sid.length, 16);
    assert.ok(!t.includes('sess_1') && !Buffer.from(t.split('.')[0], 'base64url').toString().includes('sess_1'), 'the bearer id is never in the token');
    assert.deepEqual(token.verify(t, { sessionId: 'sess_2' }), { ok: false, error: 'coach_invalid' });
    assert.deepEqual(token.verify(t, { sessionId: 'sess_1', typ: 'retry' }), { ok: false, error: 'coach_invalid' });
  });

  test('a tampered payload or signature, junk, or another key fails; an old token is stale', () => {
    const t = token.sign({ typ: 'card', turn: 0 }, { sessionId: 's' });
    const [body, sig] = t.split('.');
    const forged = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(body, 'base64url')), turn: 2 })).toString('base64url');
    assert.equal(token.verify(`${forged}.${sig}`, { sessionId: 's' }).ok, false);
    assert.equal(token.verify(`${body}.${sig.slice(0, -2)}AA`, { sessionId: 's' }).ok, false);
    assert.equal(token.verify('nope', { sessionId: 's' }).ok, false);
    assert.equal(token.verify(`${body}.${sig}.x`, { sessionId: 's' }).ok, false);
    token.setKey('z'.repeat(32));
    assert.equal(token.verify(t, { sessionId: 's' }).ok, false);
    token.setKey('k'.repeat(32));
    const old = token.sign({ typ: 'card' }, { sessionId: 's', now: Date.now() - (token.MAX_AGE_SEC + 60) * 1000 });
    assert.deepEqual(token.verify(old, { sessionId: 's' }), { ok: false, error: 'stale_token' });
  });

  test('the source question and answer are clipped', () => {
    const t = token.sign({ typ: 'card', src: { q: 'q'.repeat(2000), a: 'a'.repeat(5000) } }, { sessionId: 's' });
    const p = token.verify(t, { sessionId: 's' }).payload;
    assert.equal(p.src.q.length, token.SRC_Q_MAX);
    assert.equal(p.src.a.length, token.SRC_A_MAX);
  });

  test('server-minted ids', () => {
    assert.match(token.newMessageId(), /^[A-Za-z0-9_-]{22}$/);
    assert.match(token.newCardId(), /^[A-Za-z0-9_-]{16}$/);
    assert.notEqual(token.newCardId(), token.newCardId());
  });
});

describe('dedupe', () => {
  beforeEach(() => dedupe._resetForTest());

  test('a finished reply is kept 10 minutes, in a small store of its own, and goes with its session', () => {
    dedupe.remember('s', 'done:a', { n: 1 }, 0);
    assert.deepEqual(dedupe.recall('s', 'done:a', dedupe.TTL_MS), { n: 1 });
    assert.equal(dedupe.recall('t', 'done:a', 1), undefined);
    assert.equal(dedupe.recall('s', 'done:a', dedupe.TTL_MS + 1), undefined);
    dedupe.firstSeen('s', 'sub:a', 0);
    for (let i = 0; i < dedupe.MAX_RESULTS + 5; i += 1) dedupe.remember('u', `done:${i}`, i, 2);
    assert.equal(dedupe.size(), dedupe.MAX_RESULTS + 1);
    assert.equal(dedupe.recall('u', 'done:4', 2), undefined, 'the oldest go');
    dedupe.forgetSession('u');
    assert.equal(dedupe.size(), 1);
  });

  test('first seen once, a repeat refused, forgotten on request and per session, expired after the TTL', () => {
    assert.equal(dedupe.firstSeen('s', 'sub:1', 0), true);
    assert.equal(dedupe.firstSeen('s', 'sub:1', 1), false);
    assert.equal(dedupe.firstSeen('t', 'sub:1', 1), true, 'per session');
    dedupe.forget('s', 'sub:1');
    assert.equal(dedupe.firstSeen('s', 'sub:1', 2), true);
    dedupe.forgetSession('s');
    assert.equal(dedupe.firstSeen('s', 'sub:1', 3), true);
    assert.equal(dedupe.firstSeen('s', 'sub:1', 3 + dedupe.TTL_MS + 1), true);
    assert.equal(dedupe.bump('s', 'retry:m', 10), 1);
    assert.equal(dedupe.bump('s', 'retry:m', 11), 2);
  });

  test('bounded', () => {
    for (let i = 0; i < dedupe.MAX_ENTRIES + 50; i += 1) dedupe.firstSeen('s', `x${i}`, 100);
    assert.ok(dedupe.size() <= dedupe.MAX_ENTRIES + 1);
  });

  test('what became of a card is kept as long as its token, in a store of its own', () => {
    dedupe.firstSeen('s', 'turn:c:0', 0);
    dedupe.bump('s', 'help:c', 0);
    for (let i = 0; i < dedupe.MAX_ENTRIES + 50; i += 1) dedupe.firstSeen('t', `sub:${i}`, 1);
    assert.equal(dedupe.count('s', 'turn:c:0', dedupe.CARD_TTL_MS), 1);
    assert.equal(dedupe.count('s', 'help:c', dedupe.CARD_TTL_MS), 1);
    assert.equal(dedupe.count('s', 'turn:c:0', dedupe.CARD_TTL_MS + 1), 0);
    assert.equal(dedupe.CARD_TTL_MS, token.MAX_AGE_SEC * 1000);
  });

  test('knows(): not a card of another process, nor one whose marks may have been dropped for room', () => {
    const card = (sec, bt = token.BOOT_ID) => ({ bt, iat: sec });
    assert.equal(dedupe.knows(card(100)), true);
    assert.equal(dedupe.knows(card(100, 'another')), false);
    assert.equal(dedupe.knows({ iat: 100 }), false, 'a card from before this field');
    for (let i = 0; i <= dedupe.MAX_CARD_ENTRIES; i += 1) dedupe.firstSeen('s', `turn:${i}:0`, 200_000);
    assert.deepEqual([dedupe.knows(card(200)), dedupe.knows(card(201))], [false, true]);
  });
});

describe('buildCoachFrame', () => {
  beforeEach(() => { token._resetForTest(); token.setKey('k'.repeat(32)); });
  const common = { requestId: 'req-12345678', messageId: 'm'.repeat(22), sessionId: 'sess', question: 'Q?', answer: '**4 mol H₂O**', refused: false, failure: null, coachReply: null };
  const answerFirst = { policy: 'answer_first', card: true, bank: true };

  test('open card: ids minted, token signed, no answer key anywhere', () => {
    const f = frames.buildCoachFrame({ ...common, route: answerFirst, card: openCard });
    assert.equal(f.type, 'coach');
    assert.equal(f.status, 'open');
    assert.equal(f.card.turn, 0);
    assert.equal(f.card.itemType, 'concept');
    assert.equal(f.bankEligible, true);
    assert.equal(f.requestId, 'req-12345678');
    const p = token.verify(f.token, { sessionId: 'sess', typ: 'card' }).payload;
    assert.deepEqual([p.mid, p.cid, p.turn, p.replies, p.misses, p.status], [common.messageId, f.card.cardId, 0, 0, 0, 'open']);
    assert.deepEqual(p.choices, ['a', 'b', 'c']);
    assert.ok(!/correct|excess reactant|"key"/.test(JSON.stringify([f, p])));
  });

  test('no card: "none", with reason "dropped" after two failed tries; never "unavailable", never a retry token', () => {
    const base = { type: 'coach', v: 1, requestId: common.requestId, messageId: common.messageId, status: 'none' };
    assert.deepEqual(frames.buildCoachFrame({ ...common, route: answerFirst, card: { status: 'none' } }), base);
    assert.deepEqual(frames.buildCoachFrame({ ...common, route: answerFirst, card: { status: 'none', reason: 'cut_off' } }), base);
    assert.deepEqual(frames.buildCoachFrame({ ...common, route: answerFirst, card: { status: 'dropped', rule: 'max_tokens' } }), { ...base, reason: 'dropped' });
    assert.deepEqual(frames.buildCoachFrame({ ...common, route: answerFirst, card: { status: 'none', reason: 'not_asked' }, block: { tag: 'merc_asks', raw: '{"v":1}' } }), base,
      'a block the model wrote into the answer is not a card');
  });

  test('noCardReason: a card call is due only under a finished answer the route wants a question for', () => {
    const due = { route: answerFirst, stopReason: 'end_turn', answer: 'Why? Because O₂ runs out first.' };
    assert.equal(frames.noCardReason(due), null);
    assert.equal(frames.noCardReason({ ...due, route: { policy: 'direct', card: false } }), 'not_asked');
    assert.equal(frames.noCardReason({ ...due, sensitive: true }), 'safety');
    for (const stopReason of ['max_tokens', 'refusal', null, undefined]) assert.equal(frames.noCardReason({ ...due, stopReason }), 'cut_off', String(stopReason));
    // As a real-model reply did (2026-12-20, "How do I check if an AI answer
    // is true?"): the answer ends in its own question, so that is the turn's.
    for (const tail of ['What\'s one answer a chatbot gave you recently that you could test this way?', '…test this way?**', 'Which one fits better?"', 'What do you think? ']) {
      assert.equal(frames.noCardReason({ ...due, answer: `Intro.\n\n${tail}` }), 'model', tail);
    }
  });

  test('coach_followup advances the SAME card; the second reply closes it', () => {
    const open = frames.buildCoachFrame({ ...common, route: answerFirst, card: openCard });
    let payload = token.verify(open.token, { sessionId: 'sess' }).payload;
    const statuses = [];
    for (let i = 0; i < 2; i += 1) {
      const f = frames.buildCoachFrame({ ...common, messageId: `reply${i}`.padEnd(22, 'x'), route: { policy: 'coach_followup', card: false }, block: null, coachReply: { payload } });
      assert.equal(f.type, 'coach_state');
      assert.equal(f.cardId, open.card.cardId, 'never a second card');
      assert.equal(f.messageId, common.messageId, 'the card belongs to its source answer');
      assert.equal(f.turn, i + 1);
      statuses.push(f.status);
      payload = token.verify(f.token, { sessionId: 'sess' }).payload;
    }
    assert.deepEqual(statuses, ['open', 'explained']);
    assert.equal(payload.replies, 2);
  });

  test('two misses in a row explain and close', () => {
    assert.equal(frames.nextState({ replies: 1, misses: 2, turn: 1 }).status, 'explained');
    assert.equal(frames.nextState({ replies: 0, misses: 0, turn: 0 }).status, 'open');
  });

  test('a typed request for direct help in a card reply is answered and closes the card (explained)', () => {
    assert.deepEqual(frames.nextState({ replies: 0, misses: 0, turn: 0 }, { direct: true }), { replies: 1, misses: 0, turn: 1, status: 'explained' });
    assert.equal(frames.nextState({ replies: 0, misses: 0, turn: 0 }, { direct: false }).status, 'open');
  });
});
