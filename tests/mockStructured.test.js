'use strict';

// Structured outputs on the mock (lib/anthropicMock): it checks a request the
// way the API does, answers in the request's schema, and plays scripted
// failures. lib/structured's own tests build on this.

const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

process.env.NODE_ENV = 'test';

const mock = require('../lib/anthropicMock');
const { callParams, RETRY_MARK, CARD_SCHEMA } = require('../lib/callConfig');
const { checkTurn } = require('../lib/coach/card');
const { SUBJECTS } = require('../lib/coach/subjects');
const { validateItem, nearCopy } = require('../lib/practice/item');

const client = mock.createMockClient({ delayMs: 1 });
const b64 = (v) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64');
const params = (type, text) => callParams(type, { system: 'You write one question.', messages: [{ role: 'user', content: text }] });
const reply = (type, text) => client.messages.create(params(type, text));
const textOf = (m) => m.content.filter((b) => b.type === 'text').map((b) => b.text).join('');
const json = async (type, text) => JSON.parse(textOf(await reply(type, text)));
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'spec-r2', `${name}.json`), 'utf8'));

const IDS = ['a', 'b', 'c', 'd'];
const choicesOf = (v) => IDS.filter((id) => v[`option_${id}`] !== null).map((id) => ({ id, label: v[`option_${id}`] }));
// A practice item in the shape today's validator reads.
const oldShape = (v) => (v.item_type === 'numeric'
  ? { responseType: 'numeric', question: v.question, answer: { value: v.numeric_value, unit: v.numeric_unit, tolerance: v.tolerance_abs === null ? {} : { abs: v.tolerance_abs } }, explanation: v.explanation, hint: v.hint }
  : { responseType: 'single_choice', question: v.question, choices: choicesOf(v), correctId: v.key, explanation: v.explanation, hint: v.hint });

beforeEach(() => mock.__resetForTest());

describe('what it refuses, like the API', () => {
  const refused = (p, re) => assert.rejects(client.messages.create(p), (err) => err.status === 400 && re.test(err.error.error.message));
  const withSchema = (schema, extra = {}) => ({ ...params('card', 'x'), output_config: { format: { type: 'json_schema', schema, ...extra } } });
  const object = (properties, o = {}) => ({ type: 'object', properties, required: Object.keys(properties), additionalProperties: false, ...o });
  const text = { type: 'string' };

  test('schema keywords structured outputs doesn\'t take, at any depth', async () => {
    await refused(withSchema(object({ n: { type: 'number', minimum: 0 } })), /'minimum' is not supported/);
    await refused(withSchema(object({ n: { oneOf: [text] } })), /'oneOf' is not supported/);
    await refused(withSchema(object({ a: { type: 'array', items: text, maxItems: 4 } })), /'maxItems' is not supported/);
    await refused(withSchema(object({ a: { type: 'array', items: text, minItems: 3 } })), /minItems/);
    await refused(withSchema(object({ a: text }, { additionalProperties: undefined })), /additionalProperties/);
    await refused(withSchema(object({ a: { type: 'array', items: { type: 'object', properties: {} } } })), /additionalProperties/);
    await client.messages.create(withSchema(object({ a: { type: 'array', items: { type: 'string', maxLength: 5 }, minItems: 1 } })));
  });

  test('more than 16 fields with a type list, or 24 optional ones', async () => {
    const many = (n, schema) => Object.fromEntries(Array.from({ length: n }, (_, i) => [`f${i}`, schema]));
    const orNull = { type: ['string', 'null'] };
    await client.messages.create(withSchema(object(many(16, orNull))));
    await refused(withSchema(object(many(17, orNull))), /union types/);
    await refused(withSchema(object(many(25, text), { required: [] })), /optional parameters/);
  });

  test('another format type, extra format fields, a prefilled assistant turn', async () => {
    await refused({ ...params('card', 'x'), output_config: { format: { type: 'json' } } }, /json_schema/);
    await refused(withSchema(CARD_SCHEMA, { name: 'card' }), /format\.name: Extra inputs/);
    const p = params('card', 'x');
    await refused({ ...p, messages: [...p.messages, { role: 'assistant', content: '{' }] }, /prefilling/);
  });

  test('on Haiku 5.5: sampling fields, thinking enabled, and disabled above high effort', async () => {
    const base = { model: 'claude-haiku-5-5', max_tokens: 50, messages: [{ role: 'user', content: 'hi' }] };
    for (const field of ['temperature', 'top_p', 'top_k']) await refused({ ...base, [field]: 1 }, new RegExp(field));
    await refused({ ...base, thinking: { type: 'enabled', budget_tokens: 1024 } }, /enabled/);
    await refused({ ...base, thinking: { type: 'between_tools' } }, /between_tools/);
    await refused({ ...base, thinking: { type: 'disabled' }, output_config: { effort: 'max' } }, /thinking is disabled/);
    await client.messages.create({ ...base, thinking: { type: 'disabled' }, output_config: { effort: 'high' } });
  });
});

describe('unscripted replies', () => {
  test('a card with every field, in the schema\'s order, that today\'s card rules accept', async () => {
    const card = await json('card', 'Invented question.');
    assert.deepEqual(Object.keys(card), Object.keys(CARD_SCHEMA.properties));
    assert.equal(checkTurn({ kind: 'single_choice', prompt: card.question, choices: choicesOf(card) }), null);
    assert.equal(card.fit, 'ask');
    assert.ok(SUBJECTS.includes(card.subject));
    for (const id of IDS) assert.equal(card[`misconception_${id}`] === null, id === card.key || card[`option_${id}`] === null, id);
    const second = await json('card_step2', `After a miss on: ${card.question}`);
    assert.notEqual(second.question, card.question);
  });

  test('practice items in a row are valid and none is a near copy of another', async () => {
    for (const topic of ['Topic: fractions', 'Topic: limiting reactants', 'Topic: biology, cells']) {
      mock.__resetForTest();
      const items = [];
      for (let i = 0; i < 20; i += 1) items.push(await json('practice_item', topic));
      items.forEach((it, i) => {
        const checked = validateItem(oldShape(it), { avoid: items.slice(0, i).map((x) => x.question) });
        assert.ok(checked.ok, `${topic} ${i}: ${checked.reason} ${it.question}`);
        for (const other of items.slice(0, i)) assert.ok(!nearCopy(it.question, other.question), it.question);
      });
      assert.equal(new Set(items.map((it) => it.item_type)).size, 2, 'both kinds');
    }
  });

  test('an item the request quotes is not served again', async () => {
    const first = await json('practice_item', 'Topic: fractions');
    mock.__resetForTest();
    assert.notEqual((await json('practice_item', `Topic: fractions. Avoid: ${first.question}`)).question, first.question);
  });

  test('an enum under a type list is a 400, as on the live API', async () => {
    const schema = { type: 'object', properties: { key: { type: ['string', 'null'], enum: ['a', null] } }, required: ['key'], additionalProperties: false };
    await assert.rejects(client.messages.create({ ...params('card', 'x'), output_config: { format: { type: 'json_schema', schema } } }), /does not match declared type/);
  });

  test('any other schema gets a value that fits it', async () => {
    const schema = { type: 'object', properties: { ok: { type: 'boolean' }, note: { type: ['string', 'null'] }, kind: { type: 'string', enum: ['x', 'y'] } }, required: ['ok', 'note', 'kind'], additionalProperties: false };
    const m = await client.messages.create({ ...params('card', 'x'), output_config: { format: { type: 'json_schema', schema } } });
    assert.deepEqual(JSON.parse(textOf(m)), { ok: false, note: '', kind: 'x' });
  });
});

describe('scripted replies', () => {
  const retry = `\n${RETRY_MARK} it broke a rule.`;

  test('a step per try: the first is the first call, the second the one with the retry note', async () => {
    const q = 'MOCK_CARD:bad,max_tokens';
    assert.equal((await json('card', q)).question, '');
    const second = await reply('card', q + retry);
    assert.equal(second.stop_reason, 'max_tokens');
    assert.throws(() => JSON.parse(textOf(second)));
    assert.equal((await json('card', `MOCK_CARD:bad${retry}`)).fit, 'ask', 'no second step: a good reply');
  });

  test('refusal, malformed, another stop reason, and only for its own kind of call', async () => {
    const no = await reply('practice_item', 'MOCK_ITEM:refusal');
    assert.deepEqual([no.stop_reason, no.content], ['refusal', []]);
    const cut = await reply('practice_item', 'MOCK_ITEM:malformed');
    assert.equal(cut.stop_reason, 'end_turn');
    assert.throws(() => JSON.parse(textOf(cut)));
    assert.equal((await reply('card', 'MOCK_CARD:stop=pause_turn')).stop_reason, 'pause_turn');
    assert.equal((await reply('card', 'MOCK_ITEM:refusal')).stop_reason, 'end_turn');
    const chat = await client.messages.create({ model: 'claude-sonnet-4-6', max_tokens: 50, system: 'Tutor.', messages: [{ role: 'user', content: 'MOCK_CARD:refusal hi' }] });
    assert.equal(chat.stop_reason, 'end_turn', 'the answer call is not a card call');
  });

  test('an upstream error, then the second step for the same request sent again', async () => {
    for (let i = 0; i < 2; i += 1) {
      await assert.rejects(reply('card', 'MOCK_CARD:overloaded'), (err) => err.status === 529);
      assert.equal((await reply('card', 'MOCK_CARD:overloaded')).stop_reason, 'end_turn');
    }
    await assert.rejects(reply('card', 'MOCK_CARD:error,error'), (err) => err.status === 500);
    const s = client.messages.stream(params('card', 'MOCK_CARD:error,refusal'));
    await assert.rejects(s.finalMessage(), (err) => err.status === 500);
  });

  test('delay holds the whole reply back, on create() and stream()', async () => {
    const t = Date.now();
    await reply('card', 'MOCK_CARD:delay=80');
    assert.ok(Date.now() - t >= 75);
    const t2 = Date.now();
    const s = client.messages.stream(params('card', 'MOCK_CARD:delay=80+bad'));
    await s.emitted('streamEvent');
    assert.ok(Date.now() - t2 >= 75);
    assert.equal(JSON.parse(await s.finalText()).question, '');
  });

  test('MOCK_CARD_B64 and MOCK_CARD_RETRY_B64 are played back exactly', async () => {
    const q = `MOCK_CARD_B64:${b64('first')} MOCK_CARD_RETRY_B64:${b64('second')}`;
    assert.equal(textOf(await reply('card', q)), 'first');
    assert.equal(textOf(await reply('card', q + retry)), 'second');
  });
});

describe('older fixtures', () => {
  const cardFor = async (f) => textOf(await reply('card', `Question: MOCK_SAY_B64:${b64(f.model)}`));

  test('a <merc_asks> block in a scripted answer is the card', async () => {
    for (const [name, subject] of [['chemistry-limiting', 'Chemistry'], ['calculus-sinx2', 'Math'], ['algebra-distribution', 'Math'], ['literature-frankenstein', null]]) {
      const f = fixture(name);
      const old = JSON.parse(/<merc_asks>([\s\S]*?)<\/merc_asks>/.exec(f.model)[1]);
      const card = JSON.parse(await cardFor(f));
      assert.equal(card.question, old.prompt, name);
      assert.deepEqual(choicesOf(card).slice(0, old.choices.length).map((c) => c.label), old.choices.map((c) => c.label), name);
      assert.ok(choicesOf(card).length >= 3, name);
      if (subject) assert.deepEqual([card.subject, card.skill], [subject, old.skill.skill], name);
    }
  });

  test('its key is kept, "none" is a skip, and a broken block stays broken', async () => {
    const block = { v: 1, kind: 'single_choice', prompt: 'Which one runs out first?', key: 'b', choices: ['H2', 'O2', 'Neither'].map((label, i) => ({ id: IDS[i], label })) };
    assert.equal(JSON.parse(await cardFor({ model: `Answer.\n\n<merc_asks>${JSON.stringify(block)}</merc_asks>` })).key, 'b');
    assert.equal(JSON.parse(await cardFor(fixture('none-clarification'))).fit, 'skip');
    assert.throws(() => JSON.parse(fixture('malformed-card').model.split('<merc_asks>')[1]));
    const broken = await cardFor(fixture('malformed-card'));
    assert.throws(() => JSON.parse(broken));
    assert.equal(JSON.parse(await cardFor(fixture('unknown-fields'))).question, undefined, 'played back in the old shape, which the schema refuses');
  });

  test('scripted practice items are served one per call, the repair ones on a second try', async () => {
    const item = (q, value) => ({ responseType: 'numeric', question: q, answer: { value, unit: 'mol', tolerance: { abs: 0.1 } }, explanation: `It is ${value} mol.`, hint: 'Think.' });
    const q = `MOCK_PRACTICE_B64:${b64({ items: [item('First question?', 1), item('Second question?', 2)] })} MOCK_PRACTICE_REPAIR_B64:${b64({ items: [item('Repair question?', 3)] })}`;
    const [one, two] = [await json('practice_item', q), await json('practice_item', q)];
    assert.deepEqual([one.question, one.numeric_value, one.numeric_unit, one.tolerance_abs, one.key], ['First question?', 1, 'mol', 0.1, null]);
    assert.equal(two.question, 'Second question?');
    assert.equal((await json('practice_item', `${q}\n${RETRY_MARK} x`)).question, 'Repair question?');
    assert.equal(textOf(await reply('practice_item', `MOCK_PRACTICE_B64:${b64('not json')}`)), 'not json');
  });
});
