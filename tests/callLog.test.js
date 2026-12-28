'use strict';

/**
 * The call log (docs/r2-fixes/CALL_LOG.md): what lib/claudeCall records about
 * every model call beyond its tokens and cost.
 *
 * Runs the REAL SDK against a scripted server on 127.0.0.1 (no key, no
 * network), because three of the fields depend on what the SDK keeps and
 * drops: request_id, thinking_tokens and its hidden retries. The ledger is
 * the real db.js on a temp SQLite file. All text is invented.
 */

const { describe, test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const dbPath = path.join(os.tmpdir(), `merc-calllog-${crypto.randomBytes(4).toString('hex')}.db`);
process.env.NODE_ENV = 'test';
process.env.SQLITE_PATH = dbPath; // before db.js is required
delete process.env.DATABASE_URL;
delete process.env.ANTHROPIC_MOCK;
delete process.env.ANTHROPIC_AUTH_TOKEN;

const db = require('../db');
const logger = require('../lib/logger');
const claudeCall = require('../lib/claudeCall');
const callLog = require('../lib/callLog');
const quotas = require('../lib/quotas');
const spendCap = require('../lib/spendCap');
const alerts = require('../lib/alerts');
const frames = require('../lib/coach/frames');

const SECRET_TEXT = 'invented student words';
const PARAMS = Object.freeze({
  model: 'claude-sonnet-5-5',
  max_tokens: 777,
  thinking: { type: 'between_tools' },
  output_config: { effort: 'low' },
  system: [
    { type: 'text', text: 'The static prompt.', cache_control: { type: 'ephemeral' } },
    { type: 'text', text: 'Per-turn context.' },
  ],
  messages: [{ role: 'user', content: SECRET_TEXT }],
});

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const sid = () => `test_${crypto.randomBytes(8).toString('hex')}`;

// ─── The scripted upstream ───
let upstream;
let requests = [];
let sentHeaders = [];
let respond = null; // (req body, res, n) for the current test
const sse = (res, ev) => res.write(`event: ${ev.type}\ndata: ${JSON.stringify(ev)}\n\n`);
const START = { type: 'message_start', message: { id: 'msg_1', type: 'message', role: 'assistant', model: PARAMS.model, content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 50, output_tokens: 1 } } };
const streamHead = (res, id = 'req_stream') => res.writeHead(200, { 'content-type': 'text/event-stream', 'request-id': id });
const text = (t) => ({ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: t } });
async function goodStream(res, { stop = 'end_turn', beforeText = 0 } = {}) {
  streamHead(res);
  sse(res, START);
  sse(res, { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } });
  if (beforeText) await sleep(beforeText);
  sse(res, text('An answer.'));
  sse(res, { type: 'content_block_stop', index: 0 });
  sse(res, { type: 'message_delta', delta: { stop_reason: stop, stop_sequence: null }, usage: { output_tokens: 40, output_tokens_details: { thinking_tokens: 25 } } });
  sse(res, { type: 'message_stop' });
  res.end();
}
function goodMessage(res, { stop = 'end_turn', usage = { input_tokens: 50, output_tokens: 40, output_tokens_details: { thinking_tokens: 25 } } } = {}) {
  res.writeHead(200, { 'content-type': 'application/json', 'request-id': 'req_create' });
  res.end(JSON.stringify({ id: 'msg_2', type: 'message', role: 'assistant', model: PARAMS.model, content: [{ type: 'text', text: 'An answer.' }], stop_reason: stop, stop_sequence: null, usage }));
}

before(async () => {
  await db.initSchema();
  upstream = http.createServer((req, res) => {
    let raw = '';
    req.on('data', (c) => { raw += c; });
    req.on('end', () => { requests.push(JSON.parse(raw)); sentHeaders.push(req.headers); respond(res, requests.length); });
  });
  await new Promise((r) => upstream.listen(0, '127.0.0.1', r));
  process.env.ANTHROPIC_BASE_URL = `http://127.0.0.1:${upstream.address().port}`;
});
after(async () => {
  upstream.closeAllConnections();
  await new Promise((r) => upstream.close(r));
  for (const s of ['', '-wal', '-shm']) fs.rmSync(dbPath + s, { force: true });
});
beforeEach(() => {
  requests = [];
  sentHeaders = [];
  claudeCall.__resetForTest();
  quotas.__resetForTest();
  spendCap.__resetForTest();
  alerts.__resetForTest();
  alerts.configure({ webhookUrl: '', fetch: async () => ({ ok: true }) });
  claudeCall.init({ apiKey: 'test-only', db, ipHashSalt: 'test-salt' });
});

const written = async () => { for (let i = 0; i < 200 && claudeCall.pendingLedgerWrites() > 0; i++) await sleep(5); };
const rowsOf = (s) => db.queryRaw('SELECT * FROM usage WHERE session_id = ? ORDER BY id', [s]);
const ended = (stream) => new Promise((r) => stream.on('end', r));
const call = (sessionId, extra = {}) => ({ route: '/api/chat', kind: 'chat', sessionId, ip: '10.1.0.1', traceId: 't', params: PARAMS, ...extra });
const isMs = (v) => Number.isInteger(v) && v >= 0;

describe('a streamed call', () => {
  test('records every field, read back from SQLite', async () => {
    const s = sid();
    respond = (res) => goodStream(res, { beforeText: 60 });
    const stream = claudeCall.streamMessage(call(s, { callType: 'answer', attempt: 2, validates: true }));
    await ended(stream);
    assert.equal(stream.reportValidation('ok'), true);
    await written();
    const [row] = await rowsOf(s);
    const { ttft_ms: ttft, first_event_ms: firstEvent, duration_ms: total } = row;
    assert.ok(isMs(firstEvent) && isMs(ttft) && firstEvent <= ttft && ttft <= total, `${firstEvent} <= ${ttft} <= ${total}`);
    assert.ok(ttft >= 50, 'the first text, not the first event');
    const pick = (keys) => Object.fromEntries(keys.map((k) => [k, row[k]]));
    const expected = {
      call_type: 'answer', effort: 'low', thinking: 'between_tools', max_tokens: 777, request_id: 'req_stream',
      thinking_tokens: 25, output_tokens: 40, stop_reason: 'end_turn', validation: 'ok', retry_count: 2,
      device_hash: claudeCall.hashDevice(s), first_token_ms: null, status: 'ok',
    };
    assert.deepEqual(pick(Object.keys(expected)), expected);
    assert.equal(row.prompt_version, crypto.createHash('sha256').update('The static prompt.').digest('hex').slice(0, 8));
    assert.ok(!JSON.stringify(row).includes(SECRET_TEXT));
  });

  test('labels never reach the API: the body is the params plus stream', async () => {
    respond = (res) => goodStream(res);
    const stream = claudeCall.streamMessage(call(sid(), { callType: 'answer', attempt: 1, validates: true, maxRetries: 0 }));
    await ended(stream);
    stream.reportValidation('ok');
    assert.deepEqual(requests, [{ ...PARAMS, stream: true }]);
  });

  test("first_token_ms stays the route's own number", async () => {
    const s = sid();
    respond = (res) => goodStream(res);
    const stream = claudeCall.streamMessage(call(s, { timing: { firstTokenMs: 4321, heldBack: false } }));
    await ended(stream);
    stream.releaseLedger();
    await written();
    const [row] = await rowsOf(s);
    assert.equal(row.first_token_ms, 4321);
    assert.ok(isMs(row.ttft_ms) && row.ttft_ms < 4321);
  });

  test('a Stop mid-reply is written with what it knew', async () => {
    const s = sid();
    respond = (res) => { streamHead(res, 'req_stop'); sse(res, START); sse(res, { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } }); sse(res, text('Some.')); };
    const stream = claudeCall.streamMessage(call(s, { callType: 'answer' }));
    stream.on('text', () => stream.abort());
    await ended(stream);
    await written();
    const [row] = await rowsOf(s);
    assert.deepEqual([row.status, row.error_kind, row.call_type, row.request_id, row.stop_reason, row.thinking_tokens, row.validation], ['aborted', 'client_abort', 'answer', 'req_stop', null, null, null]);
    assert.ok(isMs(row.ttft_ms));
  });

  test('an upstream error is written at once, with the request id and settings', async () => {
    const s = sid();
    respond = (res) => { res.writeHead(400, { 'content-type': 'application/json', 'request-id': 'req_bad' }); res.end('{"type":"error","error":{"type":"invalid_request_error","message":"no"}}'); };
    const stream = claudeCall.streamMessage(call(s, { callType: 'practice_items', validates: true }));
    stream.on('error', () => {});
    await ended(stream);
    await written();
    const [row] = await rowsOf(s);
    assert.deepEqual([row.status, row.error_kind, row.request_id, row.effort, row.max_tokens, row.ttft_ms, row.first_event_ms], ['error', 'http_400', 'req_bad', 'low', 777, null, null]);
  });

  test('a stream stopped by its deadline waits for the check of its partial text', async () => {
    const s = sid();
    respond = (res) => { streamHead(res); sse(res, START); sse(res, { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } }); sse(res, text('Part.')); };
    const deadline = new AbortController();
    const stream = claudeCall.streamMessage(call(s, { callType: 'practice_items', validates: true, signal: deadline.signal }));
    stream.on('text', () => deadline.abort());
    await ended(stream);
    assert.equal(claudeCall.pendingLedgerWrites(), 1);
    stream.reportValidation('cut_off');
    await written();
    const [row] = await rowsOf(s);
    assert.deepEqual([row.status, row.error_kind, row.validation], ['aborted', 'timeout', 'cut_off']);
  });
});

describe('a non-streamed call', () => {
  test('records the same fields; no first-token time', async () => {
    const s = sid();
    respond = (res) => goodMessage(res, { stop: 'max_tokens' });
    const message = await claudeCall.createMessage(call(s, { callType: 'grader', validates: true }));
    assert.equal(claudeCall.pendingLedgerWrites(), 1, 'the row waits for the check, and the drain for the row');
    assert.equal((await rowsOf(s)).length, 0);
    assert.equal(message.reportValidation('malformed'), true);
    assert.equal(message.reportValidation('ok'), false, 'the first report counts');
    await written();
    const rows = await rowsOf(s);
    assert.equal(rows.length, 1);
    const [row] = rows;
    assert.deepEqual([row.call_type, row.request_id, row.stop_reason, row.thinking_tokens, row.validation, row.ttft_ms, row.first_event_ms, row.retry_count], ['grader', 'req_create', 'max_tokens', 25, 'malformed', null, null, 0]);
    assert.ok(!Object.keys(message).includes('reportValidation'), 'not enumerable');
  });

  test('without `validates` the row is written at once; a late report changes nothing', async () => {
    const s = sid();
    respond = (res) => goodMessage(res, { usage: { input_tokens: 5, output_tokens: 4 } });
    const message = await claudeCall.createMessage(call(s));
    await written();
    assert.equal(message.reportValidation('ok'), false);
    const [row] = await rowsOf(s);
    assert.deepEqual([row.validation, row.thinking_tokens, row.call_type], [null, null, 'other']);
  });

  test('a route that never reports still gets its row, with no validation', async (t) => {
    const s = sid();
    respond = (res) => goodMessage(res);
    t.mock.timers.enable({ apis: ['setTimeout'] });
    const pending = claudeCall.createMessage(call(s, { callType: 'quiz', validates: true }));
    await pending;
    t.mock.timers.tick(9_999);
    assert.equal(claudeCall.pendingLedgerWrites(), 1);
    t.mock.timers.tick(1);
    t.mock.timers.reset();
    await written();
    const [row] = await rowsOf(s);
    assert.deepEqual([row.call_type, row.validation, claudeCall.pendingLedgerWrites()], ['quiz', null, 0]);
  });

  test('maxRetries reaches the SDK; without it the SDK keeps its default', async () => {
    const overloaded = (res) => { res.writeHead(529, { 'content-type': 'application/json', 'retry-after-ms': '1', 'request-id': 'req_busy' }); res.end('{"type":"error","error":{"type":"overloaded_error","message":"busy"}}'); };
    respond = overloaded;
    const s = sid();
    await assert.rejects(claudeCall.createMessage(call(s, { maxRetries: 0, validates: true })));
    assert.equal(requests.length, 1);
    await written();
    const [row] = await rowsOf(s);
    assert.deepEqual([row.status, row.error_kind, row.request_id], ['error', 'overloaded', 'req_busy'], 'a call that threw has nothing to wait for');
    requests = [];
    respond = (res, n) => (n === 1 ? overloaded(res) : goodMessage(res));
    await claudeCall.createMessage(call(sid()));
    assert.equal(requests.length, 2);
  });
});

describe("the SDK's own retries", () => {
  // 529 (req_1), 529 (req_2), then an answer.
  const twiceBusy = (answer) => (res, n) => {
    if (n > 2) return answer(res);
    res.writeHead(529, { 'content-type': 'application/json', 'retry-after-ms': '30', 'request-id': `req_${n}` });
    return res.end('{"type":"error","error":{"type":"overloaded_error","message":"busy"}}');
  };
  const retryLines = (t) => {
    const lines = [];
    t.mock.method(logger, 'warn', (fields, msg) => { if (msg === 'model call retry') lines.push(fields); });
    return lines;
  };
  const line = (n) => ({ trace_id: 't', route: '/api/chat', call_type: 'answer', sdk_retry: n, http_status: 529, request_id: `req_${n}` });

  test('streamed: 529, 529, 200 is one row with sdk_retries 2, and a line for each failed try', async (t) => {
    const lines = retryLines(t);
    const s = sid();
    respond = twiceBusy((res) => goodStream(res));
    await ended(claudeCall.streamMessage(call(s, { callType: 'answer' })));
    await written();
    const rows = await rowsOf(s);
    assert.equal(requests.length, 3);
    assert.deepEqual(rows.map((r) => [r.status, r.retry_count, r.sdk_retries, r.request_id]), [['ok', 0, 2, 'req_stream']]);
    assert.ok(rows[0].ttft_ms >= 50, 'the two waits are in the time');
    assert.deepEqual(lines, [line(1), line(2)]);
  });

  test('not streamed: the same, and our own retry count stays apart', async (t) => {
    const lines = retryLines(t);
    const s = sid();
    respond = twiceBusy((res) => goodMessage(res));
    await claudeCall.createMessage(call(s, { callType: 'answer', attempt: 1 }));
    await written();
    const [row] = await rowsOf(s);
    assert.deepEqual([row.status, row.retry_count, row.sdk_retries, row.request_id], ['ok', 1, 2, 'req_create']);
    assert.deepEqual(lines, [line(1), line(2)]);
  });

  test('0 on a clean call; counted when every try failed, or the connection dropped; null when nothing was sent', async (t) => {
    const lines = retryLines(t);
    const s = sid();
    respond = (res) => goodMessage(res);
    await claudeCall.createMessage(call(s));
    respond = twiceBusy(() => assert.fail('no third try'));
    requests = [];
    await assert.rejects(claudeCall.createMessage(call(s, { maxRetries: 1 })));
    assert.equal(lines.length, 1, 'the last failed try is on the row');
    requests = [];
    respond = (res, n) => (n === 1 ? res.socket.destroy() : goodMessage(res));
    await claudeCall.createMessage(call(s));
    await assert.rejects(claudeCall.createMessage(call(s, { signal: AbortSignal.abort() })));
    await written();
    assert.deepEqual((await rowsOf(s)).map((r) => [r.status, r.sdk_retries]), [['ok', 0], ['error', 1], ['ok', 1], ['aborted', null]]);
    assert.equal(lines.length, 2);
    assert.ok(lines[1].error_kind && !('request_id' in lines[1]), 'no answer, so no id');
  });

  test('calls at the same time keep their own counts', async () => {
    const [a, b] = [sid(), sid()];
    respond = (res, n) => (n <= 2 ? twiceBusy()(res, n) : goodMessage(res));
    const busy = claudeCall.createMessage(call(a));
    for (let i = 0; i < 200 && requests.length < 2; i++) await sleep(5);
    respond = (res) => goodMessage(res);
    await Promise.all([busy, claudeCall.createMessage(call(b))]);
    await written();
    assert.deepEqual([(await rowsOf(a))[0].sdk_retries, (await rowsOf(b))[0].sdk_retries], [2, 0]);
  });

  test('counting changes nothing the SDK sends', async () => {
    respond = (res) => goodMessage(res);
    const Anthropic = require('@anthropic-ai/sdk');
    await new Anthropic({ apiKey: 'test-only', timeout: 30000 }).messages.create(PARAMS);
    await claudeCall.createMessage(call(sid()));
    assert.deepEqual(requests[1], requests[0]);
    assert.deepEqual(sentHeaders[1], sentHeaders[0]);
  });
});

describe('the ledger row', () => {
  test('recordUsage writes every column it is given and reads back the same', async () => {
    const s = sid();
    // One distinct value per column, so a swapped or missing placeholder shows.
    const full = {
      ts: 1_700_000_000_001, session_id: s, ip_hash: 'iphash', route: '/r', kind: 'k', model: 'm',
      input_tokens: 11, output_tokens: 12, cache_read_tokens: 13, cache_write_tokens: 14, cost_usd: 0.15, status: 'ok', error_kind: 'ek',
      duration_ms: 16, trace_id: 'trace', answered: 1, bytes: 17, first_token_ms: 18, held_back: 0,
      call_type: 'answer', prompt_version: 'abcdef01', effort: 'high', thinking: 'adaptive', max_tokens: 19, request_id: 'req_x', ttft_ms: 20,
      first_event_ms: 21, thinking_tokens: 22, stop_reason: 'end_turn', validation: 'ok', retry_count: 23, sdk_retries: 24, device_hash: 'devhash',
    };
    const columns = (await db.queryRaw('PRAGMA table_info(usage)')).map((c) => c.name).filter((c) => c !== 'id');
    assert.deepEqual(Object.keys(full).sort(), columns.sort(), 'a new column needs a value here');
    assert.equal(await db.recordUsage(full), true);
    const [row] = await rowsOf(s);
    const { id, ...rest } = row;
    assert.ok(id > 0);
    assert.deepEqual(rest, full);
    // camelCase names too; junk numbers are stored as nothing.
    await db.recordUsage({ sessionId: s, route: '/r', kind: 'k', status: 'ok', callType: 'quiz', ttftMs: -4, firstEventMs: 'x', deviceHash: 'd2', retryCount: 1 });
    const second = (await rowsOf(s))[1];
    assert.deepEqual([second.call_type, second.ttft_ms, second.first_event_ms, second.device_hash, second.retry_count], ['quiz', null, null, 'd2', 1]);
  });

  test('an erasure takes the device hash with the session id', async () => {
    const s = sid();
    const device = claudeCall.hashDevice(s);
    const byDevice = async () => (await db.queryRaw('SELECT COUNT(*) AS n FROM usage WHERE device_hash = ?', [device]))[0].n;
    await db.getOrCreateSession(s);
    respond = (res) => goodMessage(res);
    await claudeCall.createMessage(call(s));
    // This one is still waiting for its route when the student erases.
    const late = await claudeCall.createMessage(call(s, { validates: true, traceId: 'late-row' }));
    for (let i = 0; i < 100 && (await byDevice()) < 1; i++) await sleep(5);
    assert.equal(await byDevice(), 1);
    await db.deleteSession(s);
    assert.equal(await byDevice(), 0);
    late.reportValidation('ok');
    await written();
    const [row] = await db.queryRaw("SELECT session_id, device_hash, cost_usd FROM usage WHERE trace_id = 'late-row'");
    assert.deepEqual([row.session_id, row.device_hash], [null, null]);
    assert.ok(row.cost_usd > 0, 'still billed');
  });

  test('no session id, no device hash', async () => {
    await db.recordUsage({ route: '/r', kind: 'k', status: 'ok', trace_id: 'nosess', device_hash: 'orphan' });
    const [row] = await db.queryRaw("SELECT device_hash FROM usage WHERE trace_id = 'nosess'");
    assert.equal(row.device_hash, null);
  });
});

test('one log line per call, with the fields and no text, session id or hash of one', async (t) => {
  const lines = [];
  t.mock.method(logger, 'info', (fields, msg) => { if (msg === 'model call') lines.push(fields); });
  const s = sid();
  respond = (res) => goodMessage(res);
  const message = await claudeCall.createMessage(call(s, { callType: 'grader', validates: true }));
  assert.equal(lines.length, 0, 'logged with its validation, when the row is written');
  message.reportValidation('ok');
  assert.equal(lines.length, 1);
  const [line] = lines;
  assert.deepEqual([line.call_type, line.validation, line.request_id, line.stop_reason, line.max_tokens, line.trace_id], ['grader', 'ok', 'req_create', 'end_turn', 777, 't']);
  const raw = JSON.stringify(line);
  for (const secret of [s, claudeCall.hashDevice(s), claudeCall.hashIp('10.1.0.1'), SECRET_TEXT, 'An answer.', 'static prompt']) assert.ok(!raw.includes(secret));
  await written();
});

describe('lib/callLog', () => {
  test('hashDevice is salted, short and its own kind of hash', () => {
    const h = claudeCall.hashDevice('inv-1');
    assert.match(h, /^[0-9a-f]{16}$/);
    assert.notEqual(h, claudeCall.hashIp('inv-1'));
    assert.equal(claudeCall.hashDevice(null), null);
    claudeCall.init({ apiKey: 'test-only', db, ipHashSalt: 'another' });
    assert.notEqual(claudeCall.hashDevice('inv-1'), h);
  });

  test('settings come from the params', () => {
    assert.equal(callLog.thinkingMode({}), 'default');
    assert.equal(callLog.thinkingMode({ thinking: { type: 'disabled' } }), 'disabled');
    assert.equal(callLog.thinkingMode({ thinking: { type: 'new' } }), 'other');
    assert.equal(callLog.effortOf({}), null);
    assert.equal(callLog.effortOf({ output_config: { effort: 'max' } }), 'max');
    assert.equal(callLog.callType('nope'), 'other');
    assert.equal(callLog.callType(undefined), 'other');
  });

  test('promptVersion follows the static part only', () => {
    const v = (system) => callLog.promptVersion({ system });
    const cached = (text) => ({ type: 'text', text, cache_control: { type: 'ephemeral' } });
    assert.equal(v([cached('A'), { type: 'text', text: 'x' }]), v([cached('A'), cached('y')]));
    assert.notEqual(v([cached('A')]), v([cached('B')]));
    assert.equal(v('A'), v([cached('A')]));
    assert.equal(v(undefined), null);
    for (let i = 0; i < 200; i++) v(`p${i}`);
    assert.equal(v('p0'), v('p0'), 'the same after its cache entry went');
    assert.equal(callLog.promptVersion({ system: 'A' }, 'card-1'), `card-1.${v('A')}`);
    assert.equal(callLog.promptVersion({ system: 'A' }, 'Not a name!'), v('A'), 'a label is one short word');
    assert.equal(callLog.promptVersion({}, 'card-1'), null);
  });

  test('a validation code is one short word, never a sentence', () => {
    assert.equal(callLog.validationCode('cut_off'), 'cut_off');
    assert.equal(callLog.validationCode('4 mol'), 'other');
    assert.equal(callLog.validationCode('The student wrote: 4 mol'), 'other');
    assert.equal(callLog.validationCode('x'.repeat(41)), 'other');
    assert.equal(callLog.validationCode(null), null);
  });

  test("a coach frame's code", () => {
    const code = frames.validationCode;
    assert.equal(code({ type: 'coach', status: 'open' }), null, 'the card call\'s own row says how the card went');
    assert.equal(code({ type: 'coach', status: 'none', reason: 'dropped' }), null);
    assert.equal(code({ type: 'coach_state', status: 'finished' }), 'reply_finished');
    assert.equal(code({ type: 'coach_state', status: 'explained', invalidated: true }), 'reply_invalidated');
    assert.equal(code(null), null);
  });

  describe('a coach check that failed behind a frame that goes on', () => {
    const answer = 'An invented answer.';
    const payload = { mid: 'm1', cid: 'c1', turn: 0, replies: 0, misses: 0, choices: ['a', 'b'], card: { prompt: 'Which one?', labels: ['One', 'Two'] }, src: { q: 'Q', a: answer } };
    const build = (o) => frames.buildCoachFrame({ requestId: 'r', messageId: 'm2', sessionId: 's', question: 'Q', answer, ...o });
    const reply = (raw, { coachReply = {}, ...o } = {}) => build({
      route: { policy: 'coach_followup', card: false }, block: raw === null ? null : { tag: 'merc_outcome', raw }, coachReply: { payload, pre: {}, ...coachReply }, ...o,
    });
    const seen = (frame) => { const c = frames.validationCode(frame); return [frame.status, c, callLog.validationPassed(c)]; };
    const GOOD = '{"v":1,"assessment":"correct","outcome":"finish"}';

    test("a card reply: the outcome block's own result, whatever state the card ended in", () => {
      assert.deepEqual(seen(reply(GOOD)), ['finished', 'reply_finished', true]);
      assert.deepEqual(seen(reply('{bad')), ['finished', 'outcome_malformed', false]);
      assert.deepEqual(seen(reply(null)), ['open', 'outcome_missing', false]);
      assert.deepEqual(seen(reply(null, { failure: 'missing' })), ['open', 'outcome_missing', false], 'cut off after the answer');
      assert.deepEqual(seen(reply('{bad', { coachReply: { pre: { assessment: 'correct', forceExplain: false } } })), ['finished', 'outcome_malformed', false]);
    });

    test('a reply that needs no outcome block passes without one', () => {
      assert.deepEqual(seen(reply(null, { coachReply: { direct: 'show_steps' } })), ['explained', 'reply_explained', true]);
      assert.deepEqual(seen(reply(null, { refused: true })), ['finished', 'reply_finished', true]);
      assert.deepEqual(seen(reply('{bad', { closed: true })), ['finished', 'reply_finished', true]);
    });

    test('the frame itself is unchanged: the code is never sent', () => {
      const token = require('../lib/coach/token');
      const wire = JSON.parse(JSON.stringify(reply('{bad')));
      assert.deepEqual(Object.keys(wire), ['type', 'v', 'requestId', 'messageId', 'replyMessageId', 'cardId', 'turn', 'status', 'practiceOffer', 'token']);
      assert.ok(!JSON.stringify(token.verify(wire.token, { sessionId: 's' }).payload).includes('outcome_'));
    });
  });
});

test('every model call in the routes names a known call type', () => {
  assert.ok(callLog.CALL_TYPES.includes('answer') && callLog.CALL_TYPES.includes('answer_problem') && callLog.CALL_TYPES.includes('card'));
  const src = ['server.js', path.join('lib', 'practice', 'routes.js'), path.join('lib', 'dailyDebateRoutes.js')].map((f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8')).join('\n');
  const sites = src.split(/claudeCall\.(?:createMessage|streamMessage)\(\{/).slice(1);
  assert.ok(sites.length >= 12, `${sites.length} call sites`);
  for (const site of sites) {
    // The chat answer's label comes with its settings (callLabels).
    const label = /callType(?:: '([a-z_]+)')?,|\.\.\.callLabels,/.exec(site.slice(0, 1600));
    assert.ok(label, `no callType near: ${site.slice(0, 80)}`);
    if (label[1]) assert.ok(callLog.CALL_TYPES.includes(label[1]), label[1]);
  }
  for (const [, label] of src.matchAll(/callType: '([a-z_]+)'/g)) assert.equal(callLog.callType(label), label);
  // The card and the practice questions go through lib/structured, which takes the label as `type`.
  for (const [file, types] of [['coach/help.js', ['card_help']], ['practice/author.js', ['practice_item', 'practice_explain']]]) {
    const calls = fs.readFileSync(path.join(__dirname, '..', 'lib', file), 'utf8').split('structuredCall({').slice(1);
    assert.deepEqual(calls.map((c) => /^\s*type: '([a-z_0-9]+)',/.exec(c)?.[1]), types, file);
    for (const type of types) assert.equal(callLog.callType(type), type);
  }
  const cardCall = fs.readFileSync(path.join(__dirname, '..', 'lib', 'coach', 'cardCall.js'), 'utf8');
  assert.deepEqual([...cardCall.matchAll(/ask\(\{\s*type: '([a-z_0-9]+)'/g)].map((m) => callLog.callType(m[1])), ['card', 'card_step2']);
});
