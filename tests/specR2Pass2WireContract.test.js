'use strict';

// Spec R2 Pass 2: the server <-> iOS wire contract for "adapt and practice",
// as one recorded transcript (tests/fixtures/spec-r2/wire/pass2-transcript.json)
// that BOTH sides test, like Pass 1's (tests/specR2WireContract.test.js).
//
// This suite drives the real server (ANTHROPIC_MOCK=1; the synthetic §5.6
// fixtures scripted through MOCK_SAY_B64, the practice items from the mock's
// unscripted practice branch) through one student session with requests
// shaped exactly as the iOS client builds them:
//   /api/chat         NetworkingKit `buildChatRequest` (as in Pass 1)
//   /api/practice/*   `PracticeItemsRequest`, `PracticeGradeBody`,
//                     `practiceFeedbackBody` (nil keys left out)
//   /api/report       `APIClient.reportResponse` (surface "practice", itemId)
// and compares every frame / body the server sends back with the committed
// transcript. Server-minted values become placeholders ({{mid:N}}, {{cid:N}},
// {{tok:N}} card AND feedback tokens, {{itok:N}} item tokens, {{iid:N}} item
// ids); client-minted ids are {{rid}} and {{sub:N}}.
//
// The Swift side reads the same file:
//   NetworkingKit/Tests/PracticeWireTranscriptTests.swift decodes every body
//     and frame and rebuilds every request with the client's own encoders;
//   ChatFeature/Tests/PracticeWireReplayTests.swift drives a ChatViewModel and
//     a PracticeSessionModel (over the real APIClient) through the walk and
//     checks each request it sends is the recorded one.
// Re-record with
//   SPEC_R2_WIRE_RECORD=1 node --test tests/specR2Pass2WireContract.test.js
// then run the Swift tests.
//
// What it walks (spec §3 row 2, §5.4, §7, §9):
//   chemistry answer + keyed card; a wrong tap (same card, a smaller question,
//   fewer choices); the right tap (finished + "Try one on your own" offer);
//   the fresh item from ONE exchange (no history needed); an unreadable
//   answer (unclear, not a miss); a correct first submission (1 independent
//   result) and its network retry (duplicate, never counted twice); "Try
//   another" (avoid); a power-of-ten miss; the automatic targeted question;
//   a reply, a stale reply, "I'm not sure" at the miss limit (worked
//   explanation, no call); "Report a problem"; calculus "Practice this" on a
//   live card and a correct choice; "Merc was wrong" (invalidated, no offer);
//   cannot_generate and invalid_result.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { canonicalSubject } = require('../lib/coach/subjects');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const TRANSCRIPT = path.join(FIX, 'wire', 'pass2-transcript.json');
const RECORD = process.env.SPEC_R2_WIRE_RECORD === '1';
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

const CHEM = fixture('followup-chemistry.json');
const CALC = fixture('followup-calculus.json');
const WRONG = fixture('followup-merc-wrong.json');
const CHEM_ITEM = fixture('practice-chem-6h2-5o2.json');
const CALC_ITEM = fixture('practice-calc-cos3x2.json');

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
// The smaller question a missed tap gets; first, so it is inside the 600 bytes a token quotes.
const stepTwo = (f) => (f.stepTwo ? ` MOCK_STEP2_B64:${b64(JSON.stringify(f.stepTwo))}` : '');
const CANNOT = JSON.stringify({ status: 'cannot_generate', reason: 'needs a drawing' });
const scripted = (f) => `${f.question}${stepTwo(f)} MOCK_SAY_B64:${b64(f.card)}`;
// The card's skill as the iOS client sends it back (PracticeItemsRequest.Skill).
const cardSkill = (f) => {
  const block = JSON.parse(/<merc_asks>([\s\S]*?)<\/merc_asks>/.exec(f.card)[1]);
  const { subject, topic, skill, objective } = block.skill;
  // On a card the subject is always one of the server's own names.
  return { version: 1, subject: canonicalSubject(subject), topic, skill, objective };
};
// PracticeItemsRequest caps the source question at 600 characters (ASCII here).
const sourceQ = (f) => scripted(f).trim().slice(0, 600);

const IOS_COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
const uuid = () => crypto.randomUUID().toUpperCase();

const CHEM_SKILL = cardSkill(CHEM);
const CALC_SKILL = cardSkill(CALC);
const MERC_WRONG_TEXT = `but 2 mol O2 can only make 4 mol water, not 5 MOCK_SAY_B64:${b64(WRONG.steps[0].model)}`;
// The second chemistry item the mock writes once the first is in `avoid`.
const CHEM_ITEM_2_Q = 'If 4 mol H₂ react with 3 mol O₂ to form water, how many moles of water form?';

/**
 * `client` says what the iOS client does to produce the request (the Swift
 * replay follows it): send, answerCard, practice (launch / next / submit /
 * feedback / report), or networkRetry (the same request again after a
 * dropped connection).
 */
const STEPS = [
  {
    name: 'chemistry',
    client: { action: 'send' },
    request: chat([user(scripted(CHEM))]),
  },
  {
    name: 'chemistry-reply-incorrect',
    client: { action: 'answerCard', card: 'chemistry', choiceId: 'a' },
    request: chat([user(scripted(CHEM)), assistant('{{reply:chemistry}}'), user('Increase')], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 0, submissionId: '{{sub:1}}', token: '{{tok:1}}', choiceId: 'a' },
    }),
  },
  {
    name: 'chemistry-reply-correct',
    client: { action: 'answerCard', card: 'chemistry', choiceId: 'a' },
    request: chat([
      user(scripted(CHEM)), assistant('{{reply:chemistry}}'),
      user('Increase'), assistant('{{reply:chemistry-reply-incorrect}}'),
      user('Oxygen'),
    ], {
      coach: { messageId: '{{mid:1}}', cardId: '{{cid:1}}', turn: 1, submissionId: '{{sub:2}}', token: '{{tok:2}}', choiceId: 'a' },
    }),
  },
  {
    name: 'try-one-on-your-own',
    client: { action: 'practiceLaunch', card: 'chemistry', source: 'try_on_your_own' },
    path: '/api/practice/items',
    request: { sessionId: '{{sid}}', skill: CHEM_SKILL, mode: 'practice', count: 1, source: { q: sourceQ(CHEM) } },
  },
  {
    name: 'grade-unclear',
    client: { action: 'submit', text: '2*3' },
    path: '/api/practice/grade',
    request: grade('{{itok:1}}', '{{sub:3}}', { text: '2*3' }),
  },
  {
    name: 'grade-correct',
    client: { action: 'submit', text: '6 mol H2O', connectionLost: true },
    path: '/api/practice/grade',
    request: grade('{{itok:1}}', '{{sub:4}}', { text: '6 mol H2O' }),
  },
  {
    name: 'grade-correct-network-retry',
    client: { action: 'networkRetry', of: 'grade-correct' },
    path: '/api/practice/grade',
    request: grade('{{itok:1}}', '{{sub:4}}', { text: '6 mol H2O' }),
  },
  {
    name: 'try-another',
    client: { action: 'next' },
    path: '/api/practice/items',
    request: {
      sessionId: '{{sid}}', skill: CHEM_SKILL, mode: 'practice', count: 1,
      avoid: [CHEM_ITEM.item.question], source: { q: sourceQ(CHEM) },
    },
  },
  {
    name: 'grade-miss',
    client: { action: 'submit', text: '40 mol H2O' },
    path: '/api/practice/grade',
    request: grade('{{itok:2}}', '{{sub:5}}', { text: '40 mol H2O' }),
  },
  {
    name: 'feedback-open',
    client: { action: 'feedbackOpening' },
    path: '/api/practice/feedback',
    request: { sessionId: '{{sid}}', itemToken: '{{itok:2}}', response: { text: '40 mol H2O' }, turn: 0 },
  },
  {
    name: 'feedback-reply-incorrect',
    client: { action: 'answerFeedback', choiceId: 'b' },
    path: '/api/practice/feedback',
    request: { sessionId: '{{sid}}', itemToken: '{{itok:2}}', response: { text: '40 mol H2O' }, turn: 0, token: '{{tok:4}}', choiceId: 'b' },
  },
  {
    name: 'feedback-reply-stale',
    client: { action: 'staleFeedbackReply' },
    path: '/api/practice/feedback',
    request: { sessionId: '{{sid}}', itemToken: '{{itok:2}}', response: { text: '40 mol H2O' }, turn: 0, token: '{{tok:4}}', choiceId: 'a' },
  },
  {
    name: 'feedback-reply-unsure-limit',
    client: { action: 'answerFeedback', choiceId: 'unsure' },
    path: '/api/practice/feedback',
    request: { sessionId: '{{sid}}', itemToken: '{{itok:2}}', response: { text: '40 mol H2O' }, turn: 1, token: '{{tok:5}}', choiceId: 'unsure' },
  },
  {
    name: 'report-item',
    client: { action: 'report', reason: 'wrong' },
    path: '/api/report',
    request: {
      sessionId: '{{sid}}',
      content: `Practice item: ${CHEM_ITEM_2_Q}\nUnit: mol H₂O\nGraded: incorrect\nKey: 4 mol H₂O`,
      reason: 'wrong',
      userMessage: 'Answered: 40 mol H2O',
      context: { surface: 'practice', itemId: '{{iid:2}}' },
    },
  },
  {
    name: 'calculus',
    client: { action: 'send' },
    request: chat([user(scripted(CALC))]),
  },
  {
    name: 'practice-this',
    client: { action: 'practiceLaunch', card: 'calculus', source: 'practice_this' },
    path: '/api/practice/items',
    request: { sessionId: '{{sid}}', skill: CALC_SKILL, mode: 'practice', count: 1, source: { q: sourceQ(CALC) } },
  },
  {
    name: 'grade-calculus-correct',
    client: { action: 'select', choiceId: 'b' },
    path: '/api/practice/grade',
    request: grade('{{itok:3}}', '{{sub:6}}', { choiceId: 'b' }),
  },
  {
    name: 'merc-wrong',
    client: { action: 'send' },
    request: chat([user(scripted(WRONG))]),
  },
  {
    name: 'merc-wrong-reply',
    client: { action: 'answerCardText', card: 'merc-wrong', text: MERC_WRONG_TEXT },
    request: chat([user(scripted(WRONG)), assistant('{{reply:merc-wrong}}'), user(MERC_WRONG_TEXT)], {
      coach: { messageId: '{{mid:5}}', cardId: '{{cid:3}}', turn: 0, submissionId: '{{sub:7}}', token: '{{tok:7}}', text: MERC_WRONG_TEXT },
    }),
  },
  {
    name: 'items-cannot-generate',
    client: { action: 'practiceLaunch', synthetic: true },
    path: '/api/practice/items',
    request: {
      sessionId: '{{sid}}',
      skill: {
        version: 1, subject: 'Art', topic: 'Drawing', skill: 'Shading',
        objective: `Shade a sphere. MOCK_PRACTICE_B64:${b64(CANNOT)} MOCK_PRACTICE_REPAIR_B64:${b64(CANNOT)}`,
      },
      mode: 'practice',
      count: 1,
    },
  },
  {
    name: 'items-invalid-result',
    client: { action: 'practiceLaunch', synthetic: true },
    path: '/api/practice/items',
    request: {
      sessionId: '{{sid}}',
      skill: {
        version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication',
        objective: `Multiply whole numbers. MOCK_PRACTICE_B64:${b64('{"items":[]}')}`,
      },
      mode: 'practice',
      count: 1,
      source: { q: `What is 7 times 8? MOCK_PRACTICE_REPAIR_B64:${b64('{"items":[]}')}` },
    },
  },
];

// As tests/specR2WireContract.test.js: NetworkingKit's chat body.
function chat(messages, { coach } = {}) {
  return {
    messages,
    sessionId: '{{sid}}',
    responseMode: coach ? 'balanced' : 'concise',
    capabilities: IOS_COACH,
    requestId: '{{rid}}',
    tutoring: 'answer_first',
    ...(coach ? { coach } : {}),
  };
}
function user(content) { return { role: 'user', content }; }
function assistant(content) { return { role: 'assistant', content }; }
// PracticeGradeBody: one submission, first try, no hint or reveal on this screen.
function grade(itemToken, submissionId, response) {
  return { sessionId: '{{sid}}', submissions: [{ itemToken, submissionId, response, hintsSeen: false, revealed: false }] };
}

// ---------------------------------------------------------------------------

let server;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-wire2-${tag}.db`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`);
  const s = spawnServer({
    SQLITE_PATH: dbPath,
    USE_UNIFIED_PROMPT: '1',
    COACH_ENABLED: '1',
    SESSION_PER_MIN: '1000',
    CHAT_IP_PER_MIN: '1000',
    IP_DAILY_NEW_SESSIONS: '1000',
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
  const counters = { mid: 0, cid: 0, tok: 0, itok: 0, iid: 0 };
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
  const KIND = { messageId: 'mid', replyMessageId: 'mid', cardId: 'cid', token: 'tok', retryToken: 'tok', itemToken: 'itok', itemId: 'iid' };
  const normalize = (value, rid) => {
    if (Array.isArray(value)) return value.map((v) => normalize(v, rid));
    if (!value || typeof value !== 'object') return value;
    const out = {};
    for (const [k, v] of Object.entries(value)) {
      if (typeof v === 'string' && KIND[k]) out[k] = remember(KIND[k], v);
      else if (k === 'requestId' && typeof v === 'string') {
        assert.equal(v, rid, "every frame echoes this request's own id");
        out[k] = '{{rid}}';
      } else if ((k === 'sessionId' || k === 'submissionId') && typeof v === 'string') out[k] = byValue.get(v) || v;
      else out[k] = normalize(v, rid);
    }
    return out;
  };
  return { resolve, normalize, replies };
}

async function readSse(res) {
  const text = await res.text();
  const frames = [];
  for (const block of text.split('\n\n')) {
    const line = block.trim();
    if (!line.startsWith('data: ')) continue;
    frames.push(line === 'data: [DONE]' ? '[DONE]' : JSON.parse(line.slice(6)));
  }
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
  for (const step of STEPS) {
    const rid = uuid();
    const route = step.path || '/api/chat';
    const body = vault.resolve(step.request, rid);
    const res = await fetch(`${server.base}${route}`, {
      method: 'POST',
      headers: { Accept: route === '/api/chat' ? 'text/event-stream' : 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const entry = { name: step.name, method: 'POST', path: route, client: step.client, request: step.request, status: res.status };
    if ((res.headers.get('content-type') || '').includes('text/event-stream')) {
      const frames = await readSse(res);
      entry.frames = vault.normalize(frames, rid);
      const complete = frames.find((f) => f && f.type === 'complete');
      if (complete) vault.replies.set(step.name, complete.reply);
    } else {
      entry.body = vault.normalize(await res.json(), null);
    }
    out.push(entry);
  }
  return {
    description: 'Spec R2 Pass 2 wire transcript (adapt and practice): requests shaped as the iOS client builds them, and what the server sent back (mock model, synthetic §5.6 fixtures). Recorded by tests/specR2Pass2WireContract.test.js; replayed by the Swift tests. Never production data.',
    placeholders: {
      '{{sid}}': 'the session id (client)',
      '{{rid}}': "this step's requestId (client-minted UUID, echoed on every frame)",
      '{{reply:<step>}}': "that step's complete.reply (the client's own copy of the answer)",
      '{{sub:N}}': 'a client-minted submissionId (UUID); the same N is the same submission',
      '{{mid:N}}': 'a server-minted messageId',
      '{{cid:N}}': 'a server-minted cardId',
      '{{tok:N}}': 'a server-sealed card or feedback token (sent back with the next reply)',
      '{{itok:N}}': 'a server-sealed practice item token (key, explanation and hint inside; opaque to the app)',
      '{{iid:N}}': 'a server-minted practice item id',
    },
    steps: out,
  };
}

// ---------------------------------------------------------------------------

describe('Spec R2 Pass 2 wire transcript (server side of the iOS contract)', () => {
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
  const frame = (s, type) => s.frames.find((f) => f && f.type === type);
  const state = (name) => frame(step(name), 'coach_state');

  test('§3 row 2: a misconception continues the SAME card with a smaller question; the right answer finishes it with a practice offer', () => {
    const card = frame(step('chemistry'), 'coach');
    assert.equal(card.status, 'open');
    assert.ok(!JSON.stringify(card).includes('"key"'), 'the keyed choice never leaves the server');
    assert.equal(card.card.choices.find((c) => c.id === 'a').label, 'Increase', 'the recorded reply taps this one');
    const wrong = state('chemistry-reply-incorrect');
    assert.deepEqual([wrong.cardId, wrong.turn, wrong.status], [card.card.cardId, 1, 'open']);
    assert.equal(wrong.kind, 'single_choice');
    assert.deepEqual(wrong.choices.map((c) => c.label), ['Oxygen', 'Hydrogen', 'Neither one'], 'the recorded reply taps the first');
    assert.ok(wrong.prompt && wrong.prompt !== card.card.prompt, 'a new, smaller question');
    assert.equal(wrong.practiceOffer, null);
    assert.ok(!frame(step('chemistry-reply-incorrect'), 'coach'), 'never a second card');
    const right = state('chemistry-reply-correct');
    assert.deepEqual([right.turn, right.status, right.pick.result], [2, 'finished', 'correct']);
    assert.deepEqual(right.practiceOffer, { skill: CHEM_SKILL });
    for (const n of ['chemistry-reply-incorrect', 'chemistry-reply-correct']) {
      assert.equal(frame(step(n), 'complete').streak, frame(step('chemistry'), 'complete').streak, `${n}: no streak`);
    }
  });

  test('one exchange is enough: the fresh item needs no history, shows no key, and is not the student\'s problem', () => {
    const s = step('try-one-on-your-own');
    assert.equal(s.status, 200);
    const [item] = s.body.items;
    assert.deepEqual([item.origin, item.responseType, item.question, item.unit], ['practice', 'numeric', CHEM_ITEM.item.question, 'mol H₂O']);
    assert.match(item.itemToken, /^\{\{itok:\d+\}\}$/);
    assert.ok(!/hydrogen is limiting|"value"|correctId|explanation|hint/.test(JSON.stringify(s.body)), 'nothing shows the answer');
    assert.notEqual(item.question, CHEM.question);
  });

  test('grading: unclear is never a miss; a correct first submission is ONE independent result, its retry is a duplicate', () => {
    const unclear = step('grade-unclear').body.results[0];
    assert.equal(unclear.status, 'unclear');
    assert.equal(unclear.eligible, false);
    assert.ok(!('solution' in unclear) && !('correct' in unclear));
    const first = step('grade-correct').body.results[0];
    assert.deepEqual([first.status, first.correct, first.eligible, first.firstAttempt], ['graded', true, true, true]);
    assert.equal(first.solution.text, CHEM_ITEM.expect.key);
    const again = step('grade-correct-network-retry').body.results[0];
    assert.equal(again.duplicate, true);
    assert.equal(again.submissionId, first.submissionId);
    assert.deepEqual([again.correct, again.eligible], [true, true], 'the same first result, not a second attempt');
  });

  test('"Try another" never repeats a served item; a power-of-ten miss is named as a slip', () => {
    const item = step('try-another').body.items[0];
    assert.equal(item.question, CHEM_ITEM_2_Q);
    const miss = step('grade-miss').body.results[0];
    assert.deepEqual([miss.correct, miss.reason, miss.eligible], [false, 'power_of_ten', true]);
  });

  test('after a miss: one targeted question, a reply moves it on, a stale reply is refused, the miss limit explains with no call', () => {
    const open = step('feedback-open').body;
    assert.equal(open.status, 'open');
    assert.ok(open.question && open.verdict && open.token);
    assert.equal(open.workedExplanation, null, 'the solution stays out of the question');
    const next = step('feedback-reply-incorrect').body;
    assert.deepEqual([next.status, next.turn], ['open', 1]);
    assert.deepEqual([step('feedback-reply-stale').status, step('feedback-reply-stale').body.error], [409, 'stale_turn']);
    const done = step('feedback-reply-unsure-limit').body;
    assert.deepEqual([done.status, done.token, done.question], ['explained', null, null]);
    assert.match(done.workedExplanation, /4 mol H₂O/);
  });

  test('"Report a problem" takes the practice surface and the item id', () => {
    assert.deepEqual([step('report-item').status, step('report-item').body.ok], [200, true]);
  });

  test('"Practice this" on a live calculus card: −6x sin(3x²) only appears after grading', () => {
    const item = step('practice-this').body.items[0];
    assert.equal(item.question, CALC_ITEM.item.question);
    assert.equal(item.choices.find((c) => c.id === 'b').label, CALC_ITEM.expect.key, 'the recorded request taps the keyed choice');
    const g = step('grade-calculus-correct').body.results[0];
    assert.deepEqual([g.correct, g.eligible, g.solution.label], [true, true, CALC_ITEM.expect.key]);
  });

  test('Merc was wrong: the card finishes invalidated, no miss, no practice offer', () => {
    const s = state('merc-wrong-reply');
    assert.deepEqual([s.status, s.invalidated, s.practiceOffer], ['finished', true, null]);
  });

  test('cannot_generate (said twice) is final; invalid_result is retryable; neither invents an item', () => {
    assert.deepEqual([step('items-cannot-generate').status, step('items-cannot-generate').body.error], [422, 'cannot_generate']);
    assert.equal(step('items-cannot-generate').body.retryable, false);
    assert.deepEqual([step('items-invalid-result').status, step('items-invalid-result').body.error], [422, 'invalid_result']);
    assert.equal(step('items-invalid-result').body.retryable, true);
  });
});
