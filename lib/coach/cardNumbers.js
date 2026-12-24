'use strict';

/**
 * R2 fixes, pass 2 (spec section 4, item 3): is a card's number really the
 * answer to its question? The model writes the question, the key AND the
 * arithmetic, so arithmetic that agrees with the key proves little ("22 - 7"
 * for 3x + 7 = 22, keyed 15). Used by lib/coach/cardValidators.js. Pure.
 *
 *   singleQuantity(label)      the option is one value and nothing else → its quantity, or null
 *   leadQuantity(label)        the value an option starts with ("3 tokens, one per word"), or null
 *   asksForNumber(question)    the question holds numbers, or asks how many, how much, or
 *                              what percent, fraction or probability
 *   equalValues(a, b)          two options with one value (1/2 and 0.5, 50% and 0.5)
 *   asksAboutForm(question)    "in simplest form", "as a decimal": equal values may differ
 *   labelStates(label, value, unit)   does the option state the value ("None" is 0, "2:1" is 2, "9π")
 *   unrelatedNumber(src, question, answer)   the arithmetic uses a number from nowhere
 *   noWorking(src, question)   the arithmetic is only the result again ("8", "8 * 1", "1 + 1 + 1")
 *   sameAmounts(a, b)          two questions give the same amounts and ask for the same substance
 *   questionValue(question, answer)   the answer worked out in code, for plain
 *                              arithmetic, linear equations and amounts in a
 *                              balanced reaction → { value } or null (can't tell)
 *   contradictsAnswer(...)     the answer text gives another value for the same thing
 *   questionStates(...)        the question already states the very amount it asks for
 *   falseRatio(text, sources)  "4 mol N₂ needs 9 mol H₂", "each mole of N₂ needs 2 mol of
 *                              H₂" against the balanced equation in the text or a source
 *   ofSomethingElse(rest, question)   an amount (the text from it on) names another
 *                              substance than "how much … does the question ask for"
 */

const { quantities, quantityEquals, plainMath, digitsForWords, evaluateExpression, toNumber } = require('./mathClaims');
const { parseEquation, molarMass, NAMES } = require('../practice/audit/chemistry');
const R = require('../practice/audit/rational');

const close = (a, b) => Math.abs(a - b) <= 1e-9 * Math.max(Math.abs(a), Math.abs(b), 1e-12);
const VARIABLE_RE = /^\s*[a-z]\s*=\s*/i;
const ABOUT_RE = /^\s*(?:about|approximately|roughly|around|only|exactly)\s+/i;
const RATIO_RE = /^\s*(\d+(?:\.\d+)?)\s*(?::|to)\s*(\d+(?:\.\d+)?)\s*[.!]?\s*$/i;

// Two units the reader of lib/coach/mathClaims doesn't know: "12 Ω", "4 times", "100 times more acidic".
const OHM_RE = /^(\s*[$+-]?\s*\d[\d.,]*(?:\s*\/\s*\d+)?)\s*-?(k?)(?:[Ω\u2126]|ohms?\b)(?=\s*[.!]?\s*$)/i;
const TIMES_RE = /^(\s*\d[\d.,]*(?:\s*\/\s*\d+)?)\s*(?:times(?:\s+(?:as\s+\w+|(?:more|less)(?:\s+\w+)?|\w+er)(?:\s+(?:as|than)\b.*)?)?|\*)(?=\s*[.!]?\s*$)/i;
function singleQuantity(label) {
  const text = digitsForWords(plainMath(label).replace(VARIABLE_RE, '').replace(ABOUT_RE, ''));
  for (const [re, name] of [[OHM_RE, 'Ω'], [TIMES_RE, 'times']]) {
    const m = re.exec(text);
    const q = m && singleQuantity(m[1]);
    if (q) return { ...q, rest: `${name === 'Ω' ? m[2].toLowerCase() : ''}${name}` };
  }
  const t = digitsForWords(plainMath(label).replace(VARIABLE_RE, '').replace(ABOUT_RE, ''));
  if (/^\s*#/.test(t)) return null;
  const q = quantities(t);
  return q.length === 1 && /^\s*[$+-]?\s*#(?:\*[a-zA-Z][\w/^-]*)?\s*[.!]?\s*$/.test(t.replace(q[0].form ? /\d[\d.,]*(?:\s+\d+)?\s*(?:\/\s*\d+|\*\s*10\s*\^\s*-?\d+)\s*(?:[A-Za-zµ°%][\w/^°%-]*)?(?:\s+(?:of\s+)?[A-Z][\w()]*)?/ : q[0].src, '#')) ? q[0] : null;
}

/** "8 mol NH₃, limited by H₂", "23 chromosomes in each cell"; never a term of an equation ("2x", "2 H₂ + O₂"). */
function leadQuantity(label) {
  const single = singleQuantity(label);
  if (single) return single;
  const t = digitsForWords(plainMath(label).replace(VARIABLE_RE, '').replace(ABOUT_RE, ''));
  if (!/^\s*[$+-]?\s*\d[\d.,]*(?:\s*\/\s*\d+)?\s*(?:[%°]|(?=[,;(])|\s(?!\s*(?:times|plus|minus|divided|multiplied|x)\b)(?=\s*[A-Za-z(]))/.test(t) || /[=→^]|->|\s[+*/-]\s/.test(t)) return null;
  return quantities(t)[0] || null;
}

const HOW_MANY_RE = /\bhow\s+(?:many|much)\b/i;
const WHAT_SHARE_RE = /\bwhat\s+(?:percent(?:age)?|%|fraction|proportion)\b|\bwhat(?:'s|’s|\s+is|\s+are)\s+the\s+(?:\w+\s+)?(?:percent(?:age)?|fraction|proportion|probability|chances?|odds)\b/i;
const asksForNumber = (question) => HOW_MANY_RE.test(question) || WHAT_SHARE_RE.test(question) || quantities(question).length > 0 || /\d\s*[a-z]?\s*=|=\s*-?\d/i.test(plainMath(question));

const FORM_RE = /\b(?:simplest|simplif\w*|lowest terms|reduced?|scientific notation|standard form|expanded form|notation|(?:as|into|in) (?:an? )?(?:decimals?|fractions?|percent(?:age)?s?|mixed numbers?|improper fractions?)|(?:decimal|fraction|percent) form|significant (?:figures|digits)|sig figs|decimal places|written|proper(?:ly)?|equivalent)\b/i;
const asksAboutForm = (question) => FORM_RE.test(question);

/** A percent as a fraction, a unit in its base; the substance and the kind of unit beside it. */
function plainValue(q) {
  if (!q.unit) return { v: q.value, dim: '', rest: q.rest };
  if (q.info.dim === 'percent^1') return { v: q.value / 100, dim: '', rest: '' };
  return { v: q.value * q.info.factor + q.info.offset, dim: q.info.dim, rest: q.rest };
}
function equalValues(a, b) {
  const [x, y] = [ratioValue(a), ratioValue(b)];
  if (x !== null || y !== null) return x !== null && y !== null && close(x, y);
  const [p, q] = [singleQuantity(a), singleQuantity(b)];
  if (!p || !q) return false;
  const [va, vb] = [/^\s*([a-z])\s*=/i.exec(a), /^\s*([a-z])\s*=/i.exec(b)];
  if (va && vb && va[1] !== vb[1]) return false;
  const [m, n] = [plainValue(p), plainValue(q)];
  return m.dim === n.dim && (m.rest === n.rest || !m.rest || !n.rest) && close(m.v, n.v);
}
const ratioValue = (label) => { const m = RATIO_RE.exec(plainMath(label)); return m && Number(m[2]) ? Number(m[1]) / Number(m[2]) : null; };

/** Does an option state this value in this unit? */
function labelStates(label, value, unit = '') {
  const t = plainMath(label);
  if (value === 0 && /^\s*(?:none|nothing|zero|no\s+\w+)(?:\s+(?:is|are)\s+left(?:\s+over)?|\s+of\s+it|\s+left(?:\s+over)?)?\s*[.!]?\s*$/i.test(t)) return true;
  const ratio = ratioValue(label);
  if (ratio !== null) return close(ratio, value);
  const pi = /^\s*(?:[a-z]\s*=\s*)?(-?\d*(?:\.\d+)?)\s*(?:\*\s*)?(?:π|\bpi\b)/i.exec(t);
  if (pi) { const k = pi[1] === '' ? 1 : Number(pi[1]); return close(k, value) || Math.abs(k * Math.PI - value) <= 0.005 * Math.abs(value); }
  // A compound unit the reader below cuts short: "8 kg·m/s"
  const whole = /^\s*(-?\d[\d,]*(?:\.\d+)?)\s*(\S.*?)\s*$/.exec(t);
  if (whole && /\*/.test(whole[2]) && whole[2] === plainMath(unit).trim()) return close(Number(whole[1].replace(/,/g, '')), value);
  return quantities(label).some((q) => quantityEquals(q, value, unit)
    // "50%" for 1 / 2, with "%" named as the unit
    || (q.unit && q.info.dim === 'percent^1' && Math.abs(value) <= 1 && close(q.value, value * 100)));
}

// --- the arithmetic against the texts -----------------------------------------
// Numbers a school calculation may bring along: small counts, powers of ten,
// time, angles, temperature, gravity, gases, pi, chromosomes.
const CONSTANTS = new Set([12, 16, 23, 24, 30, 32, 36, 46, 50, 52, 60, 90, 180, 270, 273, 360, 365, 366, 3600, 86400, 100, 0.5, 0.25, 0.75, 1.5, 1.8, 0.1, 0.01, 0.001,
  273.15, 9.8, 9.81, 22.4, 0.0821, 8.314, 6.02, 6.022, 3.14, 3.1416, 3.14159, 1.6, 1.609, 2.54, 4.184, 4.18, 340, 343, 2.2]);
const isConstant = (n) => (Number.isInteger(n) && Math.abs(n) <= 10) || CONSTANTS.has(n) || (n > 0 && Number.isInteger(Math.log10(n)));
const numbersIn = (t) => (digitsForWords(plainMath(t)).replace(/(?<=\d),(?=\d{3}(?!\d))/g, '').match(/\d+(?:\.\d+)?|\.\d+/g) || []).map(Number);
const NAME_FORMULA = new Map(Object.entries(NAMES).flatMap(([f, names]) => names.map((n) => [n, f])));
/** Formulas in a text, written or named. */
function formulasIn(t) {
  const s = plainMath(t);
  const written = (s.match(/\b(?:[A-Z][a-z]?\d*|\((?:[A-Z][a-z]?\d*)+\)\d*)+/g) || []).filter((f) => molarMass(f));
  const lower = s.toLowerCase();
  return [...new Set([...written, ...[...NAME_FORMULA].filter(([n]) => new RegExp(`\\b${n.replace(/[()]/g, '\\$&')}\\b`).test(lower)).map(([, f]) => f)])];
}

const LIST_RE = /\d[\d.]*(?:\s*(?:,\s*(?:and\s+|or\s+)?|and\s+|or\s+)-?\d[\d.]*){2,}/;
/** The arithmetic without the steps that change nothing: "46 * 1" and "(46 + 0) / 1" are "46". */
function withoutIdentity(src) {
  let [s, before] = [src.replace(/\s+/g, ''), ''];
  while (s !== before) {
    before = s;
    s = s.replace(/\((-?(?:\d+(?:\.\d+)?|\.\d+))\)/g, '$1')
      .replace(/[*/]1(?:\.0+)?(?![\d.])/g, '').replace(/(?<![\d.)/])1(?:\.0+)?\*(?=[\d.(])/g, '')
      .replace(/(?<=[\d)])[-+]0(?:\.0+)?(?![\d.*/])/g, '').replace(/(?<![\d.)*/-])0(?:\.0+)?\+(?=[\d.(])/g, '');
  }
  return s;
}
/** The result again, or ones added up by hand: nothing here can be checked. A
 *  value picked from a list ("the median of 3, 7 and 9") has no other working. */
function noWorking(expression, question) {
  if (/^[\s1+()]*\+[\s1+()]*$/.test(expression)) return true;
  const src = withoutIdentity(expression);
  // "You push with 50 N. How big is the force back?", 50 * 1: a measure that carries over.
  if (src !== expression.replace(/\s+/g, '') && !HOW_MANY_RE.test(question) && quantities(question, { unitsOnly: true }).some((q) => q.unit && close(q.value, Number(src)))) return false;
  if (/\d\s*\)*\s*[-+*/]/.test(src)) return false;
  const list = HOW_MANY_RE.test(question) ? null : LIST_RE.exec(plainMath(question));
  return !list || !numbersIn(list[0]).some((n) => close(n, Math.abs(Number(src))));
}

function unrelatedNumber(src, question, answer) {
  const used = numbersIn(src);
  const texts = [...numbersIn(question), ...numbersIn(answer)];
  // "20% off" brings 0.2, 0.8 and 1.2 with it.
  for (const m of plainMath(question).matchAll(/(\d+(?:\.\d+)?)\s?(?:%|percent)/g)) texts.push(Number(m[1]) / 100, 1 - Number(m[1]) / 100, 1 + Number(m[1]) / 100);
  const inTexts = (n) => texts.some((x) => close(x, n));
  // "48" for 6 × 7: a value with no working has to be in the texts.
  if (used.length === 1 && !/[-+*/]/.test(src.trim().replace(/^-/, ''))) return !inTexts(used[0]);
  const masses = used.every((n) => inTexts(n) || isConstant(n)) ? [] : formulasIn(`${question} ${answer}`).map((f) => R.toNumber(molarMass(f)));
  if (used.some((n) => !inTexts(n) && !isConstant(n) && !masses.some((m) => Math.abs(m - n) <= 0.01 * m || Math.abs(m / 2 - n) <= 0.01 * m))) return true;
  // Amounts are given ("4 mol", "20 N") and the arithmetic uses none of them.
  const all = quantities(question, { unitsOnly: true });
  const given = all.flatMap((q) => [q.value, q.value * 100, q.value / 100]);
  return all.some((q) => q.unit) && !used.some((n) => given.some((g) => close(g, n)));
}

// --- the question worked out in code --------------------------------------------
/** "What is 6 × 7?", "Calculate 15% of 80." → a number, or null. */
function plainArithmetic(sentence) {
  let t = plainMath(sentence).trim().replace(/[?.!:]+$/, '').replace(/\s*=\s*$/, '');
  const m = /^(?:(?:so|now|then|and)[, ]+)?(?:what(?:'s| is| are| does)|calculate|compute|evaluate|find|work out|simplify|solve|how much is)\s+(?:the (?:value|product|sum|result|quotient|difference) of\s+)?(.+?)(?:\s+equals?)?$/i.exec(t);
  if (!m) return null;
  t = digitsForWords(m[1]).replace(/(?<=\d),(?=\d{3}(?!\d))/g, '').replace(/\$/g, '')
    .replace(/(\d+(?:\.\d+)?)\s*\/\s*(\d+(?:\.\d+)?)(?=\s+(?:divided by|times|plus|minus|of)\b|\s*$)/g, '($1/$2)')
    .replace(/(divided by|times|multiplied by)\s+(\d+)\s*\/\s*(\d+)/g, '$1 ($2/$3)')
    .replace(/(\d+(?:\.\d+)?)\s?(?:%|percent)\s+of\s+/g, '($1/100)*')
    .replace(/\b(?:a |one )?half of\s+/gi, '0.5*').replace(/\)\s+of\s+/g, ')*')
    .replace(/\s*\b(?:times|multiplied by)\b\s*/g, '*').replace(/\s*\bdivided by\b\s*/g, '/').replace(/\s*\bplus\b\s*/g, '+').replace(/\s*\bminus\b\s*/g, '-')
    .replace(/(?<=\d)\s*x\s*(?=\d)/gi, '*').replace(/(?<=[\d)])\(/g, '*(')
    .replace(/(\d+(?:\.\d+)?)\s*\^\s*([2-4])(?!\d)/g, (_, b, p) => `(${Array(Number(p)).fill(b).join('*')})`)
    .replace(/(?<=\d)\s*squared\b/g, (all, at, s) => all && `*${/(\d+(?:\.\d+)?)$/.exec(s.slice(0, at))[1]}`);
  if (/\^/.test(t) || !/\d\)?\s*[-+*/]/.test(t)) return null;
  const v = evaluateExpression(t);
  return v ? toNumber(v) : null;
}

/** One side of an equation as { constants and coefficients by letter }, exact; null when it is not of degree one. */
function sideOf(src) {
  const t = src.replace(/\s+/g, '').match(/\d+(?:\.\d+)?|[a-z]|[-+*/()]/g) || [];
  if (t.join('') !== src.replace(/\s+/g, '')) return null;
  let i = 0;
  const only = (v) => [...v.keys()].every((k) => k === '');
  const add = (a, b, sign) => { const out = new Map(a); for (const [k, v] of b) out.set(k, sign > 0 ? R.add(out.get(k) || R.ZERO, v) : R.sub(out.get(k) || R.ZERO, v)); return out; };
  const scale = (a, by) => new Map([...a].map(([k, v]) => [k, R.mul(v, by)]));
  function atom() {
    if (t[i] === '-') { i += 1; const v = atom(); return v && scale(v, R.int(-1)); }
    if (t[i] === '(') { i += 1; const v = sum(); if (!v || t[i] !== ')') return null; i += 1; return v; }
    if (t[i] === undefined || /[+*/)]/.test(t[i])) return null;
    const w = t[i];
    i += 1;
    return /[a-z]/.test(w) ? new Map([[w, R.ONE]]) : new Map([['', R.parse(w)]]);
  }
  function product() {
    let left = atom();
    while (left && t[i] !== undefined && !/[-+)]/.test(t[i])) {
      const op = /[*/]/.test(t[i]) ? t[i] : '*';
      if (/[*/]/.test(t[i])) i += 1;
      const right = atom();
      if (!right) return null;
      if (op === '/') { if (!only(right) || R.isZero(right.get(''))) return null; left = scale(left, R.div(R.ONE, right.get(''))); } else if (only(right)) left = scale(left, right.get('')); else if (only(left)) left = scale(right, left.get('')); else return null;
    }
    return left;
  }
  function sum() {
    let left = product();
    while (left && (t[i] === '+' || t[i] === '-')) { const sign = t[i] === '+' ? 1 : -1; i += 1; const right = product(); left = right && add(left, right, sign); }
    return left;
  }
  const v = sum();
  return v && i === t.length ? v : null;
}

/** "Solve 3x + 7 = 22. What is x?", "x + y = 10 and x - y = 4. What is y?" → the letter's value, or null.
 *  Only when the letter itself is asked. */
function linearAnswer(question) {
  const t = plainMath(question);
  const found = [...t.matchAll(/((?:(?<![A-Za-z])[a-z](?![A-Za-z])|[\d.]+|[-+*/() ])+)=((?:(?<![A-Za-z])[a-z](?![A-Za-z])|\d+(?:\.\d+)?|[-+*/() ])+)/g)];
  if (!found.length || found.length > 2 || /[\^√|<>≤≥]/.test(t)) return null;
  const rows = found.map((m) => {
    const [l, r] = [sideOf(m[1].trim()), sideOf(m[2].trim())];
    if (!l || !r) return null;
    return new Map([...new Set([...l.keys(), ...r.keys()])].map((k) => [k, R.sub(l.get(k) || R.ZERO, r.get(k) || R.ZERO)]));
  });
  if (rows.includes(null)) return null;
  const letters = [...new Set(rows.flatMap((r) => [...r.keys()]))].filter(Boolean);
  if (letters.length !== rows.length) return null;
  const rest = found.reduce((s, m) => s.replace(m[0], ' # '), t);
  if (/\b(?:first|step|next|eliminate|substitut\w*)\b/i.test(rest)) return null;
  const asks = (v) => new RegExp(String.raw`\b(?:(?:what|which value) (?:is|must|does|do|would|will|should|could|can)|what value of|find|solve for|(?:the )?value of|solve)\s+(?:the value of\s+)?${v}\b(?!\s*[-+*/^(]\s*[\da-z(])|\b${v}\s*=\s*\?`, 'i').test(rest);
  let asked = letters.filter(asks);
  if (!asked.length && letters.length === 1 && /\bsolve\s+(?:the equation\s+)?#/i.test(rest)) asked = letters;
  if (asked.length !== 1 || letters.some((v) => new RegExp(String.raw`\d${v}\b`).test(rest))) return null;
  const at = (row, k) => row.get(k) || R.ZERO;
  const [v] = asked;
  if (rows.length === 1) return R.isZero(at(rows[0], v)) ? null : R.toNumber(R.div(R.sub(R.ZERO, at(rows[0], '')), at(rows[0], v)));
  const w = letters.find((x) => x !== v);
  const [[a, b, c], [d, e, f]] = rows.map((r) => [at(r, v), at(r, w), R.sub(R.ZERO, at(r, ''))]);
  const det = R.sub(R.mul(a, e), R.mul(b, d));
  return R.isZero(det) ? null : R.toNumber(R.div(R.sub(R.mul(c, e), R.mul(b, f)), det));
}

const formulaOf = (w) => { const p = plainMath(w).trim(); return molarMass(p) ? p : NAME_FORMULA.get(p.toLowerCase()) || null; };
const FORMULA = String.raw`(?:\d+\s*)?(?:[A-Z][a-z]?\d*|\((?:[A-Z][a-z]?\d*)+\)\d*)+`;
const REACTION_RE = new RegExp(String.raw`${FORMULA}(?:\s*\+\s*${FORMULA})*\s*(?:->|→|⟶|⇒)\s*${FORMULA}(?:\s*\+\s*${FORMULA})*`);
/** The first balanced reaction written in one of the texts → { eq, coef, src }, or null. */
function reactionIn(...texts) {
  for (const t of texts) {
    const m = REACTION_RE.exec(plainMath(t));
    const eq = m && parseEquation(m[0]);
    if (eq) return eq.balanced ? { eq, src: m[0], coef: new Map([...eq.left, ...eq.right].map((x) => [x.formula, x.coef])) } : null;
  }
  return null;
}

const THING = String.raw`((?:[A-Z][A-Za-z0-9()]*|[a-z]+(?: (?:dioxide|monoxide|oxide|chloride|peroxide))?))`;
/** Amounts in a balanced reaction written in the question or the answer. */
function reactionAnswer(question, answer) {
  const q = plainMath(question);
  const found = reactionIn(q, answer);
  if (!found) return null;
  const { eq, coef } = found;
  const reactant = (f) => eq.left.some((x) => x.formula === f);
  const body = q.replace(found.src, ' ');
  const ask = new RegExp(String.raw`\b[Hh]ow (?:much|many)\s+(?:(?:mol|moles?)\b\s*)?(?:of\s+)?(?:more\s+)?${THING}\b(.*)$`).exec(body);
  const want = ask && formulaOf(ask[1]);
  if (!want || !coef.has(want) || /\b(?:grams?|g|mass|left|remain\w*|excess|more|extra|on hand)\b/.test(ask[0])) return null;
  const given = [...body.matchAll(new RegExp(String.raw`(\d+(?:\.\d+)?)\s*(?:mol|moles?)\s+(?:of\s+)?${THING}`, 'g'))].map((m) => ({ n: Number(m[1]), f: formulaOf(m[2]) })).filter((x) => x.f && coef.has(x.f));
  const from = (x) => (x.n * coef.get(want)) / coef.get(x.f);
  if (/\b(?:need|needs|needed|require[sd]?|react\w*|use[sd]?|consume[sd]?)\b/.test(ask[2]) && reactant(want)) {
    const others = given.filter((x) => x.f !== want && reactant(x.f));
    return others.length === 1 ? from(others[0]) : null;
  }
  if (!reactant(want) && given.length && given.every((x) => reactant(x.f)) && new Set(given.map((x) => x.f)).size === given.length) return Math.min(...given.map(from));
  return null;
}

const AMOUNT = String.raw`(\d+(?:\.\d+)?|\.\d+)\s*(?:mol|moles?|molecules?)\s+(?:of\s+)?(?:the\s+)?${THING}`;
const HEDGE = String.raw`(only\s+|just\s+|exactly\s+|about\s+|around\s+|roughly\s+)?`;
const WOULD = String.raw`(?:(?:would|will|only|just|always)\s+)*`;
const NEEDS = String.raw`(?:needs?|requires?|uses?(?:\s+up)?|takes?|consumes?)`;
const MAKES = String.raw`(?:makes?|gives?|produces?|forms?|yields?)`;
const ONE_OF = String.raw`(?:[Ee]ach|[Ee]very|[Oo]ne|1)\s+(?:(?:mol|moles?|molecules?)\b\s*)?(?:of\s+)?${THING}`;
/** "4 mol N₂ needs 9 mol H₂", "each N₂ makes 1 mol NH₃", "you need 9 mol H₂ for 4 mol N₂". */
function falseRatio(text, sources) {
  const found = reactionIn(text, ...sources);
  if (!found) return false;
  const t = digitsForWords(plainMath(text)).replace(found.src, ' ');
  const wrong = (n, x, hedge, m, y) => {
    const [a, b] = [formulaOf(x), formulaOf(y)].map((f) => found.coef.get(f));
    if (!a || !b) return false;
    const right = (Number(n) * b) / a;
    // "1.7 mol" for 5/3; "about 2 mol" for 1.67
    const half = 0.5 * 10 ** -((m.split('.')[1] || '').length);
    const rounded = (/\./.test(m) || /about|around|roughly/.test(hedge || '')) && Math.abs(Number(m) - right) <= half * (1 + 1e-9);
    return !close(Number(m), right) && !rounded;
  };
  const all = (src) => [...t.matchAll(new RegExp(src, 'g'))];
  return all(String.raw`\b${ONE_OF}\s+${WOULD}(?:${NEEDS}|${MAKES}|reacts?\s+with)\s+${HEDGE}${AMOUNT}`).some(([, x, h, m, y]) => wrong(1, x, h, m, y))
    || all(String.raw`${AMOUNT}\s+${WOULD}(?:to\s+)?${NEEDS}\s+${HEDGE}${AMOUNT}`).some(([, n, x, h, m, y]) => wrong(n, x, h, m, y))
    // "9 mol H₂ and 4 mol N₂ make 6 mol NH₃" is about both of them.
    || all(String.raw`${AMOUNT}\s+${WOULD}(?:can\s+|could\s+)?${MAKES}\s+${HEDGE}${AMOUNT}`).some((m) => !/(?:\band|\bplus|\bwith|\bor|[,+])\s*$/.test(t.slice(0, m.index)) && wrong(m[1], m[2], m[3], m[4], m[5]))
    || all(String.raw`\b(?:for|use\s+up|use|react\s+with|with)\s+(?:all\s+(?:of\s+)?(?:the\s+)?|the\s+)?${AMOUNT},?\s+(?:you|we|it|the\s+reaction)\s+${WOULD}(?:needs?|requires?|takes?)\s+${HEDGE}${AMOUNT}`).some(([, n, x, h, m, y]) => wrong(n, x, h, m, y))
    || all(String.raw`\b(?:needs?|requires?|takes?)\s+${HEDGE}${AMOUNT}\s+(?:for|to\s+(?:use\s+up|use|react\s+with))\s+(?:all\s+(?:of\s+)?(?:the\s+)?|the\s+)?${AMOUNT}`).some(([, h, m, y, n, x]) => wrong(n, x, h, m, y));
}

function ofSomethingElse(rest, question) {
  const ask = new RegExp(String.raw`\b[Hh]ow (?:much|many)\s+(?:(?:mol|moles?|grams?|g)\b\s*)?(?:of\s+)?(?:more\s+)?${THING}\b`).exec(plainMath(question));
  const want = ask && formulaOf(ask[1]);
  const said = new RegExp(String.raw`^\d[\d.,]*\s*(?:mol|moles?|g|grams?)\s+(?:of\s+)?(?:the\s+)?${THING}\b`).exec(plainMath(rest));
  const got = said && formulaOf(said[1]);
  return Boolean(want && got && want !== got);
}

const FORMULA_WORD = String.raw`(?<![A-Za-z0-9])(?:[A-Z][a-z]?\d*|\((?:[A-Z][a-z]?\d*)+\)\d*)+(?![A-Za-z0-9])`;
/** What a question gives ("5 mol H₂") and the substance it asks for, or null. */
function amountsAsked(question) {
  const q = plainMath(question);
  const found = reactionIn(q);
  const body = found ? q.replace(found.src, ' ') : q;
  const ask = new RegExp(String.raw`\b[Hh]ow (?:much|many)\s+(?:(mol|moles?|g|grams?)\b\s*)?(?:of\s+)?(?:the\s+)?${THING}\b(.*)$`).exec(body);
  const want = ask && formulaOf(ask[2]);
  const given = [...body.matchAll(new RegExp(String.raw`(\d+(?:\.\d+)?)\s*(mol|moles?|g|grams?)\s+(?:of\s+)?(?:the\s+)?${THING}`, 'g'))]
    .map((m) => ({ n: Number(m[1]), is: `${Number(m[1])} ${m[2][0]} ${formulaOf(m[3])}` }));
  // Another number or condition ("with an 80% yield", "twice the pressure") makes it a new question.
  const others = numbersIn(body.replace(new RegExp(FORMULA_WORD, 'g'), ' ')).length !== given.length;
  if (!want || !given.length || others || /\b(?:instead|twice|doubl\w+|half|halv\w+|tripl\w+|more|extra|another|only|less)\b/i.test(body)) return null;
  const about = [/\b(?:left|remain\w*|excess|unreacted|unused)\b/i, /\b(?:needs?|needed|requires?|required|reacts? with|use[sd]?)\b/i].map((re) => re.test(ask[3])).join(' ');
  return { given: given.map((x) => x.is).sort().join(', '), unit: ask[1] ? ask[1][0] : '', want, about };
}
function sameAmounts(a, b) {
  const [x, y] = [amountsAsked(a), amountsAsked(b)];
  return Boolean(x && y) && x.given === y.given && x.want === y.want && x.about === y.about && (!x.unit || !y.unit || x.unit === y.unit);
}

function questionValue(question, answer = '') {
  const sentences = String(question).split(/(?<=[.?!])\s+(?=[A-Z])/);
  for (const v of [linearAnswer(question), plainArithmetic(sentences[sentences.length - 1]), reactionAnswer(question, answer)]) if (v !== null && Number.isFinite(v)) return { value: v };
  return null;
}

/** The answer says "4 mol N₂ needs 12 mol H₂"; the card asks for the H₂ that
 *  the same 4 mol of N₂ needs and is keyed 9. */
function contradictsAnswer(question, answer, keyed) {
  const q = plainMath(question);
  const ask = new RegExp(String.raw`\b[Hh]ow (?:much|many)\s+(?:(?:mol|moles?|grams?|g)\b\s*)?(?:of\s+)?${THING}\b(.*)$`).exec(q);
  const want = ask && formulaOf(ask[1]);
  if (!want || !keyed || !keyed.unit) return false;
  const VERB = String.raw`(?:needs?|requires?|would need|makes?|gives?|produces?|forms?)`;
  const makes = /\b(?:make|give|produce|form)/;
  const askNeeds = !makes.test(ask[2]);
  for (const m of plainMath(answer).matchAll(new RegExp(String.raw`(\d+(?:\.\d+)?)\s*(mol|moles?|g|grams?)\s+(?:of\s+)?${THING}\s+(${VERB})\s+(?:only |about )?(\d+(?:\.\d+)?)\s*(mol|moles?|g|grams?)\s+(?:of\s+)?${THING}`, 'g'))) {
    const [, n, , source, verb, value, unit, target] = m;
    if (formulaOf(target) !== want || makes.test(verb) === askNeeds) continue;
    const src = formulaOf(source);
    if (!quantities(q).some((x) => close(x.value, Number(n)) && (!x.rest || x.rest === src))) continue;
    if (/^m/.test(unit) === /^m/.test(keyed.unit) && !quantityEquals(keyed, Number(value), keyed.unit)) return true;
  }
  return false;
}

// --- a question that states its own answer ---------------------------------------
const crude = (w) => w.toLowerCase().replace(/(?:ies)$/, 'y').replace(/(?:ing|ed|es|s)$/, '');
const VERB_RE = /\b(need|require|form|make|made|produce|left|remain|react|use|weigh|cost)\w*\b/gi;
const MOLES = String.raw`(?:mol|moles?|grams?|g|kg|liters?|molecules|atoms|percent)`;

/**
 * Only when the very amount it asks for is stated: the same value in the same
 * unit, of the same thing. "x + 3 = 6", the mean of 4, 6 and 8, "3 mol H₂ makes
 * how much H₂O" and "you have 12 mol H₂, how much is needed" are fine even when
 * the answer is a number in the question.
 */
function questionStates(question, value, unit) {
  const q = plainMath(question).replace(/\(\s*-?[\d.]+\s*,\s*-?[\d.]+\s*\)/g, '(point)');
  if (/\b(\d[\d.]*)\s+(?:\w+\s+)?is the (?:correct )?answer\b/i.test(q) && close(Number(/(\d[\d.]*)\s+(?:\w+\s+)?is the/i.exec(q)[1]), value)) return true;
  const ask = new RegExp(String.raw`\bhow (?:many|much)\s+(?:more\s+)?(?:${MOLES}\b\s*)?(?:of\s+)?(?:the\s+)?([A-Za-z][\w()]*)\b(.*)$`, 'i').exec(q);
  const why = /^\s*(?:why|explain)\b/i.test(q);
  if (!ask && !why) return false;
  const same = (a, b) => (formulaOf(a) || crude(a)) === (formulaOf(b) || crude(b));
  const stated = ask ? q.slice(0, ask.index) + q.slice(ask.index).replace(ask[0], ask[2]) : q;
  const askVerbs = ask ? [...ask[2].matchAll(VERB_RE)].map((m) => crude(m[1])) : [];
  for (const clause of digitsForWords(stated).split(/[.;?!]\s+|,\s+(?=[a-z]+ )|\b(?:but|and you|while)\b/)) {
    if (/=/.test(clause)) continue;
    const found = quantities(clause, { unitsOnly: true });
    if (found.length > 2 && !why) continue; // a list of data
    for (const x of found) {
      const sameUnit = Boolean(x.unit) === Boolean(unit) && (!unit || x.info.key === (quantities(`1 ${plainMath(unit)}`)[0] || { info: {} }).info?.key);
      if (!sameUnit || !quantityEquals(x, value, unit)) continue;
      if (why) return true;
      const after = clause.slice(clause.indexOf(x.src) + x.src.length).replace(/^\s*(?:of\s+)?(?:the\s+)?/, '');
      const thing = x.rest || (/^[A-Za-z][\w()]*/.exec(after) || [''])[0];
      if (!thing || !same(thing, ask[1])) continue;
      const verbs = [...clause.matchAll(VERB_RE)].map((m) => crude(m[1]));
      if (askVerbs.length && !askVerbs.some((v) => verbs.includes(v))) continue; // "you have 12", "how much is needed"
      return true;
    }
  }
  return false;
}

module.exports = Object.freeze({
  singleQuantity, leadQuantity, asksForNumber, noWorking, sameAmounts, asksAboutForm, equalValues, labelStates, unrelatedNumber, questionValue, contradictsAnswer, questionStates, ratioValue, falseRatio, ofSomethingElse,
  // for lib/coach/cardSolve
  reactionIn, formulaOf, formulasIn, linearAnswer, numbersIn, FORMULA_THING: THING,
});
