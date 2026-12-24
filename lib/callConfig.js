'use strict';

/**
 * lib/callConfig.js — one entry per kind of model call the coaching work
 * makes (docs/r2-fixes/CONTRACT-PASS1.md section 1): model, effort, thinking,
 * max_tokens, prompt name, schema and time limits, in one place.
 *
 *   callConfig(type)  → frozen { callType, model, effort, thinking, maxTokens,
 *                       promptVersion, schema, schemaName,
 *                       timeouts: { firstTokenMs, totalMs }, maxRetries }
 *   callParams(type, { system, messages, maxTokens?, temperature? })
 *                     → the request body for claudeCall
 *
 * Types:
 *   answer, answer_problem   the tutor's answer on an answer-first turn, and
 *                            on one with homework to work. Every other turn
 *                            keeps lib/modelParams' fields as they are.
 *   card, card_step2         the question under an answer, and the smaller
 *                            one after a miss
 *   card_help                "Show steps", "Explain simply" and "Explain
 *                            more" inside an open card
 *   practice_item            one practice question
 *   practice_explain         its worked explanation, written from the values code
 *                            computed (lib/practice/checked)
 *   practice_feedback        the reply to a wrong practice answer
 *
 * Model ids are pinned here, not read from TUTOR_MODEL or HELPER_MODEL (quiz,
 * report card, concept map and briefing stay on HELPER_MODEL). To roll back
 * without a deploy:
 *   ANSWER_MODEL      claude-sonnet-5-5 | claude-sonnet-4-6 (the two with
 *                     checked request fields, modelParams.isVerifiedTutorModel)
 *   ANSWER_EFFORT     low | medium | high, on Sonnet 5.5 (4.6 keeps today's
 *                     request: no effort, or low on a problem)
 *   HELPER55_EFFORT   low | medium | high, for the five Haiku 5.5 types
 * Any other value logs a warning and keeps the pinned default.
 *
 * maxTokens: null on the answer types. The caller gives the mode's cap, in
 * Sonnet 4.6 tokens as it has always been written, and callParams scales it
 * (modelParams.maxTokensFor: tokenizer, thinking headroom). On the others it
 * is the real cap, thinking included, and is sent as it is.
 *
 * maxRetries is 0 everywhere: these calls have deadlines of ours, and the
 * SDK's hidden retries would use them up. Pass it to claudeCall. Each call has
 * one second try of ours instead: lib/structured for the ones with a schema,
 * lib/secondTry for the others.
 *
 * promptVersion names the prompt a type uses: raise the number when its
 * wording changes on purpose. The call log puts the prompt's own hash behind
 * it, so a change without a new number still shows.
 */

const logger = require('./logger');
const modelParams = require('./modelParams');
const { SUBJECTS } = require('./coach/subjects');
const { AUDIT_SPEC_SCHEMA } = require('./practice/audit');

const SONNET = 'claude-sonnet-5-5';
const HAIKU = 'claude-haiku-5-5';
const EFFORTS = Object.freeze(['low', 'medium', 'high']);

// How the note on a second try starts (lib/structured). Here so that the mock
// can tell a second try without requiring lib/structured.
const RETRY_MARK = 'Your last reply could not be used:';

// ---------------------------------------------------------------------------
// Schemas (section 2). The API's rules, read 2026-12-22: every object has
// additionalProperties false; no minimum, oneOf or minItems above 1; at most
// 16 fields with a type list. Every field is required and an absent value is
// null: the model writes fields in this order and can't go back to one it
// skipped. Lengths and counts are checked in `validate`, not here.
// ---------------------------------------------------------------------------
const deepFreeze = (o) => {
  for (const v of Object.values(o)) if (v && typeof v === 'object') deepFreeze(v);
  return Object.freeze(o);
};
const TEXT = { type: 'string' };
const TEXT_OR_NULL = { type: ['string', 'null'] };
const NUMBER_OR_NULL = { type: ['number', 'null'] };
const choiceOf = (...values) => ({ type: 'string', enum: values });
const objectOf = (properties) => ({ type: 'object', properties, required: Object.keys(properties), additionalProperties: false });

// The arithmetic comes before the options, so a numeric answer is worked out
// before the options are written, not made to fit one of them afterwards.
const CARD_SCHEMA = deepFreeze(objectOf({
  fit: choiceOf('ask', 'skip'),
  item_type: choiceOf('numeric', 'procedural', 'concept', 'ai_literacy'),
  question: { ...TEXT },
  answer_expression: { ...TEXT_OR_NULL },
  answer_unit: { ...TEXT_OR_NULL },
  option_a: { ...TEXT },
  option_b: { ...TEXT },
  option_c: { ...TEXT },
  option_d: { ...TEXT_OR_NULL },
  key: choiceOf('a', 'b', 'c', 'd'),
  // Why the right option is right: read by the student once the card is over.
  why: { ...TEXT },
  misconception_a: { ...TEXT_OR_NULL },
  misconception_b: { ...TEXT_OR_NULL },
  misconception_c: { ...TEXT_OR_NULL },
  misconception_d: { ...TEXT_OR_NULL },
  subject: choiceOf(...SUBJECTS),
  topic: { ...TEXT },
  skill: { ...TEXT },
  objective: { ...TEXT },
}));

// The worked explanation students read comes before the options and the
// number, so the key follows from it and not the other way around. `audit` is
// the same problem for code (lib/practice/audit), last, when the question is
// settled. It has no field with a type list: the item uses 13 of the 16.
const PRACTICE_ITEM_SCHEMA = deepFreeze(objectOf({
  fit: choiceOf('ok', 'cannot_generate'),
  item_type: choiceOf('numeric', 'choice'),
  question: { ...TEXT },
  explanation: { ...TEXT },
  option_a: { ...TEXT_OR_NULL },
  option_b: { ...TEXT_OR_NULL },
  option_c: { ...TEXT_OR_NULL },
  option_d: { ...TEXT_OR_NULL },
  // anyOf: the API answers 400 to an enum under a type list ("Enum value 'a' does not match declared type").
  key: { anyOf: [choiceOf('a', 'b', 'c', 'd'), { type: 'null' }] },
  misconception_a: { ...TEXT_OR_NULL },
  misconception_b: { ...TEXT_OR_NULL },
  misconception_c: { ...TEXT_OR_NULL },
  misconception_d: { ...TEXT_OR_NULL },
  numeric_value: { ...NUMBER_OR_NULL },
  numeric_unit: { ...TEXT_OR_NULL },
  tolerance_abs: { ...NUMBER_OR_NULL },
  tolerance_rel: { ...NUMBER_OR_NULL },
  hint: { ...TEXT },
  audit: structuredClone(AUDIT_SPEC_SCHEMA),
}));

// One field: a schema gives the call its checks, its second try and its deadline.
const CARD_HELP_SCHEMA = deepFreeze(objectOf({ text: { ...TEXT } }));
const PRACTICE_EXPLAIN_SCHEMA = deepFreeze(objectOf({ explanation: { ...TEXT } }));

// ---------------------------------------------------------------------------
// The entries
// ---------------------------------------------------------------------------
const TYPES = Object.freeze(['answer', 'answer_problem', 'card', 'card_step2', 'card_help', 'practice_item', 'practice_explain', 'practice_feedback']);
// Which lib/modelParams intent an answer type is.
const ANSWER_INTENT = Object.freeze({ answer: 'turn', answer_problem: 'problem' });

function setting(env, name, isValid, fallback, allowed) {
  const raw = String(env[name] || '').trim();
  if (!raw) return fallback;
  const value = raw.toLowerCase();
  if (isValid(value)) return value;
  logger.warn({ setting: name, value: raw.slice(0, 64), using: fallback }, `${name} must be ${allowed}: using the default`);
  return fallback;
}

function build(env) {
  const isEffort = (v) => EFFORTS.includes(v);
  const answerModel = setting(env, 'ANSWER_MODEL', modelParams.isVerifiedTutorModel, SONNET, 'claude-sonnet-5-5 or claude-sonnet-4-6');
  const answerEffort = setting(env, 'ANSWER_EFFORT', isEffort, 'medium', EFFORTS.join(', '));
  const helperEffort = setting(env, 'HELPER55_EFFORT', isEffort, 'low', EFFORTS.join(', '));

  const answer = (callType, promptVersion) => {
    // Sonnet 4.6 rejects between_tools: the fields come from the model.
    const fields = modelParams.requestFields(answerModel, ANSWER_INTENT[callType]);
    const ownEffort = fields.output_config ? fields.output_config.effort : null;
    return {
      callType,
      model: answerModel,
      effort: modelParams.usesBetweenTools(answerModel) ? answerEffort : ownEffort,
      thinking: fields.thinking || null,
      maxTokens: null,
      promptVersion,
      schema: null,
      schemaName: null,
      timeouts: { firstTokenMs: 20_000, totalMs: 45_000 },
      maxRetries: 0,
    };
  };
  const helper = (callType, promptVersion, maxTokens, totalMs, schema = null, schemaName = null, thinking = 'adaptive') => ({
    callType,
    model: HAIKU,
    effort: helperEffort,
    thinking: { type: thinking },
    maxTokens,
    promptVersion,
    schema,
    schemaName,
    // totalMs is for both tries together.
    timeouts: { firstTokenMs: null, totalMs },
    maxRetries: 0,
  });

  return deepFreeze({
    answer: answer('answer', 'answer-1'),
    answer_problem: answer('answer_problem', 'answer-1'),
    // Thinking off, measured on 2026-12-22 (golden set): with it on, a third of the
    // cards took 4 to 11 s, and some ran out of tokens or time and were lost.
    // Off, 2.0 s at p50 and all 21 keys of that run were right, but wrong keys were
    // seen in later tries. Code works out what it can (lib/coach/cardSolve) and
    // refuses a key that differs; a number it can't work out rests on the model's
    // own arithmetic and is logged as `ok_expression`.
    card: helper('card', 'card-5', 1500, 15_000, CARD_SCHEMA, 'card', 'disabled'),
    card_step2: helper('card_step2', 'card-step2-4', 1500, 15_000, CARD_SCHEMA, 'card', 'disabled'),
    card_help: helper('card_help', 'card-help-1', 1200, 15_000, CARD_HELP_SCHEMA, 'card_help'),
    // Thinking off, measured on 2026-12-22: with adaptive thinking at low effort a
    // question took 9.8 s at p50, and 10 of 65 calls ran out of their 2,000 tokens,
    // 1,544 or more of them spent on thinking.
    practice_item: helper('practice_item', 'practice-item-5', 2000, 30_000, PRACTICE_ITEM_SCHEMA, 'practice_item', 'disabled'),
    // Written behind a question the student already has: a late one is not
    // waited for, the computed steps stand in for it.
    practice_explain: helper('practice_explain', 'practice-explain-1', 700, 12_000, PRACTICE_EXPLAIN_SCHEMA, 'practice_explain', 'disabled'),
    practice_feedback: helper('practice_feedback', 'practice-feedback-1', 1200, 15_000),
  });
}

// Rebuilt only when one of the variables changed, so a bad value is logged
// once and the entries keep their identity.
let built = null;
let builtFrom = null;
function callConfig(type) {
  if (!TYPES.includes(type)) throw new TypeError(`callConfig: unknown call type '${type}'`);
  const from = JSON.stringify([process.env.ANSWER_MODEL, process.env.ANSWER_EFFORT, process.env.HELPER55_EFFORT]);
  if (from !== builtFrom) {
    built = build(process.env);
    builtFrom = from;
  }
  return built[type];
}

/**
 * The request body. `maxTokens` is required for the answer types (see the
 * header) and optional for the rest. `temperature` is sent only where the
 * model takes one and the call doesn't think: an answer on Sonnet 4.6.
 */
function callParams(type, { system, messages, maxTokens, temperature } = {}) {
  const cfg = callConfig(type);
  const intent = ANSWER_INTENT[type];
  const base = maxTokens === undefined ? cfg.maxTokens : maxTokens;
  if (!Number.isInteger(base) || base < 1) throw new TypeError(`callParams: '${type}' needs maxTokens`);
  const params = { model: cfg.model, max_tokens: intent ? modelParams.maxTokensFor(cfg.model, intent, base) : base };
  if (temperature !== undefined && !cfg.thinking && modelParams.acceptsSampling(cfg.model)) params.temperature = temperature;
  if (cfg.thinking) params.thinking = { ...cfg.thinking };
  if (cfg.effort || cfg.schema) {
    params.output_config = {
      ...(cfg.effort ? { effort: cfg.effort } : {}),
      ...(cfg.schema ? { format: { type: 'json_schema', schema: cfg.schema } } : {}),
    };
  }
  if (system !== undefined) params.system = system;
  params.messages = messages;
  return params;
}

module.exports = Object.freeze({
  TYPES, CARD_SCHEMA, CARD_HELP_SCHEMA, PRACTICE_ITEM_SCHEMA, PRACTICE_EXPLAIN_SCHEMA, RETRY_MARK, callConfig, callParams,
});
