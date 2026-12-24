'use strict';

// Spec R2 Pass 1: the server <-> iOS wire contract, as one recorded transcript
// (tests/fixtures/spec-r2/wire/pass1-transcript.json) that BOTH sides test.
//
// This suite drives the real server (ANTHROPIC_MOCK=1, the synthetic §5.6
// fixtures scripted through MOCK_SAY_B64) through a student's session with
// requests shaped exactly as the iOS client builds them (NetworkingKit
// `buildChatRequest` / `coachRetryBody`: the same keys, enum values and id
// formats), and compares what the server sends back, frame by frame, with
// the committed transcript. Server-minted values are normalized to
// placeholders ({{mid:N}}, {{cid:N}}, {{tok:N}}, {{rtok:N}}) and the step's
// own request id to {{rid}}, so the transcript is stable.
//
// The Swift side (ios/Packages/NetworkingKit/Tests/CoachWireTranscriptTests
// and ChatFeature/Tests/CoachWireReplayTests) reads the same file: every frame
// must decode, every request it would build must have the recorded shape,
// and a ChatViewModel driven by these frames must send back exactly the ids
// and tokens the next recorded request carries.
//
// A server change that alters a frame fails here first. Re-record with
//   SPEC_R2_WIRE_RECORD=1 node --test tests/specR2WireContract.test.js
// and then run the Swift tests, which read the new file.
//
// What it walks (spec §5.6 + §5.5 + §9 response contract):
//   config probe; chemistry answer + card; a tapped reply (same card moves on);
//   the same submission again while that one is still being answered (duplicate) and a stale turn; a calculus
//   question while the chemistry card is open (its own card; never a
//   chemistry reply); "Just show me the steps" typed as a new question (no
//   card); "I'm not sure" and typed replies up to the 3-reply limit
//   (explained), then a reply to the closed card; a typed "show me the steps"
//   as a card reply (answered directly, card closes); a card that fails twice
//   (none, "dropped"), then an older preview build's "Retry question" on that
//   answer twice and the cap; unknown fields in the card; a clarification (no card); a chip directive; a
//   "Guide me first" thread and an old client (today's frames, nothing new).
// Photos: tests/coachChat.test.js covers the photo variant (the request adds
// only today's `imageId`).

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

// Replies are saved a little late, so the duplicate arrives while the first is running.
const PATCHES = `--require ${JSON.stringify(path.join(__dirname, 'support', 'serverPatches.js'))}`;

const { spawnServer } = require('./support/spawnServer');
const token = require('../lib/coach/token');
const { retryToken } = require('../lib/coach/frames');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const TRANSCRIPT = path.join(FIX, 'wire', 'pass1-transcript.json');
const RECORD = process.env.SPEC_R2_WIRE_RECORD === '1';
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

const CHEM = fixture('chemistry-limiting.json');
const CALC = fixture('calculus-sinx2.json');
const MALFORMED = fixture('malformed-card.json');
const UNKNOWN = fixture('unknown-fields.json');
const NONE = fixture('none-clarification.json');

// The token key, so the walk can mint the retry token an older server's
// `unavailable` frame carried (no frame carries one any more).
const COACH_SECRET = 'wire-contract-test-secret';
token.setKey(COACH_SECRET);

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const scripted = (f) => `${f.question} MOCK_SAY_B64:${b64(f.model)}`;

// What NetworkingKit sends (ClientCapabilities.tokens(coach:)).
const IOS_COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
const IOS = ['blocks_v1', 'platform_ios'];

// The iOS client's ids: UUID().uuidString (upper case, hyphenated).
const uuid = () => crypto.randomUUID().toUpperCase();

/**
 * The walk. `request` is a template: {{rid}} is this step's request id,
 * {{sid}} the session, {{reply:<step>}} that step's complete.reply, and
 * {{mid:N}} / {{cid:N}} / {{tok:N}} / {{rtok:N}} / {{sub:N}} the value
 * recorded under that placeholder earlier (a {{sub:N}} seen first is minted).
 * `client` says how the iOS client produces the request (for the Swift tests).
 */
const STEPS = [
  { name: 'config', method: 'GET', path: '/api/coach/config' },
  {
    name: 'chemistry',
    client: { action: 'send', text: 'chemistry' },
    request: chat([user(scripted(CHEM))]),
  },
  {
    name: 'chemistry-reply-choice',
    client: { action: 'answerCard', card: 'chemistry', choiceId: 'a' },
    request: chat([user(scripted(CHEM)), assistant('{{reply:chemistry}}'), user('Increase')], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 0, submissionId: '{{sub:1}}', token: '{{tok:1}}', choiceId: 'a' },
    }),
  },
  {
    name: 'chemistry-reply-duplicate',
    client: { action: 'networkRetry', of: 'chemistry-reply-choice' },
    request: chat([user(scripted(CHEM)), assistant('{{reply:chemistry}}'), user('Increase')], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 0, submissionId: '{{sub:1}}', token: '{{tok:1}}', choiceId: 'a' },
    }),
  },
  {
    name: 'chemistry-reply-stale-turn',
    client: { action: 'staleReply' },
    request: chat([user(scripted(CHEM)), assistant('{{reply:chemistry}}'), user('Stay the same')], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 0, submissionId: '{{sub:2}}', token: '{{tok:1}}', choiceId: 'c' },
    }),
  },
  {
    name: 'calculus-while-chemistry-open',
    client: { action: 'send', text: 'calculus' },
    request: chat([
      user(scripted(CHEM)), assistant('{{reply:chemistry}}'),
      user('Increase'), assistant('{{reply:chemistry-reply-choice}}'),
      user(scripted(CALC)),
    ]),
  },
  {
    name: 'steps-typed-new-question',
    client: { action: 'send', text: 'Just show me the steps' },
    request: chat([user(scripted(CALC)), assistant('{{reply:calculus-while-chemistry-open}}'), user('Just show me the steps')]),
  },
  {
    name: 'calculus-reply-unsure',
    client: { action: 'answerCard', card: 'calculus-while-chemistry-open', choiceId: 'unsure' },
    request: chat([user(scripted(CALC)), assistant('{{reply:calculus-while-chemistry-open}}'), user("I'm not sure.")], {
      coach: { messageId: '{{mid:3}}', cardId: '{{cid:2}}', turn: 0, submissionId: '{{sub:3}}', token: '{{tok:3}}', choiceId: 'unsure' },
    }),
  },
  {
    name: 'calculus-reply-typed',
    client: { action: 'answerCardText', card: 'calculus-while-chemistry-open', text: '3x' },
    request: chat([user(scripted(CALC)), assistant('{{reply:calculus-reply-unsure}}'), user('3x')], {
      coach: { messageId: '{{mid:3}}', cardId: '{{cid:2}}', turn: 1, submissionId: '{{sub:4}}', token: '{{tok:4}}', text: '3x' },
    }),
  },
  {
    name: 'calculus-reply-after-close',
    client: { action: 'closedReply' },
    request: chat([user(scripted(CALC)), assistant('{{reply:calculus-reply-typed}}'), user('3x²')], {
      coach: { messageId: '{{mid:3}}', cardId: '{{cid:2}}', turn: 2, submissionId: '{{sub:5}}', token: '{{tok:5}}', text: '3x²' },
    }),
  },
  {
    name: 'chemistry-reply-typed-direct',
    client: { action: 'answerCardText', card: 'chemistry', text: 'just show me the steps' },
    request: chat([user(scripted(CHEM)), assistant('{{reply:chemistry-reply-choice}}'), user('just show me the steps')], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 1, submissionId: '{{sub:6}}', token: '{{tok:2}}', text: 'just show me the steps' },
    }),
  },
  {
    name: 'malformed-card',
    client: { action: 'send', text: 'malformed' },
    request: chat([user(scripted(MALFORMED))]),
  },
  {
    name: 'retry-question-1',
    client: { action: 'retryQuestion', card: 'malformed-card', build: 'older preview' },
    method: 'POST',
    path: '/api/coach/retry',
    request: { sessionId: '{{sid}}', messageId: '{{mid:8}}', retryToken: '{{rtok:1}}' },
  },
  {
    name: 'retry-question-2',
    client: { action: 'retryQuestion', card: 'malformed-card', build: 'older preview' },
    method: 'POST',
    path: '/api/coach/retry',
    request: { sessionId: '{{sid}}', messageId: '{{mid:8}}', retryToken: '{{rtok:1}}' },
  },
  {
    name: 'retry-question-cap',
    client: { action: 'retryQuestion', card: 'malformed-card', build: 'older preview' },
    method: 'POST',
    path: '/api/coach/retry',
    request: { sessionId: '{{sid}}', messageId: '{{mid:8}}', retryToken: '{{rtok:1}}' },
  },
  {
    name: 'unknown-fields-card',
    client: { action: 'send', text: 'unknown fields' },
    request: chat([user(scripted(UNKNOWN))]),
  },
  {
    name: 'clarification-no-card',
    client: { action: 'send', text: 'clarification' },
    request: chat([user(scripted(NONE))]),
  },
  {
    name: 'show-steps-chip',
    client: { action: 'directive', directive: 'show_steps' },
    request: chat([user(scripted(NONE)), assistant('{{reply:clarification-no-card}}'), user('Show me the steps.')], { directive: 'show_steps' }),
  },
  {
    name: 'guide-me-first-thread',
    client: { action: 'send', text: 'guided', tutoring: 'guide_first' },
    request: chat([user('What is the derivative of x^3?')], { tutoring: 'guide_first' }),
  },
  {
    name: 'old-client',
    client: { action: 'legacy' },
    request: {
      messages: [user('What is the derivative of x^3?')],
      sessionId: '{{sid}}',
      responseMode: 'concise',
      capabilities: IOS,
    },
  },
];

// The body NetworkingKit encodes (APIClient.buildChatRequest): key order
// messages, sessionId, responseMode, imageId?, capabilities, requestId?,
// tutoring?, directive?, coach?. A card reply goes with responseMode balanced.
function chat(messages, { coach, directive, tutoring = 'answer_first' } = {}) {
  return {
    messages,
    sessionId: '{{sid}}',
    responseMode: coach || directive ? 'balanced' : 'concise',
    capabilities: IOS_COACH,
    requestId: '{{rid}}',
    tutoring,
    ...(directive ? { directive } : {}),
    ...(coach ? { coach } : {}),
  };
}
function user(content) { return { role: 'user', content }; }
function assistant(content) { return { role: 'assistant', content }; }

// ---------------------------------------------------------------------------

let server;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-wire-${tag}.db`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`);
  const s = spawnServer({
    SQLITE_PATH: dbPath,
    USE_UNIFIED_PROMPT: '1',
    COACH_ENABLED: '1',
    COACH_SECRET,
    SESSION_PER_MIN: '1000',
    CHAT_IP_PER_MIN: '1000',
    IP_DAILY_NEW_SESSIONS: '1000',
    NODE_OPTIONS: PATCHES,
    TEST_SLOW_SAVE_MS: '150',
  });
  const { base } = await s.ready;
  server = { base, proc: s.proc };
});

after(() => {
  try { server.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

/** Placeholder <-> value, both ways, for one walk. */
function makeVault(sessionId) {
  const byPlaceholder = new Map([['{{sid}}', sessionId]]);
  const byValue = new Map([[sessionId, '{{sid}}']]);
  const counters = { mid: 0, cid: 0, tok: 0, rtok: 0 };
  const replies = new Map();
  const remember = (kind, value) => {
    if (byValue.has(value)) return byValue.get(value);
    counters[kind] += 1;
    const ph = `{{${kind}:${counters[kind]}}}`;
    byPlaceholder.set(ph, value);
    byValue.set(value, ph);
    return ph;
  };
  const resolve = (template, rid) => JSON.parse(JSON.stringify(template), (_k, v) => {
    if (typeof v !== 'string') return v;
    if (v === '{{rid}}') return rid;
    const reply = /^\{\{reply:([a-z0-9-]+)\}\}$/.exec(v);
    if (reply) {
      assert.ok(replies.has(reply[1]), `no reply recorded for ${reply[1]}`);
      return replies.get(reply[1]);
    }
    if (/^\{\{sub:\d+\}\}$/.test(v) && !byPlaceholder.has(v)) {
      const id = uuid();
      byPlaceholder.set(v, id);
      byValue.set(id, v);
    }
    if (/^\{\{[a-z]+:\d+\}\}$|^\{\{sid\}\}$/.test(v)) {
      assert.ok(byPlaceholder.has(v), `placeholder ${v} used before the server sent it`);
      return byPlaceholder.get(v);
    }
    return v;
  });
  // Server-minted values in a response become placeholders.
  const KIND = { messageId: 'mid', replyMessageId: 'mid', cardId: 'cid', token: 'tok', retryToken: 'rtok' };
  const normalize = (value, rid) => {
    if (Array.isArray(value)) return value.map((v) => normalize(v, rid));
    if (!value || typeof value !== 'object') return value;
    const out = {};
    for (const [k, v] of Object.entries(value)) {
      if (typeof v === 'string' && KIND[k]) out[k] = remember(KIND[k], v);
      else if (k === 'requestId' && typeof v === 'string') {
        assert.equal(v, rid, 'every frame echoes this request\'s own id');
        out[k] = '{{rid}}';
      } else if (k === 'sessionId' && typeof v === 'string') out[k] = byValue.get(v) || v;
      else out[k] = normalize(v, rid);
    }
    return out;
  };
  return { resolve, normalize, remember, replies };
}

async function readSse(res, onAnswerDone = () => {}) {
  let text = '';
  const decoder = new TextDecoder();
  let told = false;
  for await (const chunk of res.body) {
    text += decoder.decode(chunk, { stream: true });
    if (!told && text.includes('"answer_done"')) { told = true; onAnswerDone(); }
  }
  const frames = [];
  for (const block of text.split('\n\n')) {
    const line = block.trim();
    if (!line.startsWith('data: ')) continue;
    frames.push(line === 'data: [DONE]' ? '[DONE]' : JSON.parse(line.slice(6)));
  }
  // Delta boundaries are the mock's chunking, not the contract: one delta
  // with the joined text where the first one was.
  const merged = [];
  for (const f of frames) {
    const last = merged[merged.length - 1];
    if (f && f.type === 'delta' && last && last.type === 'delta') last.text += f.text;
    else merged.push(f && f.type === 'delta' ? { ...f } : f);
  }
  return merged;
}

async function walk() {
  const sessionId = uuid();
  const vault = makeVault(sessionId);
  const out = [];
  const send = (step) => {
    const rid = uuid();
    const method = step.method || 'POST';
    const route = step.path || '/api/chat';
    const body = step.request ? vault.resolve(step.request, rid) : undefined;
    const answer = fetch(`${server.base}${route}`, {
      method,
      headers: {
        Accept: route === '/api/chat' ? 'text/event-stream' : 'application/json',
        ...(body ? { 'Content-Type': 'application/json' } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { rid, method, route, body, answer };
  };
  let early = null; // a network retry, sent before the step it repeats was over
  for (const [i, step] of STEPS.entries()) {
    const { rid, method, route, body, answer } = early || send(step);
    early = null;
    const res = await answer;
    const next = STEPS[i + 1];
    const repeat = next && next.client && next.client.action === 'networkRetry' ? () => { early = send(next); } : undefined;
    const entry = { name: step.name, method, path: route };
    if (step.client) entry.client = step.client;
    if (step.request) entry.request = step.request;
    entry.status = res.status;
    if ((res.headers.get('content-type') || '').includes('text/event-stream')) {
      const frames = await readSse(res, repeat);
      entry.frames = vault.normalize(frames, rid);
      const complete = frames.find((f) => f && f.type === 'complete');
      if (complete) vault.replies.set(step.name, complete.reply);
      if (step.name === 'malformed-card') {
        vault.remember('rtok', retryToken({ sessionId, messageId: complete.messageId, question: MALFORMED.question, answer: complete.reply }));
      }
    } else {
      entry.body = vault.normalize(await res.json(), body && body.requestId ? rid : null);
    }
    out.push(entry);
  }
  return {
    description: 'Spec R2 Pass 1 wire transcript: requests shaped as the iOS client builds them, and the frames the server sent back (mock model, synthetic §5.6 fixtures). Recorded by tests/specR2WireContract.test.js; replayed by the Swift tests. Never production data.',
    placeholders: {
      '{{sid}}': 'the session id (client)',
      '{{rid}}': "this step's requestId (client-minted UUID, echoed on every frame)",
      '{{reply:<step>}}': "that step's complete.reply (the client's own copy of the answer)",
      '{{sub:N}}': 'a client-minted submissionId (UUID); the same N is the same submission',
      '{{mid:N}}': 'a server-minted messageId (answer_done / coach / coach_state)',
      '{{cid:N}}': 'a server-minted cardId',
      '{{tok:N}}': 'a server-signed card token (sent back with the next reply)',
      '{{rtok:N}}': 'a server-signed retry token (POST /api/coach/retry) from an answer whose card failed on a server before the card call; no frame carries one now',
    },
    steps: out,
  };
}

// ---------------------------------------------------------------------------

describe('Spec R2 wire transcript (server side of the iOS contract)', () => {
  let recorded;
  before(async () => { recorded = await walk(); });

  test(RECORD ? 'records the transcript' : 'the server sends exactly the recorded transcript', () => {
    if (RECORD) {
      fs.mkdirSync(path.dirname(TRANSCRIPT), { recursive: true });
      fs.writeFileSync(TRANSCRIPT, `${JSON.stringify(recorded, null, 2)}\n`);
      return;
    }
    const committed = JSON.parse(fs.readFileSync(TRANSCRIPT, 'utf8'));
    assert.equal(recorded.steps.length, committed.steps.length);
    for (let i = 0; i < committed.steps.length; i += 1) {
      assert.deepEqual(recorded.steps[i], committed.steps[i], `step ${committed.steps[i].name} differs from the transcript (re-record with SPEC_R2_WIRE_RECORD=1, then run the Swift tests)`);
    }
  });

  const step = (name) => recorded.steps.find((s) => s.name === name);
  const kinds = (s) => s.frames.map((f) => (typeof f === 'string' ? f : f.type));
  const frame = (s, type) => s.frames.find((f) => f && f.type === type);

  test('answer first: delta, answer_done, one coach frame, complete — ids echo, no tag reaches the text', () => {
    for (const name of ['chemistry', 'calculus-while-chemistry-open', 'malformed-card', 'unknown-fields-card', 'clarification-no-card', 'steps-typed-new-question', 'show-steps-chip']) {
      const s = step(name);
      assert.deepEqual(kinds(s), ['delta', 'answer_done', 'coach', 'complete', '[DONE]'], name);
      const done = frame(s, 'answer_done');
      for (const t of ['coach', 'complete']) assert.equal(frame(s, t).messageId, done.messageId, `${name} ${t}`);
      assert.ok(!/merc_asks|\{"v"/.test(frame(s, 'delta').text + frame(s, 'complete').reply), name);
    }
    const chem = frame(step('chemistry'), 'coach');
    assert.equal(chem.status, 'open');
    assert.deepEqual(chem.card.choices.map((c) => c.label).sort(), [...CHEM.expect.choices].sort());
    // The replies below tap these.
    assert.deepEqual(chem.card.choices.filter((c) => ['a', 'c'].includes(c.id)).map((c) => c.label), ['Increase', 'Stay the same']);
    assert.ok(!chem.card.choices.some((c) => /not sure/i.test(c.label)));
  });

  test('§5.6 moving on: the calculus question while the chemistry card is open gets its own card; typed steps get none', () => {
    const calc = frame(step('calculus-while-chemistry-open'), 'coach');
    assert.equal(calc.status, 'open');
    assert.notEqual(calc.card.cardId, frame(step('chemistry'), 'coach').card.cardId);
    assert.deepEqual(calc.card.choices.map((c) => c.label).sort(), [...CALC.expect.choices].sort());
    assert.equal(frame(step('steps-typed-new-question'), 'coach').status, 'none');
    assert.equal(frame(step('show-steps-chip'), 'coach').status, 'none');
  });

  test('card replies move the same card (coach_state), never a second card; limits and refusals in code', () => {
    const s1 = frame(step('chemistry-reply-choice'), 'coach_state');
    assert.equal(s1.cardId, frame(step('chemistry'), 'coach').card.cardId);
    assert.equal(s1.messageId, frame(step('chemistry'), 'coach').messageId, 'coach_state names the source answer');
    assert.equal(s1.replyMessageId, frame(step('chemistry-reply-choice'), 'answer_done').messageId);
    assert.deepEqual([s1.turn, s1.status], [1, 'open']);
    assert.ok(!frame(step('chemistry-reply-choice'), 'coach'), 'no second card');
    assert.equal(frame(step('chemistry-reply-duplicate'), 'error').code, 'duplicate_submission');
    assert.equal(frame(step('chemistry-reply-stale-turn'), 'error').code, 'stale_turn');
    assert.deepEqual([s1.step, s1.pick], [2, { choiceId: 'a', result: 'incorrect' }]);
    const turns = ['calculus-reply-unsure', 'calculus-reply-typed']
      .map((n) => frame(step(n), 'coach_state')).map((f) => [f.turn, f.status]);
    assert.deepEqual(turns, [[1, 'open'], [2, 'finished']], 'two replies at most');
    assert.equal(frame(step('calculus-reply-after-close'), 'error').code, 'coach_closed');
    for (const n of ['chemistry-reply-duplicate', 'chemistry-reply-stale-turn', 'calculus-reply-after-close']) {
      assert.equal(frame(step(n), 'error').retryable, false, n);
      assert.deepEqual(kinds(step(n)), ['error', '[DONE]'], n);
    }
  });

  test('a typed "show me the steps" sent as a card reply is answered directly and closes the card', () => {
    const s = frame(step('chemistry-reply-typed-direct'), 'coach_state');
    assert.deepEqual([s.turn, s.status], [2, 'explained']);
  });

  test('a card reply never advances the streak', () => {
    for (const n of ['chemistry-reply-choice', 'calculus-reply-unsure', 'calculus-reply-typed']) {
      assert.equal(frame(step(n), 'complete').streak, frame(step('chemistry'), 'complete').streak, n);
    }
  });

  test('a card that fails twice is left out (answer kept, no retry offered); an older build\'s Retry question twice, then the cap', () => {
    for (const n of ['malformed-card', 'unknown-fields-card']) {
      const c = frame(step(n), 'coach');
      assert.deepEqual([c.status, c.reason, c.retryToken], ['none', 'dropped', undefined], n);
      assert.ok(frame(step(n), 'complete').reply.length > 0);
    }
    for (const n of ['retry-question-1', 'retry-question-2']) {
      const s = step(n);
      assert.equal(s.status, 200, n);
      assert.equal(s.body.status, 'open');
      assert.equal(s.body.messageId, frame(step('malformed-card'), 'coach').messageId);
    }
    assert.deepEqual([step('retry-question-cap').status, step('retry-question-cap').body.error], [429, 'retry_limit']);
  });

  test('a clarification gets no card', () => {
    assert.equal(frame(step('clarification-no-card'), 'coach').status, 'none');
  });

  test('"Guide me first" and an old client: today\'s frames, nothing new', () => {
    for (const n of ['guide-me-first-thread', 'old-client']) {
      const s = step(n);
      assert.ok(!s.frames.some((f) => f && ['answer_done', 'coach', 'coach_state'].includes(f.type)), n);
      const complete = frame(s, 'complete');
      assert.ok(complete && !('messageId' in complete) && !('requestId' in complete), n);
    }
  });

  test('config probe', () => {
    assert.deepEqual(step('config').body, { enabled: true, version: 1, practice: { maxItems: 10 } });
  });
});
