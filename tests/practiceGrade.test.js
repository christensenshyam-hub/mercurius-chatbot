'use strict';

// Spec R2 Pass 2: deterministic grading and independent eligibility
// (lib/practice/grade). The item's SEALED origin decides; a "Merc asks"
// reply can never reach this code (it is a chat turn).

const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const crypto = require('node:crypto');

const token = require('../lib/coach/token');
const grade = require('../lib/practice/grade');
const memory = require('../lib/practice/memory');
const { validateItem } = require('../lib/practice/item');
const { shuffleItem } = require('../lib/practice/routes');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));
const CHEM = fixture('practice-chem-6h2-5o2.json');
const CALC = fixture('practice-calc-cos3x2.json');

token.setKey('test-secret-for-practice-grading-0123456789');
const SESSION = 'grade_session_0123456789abcdef';
const SID = token.sessionTag(SESSION);

function sealed(fix, { origin = 'practice', sessionId = SESSION } = {}) {
  const item = shuffleItem(validateItem(JSON.parse(JSON.stringify(fix.item))).item);
  const itemId = grade.newItemId();
  const itemToken = grade.sealItem({ item, itemId, origin, skill: fix.skill, level: 'standard', sessionId });
  return { item, itemId, itemToken };
}
const open = (t, sessionId = SESSION) => grade.openItem(t, { sessionId });
const sub = (response, extra = {}) => ({ submissionId: crypto.randomUUID(), response, hintsSeen: false, revealed: false, ...extra });
const g = (t, s) => grade.gradeOne(open(t).item, s, memory, SID);
const keyId = (item) => item.correctId;

beforeEach(() => memory._resetForTest());

describe('the item token is sealed', () => {
  test('round trip, and nothing readable in the token', () => {
    const { itemToken, itemId } = sealed(CHEM);
    const o = open(itemToken);
    assert.equal(o.ok, true);
    assert.equal(o.item.iid, itemId);
    assert.equal(o.item.org, 'practice');
    assert.deepEqual(o.item.k, { value: 6, unit: 'mol H₂O', tolerance: { abs: 0.01, rel: 0 } });
    const bytes = Buffer.from(itemToken.slice(3), 'base64url').toString('latin1');
    for (const secret of ['mol H', 'hydrogen is limiting', 'explanation', '"k"', 'runs out first']) assert.ok(!bytes.includes(secret), secret);
  });

  test('another session, tampering, another purpose and old tokens are refused', () => {
    const { itemToken } = sealed(CHEM);
    assert.deepEqual(open(itemToken, 'another_session_0123456789'), { ok: false, error: 'item_invalid' });
    const flipped = itemToken.slice(0, -4) + (itemToken.slice(-4) === 'AAAA' ? 'BBBB' : 'AAAA');
    assert.equal(open(flipped).error, 'item_invalid');
    const cardKey = token.seal('a', { sessionId: SESSION, purpose: 'card-key' });
    assert.equal(open(cardKey).error, 'item_invalid', 'a card key never opens as an item');
    const signed = token.sign({ typ: 'card', iid: 'x' }, { sessionId: SESSION });
    assert.equal(open(signed).error, 'item_invalid', 'a readable signed token is not an item');
    const old = grade.openItem(itemToken, { sessionId: SESSION, now: Date.now() + 31 * 24 * 3600 * 1000 });
    assert.equal(old.error, 'item_stale');
  });
});

describe('deterministic grading', () => {
  test('§5.6 chemistry numeric: correct forms, reasons for misses, unclear input', () => {
    for (const text of CHEM.expect.correct) {
      memory._resetForTest();
      const { itemToken } = sealed(CHEM);
      const r = g(itemToken, sub({ text }));
      assert.equal(r.status, 'graded', text);
      assert.equal(r.correct, true, text);
      assert.deepEqual(r.solution, { value: 6, unit: 'mol H₂O', text: '6 mol H₂O' });
      assert.match(r.explanation, /hydrogen is limiting/);
    }
    for (const [text, reason] of Object.entries(CHEM.expect.incorrect)) {
      const { itemToken } = sealed(CHEM);
      const r = g(itemToken, sub({ text }));
      assert.deepEqual([r.correct, r.reason], [false, reason], text);
    }
    for (const text of CHEM.expect.unclear) {
      const { itemToken } = sealed(CHEM);
      const r = g(itemToken, sub({ text }));
      assert.equal(r.status, 'unclear', text);
      assert.equal(r.eligible, false);
      assert.ok(!('solution' in r) && !('explanation' in r) && !('correct' in r), 'nothing about the key for an ungraded answer');
    }
  });

  test('§5.6 calculus single choice: by id; a choice id not on the item is not graded', () => {
    const { itemToken, item } = sealed(CALC);
    const wrong = item.choices.find((c) => c.id !== keyId(item)).id;
    const r = g(itemToken, sub({ choiceId: wrong }));
    assert.deepEqual([r.correct, r.reason], [false, 'wrong_choice']);
    assert.equal(r.solution.label, '−6x sin(3x²)');
    const { itemToken: t2, item: i2 } = sealed(CALC);
    assert.equal(g(t2, sub({ choiceId: keyId(i2) })).correct, true);
    const { itemToken: t3 } = sealed(CALC);
    // A 4-choice item has ids a–d; a text answer to it is the wrong kind.
    assert.equal(g(t3, sub({ text: '−6x sin(3x²)' })).reason, 'wrong_kind');
    const three = JSON.parse(JSON.stringify(CALC)); three.item.choices.pop();
    const { itemToken: t4 } = sealed(three);
    assert.equal(g(t4, sub({ choiceId: 'd' })).reason, 'bad_choice');
  });
});

describe('independent eligibility (spec §8), decided from the sealed origin', () => {
  test('first valid unassisted submission on a practice or test item is eligible', () => {
    for (const origin of ['practice', 'test']) {
      const { itemToken } = sealed(CHEM, { origin });
      const r = g(itemToken, sub({ text: '6' }));
      assert.deepEqual([r.origin, r.eligible, r.firstAttempt], [origin, true, true], origin);
    }
  });

  test('any other origin is never eligible (an arbitrary item can\'t qualify)', () => {
    for (const origin of ['guided', 'coach', 'example', '']) {
      const { itemToken } = sealed(CHEM, { origin });
      const r = g(itemToken, sub({ text: '6' }));
      assert.equal(r.correct, true);
      assert.equal(r.eligible, false, origin);
    }
  });

  test('hint or reveal first → assisted (not eligible)', () => {
    const a = sealed(CHEM);
    assert.equal(g(a.itemToken, sub({ text: '6' }, { hintsSeen: true })).eligible, false);
    const b = sealed(CHEM);
    assert.equal(g(b.itemToken, sub({ text: '6' }, { revealed: true })).eligible, false);
  });

  test('a first miss stays the result: the guided retry is assisted practice', () => {
    const { itemToken } = sealed(CHEM);
    const miss = g(itemToken, sub({ text: '4' }));
    assert.deepEqual([miss.correct, miss.eligible, miss.firstAttempt], [false, true, true]);
    const retry = g(itemToken, sub({ text: '6' }, { hintsSeen: true }));
    assert.deepEqual([retry.correct, retry.eligible, retry.firstAttempt], [true, false, false]);
    // Even a retry that claims no help is not first.
    const again = g(itemToken, sub({ text: '6' }));
    assert.deepEqual([again.eligible, again.firstAttempt], [false, false]);
  });

  test('an unclear answer does not use up the first attempt', () => {
    const { itemToken } = sealed(CHEM);
    assert.equal(g(itemToken, sub({ text: 'six' })).status, 'unclear');
    const r = g(itemToken, sub({ text: '6' }));
    assert.deepEqual([r.correct, r.eligible, r.firstAttempt], [true, true, true]);
  });

  test('feedback before a grade marks the item assisted', () => {
    const { itemToken, itemId } = sealed(CHEM);
    memory.markAssisted(SID, itemId);
    const r = g(itemToken, sub({ text: '6' }));
    assert.deepEqual([r.correct, r.eligible], [true, false]);
  });

  test('a repeated submission id returns the first result and never counts twice', () => {
    const { itemToken } = sealed(CHEM);
    const s = sub({ text: '6' });
    const first = g(itemToken, s);
    const second = g(itemToken, s);
    assert.equal(second.duplicate, true);
    assert.deepEqual({ ...second, duplicate: undefined }, { ...first, duplicate: undefined });
    assert.equal(second.eligible, true, 'the same result, not a second attempt');
  });

  test('two guided answers + one independent correct = 1/1 (coaching never creates an attempt)', () => {
    // The two "Merc asks" replies are chat turns: lib/practice/grade has no
    // way to receive them (no item token exists for a card). The fresh item's
    // first submission is the only attempt.
    const attempts = [];
    const { itemToken } = sealed(CHEM);
    attempts.push(g(itemToken, sub({ text: '6 mol H₂O' })));
    const eligible = attempts.filter((a) => a.status === 'graded' && a.eligible);
    assert.equal(eligible.length, 1);
    assert.equal(eligible.filter((a) => a.correct).length, 1);
  });

  test('forgetSession drops a session\'s memory (DELETE /api/session)', () => {
    const { itemToken, itemId } = sealed(CHEM);
    g(itemToken, sub({ text: '4' }));
    assert.ok(memory.graded(SID, itemId));
    memory.forgetSession(SID);
    assert.equal(memory.graded(SID, itemId), undefined);
  });
});

describe('review fixes: an answer grading cannot validate is unclear and counts for nothing', () => {
  test('a confusable formula, a formula without its unit and a hedge are not graded or eligible', () => {
    for (const text of ['6 mol H20', '6 H2O', '6 mol or 7 mol', '6 mol H2O or 5']) {
      memory._resetForTest();
      const { itemToken } = sealed(CHEM);
      const r = g(itemToken, sub({ text }));
      assert.equal(r.status, 'unclear', `${text} → ${JSON.stringify(r)}`);
      assert.equal(r.eligible, false, text);
      assert.equal(r.correct, undefined, text);
      assert.equal(r.solution, undefined, `${text}: nothing about the key goes back`);
      assert.ok(r.message.length > 0, text);
      // The next, clear answer is still the item's first graded attempt.
      const next = g(itemToken, sub({ text: '6 mol H2O' }));
      assert.equal(next.status, 'graded');
      assert.equal(next.correct, true);
      assert.equal(next.eligible, true);
      assert.equal(next.firstAttempt, true);
    }
  });

  test('the unit copy names only the unit the item already shows', () => {
    const { itemToken } = sealed(CHEM);
    assert.equal(g(itemToken, sub({ text: '6 mol H20' })).message, "Check what you're counting: type the answer in mol H₂O.");
    assert.equal(g(itemToken, sub({ text: '6 H2O' })).message, "Merc can't check that unit. Type the answer in mol H₂O.");
  });
});
