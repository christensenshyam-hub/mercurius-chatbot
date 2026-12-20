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

function parseSkill(raw) {
  if (raw === undefined || raw === null) return null;
  const r = Skill.safeParse(raw);
  if (!r.success) return null;
  const s = r.data;
  if ([s.subject, s.topic, s.skill, s.objective].some(looksLikeMarkup)) return null;
  return { version: 1, subject: s.subject, topic: s.topic, skill: s.skill, objective: s.objective };
}

function parseCard(raw, { answer = '' } = {}) {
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
  if (b.kind === 'single_choice' && (choices.length < 2 || choices.length > 4)) return { status: 'unavailable', reason: 'malformed' };
  if (b.kind === 'two_interpretations' && choices.length !== 2) return { status: 'unavailable', reason: 'malformed' };
  if (b.kind === 'short_text' && choices.length !== 0) return { status: 'unavailable', reason: 'malformed' };
  // Ids a, b, c, d in order; labels distinct; never "I'm not sure".
  if (choices.some((c, i) => c.id !== 'abcd'[i])) return { status: 'unavailable', reason: 'malformed' };
  const labels = choices.map((c) => plain(c.label));
  if (new Set(labels).size !== labels.length) return { status: 'unavailable', reason: 'malformed' };
  if (choices.some((c) => UNSURE_RE.test(c.label.trim()))) return { status: 'unavailable', reason: 'malformed' };
  if (looksLikeMarkup(b.prompt) || choices.some((c) => looksLikeMarkup(c.label))) return { status: 'unavailable', reason: 'unsafe' };
  const line = answerLine(answer);
  if (line.length >= 6 && plain(b.prompt).includes(line)) return { status: 'unavailable', reason: 'unsafe' };
  return {
    status: 'open',
    card: {
      kind: b.kind,
      prompt: b.prompt,
      choices: choices.map((c) => ({ id: c.id, label: c.label })),
    },
    skill: parseSkill(b.skill),
  };
}

module.exports = Object.freeze({ parseCard, looksLikeMarkup, answerLine, MAX_PROMPT, MAX_LABEL });
