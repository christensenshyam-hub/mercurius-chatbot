'use strict';

// Wire transcript of what happens inside a card (docs/r2-fixes/
// CONTRACT-PASS2-3.md section 1): right at step 1; wrong then right; not sure
// then wrong; help that leaves the card open and help that resolves it; a
// chat directive beside an open card. Mock model, invented questions.
//
// The recording (tests/fixtures/spec-r2/wire/cards-transcript.json) is what
// the Swift tests replay. Re-record with SPEC_R2_WIRE_RECORD=1. Its shape is
// the other transcripts' (tests/fixtures/spec-r2/README.md).

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');

const RECORD = process.env.SPEC_R2_WIRE_RECORD === '1';
const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const TRANSCRIPT = path.join(FIX, 'wire', 'cards-transcript.json');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));
const CHEM = fixture('followup-chemistry.json');
const CALC = fixture('followup-calculus.json');

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const json64 = (o) => b64(JSON.stringify(o));
const uuid = () => crypto.randomUUID().toUpperCase();

const CHEM_Q = `${CHEM.question} MOCK_STEP2_B64:${json64(CHEM.stepTwo)} MOCK_SAY_B64:${b64(CHEM.card)}`;
const CALC_Q = `${CALC.question} MOCK_STEP2_B64:${json64(CALC.stepTwo)} MOCK_SAY_B64:${b64(CALC.card)}`;
const HELP_TEXT = 'Think of sandwiches: with ten slices of bread and two slices of cheese, the cheese runs out first, so more bread makes no more sandwiches.';
// A card with something to work out: "Show steps" is allowed on it.
const NUMERIC_CARD = {
  fit: 'ask', item_type: 'numeric',
  question: 'With 3 mol of O2 and still 5 mol of H2, how much water forms?',
  option_a: '5 mol', option_b: '6 mol', option_c: '8 mol', option_d: null, key: 'a',
  why: 'The hydrogen runs out first, and each mole of it makes one mole of water.',
  misconception_a: null, misconception_b: 'Takes the oxygen as the limit', misconception_c: 'Adds the two amounts', misconception_d: null,
  answer_expression: '5 * 2 / 2', answer_unit: 'mol',
  subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find the yield when two amounts are known.',
};
const WATER_Q = `How much water do 5 mol H2 and 2 mol O2 make? MOCK_HELP_B64:${b64('Hydrogen first: 5 mol of it makes 5 mol of water.\nThe oxygen could make 6 mol, so hydrogen is the limit.\nThe result is 5 mol.')} MOCK_CARD_B64:${json64(NUMERIC_CARD)}`;
const SIMPLE_Q = `${CHEM.question} MOCK_HELP_B64:${b64(HELP_TEXT)} MOCK_SAY_B64:${b64(CHEM.card)}`;
const STEPS_TEXT = 'Show me the steps.';

// `card` names the step that opened the card, `tap` the option's label
// ('unsure' for "I'm not sure"). The recording holds the option's id.
const STEPS = [
  { name: 'right-first', send: CHEM_Q },
  { name: 'right-first-tap', card: 'right-first', tap: 'Stay the same' },
  { name: 'wrong-right', send: CALC_Q },
  { name: 'wrong-right-tap-1', card: 'wrong-right', tap: 'x³' },
  { name: 'wrong-right-tap-2', card: 'wrong-right', tap: 'It drops by one' },
  { name: 'unsure-wrong', send: CHEM_Q },
  { name: 'unsure-wrong-tap-1', card: 'unsure-wrong', tap: 'unsure' },
  { name: 'unsure-wrong-tap-2', card: 'unsure-wrong', tap: 'Hydrogen' },
  { name: 'unsure-wrong-tap-3', card: 'unsure-wrong', tap: 'unsure' },
  { name: 'help-open', send: SIMPLE_Q },
  { name: 'help-open-steps', card: 'help-open', help: 'show_steps' },
  { name: 'help-open-simply', card: 'help-open', help: 'explain_simply' },
  { name: 'help-open-tap', card: 'help-open', tap: 'Stay the same' },
  { name: 'help-resolves', send: WATER_Q },
  { name: 'help-resolves-steps', card: 'help-resolves', help: 'show_steps' },
  { name: 'help-resolves-tap-late', card: 'help-resolves', tap: '5 mol', stale: true },
  { name: 'directive-reveals', send: WATER_Q },
  { name: 'directive-reveals-steps', card: 'directive-reveals', directive: 'show_steps', says: 'Hydrogen is the limit here.\n\nWith 3 mol of O2 the water comes to 5 mol, the same as before.' },
];

let server;
const files = [];
before(async () => {
  const dbPath = path.join(os.tmpdir(), `merc-cardwire-${crypto.randomBytes(4).toString('hex')}.db`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`);
  const s = spawnServer({
    SQLITE_PATH: dbPath, USE_UNIFIED_PROMPT: '1', COACH_ENABLED: '1', COACH_SECRET: 'wire-contract-test-secret',
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000',
  });
  server = { base: (await s.ready).base, proc: s.proc };
});
after(() => {
  try { server.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

/** The frames of a stream, its text as one delta. */
async function readSse(res) {
  const out = [];
  for (const block of (await res.text()).split('\n\n').map((b) => b.trim())) {
    if (!block.startsWith('data: ')) continue;
    const f = block === 'data: [DONE]' ? '[DONE]' : JSON.parse(block.slice(6));
    const last = out[out.length - 1];
    if (f.type === 'delta' && last && last.type === 'delta') last.text += f.text;
    else out.push(f);
  }
  return out;
}

async function walk() {
  const sessionId = uuid();
  const names = new Map([[sessionId, '{{sid}}']]);
  const counts = {};
  const KIND = { messageId: 'mid', replyMessageId: 'mid', cardId: 'cid', token: 'tok', submissionId: 'sub', requestId: 'rid' };
  // Every id becomes a placeholder, in requests and responses alike.
  const hide = (v, key) => {
    if (Array.isArray(v)) return v.map((x) => hide(x));
    if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, hide(x, k)]));
    if (typeof v !== 'string') return v;
    if (key === 'requestId') return '{{rid}}';
    if (!names.has(v) && KIND[key]) names.set(v, `{{${KIND[key]}:${counts[KIND[key]] = (counts[KIND[key]] || 0) + 1}}}`);
    return names.get(v) || v;
  };
  const cards = new Map(); // opening step → where its card is
  const steps = [];
  for (const s of STEPS) {
    const card = cards.get(s.card);
    const at = card && { messageId: card.messageId, cardId: card.cardId, turn: card.turn, submissionId: uuid(), token: card.token };
    const choice = s.tap && (s.tap === 'unsure' ? { id: 'unsure' } : card.choices.find((c) => c.label === s.tap));
    const requestId = uuid();
    let route = '/api/chat';
    let client;
    let request;
    if (s.help) {
      route = '/api/coach/help';
      client = { action: 'helpInCard', card: s.card, kind: s.help };
      request = { sessionId, requestId, coach: at, kind: s.help };
    } else {
      const text = s.send || (s.says ? `${STEPS_TEXT} MOCK_SAY_B64:${b64(s.says)}` : s.tap === 'unsure' ? "I'm not sure." : s.tap);
      client = s.send ? { action: 'send' } : s.directive ? { action: 'directive', directive: s.directive, card: s.card } : { action: s.stale ? 'staleReply' : 'answerCard', card: s.card, choiceId: choice.id };
      const messages = [...(card ? card.history : []), { role: 'user', content: text }];
      request = {
        messages, sessionId, responseMode: s.send ? 'concise' : 'balanced', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], requestId, tutoring: 'answer_first',
        ...(s.directive ? { directive: s.directive, openCard: at } : {}),
        ...(choice ? { coach: { ...at, choiceId: choice.id } } : {}),
      };
    }
    const res = await fetch(`${server.base}${route}`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', Accept: s.help ? 'application/json' : 'text/event-stream' }, body: JSON.stringify(request),
    });
    const got = s.help ? await res.json() : await readSse(res);
    steps.push({ name: s.name, method: 'POST', path: route, client, request: hide(request), status: res.status, ...(s.help ? { body: hide(got) } : { frames: hide(got) }) });

    const frames = s.help ? [] : got;
    const complete = frames.find((f) => f.type === 'complete');
    if (s.send) {
      const coach = frames.find((f) => f.type === 'coach');
      cards.set(s.name, {
        messageId: coach.messageId, cardId: coach.card.cardId, turn: 0, token: coach.token, choices: coach.card.choices,
        history: [{ role: 'user', content: s.send }, { role: 'assistant', content: complete.reply }],
      });
    } else {
      const state = s.help ? got.coach_state : frames.find((f) => f.type === 'coach_state');
      // The late tap is a phone that never heard of the help.
      if (state && state.status === 'open') Object.assign(card, { turn: state.turn, token: state.token, choices: state.choices || card.choices });
      if (complete) card.history = [...request.messages, { role: 'assistant', content: complete.reply }];
    }
  }
  return {
    description: 'What happens inside a card: taps answered by code, the smaller question, help, and a directive beside an open card. Mock model, invented questions. Recorded by tests/specR2CardWireContract.test.js; replayed by the Swift tests. Never production data.',
    placeholders: {
      '{{sid}}': 'the session id (client)',
      '{{rid}}': "this step's requestId (client-minted UUID, echoed)",
      '{{sub:N}}': 'a client-minted submissionId (UUID)',
      '{{mid:N}}': 'a server-minted messageId',
      '{{cid:N}}': 'a server-minted cardId',
      '{{tok:N}}': 'a server-signed card token (sent back with the next reply)',
    },
    steps,
  };
}

describe('Card wire transcript (server side of the iOS contract)', () => {
  let recorded;
  before(async () => { recorded = await walk(); });

  test(RECORD ? 'records the transcript' : 'the server sends exactly the recorded transcript', () => {
    if (RECORD) {
      fs.writeFileSync(TRANSCRIPT, `${JSON.stringify(recorded, null, 2)}\n`);
      return;
    }
    const committed = JSON.parse(fs.readFileSync(TRANSCRIPT, 'utf8'));
    assert.deepEqual(recorded.steps.map((s) => s.name), committed.steps.map((s) => s.name));
    committed.steps.forEach((s, i) => assert.deepEqual(recorded.steps[i], s, `step ${s.name} differs from the transcript (re-record with SPEC_R2_WIRE_RECORD=1, then run the Swift tests)`));
  });

  const step = (name) => recorded.steps.find((s) => s.name === name);
  const frame = (name, type) => step(name).frames.find((f) => f.type === type);
  const state = (name) => frame(name, 'coach_state');
  const said = (name) => frame(name, 'complete').reply;
  const kinds = (name) => step(name).frames.map((f) => f.type || f);
  const FIRST = { chem: 'The oxygen is all used up, so the extra hydrogen has nothing to react with.', calc: 'The derivative of x³ is 3x², and the chain rule puts it in front of the cosine.' };

  test('every tap has today\'s frames; its text is the delta and asks nothing', () => {
    for (const s of recorded.steps.filter((x) => x.client.action === 'answerCard' && x.name !== 'unsure-wrong-tap-3')) {
      assert.deepEqual(kinds(s.name), ['delta', 'answer_done', 'coach_state', 'complete', '[DONE]'], s.name);
      assert.equal(frame(s.name, 'delta').text, said(s.name), s.name);
      assert.ok(!said(s.name).includes('?'), s.name);
      assert.equal(state(s.name).pick.choiceId, s.client.choiceId, s.name);
    }
  });

  test('right at step 1: the reason, a first-try resolution, an offer', () => {
    const cs = state('right-first-tap');
    assert.deepEqual([said('right-first-tap'), cs.turn, cs.status, cs.step, cs.pick.result], [FIRST.chem, 1, 'finished', undefined, 'correct']);
    const { correctChoiceId, ...rest } = cs.resolution;
    assert.equal(correctChoiceId, cs.pick.choiceId);
    assert.deepEqual(rest, { by: 'student', outcome: 'correct', correctLabel: 'Stay the same', why: FIRST.chem, checked: false, firstTry: true });
    assert.equal(cs.practiceOffer.skill.skill, 'Limiting reactants');
  });

  test('wrong, then right: step two in the same card; then both questions in the resolution', () => {
    const one = state('wrong-right-tap-1');
    assert.match(said('wrong-right-tap-1'), /^Not quite: /);
    assert.deepEqual([one.turn, one.status, one.step, one.pick.result, one.prompt, one.resolution, one.practiceOffer], [1, 'open', 2, 'incorrect', CALC.stepTwo.prompt, undefined, null]);
    const two = state('wrong-right-tap-2');
    assert.deepEqual([two.cardId, two.turn, two.status, two.pick.result], [one.cardId, 2, 'finished', 'correct']);
    assert.deepEqual([two.resolution.outcome, two.resolution.firstTry, two.resolution.correctLabel, two.resolution.first.correctLabel, two.resolution.first.why], ['correct', false, 'It drops by one', '3x²', FIRST.calc]);
  });

  test('not sure, then wrong: a neutral line, then both reasons; a third reply is refused', () => {
    assert.deepEqual([state('unsure-wrong-tap-1').status, state('unsure-wrong-tap-1').pick.result], ['open', 'unsure']);
    const cs = state('unsure-wrong-tap-2');
    assert.deepEqual([cs.status, cs.pick.result, cs.resolution.by, cs.resolution.outcome], ['explained', 'incorrect', 'student', 'explained']);
    assert.equal(said('unsure-wrong-tap-2'), `${CHEM.stepTwo.why}\n\n${FIRST.chem}`);
    assert.ok(cs.practiceOffer);
    assert.ok(frame('unsure-wrong-tap-3', 'error'));
  });

  test('help: no steps for a card with nothing to work out; an explanation leaves it open but it is no longer a first try', () => {
    assert.deepEqual([step('help-open-steps').status, step('help-open-steps').body.error], [400, 'not_for_this_card']);
    const { status, body } = step('help-open-simply');
    assert.deepEqual([status, body.text, body.checked, body.resolved, body.coach_state.status, body.coach_state.turn], [200, HELP_TEXT, false, false, 'open', 0]);
    assert.deepEqual([state('help-open-tap').status, state('help-open-tap').resolution.firstTry], ['finished', false]);
  });

  test('help that works the question out resolves the card first; a late tap is refused', () => {
    const { status, body } = step('help-resolves-steps');
    assert.deepEqual([status, body.resolved, body.checked], [200, true, false]);
    const { by, outcome, correctLabel, firstTry } = body.coach_state.resolution;
    assert.deepEqual([body.coach_state.status, by, outcome, correctLabel, firstTry], ['explained', 'merc', 'explained', '5 mol', false]);
    assert.equal(frame('help-resolves-tap-late', 'error').code, 'stale_turn');
  });

  test('a directive whose text gives the open card away: the card is resolved by Merc after answer_done', () => {
    assert.deepEqual(kinds('directive-reveals-steps'), ['delta', 'answer_done', 'coach', 'coach_state', 'complete', '[DONE]']);
    const cs = state('directive-reveals-steps');
    assert.deepEqual([cs.cardId, cs.status, cs.resolution.by], [frame('directive-reveals', 'coach').card.cardId, 'explained', 'merc']);
  });

  test('no frame of an open card holds its key or its reason', () => {
    for (const s of recorded.steps) {
      const open = [...(s.frames || []), ...(s.body && s.body.coach_state ? [s.body.coach_state] : [])].filter((f) => f.status === 'open');
      for (const f of open) assert.ok(!/"(key|why|misconceptions?|correct\w*)"/.test(JSON.stringify(f)), s.name);
    }
  });
});
