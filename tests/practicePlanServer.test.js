'use strict';

// Spec R2 Pass 3 on the real server (ANTHROPIC_MOCK=1; synthetic content
// only): a Quick review / Build a test plan over several skills in one
// request on a brand-new session (a model call per question, one turn), a
// 10-question test as two requests within the daily quota, "Choose a topic" with no history, and every starter topic in
// docs/spec-r2/starter-topics.json (original, clearly labelled, no official
// exam claims) producing items the server can grade.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const schemas = require('../lib/schemas');
const { examClaim } = require('../lib/practice/item');
const { withoutCourseNumbers } = require('../lib/coach/card');

const STARTERS = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'docs', 'spec-r2', 'starter-topics.json'), 'utf8'));
const CHEM = { version: 1, subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Find product yield when two reactant amounts are known.' };
const CALC = { version: 1, subject: 'Calculus', topic: 'Derivatives', skill: 'Chain rule', objective: 'Differentiate a function inside another function.' };
const MATH = { version: 1, subject: 'Math', topic: 'Arithmetic', skill: 'Multiplication', objective: 'Multiply two whole numbers.' };

const sid = () => `pp_${crypto.randomBytes(12).toString('hex')}`;
const servers = {};
const files = [];

async function boot(name, env) {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-plan-${name}-${tag}.db`);
  const captureFile = path.join(os.tmpdir(), `merc-plan-${name}-${tag}.jsonl`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
  const s = spawnServer({ SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: captureFile, SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', ...env });
  const { base } = await s.ready;
  return { name, base, proc: s.proc, captureFile };
}

before(async () => {
  const list = await Promise.all([boot('on', {}), boot('two', { SESSION_DAILY_CHAT_TURNS: '2' }), boot('off', { COACH_ENABLED: '0' })]);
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
const calls = (server) => (fs.existsSync(server.captureFile) ? fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).length : 0);

describe('plans on the real server', () => {
  test('a 3/1/1 Quick review on a brand-new session: a call per question and one per checked explanation, 5 items, each on its own skill, gradeable', async () => {
    const s = sid();
    const before = calls(servers.on);
    const r = await post(servers.on, '/api/practice/items', { sessionId: s, plan: [{ skill: CHEM, count: 3 }, { skill: CALC, count: 1 }, { skill: MATH, count: 1 }], basis: 'saved' });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(calls(servers.on) - before, 7, 'one call per question; the two chemistry questions code can check have an explanation call each');
    assert.equal(r.json.items.length, 5);
    assert.deepEqual(r.json.plan.map((p) => p.returned), [3, 1, 1]);
    assert.deepEqual(r.json.items.map((i) => i.skill.subject), ['Chemistry', 'Chemistry', 'Chemistry', 'Math', 'Math'], 'the subject on our list');
    assert.equal(r.json.basis, 'saved');
    assert.equal(new Set(r.json.items.map((i) => i.question)).size, 5, 'five different questions');
    const chem = r.json.items.find((i) => i.question.includes('6 mol H₂'));
    const g = await post(servers.on, '/api/practice/grade', { sessionId: s, submissions: [{ itemToken: chem.itemToken, submissionId: crypto.randomUUID(), response: { text: '6' } }] });
    assert.deepEqual([g.json.results[0].correct, g.json.results[0].eligible], [true, true]);
  });

  test('a 10-question test is two plan requests; each is one counted helper turn (fits a 2-turn day, the third is refused)', async () => {
    const s = sid();
    const half = (avoid) => ({ sessionId: s, mode: 'test', plan: [{ skill: CHEM, count: 2, ...(avoid ? { avoid } : {}) }, { skill: MATH, count: 3 }] });
    const a = await post(servers.two, '/api/practice/items', half());
    assert.equal(a.status, 200, JSON.stringify(a.json));
    const b = await post(servers.two, '/api/practice/items', half(a.json.items.filter((i) => i.planIndex === 0).map((i) => i.question)));
    assert.equal(b.status, 200, JSON.stringify(b.json));
    const all = [...a.json.items, ...b.json.items];
    assert.ok(all.every((i) => i.origin === 'test'));
    assert.ok(all.length >= 8, `${all.length} items`);
    const c = await post(servers.two, '/api/practice/items', half());
    assert.equal(c.status, 429, 'the daily turn quota still applies');
    // The whole test is graded in one request after submission (≤ 10).
    const g = await post(servers.two, '/api/practice/grade', { sessionId: s, submissions: all.slice(0, 10).map((i) => ({ itemToken: i.itemToken, submissionId: crypto.randomUUID(), response: i.choices ? { choiceId: 'a' } : { text: '1' } })) });
    assert.equal(g.status, 200);
    assert.equal(g.json.results.length, Math.min(10, all.length));
  });

  test('"Choose a topic" with no history: a typed topic is labelled topic practice', async () => {
    const r = await post(servers.on, '/api/practice/items', { sessionId: sid(), skill: { version: 1, subject: 'AP Chemistry', topic: 'limiting reactants', skill: 'limiting reactants', objective: '' }, count: 2, basis: 'topic' });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.basis, 'topic');
    assert.equal(r.json.items.length, 2);
  });

  test('a bad plan is a 400 before any call; COACH_ENABLED=0 is 503', async () => {
    const before = calls(servers.on);
    const bad = await post(servers.on, '/api/practice/items', { sessionId: sid(), plan: [{ skill: CHEM, count: 4 }, { skill: MATH, count: 2 }] });
    assert.equal(bad.status, 400);
    assert.equal(calls(servers.on), before);
    const off = await post(servers.off, '/api/practice/items', { sessionId: sid(), plan: [{ skill: CHEM, count: 1 }] });
    assert.deepEqual([off.status, off.json.error], [503, 'coach_disabled']);
  });
});

describe('starter topics (docs/spec-r2/starter-topics.json)', () => {
  const topics = STARTERS.courses.flatMap((c) => c.topics.map((t) => ({ ...t, course: c })));

  test('original, clearly labelled, no affiliation or official-exam claim', () => {
    assert.equal(STARTERS.version, 1);
    assert.equal(STARTERS.label, 'Starter topics');
    assert.match(STARTERS.notice, /^Written by Mercurius/);
    assert.match(STARTERS.notice, /Not official exam content and not a full course\./);
    for (const t of topics) {
      const texts = [t.course.title, t.title, ...Object.values(t.skill).filter((v) => typeof v === 'string')];
      assert.equal(examClaim(...texts), false, t.id);
      assert.ok(!/\b(?:guarantee|official|endorsed|exam score|predicted)\b/i.test(texts.join(' ')), t.id);
      for (const v of Object.values(t.skill)) if (typeof v === 'string') assert.equal(withoutCourseNumbers(v), v.trim(), `no unit numbers: ${t.id}`);
    }
  });

  test('the same list the app ships (ios/Packages/StudyFeature/Sources/StarterTopics.swift), in order', () => {
    const swift = fs.readFileSync(path.join(__dirname, '..', 'ios', 'Packages', 'StudyFeature', 'Sources', 'StarterTopics.swift'), 'utf8');
    const unq = (t) => t.replace(/\\(["\\])/g, '$1');
    const app = [...swift.matchAll(/topic\(\s*"((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)",\s*"((?:[^"\\]|\\.)*)"\s*\)/g)]
      .map((m) => [unq(m[1]), unq(m[2]), unq(m[3]), unq(m[4])]);
    const docs = topics.map((t) => [t.skill.subject, t.skill.topic, t.skill.skill, t.skill.objective]);
    assert.ok(app.length > 0, 'StarterTopics.swift parsed');
    assert.deepEqual(docs, app);
  });

  test('covers the spec\'s courses; ids unique; every skill is a valid request skill', () => {
    const titles = STARTERS.courses.map((c) => c.title);
    for (const course of ['Calculus', 'Chemistry', 'Psychology', 'US History', 'Biology', 'Human Geography']) {
      assert.ok(titles.some((t) => t.endsWith(course)), course);
    }
    const ids = [...STARTERS.courses.map((c) => c.id), ...topics.map((t) => t.id)];
    assert.equal(new Set(ids).size, ids.length);
    for (const t of topics) {
      assert.ok(schemas.PracticeSkill.safeParse(t.skill).success, t.id);
      assert.ok(schemas.PracticeItemsRequest.safeParse({ sessionId: sid(), skill: t.skill, basis: 'starter' }).success, t.id);
    }
  });

  test('every starter topic makes a valid item on a session with no history (mock model)', async () => {
    for (const t of topics) {
      const r = await post(servers.on, '/api/practice/items', { sessionId: sid(), skill: t.skill, basis: 'starter' });
      assert.equal(r.status, 200, `${t.id}: ${JSON.stringify(r.json)}`);
      assert.equal(r.json.basis, 'starter');
      assert.equal(r.json.items.length, 1, t.id);
    }
  });

  test('a five-topic starter plan from five courses in one request', async () => {
    const plan = STARTERS.courses.slice(0, 5).map((c) => ({ skill: c.topics[0].skill, count: 1 }));
    const r = await post(servers.on, '/api/practice/items', { sessionId: sid(), plan, basis: 'starter', mode: 'test' });
    assert.equal(r.status, 200, JSON.stringify(r.json));
    assert.equal(r.json.items.length, 5);
    assert.deepEqual(r.json.items.map((i) => i.planIndex), [0, 1, 2, 3, 4]);
  });
});
