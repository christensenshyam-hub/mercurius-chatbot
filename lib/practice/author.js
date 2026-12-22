'use strict';

/**
 * lib/practice/author.js: one practice question per model call
 * (docs/r2-fixes/CONTRACT-PASS1.md sections 2 and 4), shared by
 * POST /api/practice/items and the practice job (lib/practice/jobs.js).
 *
 *   readSet(body)          a /items or /jobs body → the questions to write:
 *                          { planned, basis, origin, slots, typed }. One slot
 *                          per question: { index, planIndex, entry }; `typed`
 *                          is every text the student could have typed.
 *   createSet(questions)   the questions already in a set, so two calls that
 *                          can't see each other never give near copies
 *   createTurn(used)       one daily turn shared by a set's calls: the first
 *                          call uses it, the rest are follow-ups
 *   createAuthor(deps)     → { writeQuestion(o) }
 *
 * writeQuestion resolves { status: 'ok', index, itemToken, item, attempts }
 * (item: the public shape; the key, explanation, hint and misconceptions are
 * only in the token) or { status: 'failed', index, rule, attempts }. It
 * throws only for a bug.
 *
 * Rules of its own, beside lib/structured's and lib/practice/item's:
 *   crisis           the model handed off to the crisis copy (no second try)
 *   cannot_generate  the skill can't be made into a question (no second try)
 *   unsafe           the question itself reads like a crisis message
 */

const quizShuffle = require('../quizShuffle');
const { callConfig } = require('../callConfig');
const { canonicalSubject } = require('../coach/subjects');
const itemRules = require('./item');
const grade = require('./grade');
const practicePrompt = require('./prompt');
const { briefFor } = require('./briefs');

function readSet(body) {
  const planned = Array.isArray(body.plan);
  // One shape for both request forms: `skill` is one entry, `plan` (Quick
  // review, Build a test) is several.
  const entries = planned
    ? body.plan.map((e) => ({ skill: e.skill, count: e.count, avoid: e.avoid || [], level: e.level || null, source: '' }))
    : [{ skill: body.skill, count: body.count || 1, avoid: body.avoid || [], level: body.level || null, source: body.source ? body.source.q : '' }];
  const slots = entries.flatMap(({ count, ...entry }, planIndex) => (
    Array.from({ length: count }, () => ({ planIndex: planned ? planIndex : null, entry }))
  )).map((slot, index) => ({ index, ...slot }));
  return {
    planned,
    basis: body.basis || null,
    origin: body.mode === 'test' ? 'test' : 'practice',
    slots,
    typed: entries.flatMap((e) => [e.skill.subject, e.skill.topic, e.skill.skill, e.skill.objective, e.source, ...e.avoid]).filter(Boolean),
  };
}

function createSet(questions = []) {
  const byIndex = new Map(questions.map((q, i) => [`given:${i}`, q]));
  return {
    questions: () => [...byIndex.values()],
    // Called in the same tick as the check, so of two near copies that arrive
    // together the second one is refused.
    add: (index, question) => { byIndex.set(index, question); },
  };
}

function createTurn(used = false) {
  let held = false;
  const turn = {
    used,
    /** Would a call made now use the daily turn? */
    counted: () => !turn.used && !held,
    /** Runs one call; `followUp` says whether another one has the turn. */
    async run(call) {
      const counted = turn.counted();
      if (counted) held = true;
      try {
        return await call({ followUp: !counted, onAnswered: () => { turn.used = true; } });
      } finally {
        if (counted) held = false;
      }
    },
  };
  return turn;
}

/** Shuffles a validated single-choice item (sha256 order, like Quiz me) and re-letters it a, b, c, d. */
function shuffleItem(item) {
  if (item.responseType !== 'single_choice') return item;
  const order = quizShuffle.optionOrder(item.question, item.choices.map((c) => c.label));
  const from = order.map((i) => item.choices[i]);
  const choices = from.map((c, k) => ({ id: 'abcd'[k], label: c.label }));
  const correctId = 'abcd'[from.findIndex((c) => c.id === item.correctId)];
  if (!item.misconceptions) return { ...item, choices, correctId };
  const misconceptions = Object.fromEntries(from
    .map((c, k) => ['abcd'[k], item.misconceptions[c.id]])
    .filter(([, text]) => text));
  return { ...item, choices, correctId, misconceptions };
}

/** The wire shape of one item: question and choices, never the key. */
function publicItem({ itemToken, itemId, origin, item, skill }) {
  return {
    itemToken,
    itemId,
    origin,
    responseType: item.responseType,
    question: item.question,
    ...(item.responseType === 'single_choice' ? { choices: item.choices } : {}),
    ...(item.responseType === 'numeric' && item.answer.unit ? { unit: item.answer.unit } : {}),
    skill,
    genVersion: grade.GEN_VERSION,
  };
}

/** The public item again from its token (a stored job keeps only tokens); null when it can't be opened. */
function publicFromToken(itemToken, sessionId) {
  const opened = grade.openItem(itemToken, { sessionId });
  if (!opened.ok) return null;
  const p = opened.item;
  return publicItem({
    itemToken,
    itemId: p.iid,
    origin: p.org,
    item: { responseType: p.rt, question: p.q, choices: p.ch, answer: { unit: p.k.unit } },
    skill: p.sk,
  });
}

// What a second try is told about the first, in plain words.
const RULE_WORDS = Object.freeze({
  shape: 'a field was missing, empty or too long, or had markup or a link in it.',
  choices: 'the options broke a rule. Write three or four different options, one of them the key, with no reference to a letter or to another option.',
  value: 'numeric_value was missing.',
  unit: 'numeric_unit could not be read. Use a plain unit such as "mol H2O", or null.',
  draft: 'the text corrected itself on the page. Write only the final question, with one set of numbers, and a clean explanation of it.',
  explanation: 'the explanation did not state the keyed answer. Repeat the right option word for word, or the number with its unit.',
  leak: 'the question gave its own answer away.',
  claim: 'it claimed official exam content, an exam board or a score.',
  unsafe: 'it was not a school exercise.',
});

function createAuthor({ structuredCall, helperSystem, isCrisisReply, crisisSignal, blocked = () => null, now = Date.now }) {
  const system = helperSystem(practicePrompt.PRACTICE_ITEM_PROMPT, practicePrompt.PRACTICE_ITEM_CRISIS_RULE);

  function check(reply, { entry, set, index }) {
    const texts = [reply.question, reply.explanation, reply.hint];
    if (texts.some((t) => isCrisisReply(t))) return { ok: false, rule: 'crisis', final: true };
    if (reply.fit === 'cannot_generate') return { ok: false, rule: 'cannot_generate', final: true };
    const v = itemRules.validateItem(itemRules.fromReply(reply), { source: entry.source, avoid: [...entry.avoid, ...set.questions()] });
    if (!v.ok) return { ok: false, rule: v.reason };
    if ([v.item.question, ...(v.item.choices || []).map((c) => c.label)].some((t) => crisisSignal(t))) return { ok: false, rule: 'unsafe' };
    set.add(index, v.item.question);
    return { ok: true, value: v.item, ...(itemRules.lacksMisconception(v.item) ? { code: 'no_misconception' } : {}) };
  }

  /**
   * @param {object} o
   * @param {object} o.slot        one slot of readSet()
   * @param {string} o.seed        what the set's briefs come from
   * @param {object} o.set         createSet()
   * @param {object} o.turn        createTurn()
   * @param {number} o.deadlineAt  the whole set's; a question also has its own
   * @param {object} o.call        accounting: route, sessionId, ip, traceId
   */
  async function writeQuestion({ slot, seed, basis, origin, set, turn, signal, deadlineAt, call }) {
    const { index, entry } = slot;
    const brief = briefFor({ seed, index, skill: entry.skill, level: entry.level });
    const result = await turn.run(({ followUp, onAnswered }) => structuredCall({
      type: 'practice_item',
      system,
      messages: [{
        role: 'user',
        content: practicePrompt.itemMessage({ skill: entry.skill, brief, source: entry.source, avoid: [...entry.avoid, ...set.questions()], basis }),
      }],
      validate: (reply) => check(reply, { entry, set, index }),
      regenerate: (rule) => {
        if (rule !== 'source') return RULE_WORDS[rule] || null;
        const others = set.questions().map((q) => `"${practicePrompt.material(q, 300)}"`).join(' ');
        return `it was too close to a question the student already has. Use another situation and other numbers.${others ? ` Already in this set: ${others}` : ''}`;
      },
      signal,
      deadlineAt: Math.min(deadlineAt, now() + callConfig('practice_item').timeouts.totalMs),
      kind: 'helper',
      followUp,
      onAnswered,
      blocked,
      ...call,
    }));
    if (result.status !== 'ok') return { status: 'failed', index, rule: result.rule, attempts: result.attempts };
    const item = shuffleItem(result.value);
    const itemId = grade.newItemId();
    // The course name sets the level in the prompt; what is kept is the
    // subject on our list.
    const skill = { ...entry.skill, subject: canonicalSubject(entry.skill.subject) };
    const itemToken = grade.sealItem({ item, itemId, origin, skill, level: brief.level, sessionId: call.sessionId });
    return { status: 'ok', index, itemToken, item: publicItem({ itemToken, itemId, origin, item, skill }), attempts: result.attempts };
  }

  return { writeQuestion };
}

// The model answered and the answer could not be used. Any other rule means
// the call did not get through.
const CONTENT_RULES = new RegExp(`^(?:max_tokens|refusal|stop_\\w+|malformed|cannot_generate|unsafe|${itemRules.REASONS.join('|')})$`);

/** Why a set has no question at all, from its failed rules: a COPY key of lib/practice/routes. */
function setError(rules) {
  if (rules.includes('crisis')) return 'crisis';
  if (rules.length && rules.every((r) => r === 'cannot_generate')) return 'cannot_generate';
  if (rules.includes('timeout')) return 'timeout';
  return rules.some((r) => CONTENT_RULES.test(r)) ? 'invalid_result' : 'api_error';
}

module.exports = Object.freeze({ readSet, createSet, createTurn, createAuthor, shuffleItem, publicItem, publicFromToken, setError });
