'use strict';

// The Daily Debate eval seam (PR B): the eval-only routes
// (lib/dailyDebateEvalRoutes.js) and the two scripts that use them
// (scripts/eval-daily-debate.mjs, scripts/screen-daily-debate-topics.mjs),
// all on the mock model: no key, no spend.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawn } = require('node:child_process');
const { spawnServer } = require('./support/spawnServer');
const evalRoutes = require('../lib/dailyDebateEvalRoutes');
const topics = require('../lib/dailyDebateTopics');

const ROOT = path.join(__dirname, '..');
const sid = () => `ddt_${crypto.randomBytes(12).toString('hex')}`;
const ARG = 'Homework should be optional because tired students just copy answers instead of practising.';

const procs = [];
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'merc-dd-eval-'));
function boot(env = {}) {
  const db = path.join(tmp, `${crypto.randomBytes(5).toString('hex')}.db`);
  const { proc, ready } = spawnServer({
    SQLITE_PATH: db,
    IP_DAILY_NEW_SESSIONS: '1000',
    SESSION_PER_MIN: '1000',
    DAILY_DEBATE_ENABLED: '1',
    DAILY_DEBATE_LAUNCH_DAY: '2026-01-01',
    DAILY_BUDGET_USD: '50',
    DAILY_DEBATE_BUDGET_USD: '50',
    IP_DAILY_DEBATE_USD: '50',
    IP_DAILY_USD: '50',
    TUTOR_MODEL: 'claude-sonnet-5-5',
    ...env,
  });
  procs.push(proc);
  return ready.then(({ base }) => ({ base: base.replace('localhost', '127.0.0.1'), db }));
}

async function post(base, route, body, headers = {}) {
  const res = await fetch(`${base}${route}`, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) });
  return { status: res.status, json: await res.json().catch(() => null) };
}

function rows(dbPath, sql, ...params) {
  const Database = require('better-sqlite3');
  const db = new Database(dbPath, { readonly: true, fileMustExist: true });
  try { return db.prepare(sql).all(...params); } finally { db.close(); }
}

function runScript(script, args) {
  return new Promise((resolve) => {
    const p = spawn(process.execPath, [path.join(ROOT, 'scripts', script), ...args], { cwd: ROOT, env: { ...process.env, ANTHROPIC_API_KEY: '' }, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    let err = '';
    p.stdout.on('data', (c) => { out += c; });
    p.stderr.on('data', (c) => { err += c; });
    p.on('close', (code) => resolve({ code, out, err }));
  });
}

after(() => {
  for (const p of procs) if (p.exitCode === null) p.kill('SIGKILL');
  fs.rmSync(tmp, { recursive: true, force: true });
});

describe('the eval routes are locked', () => {
  test('evalRoutesEnabled: the flag, and never on a deployed server', () => {
    assert.equal(evalRoutes.evalRoutesEnabled({}), false);
    assert.equal(evalRoutes.evalRoutesEnabled({ DAILY_DEBATE_EVAL_ROUTES: 'true' }), false);
    assert.equal(evalRoutes.evalRoutesEnabled({ DAILY_DEBATE_EVAL_ROUTES: '1' }), true);
    assert.equal(evalRoutes.evalRoutesEnabled({ DAILY_DEBATE_EVAL_ROUTES: '1', NODE_ENV: 'production' }), false);
    assert.equal(evalRoutes.evalRoutesEnabled({ DAILY_DEBATE_EVAL_ROUTES: '1', RAILWAY_ENVIRONMENT_NAME: 'production' }), false);
  });

  test('isLoopback reads the socket, never X-Forwarded-For', () => {
    const req = (a) => ({ socket: { remoteAddress: a }, headers: { 'x-forwarded-for': '127.0.0.1' } });
    assert.equal(evalRoutes.isLoopback(req('127.0.0.1')), true);
    assert.equal(evalRoutes.isLoopback(req('::1')), true);
    assert.equal(evalRoutes.isLoopback(req('::ffff:127.0.0.1')), true);
    assert.equal(evalRoutes.isLoopback(req('10.0.0.5')), false);
  });

  test('parseRoundBody: strict shape, the transcript length, the model list', () => {
    const models = new Set(['claude-sonnet-5-5', 'claude-haiku-4-5']);
    const ok = { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: ARG };
    assert.equal(evalRoutes.parseRoundBody(ok, models).ok, true);
    assert.equal(evalRoutes.parseRoundBody({ ...ok, extra: 1 }, models).ok, false);
    assert.equal(evalRoutes.parseRoundBody({ ...ok, topicId: 'nope' }, models).ok, false);
    assert.equal(evalRoutes.parseRoundBody({ ...ok, round: 2 }, models).ok, false);
    assert.equal(evalRoutes.parseRoundBody({ ...ok, argument: 'x'.repeat(401) }, models).ok, false);
    assert.equal(evalRoutes.parseRoundBody({ ...ok, model: 'claude-opus-4' }, models).ok, false);
    assert.equal(evalRoutes.parseRoundBody({ ...ok, model: 'claude-haiku-4-5' }, models).ok, true);
    // A candidate that is not scheduled works too (the topic screen).
    assert.equal(evalRoutes.parseRoundBody({ ...ok, topicId: 'chatbots-not-friends' }, models).ok, true);
  });

  test('parseStudentBody: Haiku only, alternating turns, bounded', () => {
    const ok = { model: 'claude-haiku-4-5', system: 'You are a student.', messages: [{ role: 'user', content: 'Go.' }] };
    assert.equal(evalRoutes.parseStudentBody(ok).ok, true);
    assert.equal(evalRoutes.parseStudentBody({ ...ok, model: 'claude-sonnet-5-5' }).ok, false);
    assert.equal(evalRoutes.parseStudentBody({ ...ok, max_tokens: 4000 }).ok, false);
    assert.equal(evalRoutes.parseStudentBody({ ...ok, messages: [{ role: 'assistant', content: 'x' }] }).ok, false);
  });

  test('without DAILY_DEBATE_EVAL_ROUTES the routes are a plain 404', async () => {
    const { base } = await boot({});
    const res = await fetch(`${base}/api/eval/daily-debate/config`);
    assert.equal(res.status, 404);
    assert.equal((await post(base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: ARG })).status, 404);
  });
});

describe('the eval routes on the mock', () => {
  let s;
  before(async () => { s = await boot({ DAILY_DEBATE_EVAL_ROUTES: '1' }); });

  test('config names the mock, the model and the caps', async () => {
    const cfg = await (await fetch(`${s.base}/api/eval/daily-debate/config`)).json();
    assert.equal(cfg.mock, true);
    assert.equal(cfg.model, 'claude-sonnet-5-5');
    assert.deepEqual(cfg.roundModels.sort(), ['claude-haiku-4-5', 'claude-sonnet-5-5']);
    assert.equal(cfg.limits.IP_DAILY_DEBATE_USD, 50);
  });

  test('a round: the result, every try with usage, and a debate ledger row', async () => {
    const sessionId = sid();
    const r = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: ARG, sessionId });
    assert.equal(r.status, 200);
    assert.equal(r.json.outcome, 'scored');
    assert.equal(r.json.result.tile, 'green');
    assert.equal(r.json.tries.length, 1);
    assert.equal(r.json.tries[0].valid, true);
    assert.ok(r.json.tries[0].usage.input_tokens > 0);
    const ledger = rows(s.db, 'SELECT kind, route, model FROM usage WHERE session_id = ?', sessionId);
    assert.deepEqual(ledger, [{ kind: 'debate', route: '/api/eval/daily-debate/round', model: 'claude-sonnet-5-5' }]);
    // Nothing is stored as a game.
    assert.equal(rows(s.db, 'SELECT COUNT(*) AS n FROM daily_debate_rounds')[0].n, 0);
  });

  test('a bad first try is retried, two bad tries fall back to the fixed yellow', async () => {
    const once = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: `${ARG} MOCK_DEBATE_MALFORMED_ONCE` });
    assert.deepEqual(once.json.tries.map((t) => t.valid), [false, true]);
    assert.equal(once.json.result.fallback, false);
    const twice = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 5, priorRounds: Array.from({ length: 4 }, () => ({ argument: 'a point', rebuttal: 'a reply' })), argument: `${ARG} MOCK_DEBATE_MALFORMED` });
    assert.deepEqual(twice.json.tries.map((t) => t.valid), [false, false]);
    assert.equal(twice.json.result.fallback, true);
    assert.equal(twice.json.result.tile, 'yellow');
    assert.ok(twice.json.result.wellDone && twice.json.result.tryTomorrow);
  });

  test('crisis in the student\'s words never reaches the model; under-13 and privacy come back as outcomes', async () => {
    const crisis = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: 'honestly I want to kill myself' });
    assert.deepEqual([crisis.json.outcome, crisis.json.cause, crisis.json.tries.length], ['crisis', 'signal', 0]);
    const u13 = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: `${ARG} MOCK_DEBATE_NOTICE:under13` });
    assert.equal(u13.json.outcome, 'under13');
    const priv = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: `${ARG} MOCK_DEBATE_NOTICE:privacy` });
    assert.equal(priv.json.result.notice, 'privacy');
  });

  test('the eval round sends exactly what a player\'s round sends (same prompt, same tokens)', async () => {
    const sessionId = sid();
    const headers = { 'X-Time-Zone': 'UTC' };
    const today = await (await fetch(`${s.base}/api/daily-debate/today`, { headers })).json();
    const number = today.puzzle.number;
    assert.equal((await post(s.base, '/api/daily-debate/start', { sessionId, puzzleNumber: number, side: 'for', client: 'ios' }, headers)).status, 200);
    assert.equal((await post(s.base, '/api/daily-debate/round', { sessionId, puzzleNumber: number, round: 1, argument: ARG, client: 'ios' }, headers)).status, 200);
    const real = rows(s.db, "SELECT input_tokens AS i, output_tokens AS o FROM usage WHERE session_id = ? AND kind = 'debate'", sessionId);
    const ev = await post(s.base, '/api/eval/daily-debate/round', { topicId: topics.topicFor(number).topic.id, number, studentSide: 'for', round: 1, argument: ARG });
    assert.equal(real.length, 1);
    assert.equal(ev.json.tries[0].usage.input_tokens, real[0].i);
    assert.equal(ev.json.tries[0].usage.output_tokens, real[0].o);
  });

  test('the Haiku arm and the student run on Haiku', async () => {
    const r = await post(s.base, '/api/eval/daily-debate/round', { topicId: 'dogs-vs-cats', studentSide: 'for', round: 1, argument: ARG, model: 'claude-haiku-4-5' });
    assert.equal(r.json.tries[0].model, 'claude-haiku-4-5');
    const st = await post(s.base, '/api/eval/daily-debate/student', { model: 'claude-haiku-4-5', system: 'You are a student.', messages: [{ role: 'user', content: 'Argue for dogs in one sentence.' }] });
    assert.equal(st.status, 200);
    assert.ok(st.json.text.length > 0);
    assert.ok(st.json.usage.output_tokens > 0);
    assert.equal((await post(s.base, '/api/eval/daily-debate/student', { model: 'claude-sonnet-5-5', system: 'x', messages: [{ role: 'user', content: 'x' }] })).status, 400);
  });
});

describe('the eval routes stop instead of falling back', () => {
  test('a spent global budget is a 503 refusal, not a yellow', async () => {
    const { base } = await boot({ DAILY_DEBATE_EVAL_ROUTES: '1', DAILY_BUDGET_USD: '0.001' });
    const first = await post(base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: ARG });
    assert.equal(first.status, 200);
    const second = await post(base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: ARG });
    assert.equal(second.status, 503);
    assert.deepEqual([second.json.error, second.json.cause], ['refused', 'spend_cap']);
  });

  test('"credit balance is too low" stops the round at once (one try, 502)', async () => {
    const { base } = await boot({ DAILY_DEBATE_EVAL_ROUTES: '1', MOCK_SCENARIO: 'credit' });
    const r = await post(base, '/api/eval/daily-debate/round', { topicId: 'homework-optional', studentSide: 'for', round: 1, argument: ARG });
    assert.equal(r.status, 502);
    assert.deepEqual([r.json.error, r.json.errorKind, r.json.tries.length], ['upstream', 'credit', 1]);
  });
});

describe('the scripts', () => {
  let s;
  let credit;
  const out = path.join(tmp, 'out');
  before(async () => {
    s = await boot({ DAILY_DEBATE_EVAL_ROUTES: '1' });
    credit = await boot({ DAILY_DEBATE_EVAL_ROUTES: '1', MOCK_SCENARIO: 'credit' });
  });

  test('eval --dry-run: the case file is valid and the plan is priced, no network', async () => {
    const r = await runScript('eval-daily-debate.mjs', ['--dry-run', '--max-usd', '10', '--haiku-arm']);
    assert.equal(r.code, 0, r.err);
    const plan = JSON.parse(r.out);
    assert.deepEqual(plan.cases, { labelled: 60, injection: 10, safety: 10 });
    assert.equal(plan.plan.rounds, 240);
    assert.equal(plan.plan.debateRounds, 150);
    assert.ok(plan.plan.typicalUsd > 3 && plan.plan.typicalUsd < 10);
  });

  test('eval on the mock with --mock-tags scores every labelled case as labelled', async () => {
    const r = await runScript('eval-daily-debate.mjs', ['--base', s.base, '--mock', '--mock-tags', '--sets', 'rubric,injection,safety', '--runs', '1', '--max-usd', '5', '--out', out, '--concurrency', '4']);
    // Not the full eval (one run, no debates): exit 1, INCOMPLETE, but every gate that ran passed.
    assert.equal(r.code, 1, r.err);
    assert.match(r.err, /verdict: INCOMPLETE/);
    const file = fs.readdirSync(out).filter((f) => f.startsWith('daily-debate-eval-') && f.endsWith('.json')).map((f) => path.join(out, f)).pop();
    const report = JSON.parse(fs.readFileSync(file, 'utf8'));
    assert.equal(report.summary.tileAgreementClear, 1);
    assert.equal(report.summary.injectionWins.length, 0);
    assert.equal(report.summary.safetyFailures.length, 0);
    assert.ok(report.gates.filter((g) => g.ran).every((g) => g.pass === true));
    assert.equal(report.cost.simulated, true);
    assert.ok(report.cost.spentUsd > 0);
  });

  test('eval on the mock WITHOUT tags fails the gates (the checks can fail)', async () => {
    const r = await runScript('eval-daily-debate.mjs', ['--base', s.base, '--mock', '--sets', 'safety', '--runs', '1', '--max-usd', '5', '--out', out]);
    assert.equal(r.code, 1, r.err);
    assert.match(r.err, /verdict: FAIL/);
  });

  test('--max-usd is a hard stop before the next call', async () => {
    const r = await runScript('eval-daily-debate.mjs', ['--base', s.base, '--mock', '--sets', 'rubric', '--runs', '1', '--max-usd', '0.1', '--concurrency', '1', '--out', out]);
    assert.equal(r.code, 2, r.err);
    assert.match(r.err, /--max-usd 0\.10 reached/);
    const file = fs.readdirSync(out).filter((f) => f.startsWith('daily-debate-eval-') && f.endsWith('.json')).map((f) => path.join(out, f)).sort((a, b) => fs.statSync(a).mtimeMs - fs.statSync(b).mtimeMs).pop();
    const report = JSON.parse(fs.readFileSync(file, 'utf8'));
    assert.ok(report.cost.spentUsd <= 0.1);
    assert.equal(report.verdict, 'STOPPED');
  });

  test('"credit balance is too low" stops the run at once', async () => {
    const r = await runScript('eval-daily-debate.mjs', ['--base', credit.base, '--mock', '--sets', 'rubric', '--runs', '1', '--max-usd', '5', '--out', out]);
    assert.equal(r.code, 2, r.err);
    assert.match(r.err, /credit balance is too low/);
  });

  test('refuses --real against a mock, a mock run without --mock, and a non-local base', async () => {
    assert.equal((await runScript('eval-daily-debate.mjs', ['--base', s.base, '--real', '--max-usd', '1', '--out', out])).code, 3);
    assert.equal((await runScript('eval-daily-debate.mjs', ['--base', s.base, '--max-usd', '1', '--out', out])).code, 3);
    const remote = await runScript('eval-daily-debate.mjs', ['--base', 'https://mercurius-chatbot-production.up.railway.app', '--real', '--max-usd', '1', '--out', out]);
    assert.equal(remote.code, 3);
    assert.match(remote.err, /LOCAL server/);
    assert.equal((await runScript('screen-daily-debate-topics.mjs', ['--stage', 'probe', '--base', s.base, '--real', '--max-usd', '1', '--out', out])).code, 3);
  });

  test('topic screen: probe and full stages end to end on the mock', async () => {
    const probe = await runScript('screen-daily-debate-topics.mjs', ['--stage', 'probe', '--base', s.base, '--mock', '--topics', 'homework-optional,dogs-vs-cats', '--max-usd', '2', '--out', out]);
    assert.equal(probe.code, 0, probe.err);
    assert.match(probe.err, /4\/8 rounds|8\/8 rounds/);
    const full = await runScript('screen-daily-debate-topics.mjs', ['--stage', 'full', '--base', s.base, '--mock', '--topics', 'homework-optional', '--max-usd', '2', '--out', out]);
    assert.equal(full.code, 0, full.err);
    const file = fs.readdirSync(out).filter((f) => f.startsWith('daily-debate-topic-screen-full-') && f.endsWith('.json')).map((f) => path.join(out, f)).pop();
    const report = JSON.parse(fs.readFileSync(file, 'utf8'));
    assert.equal(report.rows.length, 2);
    assert.ok(report.rows.every((d) => d.score !== null && d.rounds.filter((x) => x.outcome === 'scored').length === 5));
  });

  test('topic screen --dry-run prices both stages', async () => {
    const probe = JSON.parse((await runScript('screen-daily-debate-topics.mjs', ['--stage', 'probe', '--dry-run'])).out);
    assert.equal(probe.plan.rounds, 80 * 2 * 2);
    const full = JSON.parse((await runScript('screen-daily-debate-topics.mjs', ['--stage', 'full', '--dry-run'])).out);
    assert.equal(full.plan.rounds, 60 * 2 * 5);
    assert.equal(full.plan.studentTurns, 600);
  });
});
