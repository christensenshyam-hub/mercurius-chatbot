'use strict';

// Spec R2 Pass 3 (spec §6 "Capture a short neutral subject, topic, skill and a
// de-identified practice objective … Avoid saving … personal names, school
// details … raw OCR"; "Do not fabricate an AP unit number"). The `skill` on a
// `coach` frame is what the device may save in its study bank, so the server
// checks it in code (lib/coach/card.js parseSkill) before it reaches a frame
// or a card token. Unit tests, then the real server (mock model, synthetic
// fixtures) end to end.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const crypto = require('node:crypto');

const { parseSkill, parseCard, longestRun } = require('../lib/coach/card');
const { spawnServer } = require('./support/spawnServer');

const SKILL = { subject: 'Chemistry', topic: 'Stoichiometry', skill: 'Limiting reactants', objective: 'Determine product yield when two reactant amounts are known.' };
const Q = 'If 5 mol H2 react with 2 mol O2 to form water, how much water forms?';

describe('parseSkill: minimal, de-identified, no invented course numbers', () => {
  test('an ordinary skill is unchanged (same bytes as Pass 1/2)', () => {
    assert.deepEqual(parseSkill(SKILL, { question: Q }), { version: 1, ...SKILL });
  });

  test('personal or school details drop the whole skill (nothing is saved for that answer)', () => {
    const bad = [
      { objective: 'Finish the worksheet for Mr. Rivera.' },
      { objective: 'Limiting reactants quiz for Ms Okafor' },
      { objective: 'Homework for Mr. Rivera' },
      { objective: 'Review Mr. Rivera\'s chemistry quiz.' },
      { objective: 'Practice for our teacher, Ms. Lane.' },
      { subject: 'Chemistry', topic: 'Stoichiometry at my high school' },
      { subject: 'Chemistry at Lincoln High School' },
      { topic: 'Stoichiometry, class period 3' },
      { topic: 'Stoichiometry (3rd period quiz)' },
      { objective: 'Check my homework answers on yields.' },
      { objective: 'Email results to sam.lee@example.org' },
      { objective: 'Call 555-123-4567 about the lab.' },
      { subject: 'Chemistry', topic: 'Westfield Middle School lab' },
    ];
    for (const patch of bad) assert.equal(parseSkill({ ...SKILL, ...patch }), null, JSON.stringify(patch));
  });

  test('a unit / topic / chapter number is removed, never kept or invented; a field left empty drops the skill', () => {
    assert.equal(parseSkill({ ...SKILL, topic: 'Unit 4: Stoichiometry' }).topic, 'Stoichiometry');
    assert.equal(parseSkill({ ...SKILL, topic: 'Stoichiometry (AP Topic 4.5)' }).topic, 'Stoichiometry');
    assert.equal(parseSkill({ ...SKILL, subject: 'AP Chemistry Unit 4' }).subject, 'AP Chemistry');
    assert.equal(parseSkill({ ...SKILL, topic: 'Chapter 12 - Stoichiometry' }).topic, 'Stoichiometry');
    assert.equal(parseSkill({ ...SKILL, topic: 'Unit 4' }), null);
    // Numbers that are part of the content stay.
    assert.equal(parseSkill({ ...SKILL, topic: 'Newton\'s 2nd law' }).topic, 'Newton\'s 2nd law');
    assert.equal(parseSkill({ ...SKILL, topic: 'Periodic trends', skill: 'Period 3 elements' }).skill, 'Period 3 elements');
    // Literature keeps its characters' titles.
    assert.equal(parseSkill({ subject: 'Literature', topic: 'Character', skill: 'Duality', objective: 'Explain what Dr. Jekyll\'s transformation into Mr. Hyde shows.' }).skill, 'Duality');
    assert.equal(parseSkill({ ...SKILL, skill: 'Reconstruction amendments', objective: 'Describe what the 13th, 14th and 15th Amendments changed.' }).objective, 'Describe what the 13th, 14th and 15th Amendments changed.');
  });

  // Finisher review fix: content keeps its people, places and numbers.
  test('literature and history content is kept: characters, named historical schools, sections and chapters', () => {
    const jekyll = { subject: 'English Literature', topic: 'Dr. Jekyll and Mr. Hyde', skill: 'Setting as symbol', objective: 'Explain how a setting detail symbolizes duality in Dr. Jekyll and Mr. Hyde.' };
    assert.deepEqual(parseSkill(jekyll), { version: 1, ...jekyll });
    const darcy = { subject: 'Literature', topic: 'Pride and Prejudice', skill: 'Character change', objective: 'Trace how Elizabeth\'s feelings for Mr. Darcy change.' };
    assert.deepEqual(parseSkill(darcy), { version: 1, ...darcy });
    const littleRock = { subject: 'US History', topic: 'Civil rights', skill: 'School desegregation', objective: 'Explain the significance of the Little Rock Nine at Central High School in 1957.' };
    assert.deepEqual(parseSkill(littleRock), { version: 1, ...littleRock });
    const brown = { subject: 'AP Government', topic: 'Civil rights', skill: 'Brown v. Board', objective: 'Explain how Brown v. Board changed the Topeka school district.' };
    assert.deepEqual(parseSkill(brown), { version: 1, ...brown });
    // A named school in a chemistry skill is still a school detail.
    assert.equal(parseSkill({ ...SKILL, objective: 'Stoichiometry review at Central High School' }), null);
    const article = { subject: 'US Government', topic: 'Constitution', skill: 'Section 1 clauses', objective: 'Explain the powers granted in Section 8 of Article I.' };
    assert.deepEqual(parseSkill(article), { version: 1, ...article });
    assert.equal(parseSkill({ ...article, objective: 'Explain the equal protection clause in Section 1' }).objective, 'Explain the equal protection clause in Section 1');
    const gatsby = { subject: 'Literature', topic: 'The Great Gatsby', skill: 'Symbolism', objective: 'Explain the symbolism of the green light in Chapter 9' };
    assert.deepEqual(parseSkill(gatsby), { version: 1, ...gatsby });
    assert.equal(parseSkill({ ...SKILL, topic: 'AP Topic 4.2 – Limiting reactants' }).topic, 'Limiting reactants');
  });

  test('an objective that copies a run of the student\'s question is replaced by the skill name (no worksheet line in the bank)', () => {
    const copied = parseSkill({ ...SKILL, objective: 'Work out how much water forms when 5 mol H2 react with 2 mol O2' }, { question: Q });
    assert.equal(copied.objective, 'Limiting reactants');
    assert.ok(longestRun('5 mol H2 react with 2 mol O2', Q) >= 6);
    // A short shared phrase is not a copy.
    assert.equal(parseSkill({ ...SKILL, objective: 'Find how much water forms from two reactants.' }, { question: Q }).objective, 'Find how much water forms from two reactants.');
    // Without the question (old callers) nothing is replaced.
    assert.equal(parseSkill({ ...SKILL, objective: 'how much water forms when 5 mol H2 react with 2 mol O2' }).objective, 'how much water forms when 5 mol H2 react with 2 mol O2');
  });

  test('a card keeps working when its skill is dropped (skill: null)', () => {
    const raw = JSON.stringify({ v: 1, kind: 'single_choice', prompt: 'If oxygen doubled, which reactant would run out first?', choices: [{ id: 'a', label: 'Hydrogen' }, { id: 'b', label: 'Oxygen' }], skill: { ...SKILL, objective: 'Homework for Mrs. Patel' } });
    const r = parseCard(raw, { answer: '**4 mol H₂O**', question: Q });
    assert.equal(r.status, 'open');
    assert.equal(r.skill, null);
  });
});

// ---------------------------------------------------------------------------
// end to end: the coach frame and the practice offer carry the cleaned skill

const b64 = (t) => Buffer.from(t, 'utf8').toString('base64');
let srv;
const files = [];

before(async () => {
  const tag = crypto.randomBytes(4).toString('hex');
  const dbPath = path.join(os.tmpdir(), `merc-skillprivacy-${tag}.db`);
  files.push(dbPath, `${dbPath}-wal`, `${dbPath}-shm`);
  const s = spawnServer({ SQLITE_PATH: dbPath, SESSION_PER_MIN: '1000', CHAT_IP_PER_MIN: '1000', IP_DAILY_NEW_SESSIONS: '1000', USE_UNIFIED_PROMPT: '1' });
  const { base } = await s.ready;
  srv = { base, proc: s.proc };
});
after(() => {
  try { srv.proc.kill('SIGKILL'); } catch { /* ignore */ }
  for (const f of files) { try { fs.rmSync(f, { force: true }); } catch { /* ignore */ } }
});

async function frames(payload) {
  const res = await fetch(`${srv.base}/api/chat`, { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(payload) });
  const text = await res.text();
  return text.split('\n\n').filter((l) => l.startsWith('data: ') && l !== 'data: [DONE]').map((l) => JSON.parse(l.slice(6)));
}
const card = (skill) => `**4 mol H₂O**\n\nOxygen runs out first.\n\n<merc_asks>${JSON.stringify({
  v: 1, kind: 'single_choice', prompt: 'If you added 3 mol more hydrogen, what would happen to the water?',
  choices: [{ id: 'a', label: 'Increase' }, { id: 'b', label: 'Stay the same' }], key: 'b', skill,
})}</merc_asks>`;
const ask = (sessionId, model, history = []) => frames({
  sessionId, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first', requestId: crypto.randomUUID(),
  messages: [...history, { role: 'user', content: `${Q} MOCK_SAY_B64:${b64(model)}` }],
});

describe('the coach frame carries only a cleaned skill', () => {
  test('a skill naming a teacher: the card opens, skill null, bankEligible false', async () => {
    const f = (await ask(`sp_${crypto.randomBytes(12).toString('hex')}`, card({ ...SKILL, objective: 'Homework for Mr. Rivera' }))).find((x) => x.type === 'coach');
    assert.equal(f.status, 'open');
    assert.equal(f.skill, null);
    assert.equal(f.bankEligible, false);
  });

  test('a literature skill naming its characters ("Dr. Jekyll and Mr. Hyde") stays savable (finisher review fix)', async () => {
    const jekyll = { subject: 'English Literature', topic: 'Dr. Jekyll and Mr. Hyde', skill: 'Setting as symbol', objective: 'Explain how a setting detail symbolizes duality in Dr. Jekyll and Mr. Hyde.' };
    const f = (await ask(`sp_${crypto.randomBytes(12).toString('hex')}`, card(jekyll))).find((x) => x.type === 'coach');
    assert.equal(f.status, 'open');
    assert.deepEqual(f.skill, { version: 1, ...jekyll });
    assert.equal(f.bankEligible, true);
  });

  test('a made-up unit number is stripped in the frame AND in the practice offer after the card closes', async () => {
    const sessionId = `sp_${crypto.randomBytes(12).toString('hex')}`;
    const fs1 = await ask(sessionId, card({ ...SKILL, topic: 'Unit 4: Stoichiometry' }));
    const c = fs1.find((x) => x.type === 'coach');
    const done = fs1.find((x) => x.type === 'complete');
    assert.deepEqual(c.skill, { version: 1, ...SKILL });
    assert.equal(c.bankEligible, true);
    // The keyed right tap finishes the card with a practice offer built from the token's skill.
    const reply = await frames({
      sessionId, responseMode: 'concise', capabilities: ['blocks_v1', 'platform_ios', 'coach_v1'], tutoring: 'answer_first', requestId: crypto.randomUUID(),
      messages: [{ role: 'user', content: Q }, { role: 'assistant', content: done.reply }, { role: 'user', content: 'I picked B) Stay the same' }],
      coach: { messageId: c.messageId, cardId: c.card.cardId, turn: 0, submissionId: crypto.randomUUID(), token: c.token, choiceId: 'b' },
    });
    const st = reply.find((x) => x.type === 'coach_state');
    assert.equal(st.status, 'finished');
    assert.deepEqual(st.practiceOffer, { skill: { version: 1, ...SKILL } });
  });
});
