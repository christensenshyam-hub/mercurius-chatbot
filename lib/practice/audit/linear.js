'use strict';

/**
 * Spec R2 fixes, pass 2: reads "3x + 7 = 22" or "2x + 3 = 5x - 9" exactly.
 * Each side is at most one x term and one number (a x + b = c x + d); brackets,
 * powers, two x terms on a side and two variables are not audited.
 *
 * parseSides(text) → { a, b, c, d, variable } as fractions, or null.
 */

const R = require('./rational');

const NUM = String.raw`\d+(?:\.\d+)?(?:/\d+)?`;
const TERM_RE = new RegExp(String.raw`([+-]?)(?:\((${NUM})\)|(${NUM}))?\*?([a-z])?(?:/(\d+))?`, 'yi');
// a, e, i and o read as words or constants in the prose that follows.
const VARIABLE_RE = /^[b-df-hj-np-z]$/;

function parseSide(src) {
  const out = { k: null, c: null, variable: null };
  let i = 0;
  while (i < src.length) {
    TERM_RE.lastIndex = i;
    const m = TERM_RE.exec(src);
    if (!m || !m[0] || (i > 0 && !m[1])) return null;
    const [, sign, par, bare, v, over] = m;
    if (par === undefined && bare === undefined && !v) return null;
    let value = par || bare ? R.parse(par || bare) : R.ONE;
    if (!value || (over && Number(over) === 0)) return null;
    if (over) value = R.div(value, R.int(over));
    if (sign === '-') value = R.neg(value);
    const slot = v ? 'k' : 'c';
    if (out[slot]) return null;
    out[slot] = value;
    if (v) out.variable = v.toLowerCase();
    i = TERM_RE.lastIndex;
  }
  return src ? out : null;
}

function parseSides(text) {
  const src = String(text ?? '').replace(/[−–]/g, '-').replace(/[×·⋅]/g, '*').replace(/\s+/g, '');
  if (!src || src.length > 60) return null;
  const parts = src.split('=');
  if (parts.length !== 2) return null;
  const [l, r] = parts.map(parseSide);
  if (!l || !r) return null;
  const names = [l.variable, r.variable].filter(Boolean);
  if (!names.length || new Set(names).size !== 1 || !VARIABLE_RE.test(names[0])) return null;
  const z = (v) => v || R.ZERO;
  const out = { a: z(l.k), b: z(l.c), c: z(r.k), d: z(r.c), variable: names[0] };
  return R.eq(out.a, out.c) ? null : out;
}

module.exports = { parseSides };
