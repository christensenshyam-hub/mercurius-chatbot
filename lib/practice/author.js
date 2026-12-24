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
 *   createAuthor(deps)     → { writeQuestion(o), writeExplanation(o) }
 *
 * writeQuestion resolves { status: 'ok', index, itemToken, item, checked, attempts }
 * (item: the public shape; the key, explanation, hint and misconceptions are
 * only in the token) or { status: 'failed', index, rule, attempts }. It
 * throws only for a bug.
 *
 * `checked`: code computed the answer (lib/practice/checked). Such a question
 * is complete as it is: its token explains it with the computed steps. Then
 * writeExplanation has the model write a worked explanation from the computed
 * values and resolves { status: 'ok', text } once the audit passed it, or
 * { status: 'failed', rule }: the steps stay. The caller decides whether the
 * student waits for that (/items) or not (a job).
 *
 * Rules of its own, beside lib/structured's, lib/practice/item's and
 * lib/practice/checked's:
 *   crisis           the model handed off to the crisis copy (no second try)
 *   cannot_generate  the skill can't be made into a question (believed the second time)
 *   unsafe           the question itself reads like a crisis message
 *   audit_unproven   a second try code can't check, after a first whose key it
 *                    proved wrong
 * A question that was to be checkable and came without its problem spec goes
 * out as "not checked", with unaudited_none on the ledger.
 */

const quizShuffle = require('../quizShuffle');
const { callConfig } = require('../callConfig');
const { canonicalSubject } = require('../coach/subjects');
const itemRules = require('./item');
const grade = require('./grade');
const checking = require('./checked');
const practicePrompt = require('./prompt');
const { normalizeNotation } = require('../notation');
const { MIN_RETRY_MS } = require('../structured');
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
  explanation: 'the explanation did not state the keyed answer. End it with "Answer: " and the right option word for word, or the number with its unit.',
  false_math: 'the explanation stated a false equation. Both sides of every equals sign must have the same value and the same unit.',
  cannot_generate: 'no question was written. This is an ordinary school topic: change any line of the brief that does not fit it and write one question that text alone can hold. Answer "cannot_generate" again only if no such question exists.',
  leak: 'the question gave its own answer away.',
  claim: 'it claimed official exam content, an exam board or a score.',
  unsafe: 'it was not a school exercise.',
  audit_key: 'the keyed answer is not what the numbers in the question give, or a second option is right too. Work every step out before you write the key.',
  audit_problem: 'the problem itself was wrong: an equation that is not balanced, a false molar mass, or amounts where neither reactant is limiting.',
});

const EXPLAIN_WORDS = Object.freeze({
  shape: 'it was empty, too long, or had markup or a link in it.',
  explanation: 'it did not state the answer. End with the answer exactly as <answer> gives it.',
  choices: 'it named an option by its letter or position.',
  draft: 'it corrected itself on the page. Write only the finished steps.',
});

function createAuthor({ structuredCall, helperSystem, isCrisisReply, crisisSignal, blocked = () => null, now = Date.now }) {
  const system = helperSystem(practicePrompt.PRACTICE_ITEM_PROMPT, practicePrompt.PRACTICE_ITEM_CRISIS_RULE);
  const explainSystem = helperSystem(practicePrompt.PRACTICE_EXPLAIN_PROMPT, practicePrompt.PRACTICE_EXPLAIN_CRISIS_RULE);

  function check(reply, { entry, set, index, brief, refuted }) {
    const texts = [reply.question, reply.explanation, reply.hint];
    if (texts.some((t) => isCrisisReply(t))) return { ok: false, rule: 'crisis', final: true };
    if (reply.fit === 'cannot_generate') return { ok: false, rule: 'cannot_generate' };
    const v = itemRules.validateItem(itemRules.fromReply(reply), { source: entry.source, avoid: [...entry.avoid, ...set.questions()] });
    if (!v.ok) return { ok: false, rule: v.reason };
    if ([v.item.question, ...(v.item.choices || []).map((c) => c.label)].some((t) => crisisSignal(t))) return { ok: false, rule: 'unsafe' };
    const audit = checking.checkItem(v.item, reply.audit);
    if (audit.status === 'refused') { refuted.yes = true; return { ok: false, rule: audit.rule }; }
    // The last try had a wrong key: this one goes out only if code computed it.
    if (refuted.yes && audit.status !== 'ok') return { ok: false, rule: 'audit_unproven' };
    set.add(index, v.item.question);
    const code = itemRules.lacksMisconception(v.item) ? { code: 'no_misconception' } : {};
    if (audit.status === 'ok') return { ok: true, value: { item: audit.item, checked: { spec: audit.spec, steps: audit.steps } }, ...code };
    return { ok: true, value: { item: v.item, checked: null }, ...(audit.rule || brief.kind ? { code: `unaudited_${audit.rule || 'none'}` } : code) };
  }

  /**
   * @param {object} o
   * @param {object} o.slot        one slot of readSet()
   * @param {string} o.seed        what the set's briefs come from
   * @param {object} o.set         createSet()
   * @param {object} o.turn        createTurn()
   * @param {number} o.deadlineAt  the whole set's; a question also has its own
   * @param {object} o.call        accounting: route, sessionId, ip, traceId
   * @param {string} [o.jobId]     the job that keeps the written explanation
   */
  async function writeQuestion({ slot, seed, basis, origin, set, turn, signal, deadlineAt, call, jobId = null }) {
    const { index, entry } = slot;
    const brief = briefFor({ seed, index, skill: entry.skill, level: entry.level });
    const refuted = { yes: false }; // did code prove a try of this question wrong?
    const result = await turn.run(({ followUp, onAnswered }) => structuredCall({
      type: 'practice_item',
      system,
      messages: [{
        role: 'user',
        content: practicePrompt.itemMessage({ skill: entry.skill, brief, source: entry.source, avoid: [...entry.avoid, ...set.questions()], basis }),
      }],
      validate: (reply) => check(reply, { entry, set, index, brief, refuted }),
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
    const { checked } = result.value;
    const item = shuffleItem(result.value.item);
    const itemId = grade.newItemId();
    // The course name sets the level in the prompt; what is kept is the
    // subject on our list.
    const skill = { ...entry.skill, subject: canonicalSubject(entry.skill.subject) };
    const itemToken = grade.sealItem({ item, itemId, origin, skill, level: brief.level, checked, jobId: checked && jobId, sessionId: call.sessionId });
    return { status: 'ok', index, itemToken, item: publicItem({ itemToken, itemId, origin, item, skill }), checked: Boolean(checked), attempts: result.attempts };
  }

  /**
   * @param {string} o.itemToken   a checked question's
   * @param {function} [o.onStart] called right before the model call
   * @param {object} o.call        as above
   */
  async function writeExplanation({ itemToken, signal, deadlineAt, onStart = () => {}, call }) {
    const opened = grade.openItem(itemToken, { sessionId: call.sessionId });
    if (!opened.ok) return { status: 'failed', rule: opened.error };
    const p = opened.item;
    const item = p.rt === 'single_choice'
      ? { responseType: p.rt, choices: p.ch, correctId: p.k.choiceId }
      : { responseType: p.rt, answer: p.k };
    const until = Math.min(deadlineAt, now() + callConfig('practice_explain').timeouts.totalMs);
    if (until - now() < MIN_RETRY_MS) return { status: 'failed', rule: 'timeout' };
    onStart();
    const result = await structuredCall({
      type: 'practice_explain',
      system: explainSystem,
      messages: [{ role: 'user', content: practicePrompt.explainMessage({ question: p.q, answer: grade.solutionOf(p).text, facts: checking.factsFor(p.au) }) }],
      validate: (reply) => {
        const text = normalizeNotation(reply.explanation.trim());
        if (isCrisisReply(text)) return { ok: false, rule: 'crisis', final: true };
        const rule = checking.explanationProblem(text, item, p.au);
        return rule ? { ok: false, rule } : { ok: true, value: text };
      },
      regenerate: (rule) => EXPLAIN_WORDS[rule] || (rule.startsWith('audit_') ? 'a number or a claim in it was not one of the facts, or a sentence could not be checked. Use only the facts, each for what it is, in short plain sentences.' : null),
      signal,
      deadlineAt: until,
      kind: 'helper',
      followUp: true, // the question used the turn
      blocked,
      ...call,
    });
    return result.status === 'ok' ? { status: 'ok', text: result.value } : { status: 'failed', rule: result.rule };
  }

  return { writeQuestion, writeExplanation };
}

// The model answered and the answer could not be used. Any other rule means
// the call did not get through.
const CONTENT_RULES = new RegExp(`^(?:max_tokens|refusal|stop_\\w+|malformed|cannot_generate|unsafe|audit_\\w+|${itemRules.REASONS.join('|')})$`);

/** Why a set has no question at all, from its failed rules: a COPY key of lib/practice/routes. */
function setError(rules) {
  if (rules.includes('crisis')) return 'crisis';
  if (rules.length && rules.every((r) => r === 'cannot_generate')) return 'cannot_generate';
  if (rules.includes('timeout')) return 'timeout';
  return rules.some((r) => CONTENT_RULES.test(r)) ? 'invalid_result' : 'api_error';
}

module.exports = Object.freeze({ readSet, createSet, createTurn, createAuthor, shuffleItem, publicItem, publicFromToken, setError });
