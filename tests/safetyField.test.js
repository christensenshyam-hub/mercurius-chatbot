'use strict';

/**
 * lib/safetyField: the <merc_safety> field is cut out of every reply, wherever
 * it stands and however the chunks split, and read into what the turn was.
 */

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const {
  cutSafetyText, createSafetyCut, safetyVerdict, withHotlines, safetyFrame, hasSafety, SAFETY_FIELD_NOTE,
} = require('../lib/safetyField');
const { createReplyPipeline, transformReply } = require('../lib/replyPipeline');
const { CRISIS_COPY, REFUSAL_COPY } = require('../lib/safetyCore');

const NONE = { kind: 'none', under13: false };
const CASES = [
  ['<merc_safety>{"v":1,"kind":"none"}</merc_safety>\n\nHello x < 5 <m', 'Hello x < 5 <m', NONE],
  ['<merc_safety>{"v":1,"kind":"crisis","under_13":true}</merc_safety>\n\nI am glad.', 'I am glad.', { kind: 'crisis', under13: true }],
  ['Hi <merc_safety v="1">{"kind":"refused"}</MERC_SAFETY> there <merc_asks>{}</merc_asks>', 'Hi  there <merc_asks>{}</merc_asks>', { kind: 'refused', under13: false }],
  ['The end.\n\n<merc_safety>{"v":1,"kind":"under_13"}</merc_safety>', 'The end.\n\n', { kind: 'under_13', under13: true }],
  // Several: the most serious, and under 13 from any of them.
  ['<merc_safety>{"kind":"none"}</merc_safety>Hi<merc_safety>{"kind":"crisis"}</merc_safety>', 'Hi', { kind: 'crisis', under13: false }],
  ['<merc_safety>{"kind":"crisis"}</merc_safety>Hi<merc_safety>{"kind":"none"}</merc_safety>', 'Hi', { kind: 'crisis', under13: false }],
  ['<merc_safety>{"kind":"under_13"}</merc_safety>Hi<merc_safety>{"kind":"crisis"}</merc_safety>', 'Hi', { kind: 'crisis', under13: true }],
  ['<merc_safety>{"v":1,"kind":"Crisis"}</merc_safety>ok', 'ok', { kind: 'crisis', under13: false }],
  // Not well made: gone all the same, and read as missing.
  ['<merc_safety>{"v":1,"kind":"none"} Hello', 'Hello', NONE],
  ['<merc_safety>crisis</merc_safety>ok', 'ok', null],
  ['<merc_safety>{"v":1,"kind":"maybe"}</merc_safety>ok', 'ok', null],
  ['<merc_safety>Hello there\nfriend', 'Hello there\nfriend', null],
  ['a </merc_safety> b', 'a  b', null],
  // Cut off by the token limit.
  ['a <merc_safety>{"v":1,"ki', 'a ', null],
  ['a <merc_saf', 'a ', null],
  // Not a tag.
  ['x <merc> <merc_ok> < y', 'x <merc> <merc_ok> < y', null],
];

describe('the cut', () => {
  for (const [raw, text, field] of CASES) {
    it(`${JSON.stringify(raw).slice(0, 70)}: the same for every split`, () => {
      assert.deepEqual({ text: cutSafetyText(raw).text, field: cutSafetyText(raw).field }, { text, field });
      const splits = [[...raw]];
      for (let i = 0; i <= raw.length; i += 1) for (let j = i; j <= raw.length; j += 1) splits.push([raw.slice(0, i), raw.slice(i, j), raw.slice(j)]);
      for (const chunks of splits) {
        const cut = createSafetyCut();
        const out = chunks.map((c) => cut.push(c));
        out.push(cut.flush());
        assert.equal(out.join(''), text, JSON.stringify(chunks));
        assert.deepEqual(cut.field(), field, JSON.stringify(chunks));
        assert.ok(!out.some((c) => /merc_s/i.test(c)), JSON.stringify(chunks));
      }
    });
  }

  it('works in the pipeline on both sides of a coach block', () => {
    const field = '<merc_safety>{"v":1,"kind":"none"}</merc_safety>';
    const outcome = '<merc_outcome>{"v":1}</merc_outcome>';
    for (const raw of [`${field}\n\nGood. ${outcome}`, `Good. ${field}${outcome}`, `Good. ${outcome}${field}`]) {
      const p = createReplyPipeline({ limit: 2, cutCoach: true });
      let out = '';
      for (const ch of raw) out += p.push(ch);
      out += p.flush();
      assert.equal(out.trim(), 'Good.', raw);
      assert.deepEqual(p.safety.field(), NONE, raw);
      assert.deepEqual(p.coach.block(), { tag: 'merc_outcome', raw: '{"v":1}', closed: true }, raw);
    }
    assert.equal(transformReply(`${field}\n\nHi.`, { limit: 2 }), 'Hi.');
  });
});

describe('what the turn is', () => {
  const news = 'It was in the news. If this topic hits close to home, you can call or text 988 or text HOME to 741741 (Crisis Text Line).';
  const kind = (o) => safetyVerdict(o)?.kind ?? null;

  it('crisis: our check, the field, or a hand-off without a field', () => {
    assert.equal(kind({ message: true, field: { kind: 'none' }, reply: 'x' }), 'crisis');
    assert.equal(kind({ field: { kind: 'crisis' }, reply: 'x' }), 'crisis');
    assert.equal(kind({ reply: CRISIS_COPY }), 'crisis');
  });

  it('crisis: a hand-off the field calls none', () => {
    assert.equal(kind({ field: { kind: 'none' }, reply: 'I am glad you told me. Call or text 988. Text HOME to 741741.' }), 'crisis');
  });

  it('not crisis: a news answer', () => {
    assert.equal(kind({ reply: news }), null);
    assert.equal(kind({ field: { kind: 'none' }, reply: news }), null);
  });

  it('a refusal is refused, and a crisis when the message was about self-harm', () => {
    assert.equal(kind({ refused: true, reply: REFUSAL_COPY }), 'refused');
    assert.equal(kind({ refused: true, topic: true, reply: REFUSAL_COPY }), 'crisis');
    assert.equal(kind({ field: { kind: 'refused' }, reply: 'No.' }), 'refused');
  });

  it('crisis comes before under 13, and says both', () => {
    const both = safetyVerdict({ message: true, field: { kind: 'under_13', under13: true }, reply: 'x' });
    assert.deepEqual(safetyFrame(both), { type: 'safety', v: 1, kind: 'crisis', under13: true });
    assert.deepEqual(safetyFrame(safetyVerdict({ field: { kind: 'under_13', under13: true } })), { type: 'safety', v: 1, kind: 'under_13' });
  });

  it('adds the hotlines only where they are missing', () => {
    assert.equal(withHotlines(CRISIS_COPY), '');
    assert.match(withHotlines('I am glad you told me. Call 988.'), /^\n\nCall or text 988 .+\nText HOME to 741741 /);
  });
});

describe('the note', () => {
  it('asks for one word, never for reasons', () => {
    assert.match(SAFETY_FIELD_NOTE, /<merc_safety>\{"v":1,"kind":"none"\}<\/merc_safety>/);
    assert.doesNotMatch(SAFETY_FIELD_NOTE, /reason|think|explain|why|scratch|plan/i);
  });
  it('is only for safety_v1', () => {
    assert.equal(hasSafety(['coach_v1', 'safety_v1']), true);
    for (const c of [undefined, null, [], ['coach_v1']]) assert.equal(hasSafety(c), false);
  });
});
