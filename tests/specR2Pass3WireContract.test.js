'use strict';

// Spec R2 Pass 3: the server <-> iOS wire contract for "study and progress",
// as one recorded transcript (tests/fixtures/spec-r2/wire/pass3-transcript.json)
// that BOTH sides test, like Pass 1's and Pass 2's.
//
// This suite drives the real server (ANTHROPIC_MOCK=1; synthetic §5.6 fixtures
// scripted through MOCK_SAY_B64, practice items from the mock's unscripted
// plan branch) through one student's study walk, with requests shaped exactly
// as the iOS client builds them:
//   /api/chat            NetworkingKit `buildChatRequest` (as in Pass 1/2)
//   /api/practice/items  `PracticePlanRequest` (Pass 3 plan form; entries in
//                        the order `StudySessionModel.loadByPlan` groups them,
//                        `avoid` = the study bank's `recentStems`, newest first)
//   /api/practice/grade  `PracticeGradeBody` (one submission per answer in
//                        practice; every answered question at once in a test)
//   /api/practice/feedback  the automatic targeted question after a miss
// and compares every frame / body the server sends back with the committed
// transcript. Placeholders as in Pass 2 ({{sid}}, {{rid}}, {{mid:N}},
// {{cid:N}}, {{tok:N}}, {{itok:N}}, {{iid:N}}, {{sub:N}}).
//
// The client's side of the walk (which skills a Quick review or a test asks
// about, which slot each returned item fills, which stems go in `avoid`) is
// mirrored here in a few lines (`Client` below) so the recorded requests are
// what the app sends; the Swift replay proves it:
//   NetworkingKit/Tests/PracticePlanWireTranscriptTests.swift decodes every
//     plan body and frame and rebuilds every plan request with the client's
//     own encoder;
//   StudyFeature/Tests/StudyWireReplayTests.swift drives a ChatViewModel (with
//     a SwiftData study bank), a relaunch, and StudyLauncher/StudySessionModel
//     over the real APIClient answered from this recording, and fails on any
//     request that differs.
// Re-record with
//   SPEC_R2_WIRE_RECORD=1 node --test tests/specR2Pass3WireContract.test.js
// then run the Swift tests.
//
// What it walks (spec §3 row 3, §6, §7, §8):
//   chemistry and calculus answers whose cards carry a skill the device may
//   save (bankEligible); an answer whose model-written skill names a teacher
//   (skill dropped, card still opens); a Quick review over the two saved
//   skills in ONE plan call (3 · 2, rotation before repeats); a correct first
//   answer, a miss and its automatic targeted question; "Retry missed skills"
//   (new questions, earlier stems in `avoid`); a 10-question TEST as two plan
//   calls (the second avoiding the first's stems), answers held and graded in
//   one request on submission (an unanswered question not sent), a missed
//   question opened in review with its targeted question; "Choose a topic"
//   typed with no history (basis topic); a starter topic (basis starter).

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { canonicalSubject } = require('../lib/coach/subjects');

const FIX = path.join(__dirname, 'fixtures', 'spec-r2');
const TRANSCRIPT = path.join(FIX, 'wire', 'pass3-transcript.json');
const RECORD = process.env.SPEC_R2_WIRE_RECORD === '1';
const fixture = (name) => JSON.parse(fs.readFileSync(path.join(FIX, name), 'utf8'));

const CHEM = fixture('followup-chemistry.json');
const CALC = fixture('followup-calculus.json');
const STARTERS = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'docs', 'spec-r2', 'starter-topics.json'), 'utf8'));

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const scripted = (question, card) => `${question} MOCK_SAY_B64:${b64(card)}`;
const cardSkill = (f) => {
  const block = JSON.parse(/<merc_asks>([\s\S]*?)<\/merc_asks>/.exec(f.card)[1]);
  const { subject, topic, skill, objective } = block.skill;
  // On a card the subject is always one of the server's own names.
  return { version: 1, subject: canonicalSubject(subject), topic, skill, objective };
};

// An answer whose model-written skill names the student's teacher: the
// server drops the skill (nothing for the device to save), the card opens.
const PERSONAL = {
  question: 'My teacher gave us this: 3 mol H2 and 1 mol O2 react to form water. How much water forms?',
  card: '**2 mol H₂O**\n\nThe 1 mol of oxygen uses 2 mol of hydrogen, so oxygen runs out first and 2 mol of water form.\n\n'
    + '<merc_asks>{"v":1,"kind":"single_choice","prompt":"Which reactant is left over when the reaction stops?",'
    + '"choices":[{"id":"a","label":"Hydrogen"},{"id":"b","label":"Oxygen"},{"id":"c","label":"Neither"}],"key":"a",'
    + '"skill":{"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants",'
    + '"objective":"Finish the limiting reactant worksheet for Mr. Rivera."}}</merc_asks>',
};

const IOS_COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];
const uuid = () => crypto.randomUUID().toUpperCase();

const CHEM_SKILL = cardSkill(CHEM);
const CALC_SKILL = cardSkill(CALC);
// "Choose a topic": what `TopicParser.parse("AP Chemistry, limiting reactants")` makes.
const TYPED_TOPIC = 'AP Chemistry, limiting reactants';
const TYPED_SKILL = { version: 1, subject: 'AP Chemistry', topic: '', skill: 'Limiting reactants', objective: 'Practice limiting reactants in AP Chemistry.' };
// `StarterTopics.all[4]` (pinned to docs/spec-r2/starter-topics.json by
// tests/practicePlanServer.test.js and the Swift starter contract test).
const STARTER = STARTERS.courses.flatMap((c) => c.topics)[4];
const STARTER_SKILL = { version: 1, ...STARTER.skill };

// As tests/specR2WireContract.test.js: NetworkingKit's chat body.
function chat(text) {
  return {
    messages: [{ role: 'user', content: text }],
    sessionId: '{{sid}}',
    responseMode: 'concise',
    capabilities: IOS_COACH,
    requestId: '{{rid}}',
    tutoring: 'answer_first',
  };
}

/**
 * The client's study state, mirrored: the bank's cached item stems per skill
 * (`StudyBankData.recentStems`: newest first, five at most) and one session's
 * slot filling (`StudySessionModel.loadByPlan` + `place`).
 */
class Client {
  constructor() { this.cache = new Map(); }

  recent(key) { return (this.cache.get(key) || []).slice(-5).reverse(); }

  /** `slots`: skill keys in slot order (the selection policy's plan). */
  session(slots, skills) { return new Session(this, slots, skills); }
}

class Session {
  constructor(client, slots, skills) {
    Object.assign(this, { client, slots, skills, start: 0, placed: 0, batches: new Map(), used: new Map(), states: [] });
  }

  /** The next plan request body (the next ≤ 5 slots), or null when done. */
  nextPlan({ mode, basis }) {
    if (this.start >= this.slots.length) return null;
    const chunk = this.slots.slice(this.start, this.start + 5);
    this.chunkEnd = this.start + chunk.length;
    this.groups = [];
    for (const key of chunk) {
      const g = this.groups.find((x) => x.key === key);
      if (g) g.count += 1; else this.groups.push({ key, count: 1 });
    }
    this.served = new Set(this.states.map((s) => s.question.slice(0, 300)));
    // Every question already cached on a skill (past the five in `avoid`).
    this.seen = new Map(this.groups.map((g) => [g.key, new Set((this.client.cache.get(g.key) || []).map((q) => q.slice(0, 300)))]));
    const plan = this.groups.map((g) => {
      const avoid = this.client.recent(g.key);
      return { skill: this.skills[g.key], count: g.count, ...(avoid.length ? { avoid } : {}) };
    });
    return { sessionId: '{{sid}}', plan, mode, basis };
  }

  /** File a plan response's items into slots, as the app does. */
  take(body) {
    this.groups.forEach((g, index) => {
      const items = (body.items || []).filter((i) => i.planIndex === index && !this.served.has(i.question.slice(0, 300))
        && !this.seen.get(g.key).has(i.question.slice(0, 300)));
      this.batches.set(g.key, [...(this.batches.get(g.key) || []), ...items.slice(0, g.count)]);
    });
    const final = this.chunkEnd >= this.slots.length;
    let slot = this.placed;
    while (slot < Math.min(this.chunkEnd, this.slots.length)) {
      const key = this.slots[slot];
      const batch = this.batches.get(key);
      if (!batch) { if (final) { slot += 1; continue; } break; }
      const next = this.used.get(key) || 0;
      if (next < batch.length) {
        this.used.set(key, next + 1);
        this.states.push({ ...batch[next], key });
        this.client.cache.set(key, [...(this.client.cache.get(key) || []), batch[next].question]);
      }
      slot += 1;
    }
    this.placed = slot;
    this.start = this.chunkEnd;
  }
}

function grade(subs) {
  return { sessionId: '{{sid}}', submissions: subs.map(([itemToken, submissionId, response]) => ({ itemToken, submissionId, response, hintsSeen: false, revealed: false })) };
}
function feedbackOpening(itemToken, response) {
  return { sessionId: '{{sid}}', itemToken, response, turn: 0 };
}
// A test's answers: the keyed-looking choice "a", or "1" for a number (the
// recorded grade says which were right); the last question is left blank.
const testAnswer = (item) => (item.responseType === 'single_choice' ? { choiceId: 'a' } : { text: '1' });

// ---------------------------------------------------------------------------

let server;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-wire3-${tag}.db`);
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

/** Placeholder <-> value, both ways, for one walk (as Pass 2). */
function makeVault(sessionId) {
  const byPlaceholder = new Map([['{{sid}}', sessionId]]);
  const byValue = new Map([[sessionId, '{{sid}}']]);
  const counters = { mid: 0, cid: 0, tok: 0, itok: 0, iid: 0 };
  let subs = 0;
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
  const newSub = () => { subs += 1; return `{{sub:${subs}}}`; };
  return { resolve, normalize, newSub };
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
  const send = async (name, client, route, request) => {
    const rid = uuid();
    const body = vault.resolve(request, rid);
    const res = await fetch(`${server.base}${route}`, {
      method: 'POST',
      headers: { Accept: route === '/api/chat' ? 'text/event-stream' : 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const entry = { name, method: 'POST', path: route, client, request, status: res.status };
    if ((res.headers.get('content-type') || '').includes('text/event-stream')) {
      entry.frames = vault.normalize(await readSse(res), rid);
    } else {
      entry.body = vault.normalize(await res.json(), null);
    }
    out.push(entry);
    return entry;
  };
  const plan = async (name, client, session, opts) => {
    const request = session.nextPlan(opts);
    const entry = await send(name, client, '/api/practice/items', request);
    session.take(entry.body);
    // The questions the app shows after this call, in order (its slots).
    entry.client = { ...client, order: session.states.map((st) => st.itemToken) };
    return entry;
  };

  // 1–3. Three answers; the first two cards carry skills the device saves
  // ("Save topics" is accepted after the first), the third's skill is dropped.
  await send('chemistry', { action: 'send', then: 'acceptStudyInvitation' }, '/api/chat', chat(scripted(CHEM.question, CHEM.card)));
  await send('calculus', { action: 'send' }, '/api/chat', chat(scripted(CALC.question, CALC.card)));
  await send('personal-skill', { action: 'send' }, '/api/chat', chat(scripted(PERSONAL.question, PERSONAL.card)));

  const client = new Client();
  const skills = { CHEM: CHEM_SKILL, CALC: CALC_SKILL, TOPIC: TYPED_SKILL, STARTER: STARTER_SKILL };

  // 4. Quick review after a relaunch: two untested saved skills, newest first
  // (calculus), rotated before repeating → slots CALC CHEM CALC CHEM CALC.
  const review = client.session(['CALC', 'CHEM', 'CALC', 'CHEM', 'CALC'], skills);
  await plan('quick-review', { action: 'startQuickReview', slots: review.slots }, review, { mode: 'practice', basis: 'saved' });
  // 5. Q1 (calculus, single choice): the keyed label → correct.
  const q1 = review.states[0];
  const key1 = q1.choices.find((c) => c.label === '−6x sin(3x²)');
  assert.ok(key1, 'the first review question is the mock calculus item');
  const sub1 = vault.newSub();
  await send('qr-grade-correct', { action: 'select', index: 0, choiceId: key1.id }, '/api/practice/grade', grade([[q1.itemToken, sub1, { choiceId: key1.id }]]));
  // 6–7. Q2 (chemistry, numeric): a miss, then the targeted question opens on its own.
  const q2 = review.states[1];
  const sub2 = vault.newSub();
  await send('qr-grade-miss', { action: 'type', index: 1, text: '5 mol H2O' }, '/api/practice/grade', grade([[q2.itemToken, sub2, { text: '5 mol H2O' }]]));
  await send('qr-feedback-open', { action: 'automatic' }, '/api/practice/feedback', feedbackOpening(q2.itemToken, { text: '5 mol H2O' }));

  // 8. Results (1 of 2) → "Retry missed skills": one new chemistry question,
  // the chemistry stems served so far in `avoid`.
  const retry = client.session(['CHEM'], skills);
  await plan('retry-missed', { action: 'retryMissed' }, retry, { mode: 'practice', basis: 'saved' });

  // 9–10. Build a test, 10 questions, test mode: chemistry has a recent
  // independent miss, calculus was practiced just now and is fine (fill), so
  // slots alternate CHEM CALC …; two plan calls of five.
  const testSlots = Array.from({ length: 10 }, (_, i) => (i % 2 === 0 ? 'CHEM' : 'CALC'));
  const exam = client.session(testSlots, skills);
  await plan('test-plan-1', { action: 'startTest', count: 10, feedback: false, slots: testSlots }, exam, { mode: 'test', basis: 'saved' });
  await plan('test-plan-2', { action: 'loadsMore' }, exam, { mode: 'test', basis: 'saved' });
  // 11. Answers held, every answered question checked in ONE request on
  // "Submit test" (the last left blank: not sent, not counted).
  const answered = exam.states.slice(0, -1);
  const testSubs = answered.map((item) => [item.itemToken, vault.newSub(), testAnswer(item)]);
  const graded = await send('test-submit', { action: 'submitTest', answers: 'a / 1', questions: exam.states.length, blank: exam.states.length - 1 }, '/api/practice/grade', grade(testSubs));
  // 12. Review: the first missed question opens with its targeted question.
  const missIndex = graded.body.results.findIndex((r) => r.status === 'graded' && r.correct === false);
  assert.ok(missIndex >= 0, 'the test has a miss to review');
  await send('test-review-feedback', { action: 'openReview', index: missIndex }, '/api/practice/feedback', feedbackOpening(answered[missIndex].itemToken, testAnswer(answered[missIndex])));

  // 13. "Choose a topic" with no history: five questions in one call.
  const topic = client.session(Array(5).fill('TOPIC'), skills);
  await plan('topic-typed', { action: 'chooseTopic', text: TYPED_TOPIC }, topic, { mode: 'practice', basis: 'topic' });
  // 14. A starter topic.
  const starter = client.session(Array(5).fill('STARTER'), skills);
  await plan('starter-topic', { action: 'starter', index: 4 }, starter, { mode: 'practice', basis: 'starter' });

  return {
    description: 'Spec R2 Pass 3 wire transcript (study and progress): requests shaped as the iOS client builds them, and what the server sent back (mock model, synthetic fixtures). Recorded by tests/specR2Pass3WireContract.test.js; replayed by the Swift tests. Never production data.',
    placeholders: {
      '{{sid}}': 'the session id (client)',
      '{{rid}}': "this step's requestId (client-minted UUID, echoed on every frame)",
      '{{sub:N}}': 'a client-minted submissionId (UUID); the same N is the same submission',
      '{{mid:N}}': 'a server-minted messageId',
      '{{cid:N}}': 'a server-minted cardId',
      '{{tok:N}}': 'a server-sealed card or feedback token',
      '{{itok:N}}': 'a server-sealed practice item token (opaque to the app)',
      '{{iid:N}}': 'a server-minted practice item id',
    },
    steps: out,
  };
}

// ---------------------------------------------------------------------------

describe('Spec R2 Pass 3 wire transcript (server side of the iOS contract)', () => {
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
  const coach = (name) => step(name).frames.find((f) => f && f.type === 'coach');

  test('§6: the skill the device may save rides on the card; a skill naming a teacher is dropped and the card still opens', () => {
    const chem = coach('chemistry');
    assert.deepEqual([chem.status, chem.bankEligible], ['open', true]);
    assert.deepEqual(chem.skill, CHEM_SKILL);
    assert.deepEqual(coach('calculus').skill, CALC_SKILL);
    const personal = coach('personal-skill');
    assert.deepEqual([personal.status, personal.skill, personal.bankEligible], ['open', null, false]);
    assert.ok(!JSON.stringify(step('personal-skill').frames).includes('Rivera'), 'the teacher never reaches the device');
  });

  test('§7 Quick review: ONE plan call for five questions over two skills, filed by planIndex, nothing that shows a key', () => {
    const s = step('quick-review');
    assert.equal(s.status, 200, JSON.stringify(s.body));
    assert.deepEqual(s.request.plan.map((e) => [e.skill.skill, e.count]), [['Chain rule', 3], ['Limiting reactants', 2]]);
    assert.ok(s.request.plan.every((e) => !('avoid' in e)), 'nothing served yet');
    assert.deepEqual(s.body.items.map((i) => i.planIndex), [0, 0, 0, 1, 1]);
    assert.deepEqual(s.body.plan, [{ requested: 3, returned: 3 }, { requested: 2, returned: 2 }]);
    assert.deepEqual([s.body.short, s.body.basis], [false, 'saved']);
    assert.ok(!/correctId|"answer"|explanation|"hint"/.test(JSON.stringify(s.body)));
  });

  test('§8: a correct first answer and a miss are independent results; the miss gets one targeted question', () => {
    const ok = step('qr-grade-correct').body.results[0];
    assert.deepEqual([ok.correct, ok.eligible, ok.firstAttempt], [true, true, true]);
    const miss = step('qr-grade-miss').body.results[0];
    assert.deepEqual([miss.correct, miss.eligible], [false, true]);
    const fb = step('qr-feedback-open').body;
    assert.equal(fb.status, 'open');
    assert.ok(fb.question && fb.token);
    assert.equal(fb.workedExplanation, null);
  });

  test('"Retry missed skills" asks for a NEW question on the missed skill, the served stems in avoid', () => {
    const s = step('retry-missed');
    assert.deepEqual(s.request.plan.map((e) => [e.skill.skill, e.count]), [['Limiting reactants', 1]]);
    const served = step('quick-review').body.items.filter((i) => i.planIndex === 1).map((i) => i.question).reverse();
    assert.deepEqual(s.request.plan[0].avoid, served, 'newest first');
    assert.equal(s.status, 200);
    assert.ok(!served.includes(s.body.items[0].question));
  });

  test('§7 Build a test: 10 questions = two plan requests in test mode; the second avoids the first\'s stems', () => {
    const a = step('test-plan-1');
    const b = step('test-plan-2');
    assert.deepEqual([a.status, b.status], [200, 200]);
    assert.deepEqual(a.request.plan.map((e) => [e.skill.skill, e.count]), [['Limiting reactants', 3], ['Chain rule', 2]]);
    assert.deepEqual(b.request.plan.map((e) => [e.skill.skill, e.count]), [['Chain rule', 3], ['Limiting reactants', 2]]);
    assert.ok([...a.body.items, ...b.body.items].every((i) => i.origin === 'test'));
    const firstChem = a.body.items.filter((i) => i.planIndex === 0).map((i) => i.question);
    for (const q of firstChem) assert.ok(b.request.plan[1].avoid.includes(q), 'chunk 2 avoids chunk 1');
    const all = [...a.body.items, ...b.body.items].map((i) => i.question);
    assert.equal(new Set(all).size, all.length, 'no question twice in the test');
    // The first review's chemistry question is past the five stems `avoid`
    // carries by now, and it was coached: it must not come back as new. (The
    // mock wrote it again until each question had its own call; the app still
    // drops one that does.)
    const firstReview = step('quick-review').body.items.find((i) => i.planIndex === 1).question;
    assert.ok(!b.request.plan[1].avoid.includes(firstReview));
    assert.ok(!all.includes(firstReview));
  });

  test('test mode: nothing before submission; one grade request; review opens the targeted question', () => {
    const s = step('test-submit');
    assert.equal(s.status, 200);
    assert.ok(s.request.submissions.length >= 8 && s.request.submissions.length <= 10);
    assert.equal(s.body.results.length, s.request.submissions.length);
    assert.ok(s.body.results.every((r) => r.status === 'graded' && r.eligible === true));
    const fb = step('test-review-feedback').body;
    assert.equal(fb.status, 'open');
  });

  test('"Choose a topic" and starter topics work with no history and are labelled by basis', () => {
    const t = step('topic-typed');
    assert.equal(t.status, 200, JSON.stringify(t.body));
    assert.deepEqual(t.request.plan, [{ skill: TYPED_SKILL, count: 5 }]);
    assert.deepEqual([t.body.basis, t.body.items.length], ['topic', 5]);
    const s = step('starter-topic');
    assert.equal(s.status, 200, JSON.stringify(s.body));
    assert.deepEqual([s.body.basis, s.body.items.length], ['starter', 5]);
    assert.deepEqual(s.request.plan[0].skill, STARTER_SKILL);
  });
});
