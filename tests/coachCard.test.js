'use strict';

// Spec R2: the "Merc asks" block validator (lib/coach/card), the signed card
// token (lib/coach/token), the submission dedupe (lib/coach/dedupe) and the
// frame builder (lib/coach/frames). Pure; no server.

const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const { parseCard } = require('../lib/coach/card');
const token = require('../lib/coach/token');
const dedupe = require('../lib/coach/dedupe');
const frames = require('../lib/coach/frames');
const { cutCoachText } = require('../lib/coach/cutStage');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

const card = (o = {}) => JSON.stringify({
  v: 1,
  kind: 'single_choice',
  prompt: 'If you added 3 mol more hydrogen, what would happen to the water?',
  choices: [{ id: 'a', label: 'Increase' }, { id: 'b', label: 'Stay the same' }, { id: 'c', label: 'Decrease' }],
  skill: { subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find product yield from two reactant amounts.' },
  ...o,
});

describe('parseCard', () => {
  test('a valid single-choice card, with its skill payload', () => {
    const r = parseCard(card(), { answer: '**4 mol H₂O**' });
    assert.equal(r.status, 'open');
    assert.equal(r.card.kind, 'single_choice');
    assert.deepEqual(r.card.choices.map((c) => c.id), ['a', 'b', 'c']);
    assert.deepEqual(r.skill, { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find product yield from two reactant amounts.' });
  });

  test('every §5.6 fixture parses to its expected status', () => {
    // Pass 2's follow-up and practice fixtures have their own shapes and tests
    // (tests/coachFollowup.test.js, tests/practice*.test.js).
    for (const name of fs.readdirSync(FIX).filter((f) => f.endsWith('.json') && f !== 'prompt-golden.json' && f !== 'moving-on.json'
      && !f.startsWith('followup-') && !f.startsWith('practice-'))) {
      const f = fixture(name);
      const cut = cutCoachText(f.model);
      const r = parseCard(cut.block ? cut.block.raw : null, { answer: cut.text });
      assert.equal(r.status, f.expect.status, name);
      if (f.expect.reason) assert.equal(r.reason, f.expect.reason, name);
      if (f.expect.kind) assert.equal(r.card.kind, f.expect.kind, name);
      if (f.expect.choices) assert.deepEqual(r.card.choices.map((c) => c.label), f.expect.choices, name);
      for (const s of f.expect.answerIncludes || []) assert.ok(cut.text.includes(s), `${name}: ${s}`);
      assert.ok(!/merc_asks|"kind"/.test(cut.text), `${name}: no block in the answer`);
    }
  });

  test('missing, empty, broken JSON, too long → unavailable', () => {
    assert.deepEqual(parseCard(null), { status: 'unavailable', reason: 'missing' });
    assert.deepEqual(parseCard('  '), { status: 'unavailable', reason: 'missing' });
    assert.deepEqual(parseCard('{"v":1,'), { status: 'unavailable', reason: 'malformed' });
    assert.deepEqual(parseCard('x'.repeat(5000)), { status: 'unavailable', reason: 'malformed' });
  });

  test('kind "none" (a clarification, a greeting) → none', () => {
    assert.deepEqual(parseCard('{"v":1,"kind":"none"}'), { status: 'none' });
    assert.equal(parseCard('{"v":1,"kind":"none","prompt":"x"}').status, 'unavailable', 'none carries nothing else');
  });

  test('schema: version, unknown fields, choice counts per kind, ids, labels, "I\'m not sure"', () => {
    const bad = [
      card({ v: 2 }),
      card({ answerKey: 'b' }),
      card({ choices: [{ id: 'a', label: 'Only one' }] }),
      card({ choices: [{ id: 'a', label: '1' }, { id: 'b', label: '2' }, { id: 'c', label: '3' }, { id: 'd', label: '4' }, { id: 'e', label: '5' }] }),
      card({ choices: [{ id: 'b', label: 'x' }, { id: 'a', label: 'y' }] }),
      card({ choices: [{ id: 'a', label: 'Same' }, { id: 'b', label: 'same' }] }),
      card({ choices: [{ id: 'a', label: 'Increase' }, { id: 'b', label: "I'm not sure" }] }),
      card({ choices: [{ id: 'a', label: 'x'.repeat(81) }, { id: 'b', label: 'y' }] }),
      card({ choices: [{ id: 'a', label: 'x', correct: true }, { id: 'b', label: 'y' }] }),
      card({ kind: 'two_interpretations' }),
      card({ kind: 'short_text' }),
      card({ prompt: 'x'.repeat(241) }),
      card({ prompt: 'short' }),
      card({ kind: 'essay' }),
    ];
    for (const raw of bad) assert.deepEqual(parseCard(raw), { status: 'unavailable', reason: 'malformed' }, raw);
    assert.equal(parseCard(card({ kind: 'short_text', choices: undefined })).status, 'open');
    assert.equal(parseCard(card({ kind: 'two_interpretations', choices: [{ id: 'a', label: 'Time away' }, { id: 'b', label: 'Secrecy' }] })).status, 'open');
  });

  test('markup, links and tags in the card are unsafe; a prompt repeating the answer line is unsafe', () => {
    assert.deepEqual(parseCard(card({ prompt: 'See https://example.com — what changes here?' })), { status: 'unavailable', reason: 'unsafe' });
    assert.deepEqual(parseCard(card({ prompt: 'What does <b>this</b> change, if anything?' })), { status: 'unavailable', reason: 'unsafe' });
    assert.deepEqual(parseCard(card({ choices: [{ id: 'a', label: '[KEY] x' }, { id: 'b', label: 'y' }] })), { status: 'unavailable', reason: 'unsafe' });
    assert.deepEqual(parseCard(card({ prompt: 'Why is the answer 4 mol H₂O and not more?' }), { answer: '**4 mol H₂O**\n\nOxygen runs out.' }), { status: 'unavailable', reason: 'unsafe' });
  });

  test('a bad skill payload is dropped without failing the card', () => {
    const r = parseCard(card({ skill: { subject: 'Chemistry', topic: 'x'.repeat(200), skill: 's', objective: 'o' } }));
    assert.equal(r.status, 'open');
    assert.equal(r.skill, null);
    assert.equal(parseCard(card({ skill: undefined })).skill, null);
  });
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
});

describe('buildCoachFrame', () => {
  beforeEach(() => { token._resetForTest(); token.setKey('k'.repeat(32)); });
  const common = { requestId: 'req-12345678', messageId: 'm'.repeat(22), sessionId: 'sess', question: 'Q?', answer: '**4 mol H₂O**', refused: false, failure: null, coachReply: null };
  const answerFirst = { policy: 'answer_first', card: true, bank: true };

  test('open card: ids minted, token signed, no answer key anywhere', () => {
    const f = frames.buildCoachFrame({ ...common, route: answerFirst, block: { tag: 'merc_asks', raw: card() } });
    assert.equal(f.type, 'coach');
    assert.equal(f.status, 'open');
    assert.equal(f.card.turn, 0);
    assert.equal(f.bankEligible, true);
    assert.equal(f.requestId, 'req-12345678');
    const p = token.verify(f.token, { sessionId: 'sess', typ: 'card' }).payload;
    assert.deepEqual([p.mid, p.cid, p.turn, p.replies, p.misses, p.status], [common.messageId, f.card.cardId, 0, 0, 0, 'open']);
    assert.deepEqual(p.choices, ['a', 'b', 'c']);
    assert.ok(!JSON.stringify(f).includes('correct'));
  });

  test('missing / malformed → unavailable with a retry token; none, refusals, direct, no-card → none', () => {
    const miss = frames.buildCoachFrame({ ...common, route: answerFirst, block: null });
    assert.deepEqual([miss.status, miss.reason], ['unavailable', 'missing']);
    const rp = token.verify(miss.retryToken, { sessionId: 'sess', typ: 'retry' }).payload;
    assert.deepEqual([rp.mid, rp.src.q, rp.src.a], [common.messageId, 'Q?', '**4 mol H₂O**']);
    assert.equal(frames.buildCoachFrame({ ...common, route: answerFirst, block: { tag: 'merc_asks', raw: '{' } }).reason, 'malformed');
    assert.equal(frames.buildCoachFrame({ ...common, route: answerFirst, block: null, failure: 'missing' }).reason, 'missing');
    assert.equal(frames.buildCoachFrame({ ...common, route: answerFirst, block: { tag: 'merc_outcome', raw: card() } }).reason, 'missing');
    assert.equal(frames.buildCoachFrame({ ...common, route: answerFirst, block: { tag: 'merc_asks', raw: '{"v":1,"kind":"none"}' } }).status, 'none');
    assert.equal(frames.buildCoachFrame({ ...common, route: answerFirst, refused: true, block: { tag: 'merc_asks', raw: card() } }).status, 'none');
    for (const route of [{ policy: 'direct', card: false }, { policy: 'answer_first', card: false, reason: 'greeting' }]) {
      const f = frames.buildCoachFrame({ ...common, route, block: { tag: 'merc_asks', raw: card() } });
      assert.deepEqual([f.type, f.status], ['coach', 'none'], 'a card the model wrote anyway is dropped');
    }
  });

  test('no block after an answer that ends with its own question → none: no "didn\'t load", no Retry for a second question', () => {
    // As a real-model reply did (2026-12-20, "How do I check if an AI answer
    // is true?"): the question went into the answer and no block followed.
    const answer = 'Check the **specific claim**, not the whole answer, against a source that isn\'t the AI.\n\nTry it on something real: what\'s one answer a chatbot gave you recently that you could test this way?';
    const ended = { ...common, stopReason: 'end_turn', route: answerFirst, block: null };
    const f = frames.buildCoachFrame({ ...ended, answer });
    assert.deepEqual([f.type, f.status, f.retryToken], ['coach', 'none', undefined]);
    assert.deepEqual(frames.frameMetricLabels(f, { route: answerFirst }), { series: 'card', status: 'none', reason: 'model' });
    for (const tail of ['…test this way?**', 'Which one fits better?"', 'What do you think? ']) {
      assert.equal(frames.buildCoachFrame({ ...ended, answer: `Intro.\n\n${tail}` }).status, 'none', tail);
    }
    // A question earlier in the answer, a block that failed, or a card stream cut off: still "Retry question".
    assert.equal(frames.buildCoachFrame({ ...ended, answer: 'Why? Because O₂ runs out first.' }).reason, 'missing');
    assert.equal(frames.buildCoachFrame({ ...ended, answer, block: { tag: 'merc_asks', raw: '{' } }).reason, 'malformed');
    assert.equal(frames.buildCoachFrame({ ...ended, answer, failure: 'missing' }).reason, 'missing');
    // A reply cut off at max_tokens (or of unknown end) may not have reached its block: still "Retry question".
    assert.equal(frames.buildCoachFrame({ ...ended, answer, stopReason: 'max_tokens' }).reason, 'missing');
    assert.equal(frames.buildCoachFrame({ ...common, answer, route: answerFirst, block: null }).reason, 'missing');
  });

  test('coach_followup advances the SAME card; the third reply explains and closes it', () => {
    const open = frames.buildCoachFrame({ ...common, route: answerFirst, block: { tag: 'merc_asks', raw: card() } });
    let payload = token.verify(open.token, { sessionId: 'sess' }).payload;
    const statuses = [];
    for (let i = 0; i < 3; i += 1) {
      const f = frames.buildCoachFrame({ ...common, messageId: `reply${i}`.padEnd(22, 'x'), route: { policy: 'coach_followup', card: false }, block: null, coachReply: { payload } });
      assert.equal(f.type, 'coach_state');
      assert.equal(f.cardId, open.card.cardId, 'never a second card');
      assert.equal(f.messageId, common.messageId, 'the card belongs to its source answer');
      assert.equal(f.turn, i + 1);
      statuses.push(f.status);
      payload = token.verify(f.token, { sessionId: 'sess' }).payload;
    }
    assert.deepEqual(statuses, ['open', 'open', 'explained']);
    assert.equal(payload.replies, 3);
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
