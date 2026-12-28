'use strict';

/**
 * lib/castName: Luna's name reaches the model only on a Discussion turn from
 * an app that shows her, and Mars's only on a Debate turn from an app that
 * shows him, in both USE_UNIFIED_PROMPT states, and the cached prefix never
 * changes for either.
 */

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { LUNA_NAME_NOTE, MARS_NAME_NOTE, castNameNote } = require('../lib/castName');
const { DEBATE_FIT, DISCUSSION_FIT } = require('../lib/fitNote');
const { SAFETY_CORE } = require('../lib/safetyCore');
const { ChatRequest } = require('../lib/schemas');

const IOS = ['blocks_v1', 'platform_ios', 'safety_v1'];
const ASK = 'Is it fair to use AI for homework?';
const CAST = [
  { name: 'Luna', mode: 'discussion', effectiveMode: 'DISCUSSION', capability: 'luna_v1', note: LUNA_NAME_NOTE, fit: DISCUSSION_FIT },
  { name: 'Mars', mode: 'debate', effectiveMode: 'DEBATE', capability: 'mars_v1', note: MARS_NAME_NOTE, fit: DEBATE_FIT },
];

for (const { name, effectiveMode, capability, note } of CAST) {
  test(`${name}: the note is for a ${effectiveMode} turn whose app shows them, and no other`, () => {
    const on = { capabilities: [...IOS, capability], effectiveMode };
    assert.equal(castNameNote(on), note);
    const others = CAST.map((c) => c.capability).filter((c) => c !== capability);
    for (const capabilities of [undefined, null, [], IOS, ['club_v1'], others, capability]) {
      assert.equal(castNameNote({ ...on, capabilities }), '', JSON.stringify(capabilities));
    }
    const modes = ['SOCRATIC', 'ASK', 'DISCUSSION', 'DEBATE', 'CURRICULUM', undefined, 'toString'];
    for (const other of modes.filter((m) => m !== effectiveMode)) {
      assert.equal(castNameNote({ ...on, effectiveMode: other }), '', String(other));
    }
    assert.equal(castNameNote({ ...on, isWidget: true }), '');
    assert.equal(castNameNote({ ...on, inDanger: true }), '');
  });

  test(`${name}: it changes the name, says it is an AI, and leaves the safety rules first`, () => {
    assert.ok(note.includes(`you are ${name}, an AI`));
    assert.match(note, /the SAFETY CORE comes first/);
    assert.doesNotMatch(note, /\bMerc\b/);
    // Safety core rule 2 sends the model to this heading for its name.
    const heading = 'YOUR NAME IN THIS CHAT';
    assert.ok(note.startsWith(`## ${heading}\n`));
    assert.ok(SAFETY_CORE.includes(heading));
  });
}

test('the server takes the capabilities beside every other one', () => {
  const body = { sessionId: 'cast_schema_test', messages: [{ role: 'user', content: ASK }] };
  const capabilities = [...IOS, 'coach_v1', ...CAST.map((c) => c.capability)];
  assert.equal(ChatRequest.safeParse({ ...body, capabilities }).success, true);
});

const servers = [];
const files = [];

before(async () => {
  for (const unified of ['0', '1']) {
    const tag = crypto.randomBytes(4).toString('hex');
    const dbPath = path.join(os.tmpdir(), `merc-cast-${tag}.db`);
    const capture = path.join(os.tmpdir(), `merc-cast-${tag}.jsonl`);
    files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, capture);
    const server = spawnServer({
      SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: capture, USE_UNIFIED_PROMPT: unified,
      SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', MOCK_STREAM_DELAY_MS: '1',
    });
    const { base } = await server.ready;
    servers.push({ unified, base, capture, proc: server.proc });
  }
});

after(() => {
  for (const s of servers) { try { s.proc.kill('SIGKILL'); } catch { /* ignore */ } }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

let count = 0;
/** The system blocks the model got for one turn. */
async function ask(server, { mode, capabilities, content = ASK }) {
  count += 1;
  const sessionId = `cast_test_${server.unified}_${count}`;
  const post = (url, body) => fetch(`${server.base}${url}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(body),
  });
  if (mode) assert.equal((await post('/api/mode', { sessionId, mode })).status, 200);
  const res = await post('/api/chat', { sessionId, messages: [{ role: 'user', content }], ...(capabilities ? { capabilities } : {}) });
  assert.equal(res.status, 200);
  await res.text();
  const lines = fs.readFileSync(server.capture, 'utf8').split('\n').filter(Boolean);
  const { system } = JSON.parse(lines[lines.length - 1]);
  return { prefix: system[0].text, rest: system[1] ? system[1].text : '' };
}

test('through the server, with the unified prompt off and on', { timeout: 60_000 }, async () => {
  for (const server of servers) {
    for (const { name, mode, capability, note, fit } of CAST) {
      const where = `USE_UNIFIED_PROMPT=${server.unified} ${name}`;
      const capabilities = [...IOS, capability];
      const theirs = await ask(server, { mode, capabilities });
      const older = await ask(server, { mode, capabilities: IOS });
      const oldest = await ask(server, { mode });
      assert.ok(theirs.rest.includes(note), where);
      assert.equal(theirs.rest.split(note).length, 2, `${where}: once`);
      assert.equal(theirs.prefix, older.prefix, `${where}: the cached prefix is the same bytes`);
      // The same apps get lib/fitNote's note (tests/fitNote.test.js), right after this one.
      assert.equal(theirs.rest.replace(`${note}\n\n${fit}\n\n`, ''), older.rest, `${where}: and nothing else differs`);
      for (const [turnName, turn] of Object.entries({
        older,
        oldest,
        widget: await ask(server, { mode, capabilities: ['club_v1'] }),
        'the other mode': await ask(server, { mode: CAST.find((c) => c.mode !== mode).mode, capabilities }),
        tutoring: await ask(server, { capabilities }),
        lesson: await ask(server, { mode, capabilities, content: '[CURRICULUM: Unit 1, Lesson 1] Start the lesson.' }),
        basics: await ask(server, { mode, capabilities, content: '[BASICS: Unit 1, Lesson 1] Teach me what an AI chatbot is.' }),
      })) {
        assert.ok(!new RegExp(`\\b${name}\\b`).test(turn.prefix + turn.rest), `${where}: ${turnName}`);
      }
    }
  }
});
