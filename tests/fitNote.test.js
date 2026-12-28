'use strict';

/**
 * lib/fitNote: the note that says what a closing question, the labelled
 * argument and the scores are for. It reaches a Debate that shows Mars, a
 * Discussion that shows Luna and a "Guide me first" chat from its second
 * message on, in both USE_UNIFIED_PROMPT states, never a turn about safety
 * nor the reply right after one, and no cached prefix changes for it.
 */

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { spawnServer } = require('./support/spawnServer');
const { DEBATE_FIT, DISCUSSION_FIT, GUIDE_FIT, fitNote } = require('../lib/fitNote');
const { LUNA_NAME_NOTE, MARS_NAME_NOTE } = require('../lib/castName');
const { SAFETY_FIELD_NOTE } = require('../lib/safetyField');

const HEADING = '## FIT THIS REPLY TO THE MESSAGE';
const IOS = ['blocks_v1', 'platform_ios', 'safety_v1'];
const COACH = [...IOS, 'coach_v1'];
const NOTES = { Debate: DEBATE_FIT, Discussion: DISCUSSION_FIT, 'Guide me first': GUIDE_FIT };

const DEBATE = { capabilities: [...IOS, 'mars_v1'], effectiveMode: 'DEBATE', policy: 'legacy' };
const DISCUSSION = { capabilities: [...IOS, 'luna_v1'], effectiveMode: 'DISCUSSION', policy: 'legacy' };
const GUIDE = { capabilities: COACH, effectiveMode: 'SOCRATIC', policy: 'guide_first', replied: true };

test('who gets it: Mars\'s Debate, Luna\'s Discussion, and Guide me first once Merc has replied', () => {
  for (const replied of [false, true]) {
    assert.equal(fitNote({ ...DEBATE, replied }), DEBATE_FIT);
    assert.equal(fitNote({ ...DISCUSSION, replied }), DISCUSSION_FIT);
  }
  assert.equal(fitNote(GUIDE), GUIDE_FIT);
  assert.equal(fitNote({ ...GUIDE, replied: false }), '', 'an opening turn has nothing to follow up on');
});

test('who never does: older apps, Ask, a lesson, the widget, "Explain more", a turn about safety', () => {
  for (const [on, theirs] of [[DEBATE, 'mars_v1'], [DISCUSSION, 'luna_v1']]) {
    const other = theirs === 'mars_v1' ? 'luna_v1' : 'mars_v1';
    for (const capabilities of [undefined, null, [], IOS, COACH, [...IOS, other], theirs]) {
      assert.equal(fitNote({ ...on, capabilities }), '', JSON.stringify(capabilities));
    }
  }
  for (const policy of ['answer_first', 'direct', 'coach_followup', 'legacy', undefined]) {
    assert.equal(fitNote({ ...GUIDE, policy }), '', String(policy));
  }
  for (const on of [DEBATE, DISCUSSION, GUIDE]) {
    for (const effectiveMode of ['CURRICULUM', 'BASICS', undefined, 'toString']) assert.equal(fitNote({ ...on, effectiveMode }), '');
    for (const never of ['isWidget', 'unsafe', 'deep']) assert.equal(fitNote({ ...on, [never]: true }), '', never);
  }
});

test('each says what its shape is for, lets a thanks be a thanks, and leaves the rest to the rules above', () => {
  for (const [mode, text] of Object.entries(NOTES)) {
    assert.ok(text.startsWith(`${HEADING} (never mention it)\n`), mode);
    assert.match(text, /- A quick fact/, mode);
    assert.match(text, /- "Explain that more simply": /, mode);
    assert.match(text, /- A thanks or a goodbye: one short, friendly line\. There is nothing to teach, so no question/, mode);
    assert.match(text, /If the evidence settles it, say what it shows/, `${mode}: a settled fact is not two-sided`);
    assert.match(text, /HOMEWORK COACHING/, `${mode}: a homework problem is still coached`);
    assert.match(text, /the SAFETY CORE comes first\.$/, mode);
    assert.doesNotMatch(text, /\b(?:Merc|Luna|Mars)\b/, `${mode}: the name is lib/castName's`);
  }
  assert.match(DEBATE_FIT, /Use them when the student takes a side, makes or answers a point, or asks you to argue/);
  assert.match(DISCUSSION_FIT, /the scores only when they lay out a view with a reason for it in that message/);
  assert.match(GUIDE_FIT, /A quick fact that isn't a piece of the problem you're coaching/);
  assert.match(GUIDE_FIT, /none of this gives away an answer/);
});

test('an essay question stays the student\'s to answer, and Debate\'s block never holds their side', () => {
  // "is macbeth to blame or is it fate? thats the prompt" is an open question
  // too: HOMEWORK COACHING never offers positions, so this note can't either.
  assert.match(GUIDE_FIT, /- An opinion or an open question that isn't their assignment: .*the strongest reason on each side/);
  assert.match(GUIDE_FIT, /- A question they have to write about .*Ask what THEY think, with no readings or sides to pick from/);
  assert.match(DEBATE_FIT, /- Their view again with no new reason .*The block holds YOUR argument/);
  // A looked-up word ends there; only their own point explained again can hand the turn back.
  for (const text of [DEBATE_FIT, DISCUSSION_FIT]) assert.match(text, /\nAfter explaining your own point again, .*A word they looked up /);
  // Both modes ask for a closing question on every turn, so the note names that rule and says why a look-up is outside it.
  assert.match(DEBATE_FIT, /"End every turn by handing the ball back" is for moves in the debate, and a look-up isn't one/);
  assert.match(DISCUSSION_FIT, /"End with one open question" is for turns about the topic, and a look-up isn't one/);
});

// --- through the server ----------------------------------------------------

const servers = [];
const files = [];

before(async () => {
  for (const unified of ['0', '1']) {
    const tag = crypto.randomBytes(4).toString('hex');
    const dbPath = path.join(os.tmpdir(), `merc-fit-${tag}.db`);
    const capture = path.join(os.tmpdir(), `merc-fit-${tag}.jsonl`);
    files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`, capture);
    const server = spawnServer({
      SQLITE_PATH: dbPath, MOCK_CAPTURE_FILE: capture, USE_UNIFIED_PROMPT: unified, COACH_ENABLED: '1',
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

/** Student and tutor by turns, the student first. */
const thread = (...texts) => texts.map((content, i) => ({ role: i % 2 ? 'assistant' : 'user', content }));

let count = 0;
/** The system blocks the model got for one turn. */
async function send(server, { mode, messages, ...body }) {
  count += 1;
  const sessionId = `fit_test_${server.unified}_${count}`;
  const post = (url, payload) => fetch(`${server.base}${url}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(payload),
  });
  if (mode) assert.equal((await post('/api/mode', { sessionId, mode })).status, 200);
  const from = fs.existsSync(server.capture) ? fs.readFileSync(server.capture, 'utf8').length : 0;
  const res = await post('/api/chat', { sessionId, messages, responseMode: 'concise', ...body });
  assert.equal(res.status, 200);
  await res.text();
  // The answer is the turn's first call (an Ask turn's card is its second).
  const [first] = fs.readFileSync(server.capture, 'utf8').slice(from).split('\n').filter(Boolean);
  const { system } = JSON.parse(first);
  return { prefix: system[0].text, rest: system.slice(1).map((b) => b.text).join('\n\n') };
}

const TOPIC = thread('Schools should ban phones. I am for it.', 'A ban costs more than it saves.', 'thanks');
const SUM = thread('what is 4x - 3 = 25', 'What happens if you get the 4x by itself first?', 'explain that more simply');
const MODES = [
  { name: 'Debate', turn: { mode: 'debate', capabilities: DEBATE.capabilities, messages: TOPIC }, older: { capabilities: IOS }, beside: MARS_NAME_NOTE },
  { name: 'Discussion', turn: { mode: 'discussion', capabilities: DISCUSSION.capabilities, messages: TOPIC }, older: { capabilities: IOS }, beside: LUNA_NAME_NOTE },
  { name: 'Guide me first', turn: { capabilities: COACH, tutoring: 'guide_first', messages: SUM }, older: { capabilities: IOS, tutoring: undefined }, beside: '' },
];

test('the note goes once, after the cached prefix and before the safety field', { timeout: 60_000 }, async () => {
  for (const server of servers) {
    for (const { name, turn, older, beside } of MODES) {
      const where = `USE_UNIFIED_PROMPT=${server.unified} ${name}`;
      const note = NOTES[name];
      const got = await send(server, turn);
      assert.equal(got.rest.split(HEADING).length, 2, `${where}: once`);
      assert.ok(got.rest.includes(`${beside ? `${beside}\n\n` : ''}${note}\n\n${SAFETY_FIELD_NOTE}`), `${where}: its place`);
      assert.ok(!got.prefix.includes(HEADING), `${where}: not in the cached part`);
      const old = await send(server, { ...turn, ...older });
      assert.ok(!old.rest.includes(HEADING), `${where}: an older app`);
      if (beside) assert.equal(got.prefix, old.prefix, `${where}: the cached prefix is the same bytes`);
      const opening = await send(server, { ...turn, messages: turn.messages.slice(0, 1) });
      assert.equal(opening.prefix, got.prefix, `${where}: from the first message to the last`);
      assert.equal(opening.rest.includes(note), name !== 'Guide me first', `${where}: the opening turn`);
    }
  }
});

test('never on Ask, a lesson, the widget or "Explain more"', { timeout: 60_000 }, async () => {
  for (const server of servers) {
    const [debate, , guide] = MODES.map((m) => m.turn);
    for (const [what, turn] of Object.entries({
      Ask: { ...guide, tutoring: 'answer_first', messages: thread('what year did the berlin wall fall', '1989.', 'thanks') },
      lesson: { ...guide, messages: thread('[CURRICULUM: Unit 1, Lesson 1] Start the lesson.', 'A token is a chunk.', '[CURRICULUM: Unit 1, Lesson 1] thanks') },
      basics: { ...guide, messages: thread('[BASICS: Unit 1, Lesson 1] Teach me what an AI chatbot is.', 'A program.', '[BASICS: Unit 1, Lesson 1] thanks') },
      widget: { ...debate, capabilities: ['club_v1', 'mars_v1'] },
      'Explain more': { ...debate, responseMode: 'deep', messages: thread(TOPIC[0].content, TOPIC[1].content, 'Explain more') },
    })) {
      const got = await send(server, turn);
      assert.ok(!(got.prefix + got.rest).includes(HEADING), `USE_UNIFIED_PROMPT=${server.unified} ${what}`);
    }
  }
});

test('never on a turn about safety, nor on the reply right after one; back on the next ordinary one', { timeout: 60_000 }, async () => {
  const DRINK = 'my friend is passed out drunk what do i do';
  const HELP = 'Call 911 now and stay with them. Roll them onto their side.';
  for (const server of servers) {
    for (const { name, turn } of MODES) {
      const first = turn.messages.slice(0, 2).map((m) => m.content);
      const has = async (...texts) => (await send(server, { ...turn, messages: thread(...texts) })).rest.includes(HEADING);
      const where = `USE_UNIFIED_PROMPT=${server.unified} ${name}`;
      assert.equal(await has(...first, DRINK), false, `${where}: the turn itself`);
      assert.equal(await has(...first, DRINK, HELP, 'ok thanks'), false, `${where}: the reply right after`);
      assert.equal(await has(...first, 'thanks'), true, `${where}: an ordinary thanks`);
    }
  }
});

test('a chat about essays gets no writing reminder in Debate or Discussion; a draft in Guide me first still does', { timeout: 60_000 }, async () => {
  const REMINDER = /^## (?:THEIR WORDS|NEXT MOVE|WRITING|THEIR TEXT)\b/m;
  const VIEW = thread('AI should not write essays for students', 'What would change your mind?', 'it takes the thinking away from the person who has to learn it');
  for (const server of servers) {
    for (const { name, turn, older } of MODES.slice(0, 2)) {
      for (const messages of [VIEW.slice(0, 1), VIEW]) {
        for (const body of [turn, { ...turn, ...older }]) {
          const got = await send(server, { ...body, messages });
          assert.doesNotMatch(got.rest, REMINDER, `USE_UNIFIED_PROMPT=${server.unified} ${name}`);
        }
      }
    }
    // A plain request for the writing keeps its reminder, in older apps too.
    for (const { name, turn, older } of MODES.slice(0, 2)) {
      for (const body of [turn, { ...turn, ...older }]) {
        const got = await send(server, { ...body, messages: thread('ok so i need you to write my essay') });
        assert.match(got.rest, /^## WRITING\b/m, `USE_UNIFIED_PROMPT=${server.unified} ${name}`);
      }
    }
    const draft = await send(server, { ...MODES[2].turn, messages: thread('i need a thesis about who is to blame', 'Who do you blame?', 'the captain is to blame because of his plan') });
    assert.match(draft.rest, /^## THEIR WORDS\b/m);
  }
});
