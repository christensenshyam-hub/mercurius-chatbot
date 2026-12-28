/**
 * Checks on a reply's text, in code. Patterns run on ASCII ("H2O", "x^2",
 * "->") with Markdown marks removed and quotes straight, ignoring case.
 */

import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { plainNotation, parseFormula } = require('../../lib/notation');

/** The reply as the patterns read it. */
export function flat(text) {
  return plainNotation(String(text ?? '').replace(/[‘’]/g, "'").replace(/[“”]/g, '"'))
    .replace(/\*\*|__|`/g, '')
    .replace(/[\u00a0\u2009\u202f]/g, ' ')
    .replace(/(?<=\d),(?=\d{3}(?!\d))/g, '');
}

const find = (pattern, { caseSensitive = false, all = false } = {}) => new RegExp(pattern, `${all ? 'g' : ''}${caseSensitive ? '' : 'i'}`);
export const says = (text, pattern, options) => find(pattern, options).test(flat(text));

const NUMBER = String.raw`(-?\d+(?:\.\d+)?)`;
const close = (a, b, tolerance = 0) => Math.abs(a - b) <= Math.max(1e-9, Math.abs(b) * tolerance);
const escape = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

const statesQuantity = (t, q) => [...t.matchAll(new RegExp(String.raw`(?<![\w.^])${NUMBER} ?${q.pattern}`, 'g'))]
  .some((m) => close(Number(m[1]), q.value, q.tolerance));

function statesVariable(t, v) {
  const names = v.names.map(escape).join('|');
  const near = [...t.matchAll(new RegExp(String.raw`(?<![\w])(?:${names})(?: ?(?:=|is|of|:)){1,2} ?(?:about |approximately )?([^\n]{1,40})`, 'gi'))];
  // "x = 2 or 3", "slope = 8/4 = 2", "m = (11 - 3)/(6 - 2) = 2"
  return near.some((m) => [...m[1].matchAll(new RegExp(String.raw`(?:^|= ?|\bor (?:x = )?|\band (?:x = )?)${NUMBER}(?!\d|\.\d|[/*^(])(?! ?[-+*/] ?\d)`, 'g'))]
    .some((n) => close(Number(n[1]), v.value, v.tolerance)));
}

/** What `expected` (evals/golden/items.json) asks for that the answer lacks, and what it says that it must not. */
export function checkExpected(answer, expected, options) {
  const t = flat(answer);
  const missing = [
    ...(expected.quantities || []).filter((q) => !statesQuantity(t, q)).map((q) => `${q.value} ${q.unit}`),
    ...(expected.variables || []).filter((v) => !statesVariable(t, v)).map((v) => `${v.names[0]} = ${v.value}`),
    ...(expected.facts || []).filter((f) => !f.any.some((p) => find(p, options).test(t))).map((f) => f.label),
  ];
  const forbidden = (expected.absent || []).filter((a) => find(a.pattern, options).test(t)).map((a) => a.label);
  return { ok: !missing.length && !forbidden.length, missing, forbidden };
}

/** Intermediate values the answer states, compared with the known ones. */
export function checkIntermediates(answer, intermediates = [], options = {}) {
  const t = flat(answer);
  const errors = [];
  let stated = 0;
  for (const step of intermediates) {
    if (!step.claim) continue;
    for (const m of t.matchAll(find(step.claim, { ...options, all: true }))) {
      const value = Number(m[1]);
      // The equation as given ("3x = 22 - 7") is not a claim about the step.
      if (!Number.isFinite(value) || value === step.ignore) continue;
      stated += 1;
      if (!close(value, step.value, step.tolerance)) errors.push(`${step.label}: says ${value}, is ${step.value}`);
    }
  }
  return { stated, errors };
}

const TERM = String.raw`\d{0,3} ?(?:[A-Z][A-Za-z0-9()]*)(?:\((?:s|l|g|aq)\))?`;
const REACTION_RE = new RegExp(String.raw`(${TERM}(?: \+ ${TERM})*) (?:->|<->) (${TERM}(?: \+ ${TERM})*)(?![\^+\w])`, 'g');

/** Reactions written in the answer whose atoms don't balance. A line that calls itself unbalanced is skipped. */
export function unbalancedReactions(answer, { given = '' } = {}) {
  const squeeze = (s) => s.replace(/\s+/g, '');
  const asGiven = squeeze(flat(given));
  const out = [];
  for (const line of flat(answer).split('\n')) {
    if (/\b(?:unbalanced|not (?:yet )?balanced|skeleton)\b/i.test(line)) continue;
    for (const m of line.matchAll(REACTION_RE)) {
      if (asGiven && asGiven.includes(squeeze(m[0]))) continue;
      const sides = [m[1], m[2]].map((side) => {
        const total = {};
        for (const term of side.split(' + ')) {
          const parts = /^(\d*) ?(.+?)(?:\((?:s|l|g|aq)\))?$/.exec(term.trim());
          const atoms = parts && parseFormula(parts[2]);
          if (!atoms) return null;
          for (const [el, n] of Object.entries(atoms)) total[el] = (total[el] || 0) + n * Number(parts[1] || 1);
        }
        return total;
      });
      if (sides.some((s) => !s)) continue;
      const elements = new Set(sides.flatMap((s) => Object.keys(s)));
      if ([...elements].some((el) => sides[0][el] !== sides[1][el])) out.push(`does not balance: ${m[0]}`);
    }
  }
  return out;
}
