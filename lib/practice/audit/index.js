'use strict';

/**
 * Spec R2 fixes, pass 2 (spec §4 item 2): the compute-first numeric audit for
 * limiting reactant, mole conversion, linear equation and percent questions.
 * Pure code: no model call, no clock, no storage, and nothing a model wrote is
 * ever run.
 *
 * How practice uses it:
 *   1. the item call also returns a spec (AUDIT_SPEC_SCHEMA);
 *   2. validateSpec(spec, question) ties it to the question;
 *   3. solve(spec) computes the answer, a trace of every value and the steps;
 *      the item's own key must equal solution.answer, or the item is rejected;
 *   4. the explanation is written with factsForPrompt(solution.trace);
 *   5. auditExplanation(text, spec, solution): ok → show it as "Checked";
 *      not ok → show fallback(solution), the verified answer and the steps.
 */

const { AUDIT_SPEC_SCHEMA, KINDS } = require('./read');
const { validateSpec } = require('./spec');
const { solve } = require('./solve');
const { auditExplanation, factsForPrompt, fallback } = require('./explain');

module.exports = { AUDIT_SPEC_SCHEMA, KINDS, validateSpec, solve, factsForPrompt, auditExplanation, fallback };
