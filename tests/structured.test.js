'use strict';

// lib/structured (docs/r2-fixes/CONTRACT-PASS1.md section 2): a structured
// call resolves to a checked value or a failed rule, never a throw. Runs on
// the mock, and once on the real SDK against a scripted server on 127.0.0.1.
// All text is invented.

const { describe, test, beforeEach, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');

process.env.NODE_ENV = 'test';
process.env.ANTHROPIC_MOCK = '1';
process.env.MOCK_STREAM_DELAY_MS = '1';
delete process.env.MOCK_SCENARIO;

const claudeCall = require('../lib/claudeCall');
const anthropicMock = require('../lib/anthropicMock');
const quotas = require('../lib/quotas');
const spendCap = require('../lib/spendCap');
const alerts = require('../lib/alerts');
const { RETRY_MARK } = require('../lib/callConfig');
const { structuredCall } = require('../lib/structured');
const { waitFor } = require('./support/waitFor');

const b64 = (v) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64');
const CARD = {
  fit: 'ask', item_type: 'numeric', question: 'How many moles of water form from 2 mol O2?', answer_expression: '2 * 2', answer_unit: 'mol',
  option_a: '4 mol', option_b: '2 mol', option_c: '5 mol', option_d: null, key: 'a', why: 'Each mole of oxygen makes two moles of water.',
  misconception_a: null, misconception_b: 'Ignores the ratio', misconception_c: 'Uses the hydrogen', misconception_d: null,
  subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find the yield.',
};
// Stands in for a call type's own rules.
const validate = (card) => (card.question.trim() ? { ok: true, value: card } : { ok: false, rule: 'empty_question' });
const seen = [];
let rows;
const ask = (text, o = {}) => structuredCall({
  type: 'card', system: 'You write one question.', messages: [{ role: 'user', content: text }], validate,
  route: '/test', sessionId: 's-1', ip: '10.0.0.1', traceId: 't-1', followUp: true, ...o,
});
const settled = (n) => waitFor(() => rows, (r) => r.length === n);

// Records what each try sent, at the point where it is sent.
function init() {
  claudeCall.__resetForTest();
  const client = claudeCall.init({ apiKey: 'unused', db: { recordUsage: async (row) => { rows.push(row); } }, ipHashSalt: 'salt' });
  if (!client.mock) return;
  const { stream } = client.messages;
  client.messages.stream = (params, options) => { seen.push({ params, options }); return stream(params, options); };
}

beforeEach(() => {
  rows = [];
  seen.length = 0;
  process.env.ANTHROPIC_MOCK = '1';
  quotas.__resetForTest();
  spendCap.__resetForTest();
  alerts.__resetForTest();
  alerts.configure({ webhookUrl: '', fetch: async () => ({ ok: true }) });
  anthropicMock.__resetForTest();
  init();
});
after(() => { delete process.env.ANTHROPIC_BASE_URL; });

describe('a good reply', () => {
  test('is parsed, checked and returned, with one labelled ledger row', async () => {
    const r = await ask(`MOCK_CARD_B64:${b64(CARD)}`);
    assert.deepEqual(r, { status: 'ok', value: CARD, attempts: 1 });
    const [row] = await settled(1);
    assert.deepEqual([row.call_type, row.model, row.effort, row.thinking, row.max_tokens, row.stop_reason, row.validation, row.retry_count, row.status],
      ['card', 'claude-haiku-5-5', 'low', 'disabled', 1500, 'end_turn', 'ok', 0, 'ok']);
    assert.match(row.prompt_version, /^card-5\.[0-9a-f]{8}$/);
    assert.ok(row.ttft_ms >= 0 && row.cost_usd > 0);
    assert.equal(row.answered, false, 'a follow-up uses no turn');
    assert.equal(seen[0].options.maxRetries, 0);
  });

  test('enum values in another case are put back to the schema\'s spelling', async () => {
    const r = await ask(`MOCK_CARD_B64:${b64({ ...CARD, key: 'B', item_type: 'Numeric', fit: 'ASK', subject: 'ai literacy' })}`);
    assert.deepEqual([r.value.key, r.value.item_type, r.value.fit, r.value.subject], ['b', 'numeric', 'ask', 'AI literacy']);
    const item = await ask(`MOCK_ITEM:ok`, { type: 'practice_item' });
    assert.ok(item.value.key === null || /^[a-d]$/.test(item.value.key), 'a null in an enum stays null');
  });

  test('a first call that is not a follow-up uses the turn once, however many tries', async () => {
    await ask('MOCK_CARD:bad', { followUp: false });
    assert.deepEqual((await settled(2)).map((r) => r.answered), [true, false]);
    rows.length = 0;
    await ask('MOCK_CARD:refusal', { followUp: false });
    assert.deepEqual((await settled(2)).map((r) => r.answered), [false, true], 'a refused try gave nothing');
  });
});

describe('a reply that did not end normally is never parsed', () => {
  // The text is a whole valid card: only stop_reason says not to use it.
  const never = () => { throw new Error('validate must not run'); };
  for (const [step, rule] of [['stop=max_tokens', 'max_tokens'], ['max_tokens', 'max_tokens'], ['refusal', 'refusal'], ['stop=pause_turn', 'stop_pause_turn'], ['stop=model_context_window_exceeded', 'stop_model_context_window_exceeded']]) {
    test(`${step} twice → failed, rule ${rule}`, async () => {
      assert.deepEqual(await ask(`MOCK_CARD:${step},${step}`, { validate: never }), { status: 'failed', rule, attempts: 2 });
      assert.deepEqual((await settled(2)).map((r) => [r.validation, r.retry_count, r.status]), [[rule, 0, 'ok'], [rule, 1, 'ok']]);
    });
  }

  test('max_tokens then a refusal: two rows with their own rules, the last one returned', async () => {
    assert.deepEqual(await ask('MOCK_CARD:max_tokens,refusal', { validate: never }), { status: 'failed', rule: 'refusal', attempts: 2 });
    assert.deepEqual((await settled(2)).map((r) => [r.stop_reason, r.validation]), [['max_tokens', 'max_tokens'], ['refusal', 'refusal']]);
  });
});

describe('one silent retry', () => {
  test('names the failed rule in plain words, after the same messages', async () => {
    const r = await ask('MOCK_CARD:bad Invented question.');
    assert.deepEqual([r.status, r.attempts], ['ok', 2]);
    assert.deepEqual((await settled(2)).map((x) => x.validation), ['empty_question', 'ok']);
    const [first, second] = seen.map((s) => s.params.messages);
    assert.deepEqual(first, [{ role: 'user', content: 'MOCK_CARD:bad Invented question.' }]);
    assert.equal(second.length, 1);
    assert.equal(second[0].content[0].text, first[0].content);
    assert.ok(second[0].content[1].text.startsWith(RETRY_MARK));
    assert.match(second[0].content[1].text, /empty question/);
    assert.equal(seen[0].params.system, seen[1].params.system);
  });

  test('regenerate can word the note from the rule and the parsed reply; false means one try', async () => {
    const calls = [];
    await ask('MOCK_CARD:bad', { regenerate: (rule, value) => { calls.push([rule, value.question]); return 'the question was blank.'; } });
    assert.deepEqual(calls, [['empty_question', '']]);
    assert.match(seen[1].params.messages[0].content[1].text, /the question was blank\./);
    assert.deepEqual(await ask('MOCK_CARD:refusal', { regenerate: false }), { status: 'failed', rule: 'refusal', attempts: 1 });
  });

  test('a rule marked final is not a mistake to fix: no second try', async () => {
    const no = () => ({ ok: false, rule: 'cannot_generate', final: true });
    assert.deepEqual(await ask('MOCK_CARD:ok', { validate: no }), { status: 'failed', rule: 'cannot_generate', attempts: 1 });
    assert.equal(seen.length, 1);
  });

  test('blocked is asked before the second try, and its code is the rule', async () => {
    assert.deepEqual(await ask('MOCK_CARD:bad', { blocked: () => 'spend_cap' }), { status: 'failed', rule: 'spend_cap', attempts: 1 });
    assert.equal(seen.length, 1);
    assert.equal((await ask('MOCK_CARD:bad', { blocked: () => null })).status, 'ok');
  });

  test('onAnswered is called once, by the try that used the turn, before the reply is judged', async () => {
    const said = [];
    const judge = (card) => { said.push('judged'); return validate(card); };
    await ask('MOCK_CARD:bad', { followUp: false, onAnswered: () => said.push('answered'), validate: judge });
    assert.equal(said.filter((s) => s === 'answered').length, 1);
    said.length = 0;
    await ask('MOCK_CARD:ok', { onAnswered: () => said.push('answered') });
    assert.deepEqual(said, [], 'a follow-up uses no turn');
  });

  test('two bad replies: failed with the rule; broken JSON and a wrong shape have their own', async () => {
    assert.deepEqual(await ask('MOCK_CARD:bad,bad'), { status: 'failed', rule: 'empty_question', attempts: 2 });
    assert.equal((await ask('MOCK_CARD:malformed,malformed')).rule, 'malformed');
    const { hint, ...rest } = { ...CARD, hint: 'x' };
    for (const wrong of [{ ...rest, hint }, { ...CARD, key: 'e' }, { ...CARD, option_a: null }, { ...CARD, topic: 7 }, [CARD], 'null', { fit: 'ask' }]) {
      const tag = b64(wrong);
      assert.equal((await ask(`MOCK_CARD_B64:${tag} MOCK_CARD_RETRY_B64:${tag}`)).rule, 'shape', JSON.stringify(wrong).slice(0, 60));
    }
  });

  test('an upstream error is tried once more with the same request', async () => {
    const r = await ask('MOCK_CARD:overloaded');
    assert.deepEqual([r.status, r.attempts], ['ok', 2]);
    assert.deepEqual(seen[1].params, seen[0].params);
    assert.deepEqual((await settled(2)).map((x) => [x.status, x.error_kind, x.validation]), [['error', 'overloaded', null], ['ok', null, 'ok']]);
    assert.deepEqual(await ask('MOCK_CARD:error,error again'), { status: 'failed', rule: 'http_500', attempts: 2 });
  });

  test('an error that would only come back is not retried', async () => {
    process.env.MOCK_SCENARIO = 'credit';
    init();
    delete process.env.MOCK_SCENARIO;
    assert.deepEqual(await ask('anything'), { status: 'failed', rule: 'credit', attempts: 1 });
  });
});

describe('time and leaving', () => {
  test('one deadline over both tries: the second is cut off by it', async () => {
    const started = Date.now();
    const r = await ask('MOCK_CARD:bad,delay=60000', { deadlineAt: started + 2800 });
    assert.deepEqual(r, { status: 'failed', rule: 'timeout', attempts: 2 });
    assert.ok(Date.now() - started < 4000, `${Date.now() - started} ms`);
    const [, second] = await settled(2);
    assert.deepEqual([second.status, second.error_kind, second.validation], ['aborted', 'timeout', null]);
    assert.equal(quotas.inflight().global, 0);
  });

  test('too little time left for a second try: the first rule is returned at once', async () => {
    const r = await ask('MOCK_CARD:max_tokens', { deadlineAt: Date.now() + 1500 });
    assert.deepEqual(r, { status: 'failed', rule: 'max_tokens', attempts: 1 });
  });

  test('a deadline already past, or a student already gone, sends nothing', async () => {
    assert.deepEqual(await ask('x', { deadlineAt: Date.now() - 1 }), { status: 'failed', rule: 'timeout', attempts: 0 });
    assert.deepEqual(await ask('x', { signal: AbortSignal.abort() }), { status: 'failed', rule: 'aborted', attempts: 0 });
    assert.equal(seen.length, 0);
  });

  test('the student leaving stops the call and nothing is retried', async () => {
    const left = new AbortController();
    setTimeout(() => left.abort(), 30);
    assert.deepEqual(await ask('MOCK_CARD:delay=60000', { signal: left.signal }), { status: 'failed', rule: 'aborted', attempts: 1 });
    const [row] = await settled(1);
    assert.deepEqual([row.status, row.error_kind], ['aborted', 'client_abort']);
    assert.equal(quotas.inflight().global, 0);
  });

  test('the student leaving between the tries stops there', async () => {
    const left = new AbortController();
    const r = ask('MOCK_CARD:error', { signal: left.signal });
    await settled(1);
    left.abort();
    assert.deepEqual(await r, { status: 'failed', rule: 'aborted', attempts: 1 });
    assert.equal(seen.length, 1);
  });
});

describe('what it does and doesn\'t throw', () => {
  test('a quota refusal is a failure, not a throw, and is not retried', async () => {
    quotas.configure({ MAX_INFLIGHT: 0 });
    assert.deepEqual(await ask('x'), { status: 'failed', rule: 'quota', attempts: 1 });
    assert.equal(seen.length, 0);
  });

  test('a bug is thrown, and its row is still written', async () => {
    await assert.rejects(ask('x', { validate: () => { throw new RangeError('bug'); } }), RangeError);
    assert.equal((await settled(1))[0].validation, 'other');
    await assert.rejects(ask('x', { validate: () => null }), /validate must return/);
    await assert.rejects(ask('x', { validate: undefined }), TypeError);
    await assert.rejects(ask('x', { type: 'answer' }), /has no schema/);
    await assert.rejects(ask('x', { messages: [] }), TypeError);
    assert.equal(quotas.inflight().global, 0);
  });
});

describe('on the real SDK', () => {
  test('the format is sent; max_tokens and a refusal are failures, an end_turn is parsed', async () => {
    const bodies = [];
    const replies = [
      { text: JSON.stringify(CARD).slice(0, 80), stop: 'max_tokens' },
      { text: '', stop: 'refusal' },
      { text: JSON.stringify(CARD), stop: 'end_turn' },
    ];
    const server = http.createServer((req, res) => {
      let body = '';
      req.on('data', (d) => { body += d; });
      req.on('end', () => {
        const { text, stop } = replies[bodies.push(JSON.parse(body)) - 1];
        res.writeHead(200, { 'content-type': 'text/event-stream', 'request-id': `req_${bodies.length}` });
        const send = (ev) => res.write(`event: ${ev.type}\ndata: ${JSON.stringify(ev)}\n\n`);
        send({ type: 'message_start', message: { id: 'm', type: 'message', role: 'assistant', model: 'claude-haiku-5-5', content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 9, output_tokens: 1 } } });
        if (text) {
          send({ type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } });
          send({ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text } });
          send({ type: 'content_block_stop', index: 0 });
        }
        send({ type: 'message_delta', delta: { stop_reason: stop, stop_sequence: null }, usage: { output_tokens: 20, output_tokens_details: { thinking_tokens: 3 } } });
        send({ type: 'message_stop' });
        res.end();
      });
    });
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    try {
      delete process.env.ANTHROPIC_MOCK;
      process.env.ANTHROPIC_BASE_URL = `http://127.0.0.1:${server.address().port}`;
      init();
      assert.deepEqual(await ask('Invented.'), { status: 'failed', rule: 'refusal', attempts: 2 });
      assert.deepEqual(await ask('Invented.'), { status: 'ok', value: CARD, attempts: 1 });
      assert.equal(bodies[0].output_config.format.type, 'json_schema');
      assert.equal(bodies[0].output_config.effort, 'low');
      assert.equal(bodies[0].stream, true);
      const written = await settled(3);
      assert.deepEqual(written.map((r) => [r.validation, r.request_id, r.thinking_tokens, r.sdk_retries]),
        [['max_tokens', 'req_1', 3, 0], ['refusal', 'req_2', 3, 0], ['ok', 'req_3', 3, 0]]);
    } finally {
      server.closeAllConnections();
      await new Promise((r) => server.close(r));
    }
  });
});
