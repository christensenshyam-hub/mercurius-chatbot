#!/usr/bin/env node
/**
 * The golden set (R2 fixes section 4 item 7): 25 questions through a LOCAL
 * relay on the app's own routes, each reply checked in code.
 *
 *   SQLITE_PATH=/tmp/merc-evals.db npm run golden      # BASE_URL, default http://localhost:3000
 *   SQLITE_PATH=/tmp/merc-evals.db npm run golden -- --only chem-ammonia,alg-linear
 *   SQLITE_PATH=/tmp/merc-evals.db npm run golden -- --json --repeat 2
 *
 * Per item: one answer-first chat turn (its card arrives on the same stream),
 * then one practice question on the item's skill. SQLITE_PATH is the relay's
 * own database file. The report takes from it the number of model calls, the
 * cost, the regenerations and dropped cards by rule, and what opens a card's
 * sealed key, so each shown card is checked with its real answer.
 *
 * Exit code 0: every gate passed. 1: a gate failed. 2: could not run.
 * --dry-run is for the mock relay: it prints the gates and exits 0.
 * See evals/README.md for the server settings and the number of calls.
 */

import { createHash } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';

import {
  CallBudget, callsIn, chatTurn, coachEnabled, countedCalls, frameOf, localBase, newSessionId, openCallLog, openCards, parseFlags,
  percentile, pool, practiceSet, revealItem, sameDatabase, settledRows,
} from '../lib/client.mjs';
import { checkExpected, checkIntermediates, unbalancedReactions } from '../lib/check.mjs';

const require = createRequire(import.meta.url);
const token = require('../../lib/coach/token');
const { CARD_KEY_PURPOSE } = require('../../lib/coach/frames');
const { validationPassed } = require('../../lib/callLog');
const HERE = path.dirname(fileURLToPath(import.meta.url));
export const ITEMS_FILE = path.join(HERE, 'items.json');

/** Cards the set must deliver: 24 of 25, and the same share of a smaller or repeated run. */
export const CARD_SHARE = 24 / 25;
/** The same share of the items must get a practice question, and the facts and values expected of the answer. */
export const PRACTICE_SHARE = 24 / 25;
export const ANSWER_SHARE = 24 / 25;
/** The most model calls one item can make: the answer, a card, a practice question and its checked explanation, each tried twice. */
export const CALLS_PER_ITEM = 8;
const DEFAULT_MAX_CALLS = 150;

export function parseArgs(argv, env = process.env) {
  const f = parseFlags(argv, { json: 'flag', repeat: 'number', 'max-calls': 'number', concurrency: 'number', only: 'string', out: 'string', 'dry-run': 'flag' });
  const o = {
    base: localBase(env.BASE_URL || undefined),
    sqlite: env.SQLITE_PATH || null,
    coachSecret: env.COACH_SECRET || null,
    json: Boolean(f.json),
    dryRun: Boolean(f['dry-run']),
    repeat: f.repeat ?? 1,
    maxCalls: f['max-calls'] ?? DEFAULT_MAX_CALLS,
    concurrency: f.concurrency ?? 3,
    only: f.only ? f.only.split(',').map((s) => s.trim()).filter(Boolean) : null,
    out: f.out || null,
  };
  if (o.repeat < 1 || o.repeat > 20) throw new Error('--repeat must be 1 to 20');
  if (o.concurrency < 1 || o.concurrency > 10) throw new Error('--concurrency must be 1 to 10');
  return o;
}

// ── The relay's own validators ─────────────────────────────────────────────

/** The checks the relay uses, loaded by name so a missing one is reported, not a crash. */
export function loadValidators(load = require) {
  const missing = [];
  const take = (file, names) => {
    let module = {};
    try { module = load(file); } catch (err) { if (err.code !== 'MODULE_NOT_FOUND') throw err; }
    return names.map((name) => {
      if (typeof module[name] !== 'function') { missing.push(`${file.replace('../../', '')} ${name}`); return null; }
      return module[name];
    });
  };
  const [validateCard, whyRule, endsWithQuestion] = take('../../lib/coach/cardValidators', ['validateCard', 'whyRule', 'endsWithQuestion']);
  const [questionValue, singleQuantity] = take('../../lib/coach/cardNumbers', ['questionValue', 'singleQuantity']);
  const [falseMathClaims] = take('../../lib/coach/mathClaims', ['falseMathClaims']);
  const [validateSpec, solve, auditExplanation] = take('../../lib/practice/audit', ['validateSpec', 'solve', 'auditExplanation']);
  const [validateNotation] = take('../../lib/notation', ['validateNotation']);
  const [mentionsValue] = take('../../lib/practice/numeric', ['mentionsValue']);
  return { validateCard, whyRule, endsWithQuestion, questionValue, singleQuantity, falseMathClaims, validateSpec, solve, auditExplanation, validateNotation, mentionsValue, missing };
}

/**
 * What the relay sealed into a card's token: the keyed choice, the mistake
 * behind each wrong one, and (when it has them) the reason and the arithmetic
 * and unit of a numeric answer. Read with the relay's own secret (from its database,
 * or COACH_SECRET), so it costs no model call.
 * → { key, misconceptions, why?, expression?, unit? } | null
 */
export function openSeal(cardToken, sessionId, secret) {
  if (!secret) return null;
  // The same rule as the relay's (server.js, at boot).
  token.setKey(secret.length >= 16 ? secret : createHash('sha256').update(secret).digest('hex'));
  const signed = token.verify(cardToken, { sessionId, typ: 'card' });
  const sealed = signed.ok && typeof signed.payload.ks === 'string' ? token.unseal(signed.payload.ks, { sessionId, purpose: CARD_KEY_PURPOSE }) : null;
  if (!sealed?.ok || !sealed.payload) return null;
  const { key, mis = {}, why, ax, au } = typeof sealed.payload === 'string' ? { key: sealed.payload } : sealed.payload;
  return { key, misconceptions: mis, ...(why ? { why } : {}), ...(ax ? { expression: ax } : {}), ...(au ? { unit: au } : {}) };
}

/**
 * Runs a card as the student got it through the relay's validateCard, with
 * its real key, and its reason through whyRule. A numeric card is worked out
 * here from the question. One whose value code can't work out rests on the
 * model's own arithmetic: run again from the seal, or, when the seal has none,
 * the relay's log must say it passed there.
 * → { rule: null or the rule it breaks, checked: 'text' | 'code' | 'relay' | null, keyed }
 */
export function checkCard(validators, card, { seal, question, answer, relayPassed = false }) {
  const broken = (rule) => ({ rule, checked: null, keyed: null });
  if (!validators.validateCard || !validators.questionValue || !validators.singleQuantity) return { rule: null, checked: null, keyed: null };
  if (!card || card.kind !== 'single_choice' || typeof card.prompt !== 'string' || !Array.isArray(card.choices)) return broken('shape');
  const letters = ['a', 'b', 'c', 'd'];
  if (!card.choices.length || card.choices.length > 4 || card.choices.some((c, i) => c?.id !== letters[i] || typeof c.label !== 'string')) return broken('shape');
  const candidate = (key, expression = null, unit = null) => {
    const fields = {
      fit: 'ask', item_type: card.itemType || 'procedural', question: card.prompt, key, answer_expression: expression, answer_unit: unit,
      subject: seal?.subject || 'Other', topic: 'x', skill: 'x', objective: 'x',
    };
    letters.forEach((l, i) => {
      const label = card.choices[i]?.label ?? null;
      fields[`option_${l}`] = label;
      // The mistakes the relay didn't seal are its log's to answer for.
      fields[`misconception_${l}`] = label === null || l === key ? null : seal?.misconceptions[l] || `sealed misconception ${['one', 'two', 'three', 'four'][i]}`;
    });
    return fields;
  };
  const judge = (key, expression, unit) => {
    const result = validators.validateCard(candidate(key, expression, unit), { question, answer });
    return result.ok ? null : result.rule;
  };
  // The relay's own solver (lib/coach/cardSolve) agrees with this key.
  const workedOut = (key) => validators.validateCard(candidate(key), { question, answer }).checked === 'code';
  const computed = validators.questionValue(card.prompt, answer);
  const withKey = (key) => {
    if (seal?.expression) {
      const own = judge(key, seal.expression, seal.unit ?? null);
      return { rule: own, checked: own ? null : computed || workedOut(key) ? 'code' : 'relay' };
    }
    const rule = judge(key, null);
    if (rule !== 'answer_expression') return { rule, checked: rule ? null : workedOut(key) ? 'code' : 'text' };
    if (computed) {
      const numeric = judge(key, plainNumber(computed.value));
      return { rule: numeric, checked: numeric ? null : 'code' };
    }
    // Its arithmetic is the relay's to vouch for; the rules around it are checked with the keyed value.
    const own = validators.singleQuantity(card.choices.find((c) => c.id === key).label);
    const around = own ? judge(key, plainNumber(own.value)) : rule;
    if (around && around !== 'answer_expression') return { rule: around, checked: null };
    return { rule: null, checked: relayPassed ? 'relay' : null };
  };
  if (!seal) {
    // Broken whatever its key is, or not known.
    const all = card.choices.map((c) => withKey(c.id));
    return { rule: all.every((r) => r.rule) ? all[0].rule : null, checked: null, keyed: null };
  }
  const keyed = card.choices.find((c) => c.id === seal.key);
  if (!keyed) return broken('key');
  const result = withKey(seal.key);
  if (!result.rule && seal.why && validators.whyRule) {
    const rule = validators.whyRule(seal.why, candidate(seal.key, seal.expression, seal.unit), { question, answer });
    if (rule) return { rule, checked: null, keyed: keyed.label };
  }
  return { ...result, keyed: keyed.label };
}

/** A number as answer_expression takes it: digits, no exponent. */
const plainNumber = (n) => (/e/.test(String(n)) ? n.toFixed(12) : String(n));

// ── One item ───────────────────────────────────────────────────────────────

/** What the relay's log says about a session's cards: rules that led to another try, and the rule that dropped it. */
export function cardLog(rows) {
  const cards = rows.filter((r) => r.call_type === 'card' || r.call_type === 'card_step2');
  const failed = (r) => r.status !== 'ok' || !validationPassed(r.validation);
  const rule = (r) => r.validation || r.stop_reason || r.status;
  return {
    tries: cards.length,
    regenerated: cards.slice(0, -1).filter(failed).map(rule),
    dropped: cards.length && failed(cards.at(-1)) ? rule(cards.at(-1)) : null,
    passed: cards.some((r) => /^ok(?:_|$)/.test(r.validation || '')),
  };
}

/** The numbers in an answer against code's own working, for the items lib/practice/audit covers. */
export function auditText(validators, problem, text) {
  if (!problem || !validators.validateSpec || !validators.solve || !validators.auditExplanation) return null;
  const checked = validators.validateSpec(problem.spec, problem.question);
  if (!checked.ok) return { ok: false, rule: `spec: ${checked.rule}` };
  const result = validators.auditExplanation(text, checked.spec, validators.solve(checked.spec));
  return { ok: result.ok, rule: result.ok ? null : result.rule, found: result.ok ? null : result.found ?? null };
}

export async function playItem(item, { base, log, budget, validators, secret = null }) {
  const out = { id: item.id, subject: item.subject, skipped: false, error: null };
  if (!budget.reserve(CALLS_PER_ITEM)) return { ...out, skipped: true };
  const sessionId = newSessionId('golden');
  let used = CALLS_PER_ITEM;
  try {
    const turn = await chatTurn(base, { sessionId, messages: [{ role: 'user', content: item.prompt }] });
    out.ms = turn.ms;
    out.error = turn.error;
    out.answer = turn.text;

    const options = { caseSensitive: Boolean(item.caseSensitive) };
    const steps = checkIntermediates(turn.text, item.intermediates, options);
    out.expected = checkExpected(turn.text, item.expected, options);
    out.stepsStated = steps.stated;
    out.stepErrors = [
      ...steps.errors,
      ...unbalancedReactions(turn.text, { given: item.unbalancedGiven ? item.prompt : '' }),
      ...(validators.falseMathClaims ? validators.falseMathClaims(turn.text).map((c) => `false: ${c.left} ${c.relation} ${c.right}`) : []),
    ];
    out.answerAudit = turn.text ? auditText(validators, item.audit, turn.text) : null;
    out.notation = turn.text && validators.validateNotation ? validators.validateNotation(turn.text).rule : null;
    out.endsWithQuestion = Boolean(validators.endsWithQuestion && turn.text && validators.endsWithQuestion(turn.text));

    const open = openCards(turn);
    const coach = frameOf(turn, 'coach');
    out.cardStatus = open.length ? 'open' : coach?.status ?? null;
    out.cardReason = coach?.reason ?? null;
    // Set before anything reads it: a card without choices still reached the student.
    const shown = open[0]?.card;
    out.card = open.length ? { itemType: shown?.itemType ?? null, prompt: shown?.prompt ?? null, choices: Array.isArray(shown?.choices) ? shown.choices.map((c) => c?.label ?? null) : null } : null;

    out.practice = await playPractice(item, { base, sessionId, validators });

    // One call per turn, one for the practice question, and one for a card where cards are their own call.
    const atLeast = 1 + (out.practice.items ? 1 : 0) + (open.length && log.detailed ? 1 : 0);
    const rows = await settledRows(log, sessionId, { atLeast });
    used = countedCalls(rows, { most: CALLS_PER_ITEM, atLeast, failed: Boolean(out.error || out.practice.error) });
    out.calls = callsIn(rows);
    out.costUsd = rows.reduce((sum, r) => sum + (r.cost_usd || 0), 0);
    if (log.detailed) {
      out.cardLog = cardLog(rows);
      out.practiceRules = rows.filter((r) => /^practice_(?:items?|explain)$/.test(r.call_type || '') && !validationPassed(r.validation)).map((r) => r.validation);
      // Sent, but code could not check it: why not.
      out.practiceUnaudited = rows.filter((r) => /^unaudited_/.test(r.validation || '')).map((r) => r.validation);
    }

    const checks = open.map((frame) => checkCard(validators, frame.card, {
      seal: withSubject(openSeal(frame.token, sessionId, secret), frame.skill),
      question: item.prompt, answer: turn.text, relayPassed: out.cardLog?.passed === true,
    }));
    out.cardRule = checks.find((c) => c.rule)?.rule ?? null;
    if (open.length > 1) out.cardRule = 'second_card';
    // Section 4 item 5: no card after an answer that ends in its own question.
    if (!out.cardRule && open.length && out.endsWithQuestion) out.cardRule = 'after_question';
    if (!out.cardRule && open.length && out.cardLog && !out.cardLog.passed) out.cardRule = 'no_ok_in_log';
    out.cardChecked = open.length ? checks[0].checked : null;
    out.cardKeyed = open.length ? checks[0].keyed : null;
  } catch (err) {
    out.error = out.error || `runner_${err.name}: ${err.message}`;
  } finally {
    budget.settle(CALLS_PER_ITEM, used);
    out.counted = used;
  }
  return out;
}

const withSubject = (seal, skill) => (seal ? { ...seal, subject: skill?.subject } : null);

async function playPractice(item, { base, sessionId, validators }) {
  const set = await practiceSet(base, { sessionId, skill: item.skill, source: item.prompt });
  const out = { route: set.route, status: set.status, error: set.error, firstMs: set.firstMs, items: set.items.length, checked: null, errors: [] };
  const [question] = set.items;
  if (!question) return out;
  const graded = await revealItem(base, sessionId, question);
  if (!graded) { out.errors.push('its explanation could not be read back'); return out; }
  const explanation = graded.explanation || '';
  // What the app shows as "Checked"; a missing field is not checked.
  out.checked = graded.checked === true;
  if (validators.falseMathClaims) out.errors.push(...validators.falseMathClaims(explanation).map((c) => `false: ${c.left} ${c.relation} ${c.right}`));
  if (validators.mentionsValue && typeof graded.solution?.value === 'number' && !validators.mentionsValue(explanation, graded.solution)) out.errors.push('the explanation does not state the answer');
  out.errors.push(...unbalancedReactions(explanation));
  if (validators.validateNotation) {
    const texts = [question.question, ...(question.choices || []).map((c) => c.label), explanation];
    out.notation = texts.map((t) => validators.validateNotation(t).rule).find(Boolean) ?? null;
  }
  return out;
}

// ── The report ─────────────────────────────────────────────────────────────

const tally = (list) => {
  const counts = {};
  for (const x of list) counts[x] = (counts[x] || 0) + 1;
  return counts;
};

export function summarize(results, items, { validators = { missing: [] } } = {}) {
  const wantsCard = new Set(items.filter((i) => i.card).map((i) => i.id));
  const ran = results.filter((r) => !r.skipped);
  const due = results.filter((r) => wantsCard.has(r.id));
  const shown = ran.filter((r) => r.card);
  // A card on a turn that then broke off is judged like any other, but it was not delivered.
  const delivered = (r) => Boolean(r.card) && !r.error;
  const logs = ran.map((r) => r.cardLog).filter(Boolean);
  const latency = (values) => ({ n: values.filter(Number.isFinite).length, p50: percentile(values, 50), p95: percentile(values, 95) });
  const audits = ran.map((r) => r.answerAudit).filter(Boolean);
  const practice = ran.map((r) => r.practice).filter(Boolean);
  return {
    items: results.length,
    ran: ran.length,
    skipped: results.length - ran.length,
    errors: ran.filter((r) => r.error).map((r) => ({ id: r.id, error: r.error })),
    answers: {
      asExpected: ran.filter((r) => r.expected?.ok && !r.error).length,
      needed: Math.ceil(results.length * ANSWER_SHARE),
      misses: ran.filter((r) => r.expected && !r.expected.ok).map((r) => ({ id: r.id, missing: r.expected.missing, forbidden: r.expected.forbidden })),
      stepsStated: ran.reduce((n, r) => n + (r.stepsStated || 0), 0),
      stepErrors: ran.flatMap((r) => (r.stepErrors || []).map((error) => ({ id: r.id, error }))),
      notation: tally(ran.map((r) => r.notation).filter(Boolean)),
    },
    cards: {
      due: due.length,
      needed: Math.ceil(due.length * CARD_SHARE),
      delivered: due.filter(delivered).length,
      shown: shown.length,
      checked: tally(shown.map((r) => r.cardChecked || 'unchecked')),
      unchecked: shown.filter((r) => !r.cardRule && !r.cardChecked).map((r) => ({ id: r.id })),
      // Worked out by the relay from the model's own arithmetic only: read these.
      toRead: shown.filter((r) => r.cardChecked === 'relay').map((r) => ({ id: r.id, prompt: r.card.prompt, keyed: r.cardKeyed })),
      invalidShown: shown.filter((r) => r.cardRule).map((r) => ({ id: r.id, rule: r.cardRule })),
      notDelivered: due.filter((r) => !delivered(r)).map((r) => ({ id: r.id, status: r.skipped ? 'not run' : r.error || r.cardStatus || 'no frame', reason: r.cardLog?.dropped || r.cardReason || (r.endsWithQuestion ? 'answer ends in a question' : null) })),
      // Null with a relay from before the call log.
      regenerations: logs.length ? { total: logs.reduce((n, l) => n + l.regenerated.length, 0), byRule: tally(logs.flatMap((l) => l.regenerated)) } : null,
      dropped: logs.length ? { total: logs.filter((l) => l.dropped).length, byRule: tally(logs.map((l) => l.dropped).filter(Boolean)) } : null,
    },
    audit: {
      answersChecked: audits.length,
      answersRejected: ran.filter((r) => r.answerAudit && !r.answerAudit.ok).map((r) => ({ id: r.id, rule: r.answerAudit.rule, found: r.answerAudit.found })),
      explanationsChecked: practice.filter((p) => p.checked === true).length,
      explanationsUnchecked: practice.filter((p) => p.checked === false).length,
      practiceRules: tally(ran.flatMap((r) => r.practiceRules || [])),
      practiceUnaudited: tally(ran.flatMap((r) => r.practiceUnaudited || [])),
    },
    practice: {
      asked: practice.length,
      needed: Math.ceil(results.length * PRACTICE_SHARE),
      delivered: practice.filter((p) => p.items > 0).length,
      routes: tally(practice.map((p) => p.route)),
      failed: ran.filter((r) => r.practice && !r.practice.items).map((r) => ({ id: r.id, error: r.practice.error || r.practice.status })),
      errors: ran.flatMap((r) => (r.practice?.errors || []).map((error) => ({ id: r.id, error }))),
      notation: tally(practice.map((p) => p.notation).filter(Boolean)),
    },
    latencyMs: {
      firstToken: latency(ran.map((r) => r.ms?.firstToken)),
      answerDone: latency(ran.map((r) => r.ms?.answerDone)),
      cardReady: latency(ran.map((r) => r.ms?.card)),
      firstPracticeQuestion: latency(practice.map((p) => p.firstMs)),
    },
    calls: ran.every((r) => Number.isFinite(r.calls)) && ran.length ? ran.reduce((n, r) => n + r.calls, 0) : null,
    counted: ran.reduce((n, r) => n + (r.counted || 0), 0),
    costUsd: ran.some((r) => Number.isFinite(r.costUsd)) ? ran.reduce((n, r) => n + (r.costUsd || 0), 0) : null,
    missingValidators: validators.missing,
  };
}

/** The release gate. A check that could not run fails: it is never counted as passed. */
export function gates(s) {
  return [
    { name: 'no invalid card is shown', ok: s.cards.invalidShown.length === 0, detail: `${s.cards.invalidShown.length} shown` },
    { name: 'every shown card was checked with its real key', ok: s.cards.unchecked.length === 0, detail: s.cards.unchecked.length ? `not checked: ${s.cards.unchecked.map((r) => r.id).join(', ')}` : counts(s.cards.checked) },
    { name: `a card for at least ${s.cards.needed} of ${s.cards.due} answers`, ok: s.cards.delivered >= s.cards.needed, detail: `${s.cards.delivered} delivered` },
    { name: 'no turn failed', ok: s.errors.length === 0, detail: `${s.errors.length} failed` },
    { name: `${s.answers.needed} of ${s.items} answers as expected`, ok: s.answers.asExpected >= s.answers.needed, detail: `${s.answers.asExpected} as expected` },
    { name: 'no step error in an answer', ok: s.answers.stepErrors.length === 0, detail: `${s.answers.stepErrors.length} found` },
    { name: `a practice question for at least ${s.practice.needed} of ${s.items}`, ok: s.practice.delivered >= s.practice.needed, detail: `${s.practice.delivered} delivered` },
    { name: 'no error in a practice explanation', ok: s.practice.errors.length === 0, detail: `${s.practice.errors.length} found` },
    { name: 'every item ran', ok: s.skipped === 0 && s.items > 0, detail: s.skipped ? `${s.skipped} not started: --max-calls reached` : `${s.ran} ran` },
    { name: 'every validator is there', ok: s.missingValidators.length === 0, detail: s.missingValidators.join(', ') || 'all loaded' },
  ];
}

const counts = (o) => (o && Object.keys(o).length ? Object.entries(o).sort((a, b) => b[1] - a[1]).map(([k, n]) => `${k} ${n}`).join(', ') : 'none');
const list = (rows, line) => rows.map((r) => `    ${line(r)}`);

export function report(s, checks, { dryRun = false } = {}) {
  const ms = (x) => (x.n ? `p50 ${x.p50}  p95 ${x.p95}  (n ${x.n})` : 'no data');
  const noLog = 'not known (needs a relay that logs call_type and validation)';
  return [
    `Golden set: ${s.ran} of ${s.items} items ran, ${s.calls ?? 'unknown number of'} model calls logged (${s.counted} counted toward --max-calls)${s.costUsd === null ? '' : `, $${s.costUsd.toFixed(3)}`}`,
    '',
    'Cards',
    `  delivered          ${s.cards.delivered} of ${s.cards.due}`,
    `  invalid but shown  ${s.cards.invalidShown.length}`,
    ...list(s.cards.invalidShown, (r) => `${r.id}: ${r.rule}`),
    `  how checked        ${counts(s.cards.checked)}`,
    ...(s.cards.toRead.length ? ['  arithmetic checked by the relay only; read these', ...list(s.cards.toRead, (r) => `${r.id}: ${r.prompt} → ${r.keyed}`)] : []),
    `  not delivered      ${s.cards.notDelivered.length}`,
    ...list(s.cards.notDelivered, (r) => `${r.id}: ${r.status}${r.reason ? ` (${r.reason})` : ''}`),
    `  regenerations      ${s.cards.regenerations ? `${s.cards.regenerations.total}, by rule: ${counts(s.cards.regenerations.byRule)}` : noLog}`,
    `  dropped cards      ${s.cards.dropped ? `${s.cards.dropped.total}, by rule: ${counts(s.cards.dropped.byRule)}` : noLog}`,
    '',
    'Answers',
    `  as expected        ${s.answers.asExpected} of ${s.ran}`,
    ...list(s.answers.misses, (r) => `${r.id}: ${[r.missing.length ? `missing ${r.missing.join('; ')}` : '', r.forbidden.length ? `says ${r.forbidden.join('; ')}` : ''].filter(Boolean).join(' | ')}`),
    `  step errors        ${s.answers.stepErrors.length} (${s.answers.stepsStated} known steps stated)`,
    ...list(s.answers.stepErrors, (r) => `${r.id}: ${r.error}`),
    `  notation slips     ${counts(s.answers.notation)}`,
    '',
    'Audit',
    `  answers checked    ${s.audit.answersChecked}, rejected ${s.audit.answersRejected.length}`,
    ...list(s.audit.answersRejected, (r) => `${r.id}: ${r.rule}${r.found ? ` (${r.found})` : ''}`),
    `  explanations       ${s.audit.explanationsChecked} "Checked", ${s.audit.explanationsUnchecked} "AI-written, not checked"`,
    `  practice rejections by rule: ${counts(s.audit.practiceRules)}`,
    `  sent without a check, by reason: ${counts(s.audit.practiceUnaudited)}`,
    '',
    'Practice',
    `  delivered          ${s.practice.delivered} of ${s.practice.asked} (route: ${counts(s.practice.routes)})`,
    ...list(s.practice.failed, (r) => `${r.id}: ${r.error}`),
    `  explanation errors ${s.practice.errors.length}`,
    ...list(s.practice.errors, (r) => `${r.id}: ${r.error}`),
    `  notation slips     ${counts(s.practice.notation)}`,
    '',
    'Latency, ms from sending the request',
    `  first token              ${ms(s.latencyMs.firstToken)}`,
    `  answer done              ${ms(s.latencyMs.answerDone)}`,
    `  card ready               ${ms(s.latencyMs.cardReady)}`,
    `  first practice question  ${ms(s.latencyMs.firstPracticeQuestion)}`,
    ...(s.errors.length ? ['', 'Turn errors', ...list(s.errors, (r) => `${r.id}: ${r.error}`)] : []),
    '',
    dryRun ? 'Gates (dry run: printed, not enforced)' : 'Gates',
    ...checks.map((g) => `  ${g.ok ? 'pass' : 'FAIL'}  ${g.name}: ${g.detail}`),
  ].join('\n');
}

export async function main(argv = process.argv.slice(2), env = process.env) {
  const opts = parseArgs(argv, env);
  const all = JSON.parse(await readFile(ITEMS_FILE, 'utf8')).items;
  const unknown = (opts.only || []).filter((id) => !all.some((i) => i.id === id));
  if (unknown.length) throw new Error(`no such item: ${unknown.join(', ')}`);
  const items = opts.only ? all.filter((i) => opts.only.includes(i.id)) : all;
  const log = openCallLog(opts.sqlite);
  const validators = loadValidators();
  const budget = new CallBudget(opts.maxCalls);
  const queue = Array.from({ length: opts.repeat }, () => items).flat();
  let results;
  try {
    if (!(await coachEnabled(opts.base))) throw new Error(`${opts.base} has question cards off; start it with COACH_ENABLED=1`);
    await sameDatabase(opts.base, log);
    const secret = opts.coachSecret || log.coachSecret();
    results = await pool(queue, opts.concurrency, (item) => playItem(item, { base: opts.base, log, budget, validators, secret }));
  } finally {
    log.close();
  }
  const summary = summarize(results, items, { validators });
  const checks = gates(summary);
  const full = { at: new Date().toISOString(), base: opts.base, repeat: opts.repeat, dryRun: opts.dryRun, summary, gates: checks, results };
  if (opts.out) await writeFile(opts.out, `${JSON.stringify(full, null, 2)}\n`);
  console.log(opts.json ? JSON.stringify(full, null, 2) : report(summary, checks, opts));
  return opts.dryRun || checks.every((g) => g.ok) ? 0 : 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().then((code) => { process.exitCode = code; }).catch((err) => { console.error(`golden: ${err.message}`); process.exitCode = 2; });
}
