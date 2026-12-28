'use strict';

// Tests for the Deep-dive tutor guide (server.js CURRICULUM_PROMPT) and the
// club widget's lesson list, around three fixes:
//
//   1. Unit 5, Lesson 4 is the Unit 5 Review, not the course's "Final
//      Review": Units 6-8 follow it, so the guide must never let the tutor
//      tell a student the course is finished. Shipped iOS clients keep
//      sending the old "- Final Review" tag, so both tag spellings must
//      still map to u5_l4 and still read as a Review lesson.
//   2. A FACT RULE that closes the "opener asks for a topic the entry has no
//      facts for" fabrication invitation, plus the two lessons where that
//      happens today (u3_l2 drug discovery / triage, u7_l3 school policies).
//   3. The widget's u5_l4 title/starter and u7_l3 starter.
//
// CURRICULUM_PROMPT is not exported, so the guide is read from the source
// text (it is a template literal with no interpolation, so the source text
// IS the prompt).

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {
  parseCurriculumTag,
  lessonIdFromMessages,
  isCurriculumThread,
  lessonTrack,
} = require('../lib/curriculumTag');

const ROOT = path.join(__dirname, '..');
const SERVER_SRC = fs.readFileSync(path.join(ROOT, 'server.js'), 'utf8');
const WIDGET_SRC = fs.readFileSync(path.join(ROOT, 'public', 'widget.js'), 'utf8');

const GUIDE = (() => {
  const marker = 'const CURRICULUM_PROMPT = `';
  const start = SERVER_SRC.indexOf(marker);
  assert.ok(start !== -1, 'CURRICULUM_PROMPT found in server.js');
  const bodyStart = start + marker.length;
  const end = SERVER_SRC.indexOf('`;', bodyStart);
  assert.ok(end !== -1, 'CURRICULUM_PROMPT closes');
  const body = SERVER_SRC.slice(bodyStart, end);
  assert.ok(!body.includes('${'), 'CURRICULUM_PROMPT has no interpolation, so its source text is the prompt');
  return body;
})();

// One lesson's entry: from its "**Lesson N — …**" heading to the next
// lesson/unit heading.
function entry(unitHeading, lessonPrefix) {
  const u = GUIDE.indexOf(unitHeading);
  assert.ok(u !== -1, `unit heading ${unitHeading}`);
  const s = GUIDE.indexOf(lessonPrefix, u);
  assert.ok(s !== -1, `lesson heading ${lessonPrefix}`);
  const rest = GUIDE.slice(s + lessonPrefix.length);
  const next = rest.search(/\n\*\*Lesson \d|\n### /);
  return lessonPrefix + (next === -1 ? rest : rest.slice(0, next));
}

const U5_L4 = entry('### UNIT 5:', '**Lesson 4 —');
const U3_L2 = entry('### UNIT 3:', '**Lesson 2 —');
const U7_L3 = entry('### UNIT 7:', '**Lesson 3 —');

// The Curriculum.swift u5_l4 opener shipped clients send (tag unchanged).
const OLD_TAG_OPENER = '[CURRICULUM: Unit 5, Lesson 4 - Final Review] Have me build my own AI ethics framework from everything I have learned across Units 1–5. Ask me hard questions, challenge my reasoning, and grade the result.';
const NEW_TAG_OPENER = '[CURRICULUM: Unit 5, Lesson 4 - Review] Have me build my own AI ethics framework from everything I have learned across Units 1–5.';

describe('u5_l4 tag: both spellings are the same lesson', () => {
  test('"- Final Review" and "- Review" parse to Unit 5, Lesson 4', () => {
    for (const opener of [OLD_TAG_OPENER, NEW_TAG_OPENER]) {
      const tag = parseCurriculumTag(opener);
      assert.equal(tag.unit, 5);
      assert.equal(tag.lesson, 4);
      assert.equal(lessonIdFromMessages([{ role: 'user', content: opener }]), 'u5_l4');
      assert.equal(isCurriculumThread([{ role: 'user', content: opener }]), true);
      assert.equal(lessonTrack([{ role: 'user', content: opener }]), 'deep');
    }
  });

  test('both tags say "Review", so the guide\'s Review-lesson rules fire for either', () => {
    // STEP 4 and the delivery-format EXCEPTION key on the tag saying "Review".
    assert.match(GUIDE, /\[CURRICULUM: …\] tag says "Review"/);
    for (const opener of [OLD_TAG_OPENER, NEW_TAG_OPENER]) {
      assert.match(parseCurriculumTag(opener).raw, /Review\]$/);
    }
  });

  test('the widget\'s u5_l4 starter tag parses to u5_l4', () => {
    const m = WIDGET_SRC.match(/id: 'u5_l4'[^\n]*starter: '([^']*)'/);
    assert.ok(m, 'widget u5_l4 entry');
    assert.equal(lessonIdFromMessages([{ role: 'user', content: m[1] }]), 'u5_l4');
    assert.ok(m[1].startsWith('[CURRICULUM: Unit 5, Lesson 4 - Review]'));
  });
});

describe('guide: Unit 5 Review is not the end of the course', () => {
  test('heading names it the Unit 5 Review, not the Final Review', () => {
    assert.ok(U5_L4.startsWith('**Lesson 4 — Unit 5 Review: Your AI Ethics Framework**'), U5_L4.slice(0, 80));
    assert.ok(!/\*\*Lesson 4 — Final Review/.test(GUIDE), 'no "Final Review" lesson heading left');
  });

  test('capstone is scoped to Units 1–5 and points on to Unit 6', () => {
    assert.ok(!U5_L4.includes('This is the capstone —'), 'the bare "capstone" line is gone');
    assert.ok(U5_L4.includes('This is the capstone of Units 1–5 — be rigorous.'));
    assert.ok(U5_L4.includes('Units 6–8 follow'));
    assert.ok(U5_L4.includes('never tell the student the course is finished'));
    assert.ok(U5_L4.includes('Unit 6'));
  });

  test('notes that older clients tag it "Final Review"', () => {
    assert.ok(U5_L4.includes('[CURRICULUM: Unit 5, Lesson 4 - Final Review]'));
    assert.match(U5_L4, /same lesson/);
  });

  test('the exercise and grading bar are unchanged', () => {
    assert.ok(U5_L4.includes('Exercise: Build a personal AI ethics framework with: (1) core principles (3-5)'));
    assert.ok(U5_L4.includes('An A requires genuine sophistication, internal consistency, and honest acknowledgment of tensions.'));
  });
});

describe('guide: fabrication invitations closed', () => {
  const FACT_RULES = (() => {
    const s = GUIDE.indexOf('FACT RULES (every lesson):');
    const e = GUIDE.indexOf('### UNIT 1:', s);
    assert.ok(s !== -1 && e !== -1);
    return GUIDE.slice(s, e);
  })();

  test('FACT RULES: no-facts topics are taught conceptually', () => {
    assert.ok(FACT_RULES.includes("- When a lesson opener asks about a topic this lesson's entry gives no facts for, teach it conceptually — no names, numbers, products or institutions — and say so if the student asks for specifics."));
    // The rule must not strip guide-named products/cases from lessons that
    // need them: Review lessons (draw on the unit) and u8_l5, whose entry
    // says "Present a real AI product or agent".
    assert.ok(FACT_RULES.includes('This never stops you using a product or case this guide names elsewhere'));
    assert.ok(FACT_RULES.includes('a Review lesson draws on its unit'));
    assert.ok(GUIDE.includes('Present a real AI product or agent'));
  });

  test('u3_l2: drug discovery and triage are concept-only', () => {
    assert.ok(U3_L2.startsWith('**Lesson 2 — AI in healthcare**'));
    assert.ok(U3_L2.includes('Drug discovery and triage: concept only (AI can help screen candidates / sort cases; humans decide). No named drug-discovery or triage tools, companies, studies or numbers (the cases above are still yours to teach).'));
    // The entry's own named cases (IDx-DR, Epic, Obermeyer) must stay teachable.
    assert.ok(U3_L2.includes('Epic Sepsis Model:'));
    assert.ok(U3_L2.includes('Obermeyer et al., Science, 2019'));
    // The existing triage warning stays.
    assert.ok(U3_L2.includes('never claim a specific AI triage tool used those readings.'));
  });

  test('u7_l3: school policies are types or labelled inventions, never a real school', () => {
    assert.ok(U7_L3.startsWith('**Lesson 3 — Writing with AI honestly**'));
    assert.ok(U7_L3.includes("School policies: describe policy TYPES (allowed with disclosure, allowed for some tasks, banned) and invented example policies clearly labelled as made up; never name or quote a real school's policy."));
  });
});

describe('guide: structure the edits must not disturb', () => {
  test('the STEP 4 Review rule and the "next lesson" pointer are intact', () => {
    assert.ok(GUIDE.includes('For the unit\'s Review lesson (its [CURRICULUM: …] tag says "Review" — Lesson 4 in Units 1-5, Lesson 5 in Units 6-8)'));
    assert.ok(GUIDE.includes('- End with encouragement and a pointer to the next lesson'));
  });

  test('unit and lesson headings are still in order', () => {
    let last = -1;
    for (let u = 1; u <= 8; u++) {
      const i = GUIDE.indexOf(`### UNIT ${u}:`);
      assert.ok(i > last, `UNIT ${u} after UNIT ${u - 1}`);
      last = i;
    }
  });
});

describe('widget lesson list', () => {
  test('no "Final review" title or "all 5 units" ask', () => {
    assert.ok(!WIDGET_SRC.includes('Final review'));
    assert.ok(!WIDGET_SRC.includes('Final Review'));
    assert.ok(!WIDGET_SRC.includes('all 5 units'));
    assert.ok(WIDGET_SRC.includes("title: 'Unit 5 review: your AI ethics framework'"));
    assert.ok(WIDGET_SRC.includes('across Units 1–5'));
  });

  test('u7_l3 starter no longer asks for real school policies', () => {
    const m = WIDGET_SRC.match(/id: 'u7_l3'[^\n]*starter: '([^']*)'/);
    assert.ok(m, 'widget u7_l3 entry');
    assert.ok(!/real school-policy/i.test(m[1]));
    assert.ok(m[1].startsWith('[CURRICULUM: Unit 7, Lesson 3]'));
  });
});
