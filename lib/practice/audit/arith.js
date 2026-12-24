'use strict';

/**
 * Spec R2 fixes, pass 2: arithmetic and comparisons written in words, on the
 * placeholder strings text.js makes. Shared by every kind.
 */

const R = require('./rational');
const { reject, near } = require('./text');

// Small words allowed between a cue and its number.
const FILL = String.raw`(?:(?:only|just|exactly|about|approximately|roughly|around|a|total|of|the|all|another|up|your|that|those|these|this|our|full|whole|entire|still|also|then|even|initial|original|actual|at|least|most|as|much|many)\s+)*`;
/** "Divide by the old price: 10 / 40 = 0.25" is an instruction and a line.
 *  "…to get the new price: $60" is one claim and stays whole. */
const splitSteps = (s, items) => s.replace(/(^|[,;] )([^,;:]*\b(?:(?:divid|multipl|subtract|add|tak|find|put|plug|substitut|set|writ|try|use|compar|check|calculat|work|convert|first|next|start|step)\w*|is|are|runs?|makes?|limits?)\b[^,;:]*) :(\s*Q(\d+)\s*(?=$|[,;]))?/g, (all, a, b, tail, n, at, whole) => ((/Q\d+$/.test(b) && /^\s*Q/.test(whole.slice(at + a.length + b.length + 2))) || (n && !items[n].ops && !items[n].equal) ? all : `${a}${b} ,${tail || ''}`));
/** "Multiply by 1.2: 50 × 1.2 = 60": the line must use the number just named. */
const lineUses = (x, rest, items) => {
  const m = /[QE](\d+)/.exec(rest);
  const y = m && items[m[1]];
  return !y || !y.ops || !y.equal || y.nums.some((n) => near(x.v, n.unit === '%' ? R.div(n.value, R.int(100)) : n.value, x.err));
};
const RESULT = String.raw`(?:(?:,|and|so|then|which|to|you|we|that|will|it|this|:|for)\s+)*(?:gets?|gives?|giving|got|is|=|equals|makes?|leaves?|leaving|yields?|find|:)\s+${FILL}`;
const BY = String.raw`by\s+(?:(?:the|its|a|molar|mole|ratio|mass|number|coefficient|avogadro|decimal|original|price|value|of|,)\s+)*`;

const TWO = [
  [String.raw`multipl(?:y|ying|ied)\s+${FILL}Q(\d+)\s+${BY}Q(\d+)`, (a, b) => R.mul(a, b)],
  [String.raw`divid(?:e|es|ing|ed)\s+${FILL}Q(\d+)\s+${BY}Q(\d+)`, (a, b) => (R.isZero(b) ? reject('false_arithmetic', 'division by zero') : R.div(a, b))],
  [String.raw`(?:subtract(?:ing)?|take|taking)\s+${FILL}Q(\d+)\s+(?:away\s+)?from\s+${FILL}Q(\d+)`, (a, b) => R.sub(b, a)],
  [String.raw`add(?:ing)?\s+${FILL}Q(\d+)\s+(?:to|and)\s+${FILL}Q(\d+)`, (a, b) => R.add(a, b)],
].map(([re, fn], i) => [i < 2, new RegExp(String.raw`\b${re}(\s*${RESULT}Q(\d+))?`, 'g'), fn]);

/**
 * "Multiply 4 by 3 to get 12": works it out and compares. With no result
 * stated, the value must be one the trace holds. Returns the string with the
 * operands taken out ("operation Q0 Q1 to get Q2"), so only the result still
 * has to earn a role.
 */
function wordArithmetic(s, items, trace) {
  let t = s;
  for (const [signed, re, fn] of TWO) {
    t = t.replace(re, (all, a, b, tail, r) => {
      const [x, y] = [items[a], items[b]];
      const out = fn(x.v, y.v);
      const off = (o) => R.abs(R.sub(o, out));
      const err = R.mul(R.add(off(fn(R.add(x.v, x.err), y.v)), off(fn(x.v, R.add(y.v, y.err)))), R.parse('1.01'));
      if (r === undefined) {
        // "Subtract 8 from 5" may be said of -3; a product or a quotient keeps its sign.
        if (!trace.some((e) => (signed ? near(e.v, out, err) : near(R.abs(e.v), R.abs(out), err)))) reject('false_arithmetic', `${x.text}, ${y.text}`);
      } else {
        const z = items[r];
        if (!near(z.v, out, R.add(z.err, err)) && !(z.unit === '%' && near(R.mul(z.v, R.int(100)), out, err) && [x, y].some((q) => !q.unit && R.eq(q.v, R.int(100))))) reject('false_arithmetic', `${x.text}, ${y.text}, ${z.text}`);
        Object.assign(z, { ops: 1, equal: true, nums: [...x.nums, ...y.nums, ...z.nums] });
      }
      x.done = true; y.done = true;
      return `operation Q${a} Q${b} ${tail || ''}`;
    });
  }
  return splitSteps(t.replace(/\s+/g, ' ').trim(), items);
}

/**
 * "9 is less than 12", "9 < 12", shared by every kind. `missing(word, left)`
 * gives the value for "than you need" / "than you have", or null.
 */
function comparisons(s, items, missing, last = null) {
  const LESS = 'less|fewer|smaller|lower|short of|below|under';
  const MORE = 'more|greater|larger|bigger|higher|above|over';
  const judge = (l, less, r, not, all) => {
    if (!l || !r || (l.unit && r.unit && l.unit !== r.unit)) reject('unclear_clause', all);
    const c = R.cmp(l.v, r.v);
    if ((less ? c < 0 : c > 0) === Boolean(not)) reject('false_comparison', `${l.text || ''} ${less ? '<' : '>'} ${r.text || ''}`);
    for (const x of [l, r]) if (x.nums) x.compared = x === l ? r : l;
  };
  for (const m of s.matchAll(/Q(\d+)\s*([<>])(=?)\s*Q(\d+)/g)) judge(items[m[1]], m[2] === '<', items[m[4]], false, m[0]);
  const re = new RegExp(String.raw`\b(not )?(?:(?:much|far|still|a|bit|little|slightly|well)\s+)*(?:(${LESS})|(${MORE}))\s+(?:(?:number|amount|value|total|moles?|mol|of|S\d+)\s+)*than\s+((?:[a-z]+\s+|S\d+\s+){0,6}?)(?:Q(\d+)|(needs?|needed|required|have|available|is available|there is)\b)`, 'g');
  for (const m of s.matchAll(re)) {
    const lead = s.slice(0, m.index);
    const prev = [...lead.matchAll(/Q(\d+)/g)].pop();
    // "60 is 20 less than 80" is a subtraction, not a comparison.
    if (prev && !lead.slice(prev.index + prev[0].length).trim()) {
      const whole = /Q(\d+)\s+(?:is|are|was)\s+(?:only |just |exactly )?Q\d+\s*$/.exec(lead);
      const [x, by, y] = [whole && items[whole[1]], items[prev[1]], m[5] && items[m[5]]];
      if (!x || !y || m[1]) reject('unclear_clause', `${by.text} ${m[2] || m[3]} than`);
      if (!near(x.v, m[2] ? R.sub(y.v, by.v) : R.add(y.v, by.v), R.add(x.err, R.add(by.err, y.err)))) reject('false_comparison', `${x.text}, ${by.text}, ${y.text}`);
      by.done = true;
      x.compared = y; y.compared = x;
      continue;
    }
    if (!prev && /\bS\d+/.test(m[0]) && !m[5]) continue;
    // "That is more than the 2 mol you have": the last number said.
    const l = prev ? items[prev[1]] : /^(?:and |but )?(?:that|this|it|which)\b/.test(s) ? last : null;
    if (!l) reject('unclear_clause', `${m[2] || m[3]} than`);
    const r = m[5] ? items[m[5]] : missing(/need|required/.test(m[6]) ? 'need' : 'have', l);
    judge(l, Boolean(m[2]), r, m[1], m[0]);
  }
}

module.exports = { FILL, RESULT, BY, lineUses, wordArithmetic, comparisons };
