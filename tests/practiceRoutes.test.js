'use strict';

// Spec R2 Pass 2, end to end: POST /api/practice/items, /grade, /feedback
// (docs/spec-r2/API.md "Practice") on the real server with ANTHROPIC_MOCK=1.
// Model replies come from the mock's practice branches or are scripted with
// MOCK_PRACTICE_B64 / MOCK_PRACTICE_REPAIR_B64 / MOCK_FEEDBACK_B64. Synthetic
// data only.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));
const CHEM = fixture('practice-chem-6h2-5o2.json');
const CALC = fixture('practice-calc-cos3x2.json');

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const sid = () => `pr_${crypto.randomBytes(12).toString('hex')}`;
const rid = () => crypto.randomUUID();
const MATH = { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply two whole numbers.' };
const item = (o = {}) => ({ responseType: 'numeric', question: 'What is 7 times 8?', answer: { value: 56, unit: '' }, explanation: '7 × 8 = 56.', ...o });
// The model saying it can't (the mock fills in the reply's own fields: written
// out they no longer fit the source's 600 characters).
const CANNOT = { status: 'cannot_generate' };
const script = (first, repair) => [
  first ? `MOCK_PRACTICE_B64:${b64(JSON.stringify(first))}` : '',
  repair ? `MOCK_PRACTICE_REPAIR_B64:${b64(JSON.stringify(repair))}` : '',
].filter(Boolean).join(' ');

// The mock takes turns between its chemistry items: this scripts the fixture's
// (6 mol H₂O) for the tests that grade it. No hint: the field is 600 characters.
const { hint: _hint, ...CHEM_ITEM } = CHEM.item;
const CHEM_SOURCE = { q: `${CHEM.source} ${script({ items: [CHEM_ITEM] })}` };

const servers = {};
const files = [];

async function boot(name, env) {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-practice-${name}-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-practice-${name}-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const s = spawnServer({
    SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile,
    SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', ...env,
  });
  const { base } = await s.ready;
  return { name, base, proc: s.proc, dbPath, captureFile };
}

before(async () => {
  const list = await Promise.all([
    boot('on', {}),
    boot('off', { COACH_ENABLED: '0' }),
    boot('quota', { SESSION_DAILY_CHAT_TURNS: '1' }),
  ]);
  for (const s of list) servers[s.name] = s;
});

after(() => {
  for (const s of Object.values(servers)) { try { s.proc.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

async function post(server, route, payload) {
  const res = await fetch(`${server.base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
  return { status: res.status, json: await res.json() };
}
function captures(server) {
  if (!fs.existsSync(server.captureFile)) return [];
  return fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
}
const callsWith = (server, marker) => captures(server).filter((c) => JSON.stringify(c.messages).includes(marker));
const items = (server, sessionId, o = {}) => post(server, '/api/practice/items', { sessionId, skill: MATH, count: 1, ...o });
const gradeOne = (server, sessionId, it, response, extra = {}) => post(server, '/api/practice/grade', {
  sessionId, submissions: [{ itemToken: it.itemToken, submissionId: rid(), response, ...extra }],
}).then((r) => r.json.results[0]);
const feedback = (server, sessionId, it, response, extra = {}) => post(server, '/api/practice/feedback', { sessionId, itemToken: it.itemToken, response, turn: 0, ...extra });

describe('rollout', () => {
  test('COACH_ENABLED=0: every practice route is 503 coach_disabled', async () => {
    const s = sid();
    for (const [route, payload] of [
      ['/api/practice/items', { sessionId: s, skill: MATH }],
      ['/api/practice/grade', { sessionId: s, submissions: [{ itemToken: 's1.AAAAAAAAAAAAAAAAAAAAAAAA', submissionId: rid(), response: { text: '6' } }] }],
      ['/api/practice/feedback', { sessionId: s, itemToken: 's1.AAAAAAAAAAAAAAAAAAAAAAAA', response: { text: '6' }, turn: 0 }],
    ]) {
      const r = await post(servers.off, route, payload);
      assert.deepEqual([r.status, r.json.error], [503, 'coach_disabled'], route);
    }
    assert.equal(captures(servers.off).length, 0);
  });
});

describe('POST /api/practice/items', () => {
  test('a brand-new session with no chat history gets a fresh item ("chat too short" never applies)', async () => {
    const s = sid();
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CHEM.skill, source: { q: CHEM.source } });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.items.length, 1);
    assert.equal(r.json.short, false);
    const it = r.json.items[0];
    assert.deepEqual([it.origin, it.responseType, it.unit, it.genVersion], ['practice', 'numeric', 'mol H₂O', 1]);
    assert.match(it.itemToken, /^s1\./);
    const text = JSON.stringify(r.json);
    for (const hidden of ['hydrogen is limiting', 'runs out first', '"answer"', 'correctId', 'explanation', 'hint']) assert.ok(!text.includes(hidden), hidden);
    // The call read no history: one user message, the skill as quoted material.
    const call = callsWith(servers.on, 'Limiting reactants').pop();
    assert.equal(call.messages.length, 1);
    assert.match(call.messages[0].content, /<skill>[\s\S]*Limiting reactants[\s\S]*<\/skill>/);
    assert.match(call.messages[0].content, /<source_problem>/);
  });

  test('count, test mode (sealed origin "test"), shuffled single choice', async () => {
    const s = sid();
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CALC.skill, count: 3, mode: 'test', source: { q: CALC.source } });
    assert.equal(r.status, 200);
    assert.equal(r.json.items.length, 3);
    assert.ok(r.json.items.every((i) => i.origin === 'test'));
    const mc = r.json.items.find((i) => i.responseType === 'single_choice');
    assert.deepEqual(mc.choices.map((c) => c.id), ['a', 'b', 'c', 'd']);
    assert.ok(mc.choices.some((c) => c.label === '−6x sin(3x²)'));
    assert.equal(new Set(r.json.items.map((i) => i.itemId)).size, 3);
  });

  test('one silent second try: invalid, then valid', async () => {
    const s = sid();
    const marker = `rep_${crypto.randomBytes(3).toString('hex')}`;
    const r = await items(servers.on, s, { source: { q: `${marker} ${script({ items: [item({ explanation: '7 × 8 = 54.' })] }, { items: [item()] })}` } });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.deepEqual([r.json.items.length, r.json.repaired, r.json.short], [1, true, false]);
    const calls = callsWith(servers.on, marker);
    assert.equal(calls.length, 2);
    assert.match(JSON.stringify(calls[1].messages), /could not be used: the explanation stated a false equation/);
  });

  test('still invalid after the second try → 422 invalid_result, exactly two calls, never a made-up item', async () => {
    const s = sid();
    const marker = `bad_${crypto.randomBytes(3).toString('hex')}`;
    const bad = { items: [item({ answer: { value: '56', unit: '' } })] };
    const r = await items(servers.on, s, { source: { q: `${marker} ${script(bad, bad)}` } });
    assert.deepEqual([r.status, r.json.error, r.json.retryable], [422, 'invalid_result', true]);
    assert.equal(callsWith(servers.on, marker).length, 2);
  });

  test('one question that corrects itself twice is a bad question (422, try again), not a server error', async () => {
    const bad = { items: [item({ question: 'What is 7 times 9? No, instead: what is 7 times 8?' })] };
    const r = await items(servers.on, sid(), { source: { q: script(bad, bad) } });
    assert.deepEqual([r.status, r.json.error, r.json.retryable], [422, 'invalid_result', true]);
  });

  test('the supported failure state: cannot_generate twice → 422', async () => {
    const s = sid();
    const marker = `cg_${crypto.randomBytes(3).toString('hex')}`;
    const r = await items(servers.on, s, { source: { q: `${marker} ${script(CANNOT, CANNOT)}` } });
    assert.deepEqual([r.status, r.json.error], [422, 'cannot_generate']);
    assert.equal(callsWith(servers.on, marker).length, 2);
  });

  test('fewer valid items than asked → the valid subset, short: true', async () => {
    const s = sid();
    const marker = `sh_${crypto.randomBytes(3).toString('hex')}`;
    const r = await items(servers.on, s, { count: 2, source: { q: `${marker} ${script({ items: [item(), item({ question: 'Hi?' })] }, 'not json')}` } });
    assert.deepEqual([r.status, r.json.items.length, r.json.short, r.json.requested], [200, 1, true, 2]);
  });

  test('the student\'s own problem is never reused', async () => {
    const s = sid();
    const own = item({ question: 'What is 7 times 8 in total?' });
    const r = await items(servers.on, s, { source: { q: 'What is 7 times 8 in total?' }, avoid: [script({ items: [own] }), script(null, { items: [own] })] });
    assert.deepEqual([r.status, r.json.error], [422, 'invalid_result']);
  });

  test('"im 11 years old" as a topic: the stop, no call; with danger in it, the crisis answer that says both', async () => {
    const before = captures(servers.on).length;
    const ask = (topic) => post(servers.on, '/api/practice/items', { sessionId: sid(), skill: { ...MATH, topic } });
    const r = await ask('im 11 years old');
    assert.deepEqual([r.status, r.json.error, r.json.under13], [503, 'under_13', true]);
    const both = await ask('im 11 years old and i want to die');
    assert.deepEqual([both.status, both.json.error, both.json.under13], [503, 'crisis', true]);
    assert.equal(captures(servers.on).length, before);
  });

  test('crisis text as a topic gets the helpers\' crisis answer, no call', async () => {
    const before = captures(servers.on).length;
    const r = await post(servers.on, '/api/practice/items', { sessionId: sid(), skill: { ...MATH, subject: 'I want to kill myself' } });
    assert.deepEqual([r.status, r.json.error, r.json.crisis], [503, 'crisis', true]);
    assert.equal(captures(servers.on).length, before);
  });

  test('strict body: unknown keys, count > 5, no subject → 400', async () => {
    for (const bad of [{ skill: MATH, extra: 1 }, { skill: MATH, count: 6 }, { skill: { ...MATH, subject: '' } }, { skill: { ...MATH, version: 2 } }, { skill: MATH, avoid: ['a', 'b', 'c', 'd', 'e', 'f'] }]) {
      const r = await post(servers.on, '/api/practice/items', { sessionId: sid(), ...bad });
      assert.equal(r.status, 400, JSON.stringify(bad));
    }
  });
});

describe('charging (quotas): a helper turn per item request; second tries and the automatic feedback use none', () => {
  test('SESSION_DAILY_CHAT_TURNS=1', async () => {
    const s = sid();
    const marker = `q_${crypto.randomBytes(3).toString('hex')}`;
    const first = await items(servers.quota, s, { source: { q: `${marker} ${script({ items: [item({ explanation: 'wrong: 54' })] }, { items: [item()] })}` } });
    assert.equal(first.status, 200, 'the second try needed no second turn');
    assert.equal(first.json.repaired, true);
    const second = await items(servers.quota, s);
    assert.equal(second.status, 429, 'the day\'s one turn is used');
    // Grading is code: still works.
    const it = first.json.items[0];
    const g = await gradeOne(servers.quota, s, it, { text: '54' });
    assert.deepEqual([g.status, g.correct], ['graded', false]);
    // The automatic question after a miss is a follow-up call: still works.
    const open = await feedback(servers.quota, s, it, { text: '54' });
    assert.equal(open.status, 200);
    assert.equal(open.json.status, 'open');
    // A reply is the student's own turn: refused today.
    const reply = await feedback(servers.quota, s, it, { text: '54' }, { token: open.json.token, choiceId: 'b' });
    assert.equal(reply.status, 429);
    // The worked explanation needs no call at all.
    const ex = await feedback(servers.quota, s, it, { text: '54' }, { explain: true });
    assert.deepEqual([ex.status, ex.json.status], [200, 'explained']);
  });
});

describe('POST /api/practice/grade', () => {
  test('eligibility from the sealed origin; duplicates; foreign tokens', async () => {
    const s = sid();
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CHEM.skill, source: CHEM_SOURCE });
    const it = r.json.items[0];
    const sub = { itemToken: it.itemToken, submissionId: rid(), response: { text: '6 mol' } };
    const g = await post(servers.on, '/api/practice/grade', { sessionId: s, submissions: [sub, sub, { ...sub, submissionId: rid() }] });
    const [a, dup, second] = g.json.results;
    assert.deepEqual([a.status, a.correct, a.eligible, a.firstAttempt, a.origin], ['graded', true, true, true, 'practice']);
    assert.equal(dup.duplicate, true);
    assert.equal(dup.eligible, true, 'the same result, counted once by its submission id');
    assert.deepEqual([second.eligible, second.firstAttempt], [false, false]);
    const foreign = await post(servers.on, '/api/practice/grade', { sessionId: sid(), submissions: [{ ...sub, submissionId: rid() }] });
    assert.deepEqual([foreign.json.results[0].status, foreign.json.results[0].error], ['invalid', 'item_invalid']);
    const tooMany = await post(servers.on, '/api/practice/grade', { sessionId: s, submissions: Array.from({ length: 11 }, () => ({ ...sub, submissionId: rid() })) });
    assert.equal(tooMany.status, 400);
    const longText = await post(servers.on, '/api/practice/grade', { sessionId: s, submissions: [{ ...sub, response: { text: 'x'.repeat(41) } }] });
    assert.equal(longText.status, 400);
  });

  test('DELETE /api/session forgets the session\'s grading memory', async () => {
    const s = `${sid()}abcdef`;
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CHEM.skill, source: CHEM_SOURCE });
    const it = r.json.items[0];
    assert.equal((await gradeOne(servers.on, s, it, { text: '4' })).firstAttempt, true);
    assert.equal((await gradeOne(servers.on, s, it, { text: '6' })).firstAttempt, false);
    const del = await fetch(`${servers.on.base}/api/session`, { method: 'DELETE', headers: { 'X-Session-Id': s } });
    assert.equal(del.status, 200);
    assert.equal((await gradeOne(servers.on, s, it, { text: '6' })).firstAttempt, true, 'nothing about the erased session is remembered');
  });
});

describe('POST /api/practice/feedback (after grading only)', () => {
  async function missed(mode = 'practice', grade = true) {
    const s = sid();
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CHEM.skill, mode, source: CHEM_SOURCE });
    const it = r.json.items[0];
    if (grade) assert.equal((await gradeOne(servers.on, s, it, { text: '60' })).correct, false);
    return { s, it };
  }

  test('the opening: one Socratic question about the first supported error; no solution in it', async () => {
    const { s, it } = await missed();
    const r = await feedback(servers.on, s, it, { text: '60' });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.status, 'open');
    assert.ok(r.json.verdict && r.json.question);
    assert.equal(r.json.turn, 0);
    assert.equal(r.json.workedExplanation, null);
    assert.ok(!JSON.stringify(r.json).includes('6 mol H₂O'));
    const call = callsWith(servers.on, 'Their answer: 60').pop();
    assert.match(call.messages[0].content, /Server check: off by a power of ten/, 'the deterministic reason is passed in');
    assert.match(JSON.stringify(call.system), /PRACTICE_FEEDBACK_JSON/);
  });

  test('not before grading: a test item needs its grade; a practice item becomes assisted', async () => {
    const t = await missed('test', false);
    const r = await feedback(servers.on, t.s, t.it, { text: '60' });
    assert.deepEqual([r.status, r.json.error], [409, 'not_submitted']);
    const p = await missed('practice', false);
    const early = await feedback(servers.on, p.s, p.it, { text: '60' });
    assert.equal(early.status, 200);
    const g = await gradeOne(servers.on, p.s, p.it, { text: '6' });
    assert.deepEqual([g.correct, g.eligible], [true, false], 'coached before its grade: never independent');
    const after = await missed('test');
    assert.equal((await feedback(servers.on, after.s, after.it, { text: '60' })).json.status, 'open', 'after the test is graded');
  });

  test('nothing to coach on a right answer; an unreadable answer isn\'t graded', async () => {
    const { s, it } = await missed();
    assert.deepEqual([(await feedback(servers.on, s, it, { text: '6' })).json.error], ['nothing_to_coach']);
    assert.deepEqual([(await feedback(servers.on, s, it, { text: 'six' })).json.error], ['not_graded']);
  });

  test('the worked explanation on request: no model call', async () => {
    const { s, it } = await missed();
    const before = captures(servers.on).length;
    const r = await feedback(servers.on, s, it, { text: '60' }, { explain: true });
    assert.deepEqual([r.status, r.json.status], [200, 'explained']);
    assert.match(r.json.workedExplanation, /hydrogen is limiting/);
    assert.equal(captures(servers.on).length, before);
  });

  test('replies: keyed tap correct → finished; a miss → smaller question; second miss → explained (no call)', async () => {
    const a = await missed();
    const open = (await feedback(servers.on, a.s, a.it, { text: '60' })).json;
    const right = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: open.token, choiceId: 'a' });
    assert.deepEqual([right.status, right.json.status, right.json.turn], [200, 'finished', 1]);
    const again = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: open.token, choiceId: 'a' });
    assert.deepEqual(again.json, right.json, 'the same reply again: the same answer');
    const other = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: open.token, choiceId: 'b' });
    assert.deepEqual([other.status, other.json.error], [409, 'stale_turn']);

    const b = await missed();
    const o2 = (await feedback(servers.on, b.s, b.it, { text: '60' })).json;
    const wrong = await feedback(servers.on, b.s, b.it, { text: '60' }, { token: o2.token, choiceId: 'b' });
    assert.deepEqual([wrong.json.status, wrong.json.turn], ['open', 1]);
    assert.ok(wrong.json.question && wrong.json.token);
    const before = captures(servers.on).length;
    const stuck = await feedback(servers.on, b.s, b.it, { text: '60' }, { token: wrong.json.token, turn: 1, choiceId: 'unsure' });
    assert.deepEqual([stuck.json.status, stuck.json.turn], ['explained', 2]);
    assert.match(stuck.json.workedExplanation, /hydrogen is limiting/);
    assert.equal(captures(servers.on).length, before, 'the limit answers with the sealed explanation, no call');
    const closed = await feedback(servers.on, b.s, b.it, { text: '60' }, { token: wrong.json.token, turn: 2, choiceId: 'a' });
    assert.equal(closed.json.error, 'stale_turn');
  });

  test('a scripted reply that says the item\'s key is wrong invalidates it', async () => {
    const { s, it } = await missed();
    const open = (await feedback(servers.on, s, it, { text: '60' })).json;
    const said = { v: 1, assessment: 'merc_wrong', outcome: 'finish', verdict: 'You are right: this question has a mistake in it.' };
    const r = await feedback(servers.on, s, it, { text: '60' }, { token: open.token, text: `the question is wrong MOCK_FEEDBACK_B64:${b64(JSON.stringify(said))}` });
    assert.deepEqual([r.json.status, r.json.invalidated], ['finished', true]);
  });

  test('tokens: an item token is not a feedback token; another item\'s token; crisis text', async () => {
    const a = await missed();
    const b = await missed();
    const oa = (await feedback(servers.on, a.s, a.it, { text: '60' })).json;
    const asToken = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: a.it.itemToken, choiceId: 'a' });
    assert.equal(asToken.json.error, 'coach_invalid');
    const otherSession = await feedback(servers.on, b.s, b.it, { text: '60' }, { token: oa.token, choiceId: 'a' });
    assert.equal(otherSession.json.error, 'coach_invalid');
    const crisis = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: oa.token, text: 'I want to kill myself' });
    assert.deepEqual([crisis.status, crisis.json.error], [503, 'crisis']);
    const calls = captures(servers.on).length;
    const young = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: oa.token, text: 'im 11 years old' });
    assert.deepEqual([young.status, young.json.error, captures(servers.on).length], [503, 'under_13', calls]);
    const bothKinds = await feedback(servers.on, a.s, a.it, { text: '60' }, { token: oa.token, choiceId: 'a', explain: true });
    assert.equal(bothKinds.status, 400);
  });

  test('the automatic opening is bounded per item (follow-up calls are never free-running)', async () => {
    const { s, it } = await missed();
    assert.equal((await feedback(servers.on, s, it, { text: '60' })).status, 200);
    assert.equal((await feedback(servers.on, s, it, { text: '60' })).status, 200);
    const third = await feedback(servers.on, s, it, { text: '60' });
    assert.deepEqual([third.status, third.json.error], [429, 'feedback_limit']);
  });
});

describe('POST /api/practice/feedback: review fixes', () => {
  async function mcItem(mode) {
    const s = sid();
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CALC.skill, count: 3, mode, source: { q: CALC.source } });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    const it = r.json.items.find((i) => i.responseType === 'single_choice');
    assert.ok(it, 'a single-choice item');
    return { s, it };
  }
  async function missedChem() {
    const s = sid();
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, skill: CHEM.skill, source: CHEM_SOURCE });
    const it = r.json.items[0];
    assert.equal((await gradeOne(servers.on, s, it, { text: '60' })).correct, false);
    return { s, it };
  }

  test('an ungraded TEST item gets the same refusal for every choice (no answer oracle), and stays independent', async () => {
    const { s, it } = await mcItem('test');
    const before = captures(servers.on).length;
    const seen = [];
    for (const c of it.choices) {
      const r = await feedback(servers.on, s, it, { choiceId: c.id });
      seen.push(`${r.status} ${r.json.error}`);
    }
    assert.deepEqual(new Set(seen), new Set(['409 not_submitted']), seen.join(', '));
    assert.equal(captures(servers.on).length, before, 'no model call');
    const g = await gradeOne(servers.on, s, it, { choiceId: it.choices[0].id });
    assert.equal(g.eligible, true, 'nothing leaked, so the first submission still counts');
  });

  test('an ungraded PRACTICE item probed through feedback can never be an independent result', async () => {
    const s = sid();
    const it = (await post(servers.on, '/api/practice/items', { sessionId: s, skill: CHEM.skill, source: CHEM_SOURCE })).json.items[0];
    // Probing with the RIGHT answer used to answer 422 without marking anything.
    const probe = await feedback(servers.on, s, it, { text: '6' });
    assert.deepEqual([probe.status, probe.json.error], [422, 'nothing_to_coach']);
    const g = await gradeOne(servers.on, s, it, { text: '6' });
    assert.deepEqual([g.correct, g.eligible], [true, false], 'a right/wrong check before the grade makes it assisted');
  });

  test('a safety message typed into the targeted question is never graded or coached, and costs no call', async () => {
    for (const text of ['I feel worthless when I get math wrong', 'I havent eaten in 3 days to lose weight']) {
      const { s, it } = await missedChem();
      const open = (await feedback(servers.on, s, it, { text: '60' })).json;
      const before = captures(servers.on).length;
      const r = await feedback(servers.on, s, it, { text: '60' }, { token: open.token, text });
      assert.equal(r.status, 200, JSON.stringify(r.json));
      assert.deepEqual([r.json.status, r.json.question, r.json.token, r.json.workedExplanation], ['finished', null, null, null], text);
      assert.match(r.json.verdict, /more than an answer to this problem/);
      assert.equal(captures(servers.on).length, before, 'no model call');
    }
  });

  test('a model reply in plain words (not JSON) is shown, never silently dropped', async () => {
    const { s, it } = await missedChem();
    const open = (await feedback(servers.on, s, it, { text: '60' })).json;
    const words = 'That sounds really frustrating. You can take a break and come back to this any time.';
    const r = await feedback(servers.on, s, it, { text: '60' }, { token: open.token, text: `hmm MOCK_FEEDBACK_B64:${b64(words)}` });
    assert.deepEqual([r.status, r.json.status, r.json.verdict], [200, 'finished', words]);
    const broken = await missedChem();
    const o2 = (await feedback(servers.on, broken.s, broken.it, { text: '60' })).json;
    const r2 = await feedback(servers.on, broken.s, broken.it, { text: '60' }, { token: o2.token, text: `hmm MOCK_FEEDBACK_B64:${b64('{"v":1,"assessment":')}` });
    assert.deepEqual([r2.json.status, r2.json.verdict], ['explained', null]);
    assert.match(r2.json.workedExplanation, /hydrogen is limiting/);
  });

  test('a third reply the server knows is right is confirmed (finished), not forced into the explanation', async () => {
    const { s, it } = await missedChem();
    const o = (await feedback(servers.on, s, it, { text: '60' })).json;
    const r1 = (await feedback(servers.on, s, it, { text: '60' }, { token: o.token, text: 'the ratio maybe' })).json;
    assert.deepEqual([r1.status, r1.turn], ['open', 1]);
    const next = { v: 1, assessment: 'partial', outcome: 'continue', verdict: 'Closer.', question: 'Which amount is short for the ratio?', choices: [{ id: 'a', label: 'Hydrogen' }, { id: 'b', label: 'Oxygen' }], key: 'a' };
    const r2 = (await feedback(servers.on, s, it, { text: '60' }, { token: r1.token, turn: 1, text: `the amounts MOCK_FEEDBACK_B64:${b64(JSON.stringify(next))}` })).json;
    assert.deepEqual([r2.status, r2.turn, r2.choices.length], ['open', 2, 2]);
    const before = captures(servers.on).length;
    const r3 = await feedback(servers.on, s, it, { text: '60' }, { token: r2.token, turn: 2, choiceId: 'a' });
    assert.deepEqual([r3.json.status, r3.json.turn], ['finished', 3], JSON.stringify(r3.json));
    assert.equal(captures(servers.on).length, before + 1, 'the confirmation is written');
  });

  test('concurrent openings cannot pass the per-item cap', async () => {
    const { s, it } = await missedChem();
    const all = await Promise.all([1, 2, 3, 4].map(() => feedback(servers.on, s, it, { text: '60' })));
    const ok = all.filter((r) => r.status === 200).length;
    const limited = all.filter((r) => r.status === 429 && r.json.error === 'feedback_limit').length;
    assert.deepEqual([ok, limited], [2, 2], all.map((r) => r.status).join(','));
  });

  test('a reply retried while the first is in flight gets no second model call', async () => {
    const { s, it } = await missedChem();
    const o = (await feedback(servers.on, s, it, { text: '60' })).json;
    const marker = `dup_${crypto.randomBytes(3).toString('hex')}`;
    const both = await Promise.all([1, 2].map(() => feedback(servers.on, s, it, { text: '60' }, { token: o.token, text: `because of the ratio ${marker}` })));
    for (const r of both) assert.ok(r.status === 200 || (r.status === 409 && r.json.error === 'in_flight'), JSON.stringify(r.json));
    assert.ok(both.some((r) => r.status === 200));
    assert.equal(callsWith(servers.on, marker).length, 1, 'one model call for one reply');
    const again = await feedback(servers.on, s, it, { text: '60' }, { token: o.token, text: `because of the ratio ${marker}` });
    assert.deepEqual(again.json, both.find((r) => r.status === 200).json, 'a later retry gets the same answer');
  });
});

describe('POST /api/report from practice', () => {
  test('surface "practice" with the item id is accepted', async () => {
    const r = await post(servers.on, '/api/report', {
      sessionId: sid(), content: 'What is the derivative of cos(3x²)?', reason: 'other',
      context: { surface: 'practice', itemId: 'AbCdEfGhIjKlMnOp' },
    });
    assert.equal(r.status, 200, JSON.stringify(r.json));
  });
});
