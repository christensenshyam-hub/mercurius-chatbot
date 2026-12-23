'use strict';

// Practice questions for tests, in the shape lib/practice/item validates, as
// the fields the model fills in (lib/callConfig PRACTICE_ITEM_SCHEMA); and a
// stand-in for lib/structured's structuredCall that gets them from the test.

const { PRACTICE_ITEM_SCHEMA } = require('../../lib/callConfig');

// Not one of the kinds code can check (lib/practice/audit).
const NO_AUDIT = Object.freeze({ kind: 'none', method: 'none', equation: '', givens: [], target: { quantity: 'value', unit: 'none', substance: '' } });
const EMPTY = Object.freeze({ ...Object.fromEntries(Object.keys(PRACTICE_ITEM_SCHEMA.properties).map((k) => [k, null])), audit: NO_AUDIT });
const CANNOT = Object.freeze({ ...EMPTY, fit: 'cannot_generate', item_type: 'choice', question: '', hint: '', explanation: '' });

function itemFields(it) {
  const numeric = it.responseType === 'numeric';
  const { tolerance = {}, ...answer } = it.answer || {};
  const fields = {
    ...EMPTY, fit: 'ok', item_type: numeric ? 'numeric' : 'choice', question: it.question, hint: it.hint || '', explanation: it.explanation, audit: it.audit || NO_AUDIT,
  };
  if (numeric) return { ...fields, numeric_value: answer.value, numeric_unit: answer.unit || null, tolerance_abs: tolerance.abs ?? null, tolerance_rel: tolerance.rel ?? null };
  for (const c of it.choices) fields[`option_${c.id}`] = c.label;
  return { ...fields, key: it.correctId };
}

/**
 * `next(call)` gives each try's reply: an item, CANNOT, or { rule } for a
 * call that failed. Every call is pushed to `calls`: its options, its `text`,
 * and `notes`, what the second try was told.
 */
function scriptedStructuredCall({ calls, next }) {
  return async (o) => {
    const call = { ...o, text: o.messages[0].content, notes: [] };
    calls.push(call);
    for (let attempt = 1; ; attempt += 1) {
      const said = await next(call);
      if (said === undefined) throw new Error('no scripted reply');
      if (said.rule) return { status: 'failed', rule: said.rule, attempts: attempt };
      if (!o.followUp) o.onAnswered();
      const v = o.validate(said === CANNOT ? CANNOT : itemFields(said));
      if (v.ok) return { status: 'ok', value: v.value, attempts: attempt };
      call.notes.push(o.regenerate(v.rule, said));
      if (v.final || attempt === 2) return { status: 'failed', rule: v.rule, attempts: attempt };
    }
  };
}

module.exports = { itemFields, scriptedStructuredCall, CANNOT, NO_AUDIT };
