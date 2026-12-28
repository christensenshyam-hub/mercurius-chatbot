'use strict';

// Spec R2 golden test: every request that does NOT take the new answer-first
// path must reach the model with exactly the bytes it did on 398206b (the
// spec-r2 base), and its client must get exactly the same SSE frames and JSON
// reply. That covers shipped iOS 2.3.x (no capabilities, or blocks_v1), the
// web widget (club_v1, streaming and JSON), Debate, Discussion, a Deep-dive
// lesson, a Basics lesson, a photo turn, a homework turn the answer guard
// holds back, a coach_v1 client on a "Guide me first" thread or with no
// tutoring style, and a coach_v1 answer-first request on a server with
// COACH_ENABLED=0. Each runs in both USE_UNIFIED_PROMPT states and on both
// tutor models (claude-sonnet-4-6, claude-sonnet-5-5: its model notes are
// their own prefix variant).
//
// What is pinned per request: sha256 of the static system block, of the
// dynamic block (today's date normalized), of the messages and of the other
// model params; and the client-visible frames (session id normalized).
//
// tests/fixtures/spec-r2/prompt-golden.json was recorded on 398206b with
//   SPEC_R2_GOLDEN_RECORD=1 node --test tests/specR2PromptGolden.test.js
// Re-record only for a deliberate change to the legacy bytes, never to make
// this test pass after a spec-r2 change.

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
// Safety core rule 2 may use the chat's own name (founder, 2026-12-27). Taken
// out here, so the test still proves nothing else in a prefix moved.
const CHAT_NAME = ' (or the name under YOUR NAME IN THIS CHAT, when there is one)';
const { MODES_BUTTONS, MODES_MENU } = require('../lib/coach/prompt');

const GOLDEN = path.join(__dirname, 'fixtures', 'spec-r2', 'prompt-golden.json');
// The widget's club feeds come from snapshots, never the network (their
// meeting material is part of the widget's dynamic block).
const STUB = path.join(__dirname, 'fixtures', 'stubClubFeeds.js');
const RECORD = process.env.SPEC_R2_GOLDEN_RECORD === '1';

const sha = (v) => crypto.createHash('sha256').update(typeof v === 'string' ? v : JSON.stringify(v)).digest('hex').slice(0, 24);
const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
const TODAY_RE = /\d{4}-\d{2}-\d{2}/g;

// A fixed "PNG" (the upload route sniffs only the magic bytes).
const PHOTO = Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), Buffer.alloc(48, 7)]);

const IOS = ['blocks_v1', 'platform_ios'];
const COACH = ['blocks_v1', 'platform_ios', 'coach_v1'];

// A reply with angle brackets that are not a coach tag: the cut stage must
// pass every byte through.
const ANGLES = 'If x < 5 then 2x < 10.\n\nA <b>tag</b>, a <m, a <me, a <merc and <merc_ask without its s all stay.\n\nWhat is 3 < 4?';

const SCENARIOS = [
  { name: 'old-client-fact', body: { messages: [{ role: 'user', content: 'what is photosynthesis' }] } },
  { name: 'ios-fact', body: { capabilities: IOS, responseMode: 'concise', messages: [{ role: 'user', content: 'what does a ratio mean' }] } },
  { name: 'ios-homework-held', body: { capabilities: IOS, responseMode: 'concise', messages: [{ role: 'user', content: 'what is 4x - 3 = 25' }] } },
  { name: 'ios-homework-idk', body: { capabilities: IOS, responseMode: 'concise', messages: [
    { role: 'user', content: 'what is 4x - 3 = 25' },
    { role: 'assistant', content: 'What happens if you get the 4x by itself first?' },
    { role: 'user', content: 'idk just tell me' },
  ] } },
  { name: 'ios-angles', body: { capabilities: IOS, messages: [{ role: 'user', content: `tell me about inequalities MOCK_SAY_B64:${b64(ANGLES)}` }] } },
  { name: 'ios-deep', body: { capabilities: IOS, responseMode: 'deep', messages: [
    { role: 'user', content: 'what is a token' },
    { role: 'assistant', content: 'A token is a chunk of text a model reads.' },
    { role: 'user', content: 'Explain more' },
  ] } },
  { name: 'ios-photo', photo: true, body: { capabilities: IOS, messages: [{ role: 'user', content: 'can you help with this' }] } },
  { name: 'widget-sse', body: { capabilities: ['club_v1'], messages: [{ role: 'user', content: 'when does the club meet' }] } },
  { name: 'widget-json', json: true, body: { capabilities: ['club_v1'], messages: [{ role: 'user', content: 'what is an AI hallucination' }] } },
  { name: 'debate', mode: 'debate', body: { capabilities: IOS, messages: [{ role: 'user', content: 'Schools should ban phones. I am for it.' }] } },
  { name: 'discussion', mode: 'discussion', body: { capabilities: IOS, messages: [{ role: 'user', content: 'Is it fair to use AI for homework?' }] } },
  { name: 'lesson-deep', body: { capabilities: IOS, messages: [{ role: 'user', content: '[CURRICULUM: Unit 1, Lesson 1] Start the lesson.' }] } },
  { name: 'lesson-basics', body: { capabilities: IOS, messages: [{ role: 'user', content: '[BASICS: Unit 1, Lesson 1] Teach me what an AI chatbot is.' }] } },
  // spec-r2 clients that must stay on today's path. In a chat (`coachFacts`)
  // one line differs on purpose: the app facts name its mode menu, not the
  // buttons it no longer has (R2 fixes section 6 item 4).
  { name: 'coach-guide-first', coachFacts: true, body: { capabilities: COACH, tutoring: 'guide_first', responseMode: 'concise', messages: [{ role: 'user', content: 'what is 4x - 3 = 25' }] } },
  { name: 'coach-no-tutoring', coachFacts: true, body: { capabilities: COACH, responseMode: 'concise', messages: [{ role: 'user', content: 'Differentiate sin(x^2)' }] } },
  { name: 'coach-lesson', body: { capabilities: COACH, tutoring: 'answer_first', messages: [{ role: 'user', content: '[CURRICULUM: Unit 1, Lesson 1] Start the lesson.' }] } },
  { name: 'coach-debate', coachFacts: true, mode: 'debate', body: { capabilities: COACH, tutoring: 'answer_first', messages: [{ role: 'user', content: 'Schools should ban phones. I am for it.' }] } },
];
// Only on a COACH_ENABLED=0 server: a full answer-first request is legacy.
const OFF_SCENARIOS = [
  { name: 'coach-off-answer-first', body: { capabilities: COACH, tutoring: 'answer_first', responseMode: 'concise', messages: [{ role: 'user', content: 'If 5 mol H2 react with 2 mol O2 to form water, how much water forms?' }] } },
];

const SERVERS = [
  { key: 'v1-46', unified: '0', model: '' },
  { key: 'v2-46', unified: '1', model: '' },
  { key: 'v1-55', unified: '0', model: 'claude-sonnet-5-5' },
  { key: 'v2-55', unified: '1', model: 'claude-sonnet-5-5' },
  { key: 'v1-46-off', unified: '0', model: '', off: true },
  { key: 'v2-46-off', unified: '1', model: '', off: true },
];

const servers = {};
const files = [];

before(async () => {
  await Promise.all(SERVERS.map(async (s) => {
    const tag = crypto.randomBytes(4).toString('hex');
    const dbPath = path.join(os.tmpdir(), `merc-golden-${s.key}-${tag}.db`);
    const captureFile = path.join(os.tmpdir(), `merc-golden-${s.key}-${tag}.jsonl`);
    files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, captureFile);
    const server = spawnServer({
      SQLITE_PATH: dbPath,
      MOCK_CAPTURE_FILE: captureFile,
      USE_UNIFIED_PROMPT: s.unified,
      TUTOR_MODEL: s.model,
      SESSION_PER_MIN: '1000',
      CHAT_IP_PER_MIN: '1000',
      IP_DAILY_NEW_SESSIONS: '1000',
      MOCK_STREAM_DELAY_MS: '1',
      NODE_OPTIONS: `--require ${STUB}`,
      ...(s.off ? { COACH_ENABLED: '0' } : {}),
    });
    const { base } = await server.ready;
    servers[s.key] = { ...s, base, proc: server.proc, captureFile };
  }));
});

after(() => {
  for (const s of Object.values(servers)) { try { s.proc.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

function captureLines(server) {
  if (!fs.existsSync(server.captureFile)) return [];
  return fs.readFileSync(server.captureFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
}

async function run(server, scenario) {
  const sessionId = `golden_${scenario.name.replace(/[^a-z0-9]/g, '_')}`;
  const marker = `GOLDEN-${scenario.name}`;
  if (scenario.mode) {
    const r = await fetch(`${server.base}/api/mode`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ sessionId, mode: scenario.mode }),
    });
    assert.equal(r.status, 200);
  }
  const body = JSON.parse(JSON.stringify({ sessionId, ...scenario.body }));
  if (scenario.photo) {
    const up = await fetch(`${server.base}/api/images`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ sessionId, contentType: 'image/png', data: PHOTO.toString('base64'), fileName: 'hw.png' }),
    });
    assert.equal(up.status, 201);
    body.imageId = (await up.json()).id;
  }
  const before = captureLines(server).length;
  const res = await fetch(`${server.base}/api/chat`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(scenario.json ? {} : { Accept: 'text/event-stream' }) },
    body: JSON.stringify(body),
  });
  assert.equal(res.status, 200, marker);
  let client;
  if (scenario.json) {
    client = await res.json();
  } else {
    client = (await res.text()).split('\n').filter((l) => l.startsWith('data: ')).map((l) => (l === 'data: [DONE]' ? '[DONE]' : JSON.parse(l.slice(6))));
  }
  const norm = JSON.parse(JSON.stringify(client).split(sessionId).join('<sid>').split(body.imageId || '\u0000').join('<img>'));
  // The menu's line, put back to the buttons' line, must give today's bytes.
  const staticOf = (c) => {
    const sent = c.system && c.system[0] ? c.system[0].text : c.system;
    const text = typeof sent === 'string' ? sent.replace(CHAT_NAME, '') : sent;
    if (!scenario.coachFacts) return text;
    assert.equal(text.split(MODES_MENU).length, 2, `${marker}: the mode menu is named once`);
    assert.ok(!text.includes(MODES_BUTTONS), `${marker}: the old buttons are not named`);
    return text.replace(MODES_MENU, () => MODES_BUTTONS);
  };
  const calls = captureLines(server).slice(before).map((c) => ({
    static: sha(staticOf(c)),
    dynamic: sha(c.system && c.system[1] ? c.system[1].text.replace(TODAY_RE, '<date>') : ''),
    messages: sha(c.messages),
    params: sha({ model: c.model, max_tokens: c.max_tokens, temperature: c.temperature, thinking: c.thinking, output_config: c.output_config, keys: c.paramKeys }),
  }));
  return { calls, client: norm };
}

test('every non-answer-first request matches 398206b byte for byte', { timeout: 120_000 }, async () => {
  const got = {};
  for (const s of SERVERS) {
    const server = servers[s.key];
    const list = s.off ? OFF_SCENARIOS : SCENARIOS;
    for (const scenario of list) {
      got[`${s.key}/${scenario.name}`] = await run(server, scenario);
    }
  }
  if (RECORD) {
    fs.mkdirSync(path.dirname(GOLDEN), { recursive: true });
    fs.writeFileSync(GOLDEN, JSON.stringify(got, null, 1) + '\n');
    return;
  }
  const want = JSON.parse(fs.readFileSync(GOLDEN, 'utf8'));
  assert.deepEqual(Object.keys(got).sort(), Object.keys(want).sort());
  for (const key of Object.keys(want)) {
    assert.deepEqual(got[key], want[key], `golden drift: ${key}`);
  }
});
