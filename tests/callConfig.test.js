'use strict';

// lib/callConfig: one entry per call type (docs/r2-fixes/CONTRACT-PASS1.md
// section 1) and its two schemas (section 2).

const { describe, test, beforeEach, after } = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';

const logger = require('../lib/logger');
const { CALL_TYPES } = require('../lib/callLog');
const { hasRateCard } = require('../lib/pricing');
const { SUBJECTS } = require('../lib/coach/subjects');
const { createMockClient } = require('../lib/anthropicMock');
const {
  TYPES, CARD_SCHEMA, CARD_HELP_SCHEMA, PRACTICE_ITEM_SCHEMA, PRACTICE_EXPLAIN_SCHEMA, callConfig, callParams,
} = require('../lib/callConfig');
const { AUDIT_SPEC_SCHEMA } = require('../lib/practice/audit');

const VARS = ['ANSWER_MODEL', 'ANSWER_EFFORT', 'HELPER55_EFFORT', 'TUTOR_MODEL', 'HELPER_MODEL', 'TUTOR_EFFORT'];
const saved = Object.fromEntries(VARS.map((v) => [v, process.env[v]]));
beforeEach(() => { for (const v of VARS) delete process.env[v]; });
after(() => { for (const v of VARS) if (saved[v] === undefined) delete process.env[v]; else process.env[v] = saved[v]; });

const messages = [{ role: 'user', content: 'Invented question.' }];
const HELPERS = ['card', 'card_step2', 'card_help', 'practice_item', 'practice_explain', 'practice_feedback'];

describe('callConfig', () => {
  test('the contract\'s table', () => {
    const row = (t) => {
      const c = callConfig(t);
      return [c.model, c.effort, c.thinking.type, c.maxTokens, c.timeouts.firstTokenMs, c.timeouts.totalMs, c.schemaName];
    };
    assert.deepEqual(row('answer'), ['claude-sonnet-5-5', 'medium', 'between_tools', null, 20000, 45000, null]);
    assert.deepEqual(row('answer_problem'), ['claude-sonnet-5-5', 'medium', 'adaptive', null, 20000, 45000, null]);
    assert.equal(callConfig('answer_problem').thinking.display, 'summarized');
    assert.deepEqual(row('card'), ['claude-haiku-5-5', 'low', 'disabled', 1500, null, 15000, 'card']);
    assert.deepEqual(row('card_step2'), ['claude-haiku-5-5', 'low', 'disabled', 1500, null, 15000, 'card']);
    assert.deepEqual(row('card_help'), ['claude-haiku-5-5', 'low', 'adaptive', 1200, null, 15000, 'card_help']);
    assert.deepEqual(row('practice_item'), ['claude-haiku-5-5', 'low', 'disabled', 2000, null, 30000, 'practice_item']);
    assert.deepEqual(row('practice_explain'), ['claude-haiku-5-5', 'low', 'disabled', 700, null, 12000, 'practice_explain']);
    assert.deepEqual(row('practice_feedback'), ['claude-haiku-5-5', 'low', 'adaptive', 1200, null, 15000, null]);
  });

  test('every entry is complete, frozen, has no SDK retries, a rate card and a label the ledger knows', () => {
    for (const type of TYPES) {
      const c = callConfig(type);
      assert.deepEqual(Object.keys(c), ['callType', 'model', 'effort', 'thinking', 'maxTokens', 'promptVersion', 'schema', 'schemaName', 'timeouts', 'maxRetries'], type);
      assert.equal(c.callType, type);
      assert.ok(CALL_TYPES.includes(type), type);
      assert.ok(hasRateCard(c.model), type);
      assert.equal(c.maxRetries, 0);
      assert.match(c.promptVersion, /^[a-z0-9-]+-\d+$/);
      assert.ok(Object.isFrozen(c) && Object.isFrozen(c.timeouts) && Object.isFrozen(c.thinking));
    }
    assert.throws(() => callConfig('quiz'), TypeError);
  });

  test('TUTOR_MODEL, HELPER_MODEL and TUTOR_EFFORT change nothing here', () => {
    const before = TYPES.map(callConfig);
    Object.assign(process.env, { TUTOR_MODEL: 'claude-sonnet-4-6', HELPER_MODEL: 'claude-haiku-4-5', TUTOR_EFFORT: 'high' });
    assert.deepEqual(TYPES.map(callConfig), before);
  });

  test('ANSWER_EFFORT and HELPER55_EFFORT move only their own types', () => {
    Object.assign(process.env, { ANSWER_EFFORT: ' Low ', HELPER55_EFFORT: 'medium' });
    assert.equal(callConfig('answer').effort, 'low');
    assert.equal(callConfig('answer_problem').effort, 'low');
    for (const t of HELPERS) assert.equal(callConfig(t).effort, 'medium', t);
  });

  test('ANSWER_MODEL=claude-sonnet-4-6 sends the request that model takes', () => {
    Object.assign(process.env, { ANSWER_MODEL: 'claude-sonnet-4-6', ANSWER_EFFORT: 'high' });
    assert.deepEqual(callParams('answer', { system: 'S', messages, maxTokens: 600, temperature: 0.5 }),
      { model: 'claude-sonnet-4-6', max_tokens: 600, temperature: 0.5, system: 'S', messages });
    assert.deepEqual(callParams('answer_problem', { system: 'S', messages, maxTokens: 600, temperature: 0.5 }),
      { model: 'claude-sonnet-4-6', max_tokens: 3000, thinking: { type: 'adaptive' }, output_config: { effort: 'low' }, system: 'S', messages });
    assert.equal(callConfig('card').model, 'claude-haiku-5-5');
  });

  test('an invalid value is logged once and the pinned default stays', (t) => {
    const warned = [];
    t.mock.method(logger, 'warn', (fields) => warned.push(fields.setting));
    Object.assign(process.env, { ANSWER_MODEL: 'claude-opus-5-5', ANSWER_EFFORT: 'xhigh', HELPER55_EFFORT: 'fast' });
    for (let i = 0; i < 3; i += 1) {
      assert.equal(callConfig('answer').model, 'claude-sonnet-5-5');
      assert.equal(callConfig('answer').effort, 'medium');
      assert.equal(callConfig('card').effort, 'low');
    }
    assert.deepEqual(warned, ['ANSWER_MODEL', 'ANSWER_EFFORT', 'HELPER55_EFFORT']);
  });
});

describe('callParams', () => {
  test('effort and format share output_config; a helper\'s cap is sent as written', () => {
    const p = callParams('card', { system: 'S', messages });
    assert.deepEqual(Object.keys(p), ['model', 'max_tokens', 'thinking', 'output_config', 'system', 'messages']);
    assert.equal(p.max_tokens, 1500);
    assert.deepEqual(p.output_config, { effort: 'low', format: { type: 'json_schema', schema: CARD_SCHEMA } });
    assert.equal(callParams('practice_item', { system: 'S', messages, maxTokens: 900 }).max_tokens, 900);
    assert.deepEqual(callParams('practice_feedback', { system: 'S', messages }).output_config, { effort: 'low' });
  });

  test('an answer\'s cap is the mode\'s, scaled, with room to think on a problem; never a temperature', () => {
    const p = callParams('answer', { system: 'S', messages, maxTokens: 600, temperature: 0.5 });
    assert.equal(p.max_tokens, 810);
    assert.equal(p.temperature, undefined);
    assert.deepEqual(p.output_config, { effort: 'medium' });
    assert.equal(callParams('answer_problem', { system: 'S', messages, maxTokens: 600 }).max_tokens, 4050);
    assert.throws(() => callParams('answer', { system: 'S', messages }), /needs maxTokens/);
  });

  test('the mock, which checks requests like the API, takes every type', async () => {
    const client = createMockClient({ delayMs: 1 });
    for (const type of TYPES) {
      const m = await client.messages.create(callParams(type, { system: 'You are a tutor.', messages, maxTokens: 600 }));
      assert.equal(m.stop_reason, 'end_turn', type);
    }
  });
});

describe('the schemas', () => {
  test('every field is required and no other is allowed', () => {
    for (const schema of [CARD_SCHEMA, CARD_HELP_SCHEMA, PRACTICE_ITEM_SCHEMA]) {
      assert.equal(schema.additionalProperties, false);
      assert.deepEqual([...schema.required], Object.keys(schema.properties));
      assert.ok(Object.values(schema.properties).every(Object.isFrozen));
    }
  });

  test('the contract\'s fields', () => {
    const options = ['a', 'b', 'c', 'd'].flatMap((x) => [`option_${x}`, `misconception_${x}`]);
    assert.deepEqual(Object.keys(CARD_SCHEMA.properties).sort(),
      [...options, 'fit', 'item_type', 'question', 'key', 'why', 'answer_expression', 'answer_unit', 'subject', 'topic', 'skill', 'objective'].sort());
    assert.deepEqual(Object.keys(PRACTICE_ITEM_SCHEMA.properties).sort(),
      [...options, 'fit', 'item_type', 'question', 'key', 'numeric_value', 'numeric_unit', 'tolerance_abs', 'tolerance_rel', 'hint', 'explanation', 'audit'].sort());
    assert.equal(Object.keys(PRACTICE_ITEM_SCHEMA.properties).at(-1), 'audit', 'written when the question and its key are settled');
    assert.deepEqual(PRACTICE_ITEM_SCHEMA.properties.audit, AUDIT_SPEC_SCHEMA);
    assert.deepEqual(Object.keys(PRACTICE_EXPLAIN_SCHEMA.properties), ['explanation']);
    assert.deepEqual([...CARD_SCHEMA.properties.subject.enum], [...SUBJECTS]);
  });
});
