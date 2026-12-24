'use strict';

/**
 * lib/callLog.js — what the call log records about one model call, beyond
 * its tokens and cost (docs/r2-fixes/CALL_LOG.md). Pure helpers for
 * lib/claudeCall, which writes the ledger row and the log line, and for
 * scripts/call-stats.mjs, which reads the rows back.
 *
 * Never here: message text, a prompt, a name, a session id. Every string is
 * from a short list or cut to a bounded code.
 */

const crypto = require('crypto');

// What a call was for. A call site names one of these; anything else is
// stored as 'other'. (card_retry and practice_items are only on rows from
// before 2026-12-22: both are now the call every card and every question uses.)
const CALL_TYPES = Object.freeze([
  'answer', 'answer_problem', 'answer_guard', 'quote_retry',
  'card', 'card_step2', 'card_help', 'card_retry',
  'practice_item', 'practice_explain', 'practice_items', 'practice_feedback',
  'grader', 'factcheck', 'analyze', 'quiz', 'report_card', 'concept_map', 'briefing',
  'debate_round', 'prewarm', 'other',
]);

const THINKING_MODES = Object.freeze(['adaptive', 'between_tools', 'enabled', 'disabled']);
const EFFORTS = Object.freeze(['low', 'medium', 'high', 'xhigh', 'max']);

function callType(value) {
  return CALL_TYPES.includes(value) ? value : 'other';
}

/** The request's thinking mode; 'default' when it sent none (the model's own default applies). */
function thinkingMode(params) {
  const type = params && params.thinking && params.thinking.type;
  if (type == null) return 'default';
  return THINKING_MODES.includes(type) ? type : 'other';
}

/** The request's effort; null when it sent none. */
function effortOf(params) {
  const effort = params && params.output_config && params.output_config.effort;
  if (effort == null) return null;
  return EFFORTS.includes(effort) ? effort : 'other';
}

function maxTokensOf(params) {
  const n = Number(params && params.max_tokens);
  return params && params.max_tokens != null && Number.isFinite(n) ? n : null;
}

/** usage.output_tokens_details.thinking_tokens; null when the API didn't say. */
function thinkingTokensOf(usage) {
  const v = usage && usage.output_tokens_details && usage.output_tokens_details.thinking_tokens;
  const n = Number(v);
  return v != null && Number.isFinite(n) && n >= 0 ? n : null;
}

/**
 * The system prompt's static prefix: a plain string whole; for blocks, the
 * text through the first cached one (what every such call shares), or the
 * first block when none is cached. The dynamic block never counts.
 */
function staticPrefix(system) {
  if (typeof system === 'string') return system;
  if (!Array.isArray(system) || !system.length) return '';
  const cached = system.findIndex((b) => b && b.cache_control);
  const texts = system.slice(0, (cached === -1 ? 0 : cached) + 1).map((b) => (b && typeof b.text === 'string' ? b.text : ''));
  return texts.length === 1 ? texts[0] : texts.join('\n');
}

// A few dozen prompts exist; the cap only bounds a prompt that changes per
// call (the briefing carries the club's calendar).
const PROMPT_CACHE_MAX = 64;
const promptCache = new Map(); // static prefix → version

/**
 * First 8 hex of the static prefix's sha256: changes when the prompt does.
 * Null without one. With `label` (lib/callConfig's name for the prompt) it is
 * 'card-1.0123abcd': the name to read, the hash to trust.
 */
function promptVersion(params, label = null) {
  const text = staticPrefix(params && params.system);
  if (!text) return null;
  let version = promptCache.get(text);
  if (version === undefined) {
    version = crypto.createHash('sha256').update(text).digest('hex').slice(0, 8);
    if (promptCache.size >= PROMPT_CACHE_MAX) promptCache.delete(promptCache.keys().next().value);
    promptCache.set(text, version);
  }
  return typeof label === 'string' && /^[a-z0-9][a-z0-9_-]{0,31}$/.test(label) ? `${label}.${version}` : version;
}

/**
 * A validation result as a short code: 'ok', 'none' (nothing to check) or a
 * rule's name. Null stays null (not checked). Anything that is not one short
 * word is stored as 'other', so a sentence can't get in this way.
 */
function validationCode(value) {
  if (value == null || value === '') return null;
  const code = String(value).toLowerCase();
  return /^[a-z][a-z0-9_:-]{0,39}$/.test(code) ? code : 'other';
}

// Results that are not a failure: 'ok_code' is a card whose key code worked out,
// 'ok_expression' one whose number only the model's own arithmetic supports,
// 'unaudited_*' is a good practice question
// that code could not check (why is behind the '_'), 'short' delivered fewer
// questions than asked, 'crisis' was handed to the crisis copy,
// 'no_misconception' was used though a wrong option came without its
// misconception, 'reply_*' is the state a
// card reply left the card in. Every other code is a failed check
// ('outcome_*' included: a card reply whose outcome block didn't parse).
const PASSING = Object.freeze(['ok', 'ok_code', 'ok_expression', 'none', 'short', 'crisis', 'no_misconception']);
function validationPassed(code) {
  return code == null || PASSING.includes(code) || /^(?:reply|unaudited)_/.test(String(code));
}

/** An id or a stop reason from the API, cut to a bounded string. */
function shortString(value, max = 64) {
  return typeof value === 'string' && value ? value.slice(0, max) : null;
}

module.exports = Object.freeze({
  CALL_TYPES,
  callType,
  thinkingMode,
  effortOf,
  maxTokensOf,
  thinkingTokensOf,
  staticPrefix,
  promptVersion,
  validationCode,
  validationPassed,
  shortString,
});
