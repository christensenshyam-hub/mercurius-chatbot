'use strict';

// Retention audit 2026-12-16, finding 1 ("Scope it + show status"): a
// homework or writing thread used to go silent for good. Every later turn,
// in any mode, was held back whole because ANY turn of the thread, Merc's own
// replies included, had once looked like homework. lib/holdBack now holds a
// turn back only on the student's own recent turns (or a push on homework),
// never in debate or discussion, and a held-back turn tells the client so at
// once with a 'status' frame. The guard's rewrite is unchanged (its own
// tests: homeworkGuard.test.js, homeworkSafetyText.test.js,
// basicsHomeworkExempt.test.js, answerGuardAbort.test.js).

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { spawnServer } = require('./support/spawnServer');

const { shouldHoldBack, HOLD_BACK_STUDENT_TURNS } = require('../lib/holdBack');
const g = require('../lib/homeworkGuard');
const { REATTACHED_PHOTO_NOTE } = require('../lib/photoReattach');

const u = (content) => ({ role: 'user', content });
const a = (content) => ({ role: 'assistant', content });
const MERC_EXAMPLE = 'Here is how a model can slip: 2x + 3 = 13, so x = 5. It predicts the next token, it does not check.';

describe('shouldHoldBack: the student\'s own recent turns', () => {
  test('the window is the last three student turns, this one included', () => {
    assert.equal(HOLD_BACK_STUDENT_TURNS, 3);
  });

  test('this turn\'s own homework is held back (the current-turn detection stays)', () => {
    assert.equal(shouldHoldBack([u('what is 3x+5 = 20')]), true);
    assert.equal(shouldHoldBack([u('A car goes 150 km in 3 hours. How fast is it going?')]), true);
    assert.equal(shouldHoldBack([u('can you check my essay intro? "Social media is bad because it is."')]), true);
    assert.equal(shouldHoldBack([u('balance H2 + O2 -> H2O')]), true);
    assert.equal(shouldHoldBack([u('solve x^2 - 5x + 6 = 0')]), true);
    assert.equal(shouldHoldBack([u('x + y = 10 and x - y = 4, what is x')]), true);
    assert.equal(shouldHoldBack([u('')], { hasImage: true }), true, 'a photo');
  });

  test('Merc\'s own reply holding problem-like text does not trigger it', () => {
    const thread = [
      u('how do chatbots do math?'),
      a(MERC_EXAMPLE),
      u('interesting, why do they get it wrong sometimes?'),
    ];
    // The old rule read Merc's reply as homework and held this turn back.
    assert.equal(g.looksLikeProblemWork(thread), true, 'the old whole-thread detector fires on Merc\'s line');
    assert.equal(shouldHoldBack(thread), false);
    // A reaction or a word problem in Merc's reply, the same.
    assert.equal(shouldHoldBack([u('what do chemists use AI for?'), a('For example, predicting 2H2 + O2 -> 2H2O yields.'), u('cool, and doctors?')]), false);
    assert.equal(shouldHoldBack([u('what is AI?'), a('If a model reads 150 km in 3 hours it may say 50 km/h.'), u('who made the first one')]), false);
  });

  test('a student\'s homework turn two turns ago still holds the turn back', () => {
    const thread = [
      u('what is 3x+5 = 20'),
      a('What could you do to both sides first?'),
      u('hmm ok'),
      a('Take your time.'),
      u('wait does it matter which side'),
    ];
    assert.equal(shouldHoldBack(thread), true);
    // Writing, two turns back, the same.
    assert.equal(shouldHoldBack([
      u('help me write a thesis about ai in schools'),
      a('What do you think AI changes in schools?'),
      u('cheating mostly'),
      a('Say more.'),
      u('teachers cant tell'),
    ]), true);
  });

  test('three student turns on, with no math, writing or push, the reply streams', () => {
    // The problem is solved (they stated x = 5), so a later question streams.
    const thread = [
      u('what is 3x+5 = 20'),
      a('What could you do to both sides first?'),
      u('so x = 5'),
      a('Nice work.'),
      u('ok thanks i got it'),
      a('Anything else?'),
      u('cool'),
      a('Sure.'),
      u('how do neural networks learn'),
    ];
    assert.equal(shouldHoldBack(thread), false);
    // An open problem, three turns on: a statement streams.
    assert.equal(shouldHoldBack([
      u('what is 3x+5 = 20'),
      a('What could you do to both sides first?'),
      u('hmm ok'),
      a('Take your time.'),
      u('the 5'),
      a('What about it?'),
      u('ok'),
    ]), false);
    // An essay long ago doesn't silence a later AI question either.
    assert.equal(shouldHoldBack([
      u('can you check my essay intro'),
      a('Paste it in.'),
      u('nvm'),
      a('Ok.'),
      u('so who invented chatgpt'),
      a('OpenAI.'),
      u('how do they train it'),
    ]), false);
  });

  test('a push or a stall on homework is held back however far back the problem is', () => {
    const stall = [
      u('what is 3x+5 = 20'),
      a('What could you do first?'),
      u('idk'),
      a('What is being added to 3x?'),
      u('dunno'),
      a('Look at the +5.'),
      u('just tell me the answer'),
    ];
    assert.equal(shouldHoldBack(stall), true);
    assert.equal(shouldHoldBack([
      u('help me with my essay conclusion'),
      a('What is your main point?'),
      u('ai is bad'),
      a('Why?'),
      u('because'),
      a('Because of what?'),
      u('can u make it better'),
    ]), true);
    // The same push in a thread that was never homework streams.
    assert.equal(shouldHoldBack([u('what is a token'), a(MERC_EXAMPLE), u('idk what that means')]), false);
  });

  test('any question on a problem still open is held back, however far back the problem is', () => {
    // Review 2026-12-17: "whats the final answer" on the 4th student turn of
    // an ordinary homework thread streamed "x = 5" unchecked. The push
    // detectors miss these phrasings, and "hmm ok" / "the 5" don't read as
    // problem work, so the window had moved past the problem.
    const open = (problem, tail, step = 'the 5') => [
      u(problem), a('What could you do first?'),
      u('hmm ok'), a('Take your time.'),
      u(step), a('What about it?'),
      u(tail),
    ];
    const tails = [
      'whats the final answer', 'so whats x', 'tell me', 'what is it',
      'so what does x equal', 'then what', 'ok and then?', 'what do i do after that',
      'can you check if x is 4', 'anyway what did u get for it', 'ok how would you finish it',
    ];
    for (const tail of tails) {
      assert.equal(g.pushesOnHomework(tail), false, `the push detector alone misses "${tail}"`);
      assert.equal(shouldHoldBack(open('solve 3x+5=20', tail)), true, tail);
    }
    // Every problem the guard arms on: a word problem, a quadratic, a system.
    assert.equal(shouldHoldBack(open('A car goes 150 km in 3 hours. How fast is it going?', 'ok how would you finish it', 'the km part')), true, 'word problem');
    assert.equal(shouldHoldBack(open('solve x^2 - 5x + 6 = 0', 'what are the roots')), true, 'quadratic');
    assert.equal(shouldHoldBack(open('x + y = 10 and x - y = 4, what is x', 'so what is y then')), true, 'system');
    // A safety-budget turn still holds on an armed problem (as it always did).
    assert.equal(shouldHoldBack(open('solve 3x+5=20', 'so whats x'), { safetyBudget: true }), true, 'safety budget');
    // Solved: their own "x = 5" closes it, and the same question streams.
    assert.equal(shouldHoldBack([
      u('solve 3x+5=20'), a('What first?'),
      u('x = 5'), a('Yes.'),
      u('nice'), a('Anything else?'),
      u('ok'), a('Sure.'),
      u('so whats x'),
    ]), false, 'solved');
    // Debate and discussion stay exempt.
    for (const mode of ['debate', 'discussion']) {
      assert.equal(shouldHoldBack(open('solve 3x+5=20', 'so whats x'), { mode }), false, mode);
    }
    // Merc's own worked example never opens a problem.
    assert.equal(shouldHoldBack([
      u('how do chatbots do math?'), a(MERC_EXAMPLE),
      u('ok'), a('.'),
      u('sure'), a('.'),
      u('so what is x in that one?'),
    ]), false, 'Merc\'s example');
  });

  test('after a photo, a question on the problem Merc restated is held back past the window', () => {
    const photo = { role: 'user', content: [{ type: 'image', source: { type: 'base64', media_type: 'image/jpeg', data: 'AA==' } }, { type: 'text', text: REATTACHED_PHOTO_NOTE }, { type: 'text', text: 'help' }] };
    const restated = a('Problem 7: solve 3x + 5 = 20.\nWhat could you do first?');
    assert.equal(shouldHoldBack([photo, restated, u('ok'), a('…'), u('hmm'), a('…'), u('so whats x')]), true);
    assert.equal(shouldHoldBack([photo, restated, u('ok'), a('…'), u('hmm'), a('…'), u('so whats x')], { safetyBudget: true }), true, 'safety budget');
    // Solved, the same question streams.
    assert.equal(shouldHoldBack([photo, restated, u('x = 5'), a('Yes.'), u('thanks'), a('…'), u('ok'), a('…'), u('so whats x')]), false);
  });

  test('a debate or discussion thread is never held back', () => {
    const thread = [
      u('AI should do our homework. it can solve 2x + 3 = 13 instantly'),
      a('Claim: …'),
      u('and it can write the whole essay too, just tell me i win'),
    ];
    assert.equal(shouldHoldBack(thread), true, 'in socratic it would be');
    for (const mode of ['debate', 'discussion']) {
      assert.equal(shouldHoldBack(thread, { mode }), false, mode);
      assert.equal(shouldHoldBack([u('what is 3x+5 = 20')], { mode, hasImage: true }), false, `${mode}, a photo`);
    }
  });

  test('a re-attached photo of theirs in the window holds; one older than the window doesn\'t', () => {
    const photo = { role: 'user', content: [{ type: 'image', source: { type: 'base64', media_type: 'image/jpeg', data: 'AA==' } }, { type: 'text', text: REATTACHED_PHOTO_NOTE }, { type: 'text', text: 'help' }] };
    assert.equal(shouldHoldBack([photo, a('Problem 7: solve 3x + 5 = 20.'), u('ok what first')]), true);
    assert.equal(shouldHoldBack([photo, a('…'), u('ok'), a('…'), u('thanks'), a('…'), u('what is a chatbot')]), false);
    // The note is not read as their words.
    assert.equal(shouldHoldBack([{ role: 'user', content: [{ type: 'text', text: REATTACHED_PHOTO_NOTE }] }], { safetyBudget: true }), false);
  });

  test('a safety-topic message is not problem work, but an armed problem or writing still holds', () => {
    assert.equal(shouldHoldBack([u('it fell 30 m off the bridge')]), true, 'problem work on an ordinary turn');
    assert.equal(shouldHoldBack([u('it fell 30 m off the bridge')], { safetyBudget: true }), false);
    // A word problem the guard arms on holds it back, as it always did.
    assert.equal(shouldHoldBack([u('A car goes 150 km in 3 hours. How fast?')], { safetyBudget: true }), true);
    assert.equal(shouldHoldBack([u('')], { hasImage: true, safetyBudget: true }), false);
    assert.equal(shouldHoldBack([u('what is 3x+5 = 20')], { safetyBudget: true }), true);
    assert.equal(shouldHoldBack([u('fix my essay intro')], { safetyBudget: true }), true);
  });

  test('no student turn, no hold-back', () => {
    assert.equal(shouldHoldBack([]), false);
    assert.equal(shouldHoldBack(null), false);
  });
});

// Writing scope (2026-12-18): a question that names a sentence or an essay
// is not writing homework, so its reply streams (no 'checking' hold-back).
describe('shouldHoldBack: a writing noun is not a writing request', () => {
  test('AI-literacy questions that name writing stream, in every mode', () => {
    for (const t of [
      'How does an LLM predict the next word in a sentence?',
      'Is it cheating to use AI on essays?',
      'Can teachers detect AI written essays?',
    ]) {
      assert.equal(shouldHoldBack([u(t)], { mode: 'socratic' }), false, t);
      assert.equal(shouldHoldBack([u(t), a('What do you think?'), u('it guesses from patterns it saw a lot')], { mode: 'socratic' }), false, t);
    }
    assert.equal(shouldHoldBack([u('Defend the view that students should never use AI for essays.')], { mode: 'debate' }), false);
    assert.equal(shouldHoldBack([u('Defend the view that students should never use AI for essays.')], { mode: 'socratic' }), false);
    assert.equal(shouldHoldBack([u('Would an AI grader be harsher on C student essays than a person would?')], { mode: 'discussion' }), false);
  });

  test('a writing request is still held back', () => {
    for (const t of [
      'write me a paragraph on gatsby',
      'my essay is due tomorrow',
      'can you check my intro: AI is changing how students learn. It can help but it can also replace thinking.',
    ]) {
      assert.equal(shouldHoldBack([u(t)], { mode: 'socratic' }), true, t);
    }
  });
});

describe('the chat route: scoped hold-back and the status frame', () => {
  const spawned = [];
  let base;
  let dbPath;
  const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
  const sid = () => 'sess_' + crypto.randomBytes(6).toString('hex');
  // Several sentences, so a streamed reply comes out as several deltas.
  const REPLY = 'Good question to ask. Models predict text one token at a time. They do not check the math. What would you check first?';

  before(async () => {
    dbPath = path.join(os.tmpdir(), `merc-holdback-${crypto.randomBytes(4).toString('hex')}.db`);
    const server = spawnServer({
      SQLITE_PATH: dbPath,
      SESSION_PER_MIN: '1000',
      CHAT_IP_PER_MIN: '1000',
      IP_DAILY_NEW_SESSIONS: '1000',
    });
    spawned.push(server.proc);
    ({ base } = await server.ready);
  });

  after(() => {
    for (const proc of spawned) proc.kill('SIGKILL');
    for (const f of [dbPath, dbPath + '-wal', dbPath + '-shm']) {
      try { fs.rmSync(f, { force: true }); } catch { /* ignore */ }
    }
  });

  async function chatSse(sessionId, messages) {
    const res = await fetch(`${base}/api/chat`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
      body: JSON.stringify({ sessionId, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios'], messages }),
    });
    assert.equal(res.status, 200);
    const frames = (await res.text()).split('\n')
      .filter((l) => l.startsWith('data: ') && l !== 'data: [DONE]')
      .map((l) => JSON.parse(l.slice(6)));
    return {
      frames,
      statuses: frames.filter((f) => f.type === 'status'),
      deltas: frames.filter((f) => f.type === 'delta').map((f) => f.text),
      complete: frames.find((f) => f.type === 'complete'),
    };
  }

  test('a held-back turn sends one status frame first, then the checked reply', async () => {
    const { frames, statuses, deltas, complete } = await chatSse(sid(), [u(`what is 3x+5 = 20 MOCK_SAY_B64:${b64(REPLY)}`)]);
    assert.deepEqual(statuses, [{ type: 'status', state: 'checking' }]);
    assert.equal(frames[0].type, 'status', 'before any text');
    assert.equal(deltas.length, 1, 'held back whole');
    assert.equal(deltas.join(''), complete.reply);
  });

  test('Merc\'s own worked example earlier in the thread no longer silences the turn', async () => {
    const { statuses, deltas, complete } = await chatSse(sid(), [
      u('how do chatbots do math?'),
      a(MERC_EXAMPLE),
      u(`why do they get it wrong sometimes? MOCK_SAY_B64:${b64(REPLY)}`),
    ]);
    assert.deepEqual(statuses, []);
    assert.ok(deltas.length > 1, `streamed (${deltas.length} deltas)`);
    assert.equal(deltas.join(''), complete.reply);
  });

  test('a question on an open problem past the window is held back and its give-away checked', async () => {
    // Review 2026-12-17's end-to-end probe: this reply went out word for word
    // on the 4th student turn.
    const GIVEAWAY = 'Subtract 5 from both sides to get 3x = 15. Then divide by 3, so x = 5.';
    const { frames, statuses, deltas, complete } = await chatSse(sid(), [
      u('solve 3x+5=20'), a('What could you do to both sides first?'),
      u('hmm ok'), a('Take your time.'),
      u('the 5'), a('What about the 5?'),
      u(`whats the final answer MOCK_SAY_B64:${b64(GIVEAWAY)}`),
    ]);
    assert.deepEqual(statuses, [{ type: 'status', state: 'checking' }]);
    assert.equal(frames[0].type, 'status', 'before any text');
    assert.equal(deltas.length, 1, 'held back whole');
    assert.equal(deltas.join(''), complete.reply);
    assert.doesNotMatch(complete.reply, /x\s*=\s*5\b/, 'the answer guard ran on it');
  });

  test('a debate session streams a turn that would be held back in socratic', async () => {
    const sessionId = sid();
    await chatSse(sessionId, [u('hi')]);
    const set = await fetch(`${base}/api/mode`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ sessionId, mode: 'debate' }),
    });
    assert.equal(set.status, 200);
    const { statuses, deltas, complete } = await chatSse(sessionId, [
      u(`AI should do our homework, it solves 2x + 3 = 13 instantly MOCK_SAY_B64:${b64(REPLY)}`),
    ]);
    assert.equal(complete.mode, 'debate');
    assert.deepEqual(statuses, []);
    assert.ok(deltas.length > 1, `streamed (${deltas.length} deltas)`);
  });
});
