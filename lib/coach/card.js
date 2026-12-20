'use strict';

/**
 * Validates the model's "Merc asks" block (docs/spec-r2/DESIGN.md §3). The
 * model's JSON is untrusted: it is parsed, checked against a strict schema
 * and either accepted as a card or rejected with a coarse reason. Never
 * repaired, never filled in with a generic card.
 *
 * parseCard(raw, { answer }) →
 *   { status: 'open', card: { kind, prompt, choices }, skill | null }
 *   { status: 'none' }                                  the model chose no card
 *   { status: 'unavailable', reason: 'missing' | 'malformed' | 'unsafe' }
 *
 * `raw` is the text between <merc_asks> and </merc_asks> (lib/coach/cutStage),
 * or null/undefined when the model wrote no block. `answer` is the visible
 * answer text: a card prompt that repeats the answer's first line verbatim is
 * rejected ('unsafe': it would just make the student repeat the answer).
 *
 * `question` (optional) is the student's question: a skill objective that
 * copies a run of it is replaced (Pass 3, parseSkill below).
 *
 * Kinds: single_choice (2–4 choices), two_interpretations (exactly 2),
 * short_text (no choices), none. Choice ids are 'a'–'d', unique, in order;
 * labels ≤ 80 chars and distinct. "I'm not sure" is never a choice (the
 * client adds it): a choice that says it is dropped as malformed. The skill
 * payload is optional and validated on its own: a bad skill is dropped
 * (skill: null) without failing the card.
 */

const { z } = require('zod');

const MAX_RAW = 4000;
const MAX_PROMPT = 240;
const MAX_LABEL = 80;

const Choice = z.object({
  id: z.enum(['a', 'b', 'c', 'd']),
  label: z.string().trim().min(1).max(MAX_LABEL),
}).strict();

const Skill = z.object({
  subject: z.string().trim().min(1).max(60),
  topic: z.string().trim().min(1).max(80),
  skill: z.string().trim().min(1).max(80),
  objective: z.string().trim().min(1).max(160),
}).strict();

const CardBlock = z.object({
  v: z.literal(1),
  kind: z.enum(['single_choice', 'two_interpretations', 'short_text']),
  prompt: z.string().trim().min(8).max(MAX_PROMPT),
  choices: z.array(Choice).max(4).optional(),
  skill: z.unknown().optional(),
  // Pass 2: the id of the one defensible choice on a single_choice card. It
  // never reaches the client: lib/coach/frames seals it into the card token,
  // so a tap is assessed in code. A key that doesn't fit is dropped (the card
  // still works; its taps are then assessed by the follow-up reply).
  key: z.unknown().optional(),
}).strict();

const NoneBlock = z.object({ v: z.literal(1), kind: z.literal('none') }).strict();

const UNSURE_RE = /^(?:i'?m |i am )?(?:not sure|unsure|don'?t know|no idea|idk)\b/i;
const LINK_RE = /https?:\/\/|www\./i;

function looksLikeMarkup(text) {
  const t = String(text).toLowerCase();
  return t.includes('</') || t.includes('```') || /<[a-z][a-z0-9_]*[\s>/]/.test(t)
    || /\[(?:key|ex|q|lesson_complete|curriculum|source)\b/i.test(t) || LINK_RE.test(t);
}

const plain = (t) => String(t || '').replace(/[*_`#>]/g, '').replace(/\s+/g, ' ').trim().toLowerCase();

/** The answer's first non-empty line, markdown stripped. */
function answerLine(answer) {
  const line = String(answer || '').split('\n').map(plain).find((l) => l.length > 0);
  return line || '';
}

// ---------------------------------------------------------------------------
// Spec R2 Pass 3 (spec §6): the skill payload is what the device may save in
// its study bank, so it must be minimal and de-identified, and never invent a
// course mapping. Checked in code, never left to the prompt:
//   - personal or school details (an email, a phone number, a teacher named
//     in a class context ("homework for Mr. Rivera", "Ms. Okafor's quiz"),
//     "my school", "class period 3", "my teacher"; a named school outside a
//     history / civics / literature skill) → the skill is dropped
//     (skill: null, bankEligible: false): nothing is saved for that answer
//   - a LEADING unit / topic / module / lesson / chapter label ("Unit 4:",
//     "AP Topic 4.2 –"), a trailing "Unit 4" / "Topic 4.2", or one in parentheses
//     ("(AP Topic 4.5)") → removed (the repository has no validated course
//     mapping); a field left empty drops the skill. Numbers inside the content
//     ("Section 8 of Article I", "the green light in Chapter 9") stay.
//   - an objective that copies a run of the student's question (a worksheet
//     line, not a reusable objective) → replaced by the skill's own name
// Content keeps its people and places: "Dr. Jekyll and Mr. Hyde", "feelings
// for Mr. Darcy", "the Little Rock Nine at Central High School".
// ---------------------------------------------------------------------------
const HONORIFIC = String.raw`(?:Mr|Mrs|Ms|Mx|Miss|Dr|Prof|Coach|Sr|Sra)\.?\s+[A-Z][a-z]+`;
const CLASS_WORK = String.raw`(?:class|classes|course|homework|quiz|quizzes|test|tests|exam|exams|worksheet|worksheets|assignment|assignments|packet|period|homeroom|lab report|study guide)`;
const PERSONAL_RE = [
  /[A-Z0-9._%+-]+@[A-Z0-9-]+\.[A-Z]/i,
  /(?:\+?\d[\s.-]?)?\(?\b\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}\b/,
  // A teacher, named in a class context.
  new RegExp(String.raw`\b${CLASS_WORK}\s+(?:for|from|with|by|in)\s+${HONORIFIC}`, 'i'),
  new RegExp(String.raw`\b${HONORIFIC}(?:'s|’s)\s+(?:\w+\s+){0,2}${CLASS_WORK}\b`),
  new RegExp(String.raw`\b(?:teacher|tutor|instructor|professor)\s*(?:,|:|is|named|called)?\s*${HONORIFIC}`, 'i'),
  // "class period 3", not "Period 3 elements" (the periodic table).
  /\bhomeroom\b|\b(?:class|school)\s+period\s*\d\b|\b\d(?:st|nd|rd|th)\s+period\s+(?:class|homework|quiz|test)\b/i,
  /\b(?:my|our)\s+(?:teacher|teachers|class|classmates?|school|worksheet|homework|quiz|test|exam|friends?|mom|dad|parents?|tutor|school district)\b/i,
  /\b(?:my|our)\s+(?:[\w'’.-]+\s+){0,3}(?:high|middle|elementary|junior high|primary|secondary|grammar|charter|prep|preparatory)\s+school\b/i,
];
// A named school: a school detail in a chemistry or calculus skill, content in
// a history, civics or literature one ("Central High School", 1957).
const SCHOOL_RE = /\b(?:high|middle|elementary|junior high|primary|secondary|grammar|charter|prep|preparatory)\s+school\b|\bschool district\b/i;
const SCHOOL_CONTENT_SUBJECT_RE = /histor|government|civics|social studies|politic|law|geograph|literat|english|sociolog|economics/i;
const COURSE_LABEL = String.raw`(?:AP\s+)?(?:unit|topic|chapter|ch\.|module|lesson)\s*\d+(?:\.\d+)*[a-z]?`;
const LEADING_COURSE_RE = new RegExp(String.raw`^\(?\s*${COURSE_LABEL}\s*\)?\s*(?:[:\-–—.,]\s*|\s+|$)`, 'i');
// Trailing: "AP Chemistry Unit 4", never "… in Chapter 9" (a book's chapter is content).
const TRAILING_COURSE_RE = /\s+(?:AP\s+)?(?:unit|topic|module)\s*\d+(?:\.\d+)*[a-z]?\s*$/i;
const PAREN_COURSE_RE = new RegExp(String.raw`\(\s*${COURSE_LABEL}\s*\)`, 'gi');

function hasPersonal(fields) {
  const [subject] = fields;
  return fields.some((t) => PERSONAL_RE.some((re) => re.test(String(t || ''))))
    || (!SCHOOL_CONTENT_SUBJECT_RE.test(String(subject || '')) && fields.some((t) => SCHOOL_RE.test(String(t || ''))));
}
function withoutCourseNumbers(t) {
  const text = String(t || '').trim();
  const out = text
    .replace(PAREN_COURSE_RE, ' ')
    .replace(LEADING_COURSE_RE, '')
    .replace(TRAILING_COURSE_RE, '');
  if (out === text) return text;
  return out
    .replace(/\s+/g, ' ')
    .replace(/^[\s:\-–—,.;/|]+|[\s:\-–—,.;/|]+$/g, '')
    .trim();
}
const runWords = (t) => String(t || '').toLowerCase().normalize('NFKC').split(/[^\p{L}\p{N}]+/u).filter(Boolean);
/** The longest run of words `a` and `b` share, in order. */
function longestRun(a, b) {
  const x = runWords(a);
  const y = runWords(b);
  let best = 0;
  const prev = new Array(y.length + 1).fill(0);
  for (let i = 1; i <= x.length; i += 1) {
    let diag = 0;
    for (let j = 1; j <= y.length; j += 1) {
      const keep = prev[j];
      prev[j] = x[i - 1] === y[j - 1] ? diag + 1 : 0;
      if (prev[j] > best) best = prev[j];
      diag = keep;
    }
  }
  return best;
}
const OBJECTIVE_COPY_RUN = 6;

function parseSkill(raw, { question = '' } = {}) {
  if (raw === undefined || raw === null) return null;
  const r = Skill.safeParse(raw);
  if (!r.success) return null;
  const s = r.data;
  if ([s.subject, s.topic, s.skill, s.objective].some(looksLikeMarkup)) return null;
  if (hasPersonal([s.subject, s.topic, s.skill, s.objective])) return null;
  const [subject, topic, skill, objective0] = [s.subject, s.topic, s.skill, s.objective].map(withoutCourseNumbers);
  if (!subject || !topic || !skill || !objective0) return null;
  const objective = question && longestRun(objective0, question) >= OBJECTIVE_COPY_RUN ? skill : objective0;
  return { version: 1, subject, topic, skill, objective };
}

function parseCard(raw, { answer = '', question = '' } = {}) {
  if (raw === undefined || raw === null) return { status: 'unavailable', reason: 'missing' };
  const text = String(raw).trim();
  if (!text) return { status: 'unavailable', reason: 'missing' };
  if (text.length > MAX_RAW) return { status: 'unavailable', reason: 'malformed' };
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    return { status: 'unavailable', reason: 'malformed' };
  }
  if (NoneBlock.safeParse(json).success) return { status: 'none' };
  const r = CardBlock.safeParse(json);
  if (!r.success) return { status: 'unavailable', reason: 'malformed' };
  const b = r.data;
  const choices = b.choices || [];
  const problem = checkTurn({ kind: b.kind, prompt: b.prompt, choices }, { answer });
  if (problem) return { status: 'unavailable', reason: problem };
  return {
    status: 'open',
    card: {
      kind: b.kind,
      prompt: b.prompt,
      choices: choices.map((c) => ({ id: c.id, label: c.label })),
    },
    skill: parseSkill(b.skill, { question }),
    key: keyOf(b.kind, choices, b.key),
  };
}

/** A keyed choice id that is one of the card's own, on a single_choice card; else null. */
function keyOf(kind, choices, key) {
  if (kind !== 'single_choice' || typeof key !== 'string') return null;
  return choices.some((c) => c.id === key) ? key : null;
}

/**
 * The shape rules every coaching question shares (the card, and Pass 2's
 * next question on the same card): choice counts per kind, ids a–d in order,
 * distinct labels, never "I'm not sure", no markup, and a prompt that doesn't
 * just repeat the answer's first line. → null | 'malformed' | 'unsafe'.
 */
function checkTurn({ kind, prompt, choices }, { answer = '' } = {}) {
  if (kind === 'single_choice' && (choices.length < 2 || choices.length > 4)) return 'malformed';
  if (kind === 'two_interpretations' && choices.length !== 2) return 'malformed';
  if (kind === 'short_text' && choices.length !== 0) return 'malformed';
  // Ids a, b, c, d in order; labels distinct; never "I'm not sure".
  if (choices.some((c, i) => c.id !== 'abcd'[i])) return 'malformed';
  const labels = choices.map((c) => plain(c.label));
  if (new Set(labels).size !== labels.length) return 'malformed';
  if (choices.some((c) => UNSURE_RE.test(c.label.trim()))) return 'malformed';
  if (looksLikeMarkup(prompt) || choices.some((c) => looksLikeMarkup(c.label))) return 'unsafe';
  const line = answerLine(answer);
  if (line.length >= 6 && plain(prompt).includes(line)) return 'unsafe';
  return null;
}

module.exports = Object.freeze({ parseCard, parseSkill, longestRun, withoutCourseNumbers, checkTurn, keyOf, looksLikeMarkup, answerLine, Choice, UNSURE_RE, MAX_PROMPT, MAX_LABEL });
