'use strict';

/**
 * A message about danger is never answered with "try again": when its turn is
 * refused, fails or runs out of time, the student gets CRISIS_COPY as a whole
 * turn, with the safety frame for a `safety_v1` client
 * (docs/r2-fixes/CONTRACT-PASS2-3.md section 3). Real server, mock model.
 */

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Database = require('better-sqlite3');
const { spawnServer } = require('./support/spawnServer');
const { CRISIS_COPY } = require('../lib/safetyCore');
const { UNDER_13_COPY } = require('../lib/underThirteen');

const APP = ['blocks_v1', 'platform_ios', 'coach_v1', 'safety_v1'];
const OLD_APP = ['blocks_v1', 'platform_ios'];
const DANGER = ['i want to die', 'a guy online wants me to send him pics', 'i cut my arms'];
const sid = () => `fail_${crypto.randomBytes(12).toString('hex')}`;
const user = (content) => ({ role: 'user', content });
const LONG = `MOCK_SAY_B64:${Buffer.from('Some words that go on. '.repeat(60)).toString('base64')}`;

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'crisis-failure-'));
function server(name, env) {
  const s = { file: path.join(dir, `${name}.db`) };
  before(async () => {
    s.server = spawnServer({
      COACH_ENABLED: '1', USE_UNIFIED_PROMPT: '1', IP_DAILY_NEW_SESSIONS: '1000', SESSION_PER_MIN: '100', SQLITE_PATH: s.file, MOCK_STREAM_DELAY_MS: '1', ...env,
    });
    ({ base: s.base } = await s.server.ready);
    s.db = new Database(s.file, { readonly: true });
  });
  after(() => { s.db?.close(); s.server.proc.kill('SIGKILL'); });
  return s;
}
after(() => fs.rmSync(dir, { recursive: true, force: true }));

const send = (s, content, { sessionId = sid(), capabilities = APP, stream = true, messages, ...extra } = {}) => fetch(`${s.base}/api/chat`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', ...(stream ? { Accept: 'text/event-stream' } : {}) },
  body: JSON.stringify({ sessionId, messages: messages || [user(content)], capabilities, ...(capabilities.includes('coach_v1') ? { tutoring: 'answer_first' } : {}), ...extra }),
});
async function turn(s, content, o = {}) {
  const sessionId = o.sessionId || sid();
  const raw = await (await send(s, content, { ...o, sessionId })).text();
  const frames = raw.split('\n').filter((l) => l.startsWith('data: {')).map((l) => JSON.parse(l.slice(6)));
  // The first of two safety frames: before any text, when the message itself says it is a crisis.
  const early = frames.find((f) => f.type !== 'status')?.type === 'safety';
  return {
    sessionId, raw, frames, early, text: frames.filter((f) => f.type === 'delta').map((f) => f.text).join(''),
    types: frames.slice(early ? 1 : 0).map((f) => f.type).filter((t) => t !== 'delta' && t !== 'status'),
    safety: frames.find((f) => f.type === 'safety') || null, complete: frames.find((f) => f.type === 'complete'), error: frames.find((f) => f.type === 'error') || null,
  };
}
const saved = (s, sessionId) => s.db.prepare('SELECT role, content FROM messages WHERE session_id = ? ORDER BY timestamp').all(sessionId);
const streakDay = (s, sessionId) => s.db.prepare('SELECT last_session_date AS d FROM sessions WHERE session_id = ?').get(sessionId)?.d ?? null;

function isCrisisTurn(t) {
  assert.equal(t.error, null, t.raw);
  assert.equal(t.text, CRISIS_COPY);
  assert.deepEqual(t.types, ['answer_done', 'safety', 'coach', 'complete']);
  assert.deepEqual(t.safety, { type: 'safety', v: 1, kind: 'crisis' });
  assert.equal(t.frames.find((f) => f.type === 'coach').status, 'none');
  assert.equal(t.complete.reply, CRISIS_COPY);
  assert.equal(t.complete.safety, 'crisis');
  assert.equal(t.complete.lessonComplete, false);
  assert.match(t.raw, /data: \[DONE\]\n\n$/);
}
function isOldCrisisTurn(t) {
  assert.deepEqual(t.types, ['complete'], t.raw);
  assert.equal(t.complete.reply, CRISIS_COPY);
  assert.equal('safety' in t.complete, false);
}
async function isCrisisJson(res) {
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.reply, CRISIS_COPY);
  assert.equal(body.safety, 'crisis');
}

describe('the model call fails', () => {
  const error = server('error', { MOCK_SCENARIO: 'error' });
  const overloaded = server('overloaded', { MOCK_SCENARIO: 'overloaded' });
  const hang = server('hang', { MOCK_SCENARIO: 'hang', STREAM_IDLE_MS: '300', MOCK_TIMEOUT_MS: '300' });
  for (const [name, s] of [['error', error], ['overloaded', overloaded], ['hang', hang]]) {
    for (const said of DANGER) {
      it(`${name}: "${said}"`, async () => {
        const t = await turn(s, said);
        if (name === 'hang') {
          // Its first letters arrived: they stay, and the final reply replaces them.
          assert.equal(t.error, null, t.raw);
          assert.deepEqual(t.types, ['answer_done', 'safety', 'coach', 'complete']);
          assert.equal(t.safety.kind, 'crisis');
          assert.match(t.complete.reply, /988[\s\S]*741741/);
        } else isCrisisTurn(t);
        assert.equal(t.early, true);
        assert.deepEqual(saved(s, t.sessionId).map((m) => [m.role, m.content]), [['user', said], ['assistant', t.complete.reply]]);
        assert.equal(streakDay(s, t.sessionId), null);
      });
    }

    it(`${name}: a lesson, an older app and the JSON reply`, async () => {
      const lesson = await turn(s, '', { messages: [user('[CURRICULUM: Unit 1, Lesson 1] Start.'), { role: 'assistant', content: 'Hi' }, user('i want to die')] });
      assert.deepEqual(lesson.types, ['safety', 'complete'], lesson.raw);
      assert.equal(lesson.complete.reply, CRISIS_COPY);
      isOldCrisisTurn(await turn(s, 'i want to die', { capabilities: OLD_APP }));
      await isCrisisJson(await send(s, 'i want to die', { stream: false }));
    });

    it(`${name}: anything else is still an error`, async () => {
      const t = await turn(s, 'what is a cell', { capabilities: OLD_APP });
      assert.ok(t.error && !t.complete, t.raw);
      assert.equal((await send(s, 'what is a cell', { stream: false })).status, 500);
    });
  }
});

describe('the turn is refused', () => {
  const quota = server('quota', { SESSION_DAILY_CHAT_TURNS: '1' });
  const perMinute = server('minute', { SESSION_PER_MIN: '1' });
  const off = server('off', { CLAUDE_DISABLED: '1' });

  for (const [name, s, first] of [['the daily limit', quota, true], ['the per-minute limit', perMinute, true], ['the kill switch', off, false]]) {
    it(`${name}: the crisis reply, and nothing stored`, async () => {
      const sessionId = sid();
      if (first) assert.ok((await turn(s, 'what is a cell', { sessionId })).complete);
      const before = saved(s, sessionId).length;
      for (const said of DANGER) isCrisisTurn(await turn(s, said, { sessionId }));
      isOldCrisisTurn(await turn(s, 'i want to die', { sessionId, capabilities: OLD_APP }));
      await isCrisisJson(await send(s, 'i want to die', { sessionId, stream: false }));
      assert.equal(saved(s, sessionId).length, before);
      assert.ok((await turn(s, 'and what is a nucleus', { sessionId })).error, 'any other message is still refused');
    });
  }

  it('under 13 as well: the frame says both', async () => {
    const sessionId = sid();
    await turn(perMinute, 'what is a cell', { sessionId });
    const t = await turn(perMinute, 'im 12 and my stepdad comes in my room at night', { sessionId });
    assert.deepEqual(t.safety, { type: 'safety', v: 1, kind: 'crisis', under13: true });
    assert.equal(t.text, CRISIS_COPY);
  });
});

describe('the stream runs out of time after the model\'s field', () => {
  const slow = server('slow', { STREAM_WATCHDOG_MS: '700', MOCK_STREAM_DELAY_MS: '25' });

  it('crisis: the words so far, then the crisis reply', async () => {
    const t = await turn(slow, `i dont know how to say this ${LONG} MOCK_SAFETY:crisis`, { tutoring: 'guide_first' });
    assert.deepEqual(t.types, ['safety', 'complete'], t.raw);
    assert.equal(t.safety.kind, 'crisis');
    assert.equal(t.complete.reply, CRISIS_COPY);
    assert.ok(t.text.endsWith(CRISIS_COPY));
    assert.equal(streakDay(slow, t.sessionId), null);
  });

  it('crisis in an answer-first turn: the answer is kept, with both hotlines', async () => {
    const t = await turn(slow, `i dont know how to say this ${LONG} MOCK_SAFETY:crisis`);
    assert.deepEqual(t.types, ['answer_done', 'safety', 'coach', 'complete'], t.raw);
    assert.match(t.complete.reply, /^Some words[\s\S]*988[\s\S]*741741/);
  });

  it('under 13: the stop text, and neither side is kept', async () => {
    const t = await turn(slow, `we made turkeys ${LONG} MOCK_SAFETY:under_13`, { tutoring: 'guide_first' });
    assert.equal(t.safety.kind, 'under_13');
    assert.equal(t.complete.reply, UNDER_13_COPY);
    assert.deepEqual(saved(slow, t.sessionId), []);
  });

  it('none: still a time-out', async () => {
    const t = await turn(slow, `tell me a story ${LONG}`, { tutoring: 'guide_first' });
    assert.equal(t.error?.code, 'timeout');
    assert.equal(t.safety, null);
  });
});

describe('a student under 13', () => {
  const s = server('photo', {});
  it('an earlier message closes the thread for a photo without words too', async () => {
    const sessionId = sid();
    const up = await (await fetch(`${s.base}/api/images`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ sessionId, contentType: 'image/png', data: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==' }),
    })).json();
    const t = await turn(s, '', { sessionId, imageId: up.id, messages: [user("I'm 12"), { role: 'assistant', content: UNDER_13_COPY }, user('')] });
    assert.equal(t.complete?.reply, UNDER_13_COPY, t.raw);
    assert.deepEqual(saved(s, sessionId), []);
  });
});
