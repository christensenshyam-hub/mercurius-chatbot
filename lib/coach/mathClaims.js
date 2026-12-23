'use strict';

/**
 * R2 fixes, pass 2 (spec section 4, item 3): the arithmetic behind the card
 * validators. Pure; nothing a model wrote is ever run (no eval, no Function).
 *
 *   evaluateExpression(src)  → { n, d } (BigInt, lowest terms, d > 0) or null.
 *       The strict grammar of a card's `answer_expression`: numbers (a decimal
 *       point is allowed), + - * / ( ) and spaces. Anything else is null: a
 *       word, a unit, ×, ^, an implicit product "2(3)", a division by zero.
 *   toNumber(r)              → the fraction as a Number.
 *   quantities(text)         → [{ value, half, unit, info, rest, ... }] every
 *       number written as a value: "2.5 mol O₂", "1/3", "1 1/2", "6.0 × 10²³",
 *       "$12.50", "four mol". Not one: the 2 in "H₂O", "2x", "x²" or "Step 2".
 *       `half` is half a unit of the last printed place (for rounding).
 *   quantityEquals(q, value, unit) → does q state `value` in `unit`?
 *   falseMathClaims(text, { context }) → [{ left, relation, right }] each
 *       numeric equation or comparison in the text that is false ("2.5 is less
 *       than 2", "2 × 3 = 5"). Built to stay silent when unsure: a side with a
 *       variable, a function, a square root, a ratio or a unit it can't read
 *       is skipped, and so is a text about binary, modulo, vectors and other
 *       places where plain arithmetic doesn't apply (`context` adds the rest
 *       of the card to that check).
 */

const { unitInfo } = require('../practice/numeric');

const MAX_EXPRESSION = 120;

// --- answer_expression: exact fractions --------------------------------------
const abs = (n) => (n < 0n ? -n : n);
function gcd(a, b) {
  let [x, y] = [abs(a), abs(b)];
  while (y) [x, y] = [y, x % y];
  return x;
}
function fraction(n, d) {
  if (d === 0n) return null;
  const g = gcd(n, d) || 1n;
  const s = d < 0n ? -1n : 1n;
  return { n: (s * n) / g, d: (s * d) / g };
}

function evaluateExpression(src) {
  if (typeof src !== 'string' || !src.trim() || src.length > MAX_EXPRESSION) return null;
  if (!/^[\d.+\-*/() ]+$/.test(src)) return null;
  // Two numbers with only a space between them are not one number.
  if (/[\d.]\s+[\d.]/.test(src)) return null;
  const s = src.replace(/ /g, '');
  let i = 0;
  // sum := product (('+' | '-') product)*
  function sum() {
    let left = product();
    while (left && (s[i] === '+' || s[i] === '-')) {
      const op = s[i];
      i += 1;
      const right = product();
      if (!right) return null;
      const b = op === '+' ? right.n : -right.n;
      left = fraction(left.n * right.d + b * left.d, left.d * right.d);
    }
    return left;
  }
  function product() {
    let left = factor();
    while (left && (s[i] === '*' || s[i] === '/')) {
      const op = s[i];
      i += 1;
      const right = factor();
      if (!right) return null;
      left = op === '*' ? fraction(left.n * right.n, left.d * right.d) : fraction(left.n * right.d, left.d * right.n);
    }
    return left;
  }
  function factor() {
    if (s[i] === '-' || s[i] === '+') {
      const negative = s[i] === '-';
      i += 1;
      const v = factor();
      return v && negative ? { n: -v.n, d: v.d } : v;
    }
    if (s[i] === '(') {
      i += 1;
      const v = sum();
      if (!v || s[i] !== ')') return null;
      i += 1;
      return v;
    }
    const m = /^(?:\d+(?:\.\d+)?|\.\d+)/.exec(s.slice(i));
    if (!m) return null;
    i += m[0].length;
    const [whole, places = ''] = m[0].split('.');
    return fraction(BigInt(`${whole}${places}` || '0'), 10n ** BigInt(places.length));
  }
  const v = sum();
  return v && i === s.length ? v : null;
}

const toNumber = (r) => {
  const whole = r.n / r.d;
  return Number(whole) + Number(r.n % r.d) / Number(r.d);
};

// --- reading text ------------------------------------------------------------
const SUPER = { '⁰': '0', '¹': '1', '²': '2', '³': '3', '⁴': '4', '⁵': '5', '⁶': '6', '⁷': '7', '⁸': '8', '⁹': '9', '⁻': '-', '⁺': '+' };
const NUMBER_WORDS = { zero: 0, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15, sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19, twenty: 20 };

/** Superscripts as ^n, subscripts as digits, one minus, one times, one divide sign. */
function plainMath(text) {
  return String(text ?? '')
    .replace(/[⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺]+/g, (run) => `^${[...run].map((c) => SUPER[c]).join('')}`)
    .replace(/[₀-₉]/g, (c) => String(c.charCodeAt(0) - 0x2080))
    .replace(/[−–]/g, '-')
    .replace(/^(\s*)-\s+(?=\d)/, '$1-') // "- 3" on its own is a number
    .replace(/[×·⋅∙✕]/g, '*')
    .replace(/÷/g, '/')
    .replace(/[\u00a0\u2009\u202f]/g, ' ')
    .replace(/\*\*/g, ' ');
}

// A unit right after a number: "mol", "m/s^2", "g/mol", "°C", "%".
const UNIT_AT = /^\s?([A-Za-zµμ°%][A-Za-z0-9µμ°%/^-]*)/;
const FORMULA_AT = /^\s+(?:of\s+)?((?:[A-Z][a-z]?\d*|\((?:[A-Z][a-z]?\d*)+\)\d*)+)(?![A-Za-z0-9])/;
const NUMBER_AT = /^(?:\d{1,3}(?:,\d{3})+(?!\d)|\d+)(?:\.\d+)?|^\.\d+/;
const LONE_LETTER = /^[a-z]$/i;

function unitAt(s) {
  const m = UNIT_AT.exec(s);
  if (!m) return null;
  let name = m[1].replace(/[-/^]+$/, '');
  let info = unitInfo(name);
  // "4 mol-" and "3 m/x": try the part before the first - or / as well.
  if (info.dim === 'literal' && /[/-]/.test(name)) return null;
  if (info.dim === 'literal' || info.dim === 'none') return null;
  // A bare "c" or "f" is a variable far more often than a temperature.
  if (/^[cfCFK]$/.test(name) && !/^\s/.test(s)) return null;
  if (/^[cf]$/.test(name)) return null;
  const length = m[0].length - (m[1].length - name.length);
  return { name, info, length, glued: !/^\s/.test(s) };
}

/**
 * Tokens: num { value, half, unit, info, rest }, op, '(' ')', rel, word,
 * punct, other. `glued`: nothing between it and the token before.
 */
function tokenize(text) {
  const out = [];
  let i = 0;
  while (i < text.length) {
    if (/\s/.test(text[i])) { i += 1; continue; }
    const glued = i > 0 && !/[\s$]/.test(text[i - 1]); // "costs $36": 36 stands alone
    const s = text.slice(i, i + 80);
    const push = (t, length, more = {}) => { out.push({ t, glued, src: s.slice(0, length), ...more }); i += length; };
    const num = NUMBER_AT.exec(s);
    if (num) {
      const raw = num[0].replace(/,/g, '');
      const places = (raw.split('.')[1] || '').length;
      const tok = { value: Number(raw), places, half: 0.5 * 10 ** -places, unit: '', info: null, rest: '' };
      let length = num[0].length;
      const u = unitAt(text.slice(i + length, i + length + 40));
      if (u) {
        tok.unit = u.name;
        tok.info = u.info;
        tok.unitGlued = u.glued;
        length += u.length;
        const f = FORMULA_AT.exec(text.slice(i + length, i + length + 40));
        if (f && u.info.dim !== 'percent^1') { tok.rest = f[1]; length += f[0].length; }
      }
      push('num', length, tok);
      continue;
    }
    const word = /^[A-Za-z][A-Za-z0-9'’]*/.exec(s);
    if (word) { push('word', word[0].length, { v: word[0].toLowerCase(), exact: word[0] }); continue; }
    const rel = /^(?:<=|>=|!=|==|[=<>≤≥≠≈~])/.exec(s);
    // An arrow ("->", "=>") is not a relation.
    if (/^(?:->|=>|→|⟶|⇒|⇌)/.test(s)) { push('other', s[0] === '-' || s[0] === '=' ? 2 : 1, { v: 'arrow' }); continue; }
    if (rel) {
      const v = { '<=': '≤', '>=': '≥', '!=': '≠', '==': '=', '~': '≈' }[rel[0]] || rel[0];
      push('rel', rel[0].length, { v });
      continue;
    }
    if ('+-*/^'.includes(s[0])) { push('op', 1, { v: s[0] }); continue; }
    if (s[0] === '(' || s[0] === ')') { push(s[0], 1, { v: s[0] }); continue; }
    if (/^[.,;:"“”'‘’?—[\]]/.test(s)) { push('punct', 1, { v: s[0] }); continue; }
    if (s[0] === '$' && /^\$\s?\d/.test(s)) { i += 1; continue; }
    push('other', 1, { v: s[0] });
  }
  return out;
}

const WORD_NUMBER_RE = new RegExp(String.raw`\b(${Object.keys(NUMBER_WORDS).join('|')})\b(?!-)`, 'gi');
/** "four mol" → "4 mol". `unitsOnly`: only in front of a unit; "one" always needs one, or the whole text. */
function digitsForWords(text, { unitsOnly = false } = {}) {
  const s = String(text);
  return s.replace(WORD_NUMBER_RE, (w, _g, at) => {
    const after = s.slice(at + w.length);
    const alone = !s.slice(0, at).trim() && !after.replace(/[.!]/g, '').trim();
    const beforeUnit = /^\s/.test(after) && unitAt(after.replace(/^\s+/, ' ')) !== null;
    const loose = !unitsOnly && w.toLowerCase() !== 'one';
    return alone || beforeUnit || loose ? String(NUMBER_WORDS[w.toLowerCase()]) : w;
  });
}

// "Step 2", "Problem 4": a label, not a value.
const LABEL_WORDS = new Set(['step', 'steps', 'problem', 'question', 'part', 'number', 'figure', 'table', 'chapter', 'unit', 'line', 'row', 'column', 'option', 'choice', 'example', 'trial', 'group', 'period', 'grade']);
const SUBSTANCE_RE = /^(?:[A-Z][a-z]?\d*)+$/;

function quantities(text, { unitsOnly = false } = {}) {
  const src = plainMath(text);
  const tokens = tokenize(digitsForWords(src.replace(/(?<=\d)\s*x\s*(?=10\s*\^)/gi, ' * '), { unitsOnly }));
  const reaction = tokens.some((t) => t.v === 'arrow');
  const out = [];
  for (let i = 0; i < tokens.length; i += 1) {
    const t = tokens[i];
    if (t.t !== 'num') continue;
    const before = tokens[i - 1];
    if (before && before.t === 'op' && before.v === '^') continue; // an exponent
    if (before && before.t === 'op' && before.v === '-' && tokens[i - 2] && tokens[i - 2].v === '^') continue;
    if (before && before.t === 'word' && (t.glued || LABEL_WORDS.has(before.v))) continue;
    let q = { value: t.value, half: t.half, unit: t.unit, info: t.info, rest: t.rest, src: t.src };
    let end = i;
    const [a, b, c, d] = [tokens[i + 1], tokens[i + 2], tokens[i + 3], tokens[i + 4]];
    const isOp = (x, v) => Boolean(x) && x.t === 'op' && x.v === v;
    const isNum = (x) => Boolean(x) && x.t === 'num';
    const from = (x) => ({ unit: x.unit, info: x.info, rest: x.rest });
    if (!t.unit && isOp(a, '*') && isNum(b) && b.value === 10 && isOp(c, '^')) {
      // 6.0 * 10^23, 1.2 * 10^-3
      const minus = isOp(d, '-');
      const p = minus ? tokens[i + 5] : d;
      if (isNum(p)) {
        const ten = 10 ** (minus ? -p.value : p.value);
        q = { value: t.value * ten, half: t.half * ten, form: 'power', ...from(p) };
        end = i + (minus ? 5 : 4);
      }
    } else if (!t.unit && isNum(a) && !a.unit && isOp(b, '/') && isNum(c) && c.value !== 0 && t.places + a.places + c.places === 0) {
      q = { value: t.value + a.value / c.value, half: 0, form: 'fraction', ...from(c) }; // 1 1/2
      end = i + 3;
    } else if (!t.unit && isOp(a, '/') && isNum(b) && b.value !== 0) {
      q = { value: t.value / b.value, half: 0, form: 'fraction', ...from(b) }; // 1/3
      end = i + 2;
    }
    const next = tokens[end + 1];
    // "2x", "2H2": a coefficient. "2 H2O" is one too when it names a formula
    // with a subscript, or anywhere in a reaction.
    const spaced = next && next.t === 'word' && !next.glued;
    if (!q.unit && next && next.t === 'word' && next.glued) { i = end; continue; }
    if (!q.unit && spaced && SUBSTANCE_RE.test(next.exact) && (/\d/.test(next.exact) || reaction)) { i = end; continue; }
    // A minus sign ("-3", "x = -4"), not a subtraction ("5 - 3") or a hyphen ("carbon-14").
    const p = tokens[i - 1];
    const pp = tokens[i - 2];
    const subtracts = pp && (pp.t === 'num' || pp.t === ')' || (pp.t === 'word' && p.glued));
    if (isOp(p, '-') && t.glued && !subtracts) q.value = -q.value;
    out.push(q);
    i = end;
  }
  return out;
}

const close = (a, b) => Math.abs(a - b) <= 1e-9 * Math.max(Math.abs(a), Math.abs(b), 1e-300);
/** Equal, or equal once `value` is rounded to the places q prints (3.33 for 10/3; never 3). */
function sameNumber(shown, half, value) {
  if (close(shown, value)) return true;
  if (value === 0) return shown === 0;
  return Math.abs(shown - value) <= half * (1 + 1e-9) && Math.abs(shown - value) <= 0.02 * Math.abs(value);
}

/**
 * Does the quantity state `value` in `unit` (the card's answer_unit, or '')?
 * A number with no unit is read in the answer's unit. A readable unit of a
 * different kind ("12 g" for 12 mol) or a different formula ("4 mol O₂" for
 * 4 mol H₂O) is a different value; a unit this code can't read counts as the
 * same (the safe side: the value then "appears").
 */
function quantityEquals(q, value, unit = '') {
  const u = unitInfo(plainMath(unit || ''));
  const same = (shown, half) => sameNumber(shown, half, value);
  if (!q.unit) return same(q.value, q.half);
  const percent = q.info.dim === 'percent^1';
  if (u.dim === 'none') {
    if (!percent) return same(q.value, q.half);
    return same(q.value / 100, q.half / 100) || (Math.abs(value) > 1 && same(q.value, q.half));
  }
  if (u.dim === 'literal') return same(q.value, q.half);
  if (u.dim !== q.info.dim) return (u.ambiguous || q.info.ambiguous) && same(q.value, q.half);
  if (q.rest && u.rest && q.rest !== u.rest) return false;
  const scale = q.info.factor / u.factor;
  return same((q.value * q.info.factor + q.info.offset - u.offset) / u.factor, q.half * scale);
}

// --- equations and comparisons -----------------------------------------------
const MORE = String.raw`(?:greater|more|larger|bigger|higher)`;
const LESS = String.raw`(?:less|smaller|fewer|lower)`;
const IS = String.raw`(?:,?\s*(?:which|that)?\s*\b(?:is|are|was|were)\b|,)\s*(?:(?:still|also|actually|much|far|just|slightly|clearly)\s+)*`;
const THE = String.raw`(?:\s+(?:the|its|our|your|only|just))*`;
const PHRASES = [
  [new RegExp(String.raw`${IS}not\s+${MORE}\s+than\b${THE}`, 'gi'), ' ≤ '],
  [new RegExp(String.raw`${IS}not\s+${LESS}\s+than\b${THE}`, 'gi'), ' ≥ '],
  [new RegExp(String.raw`${IS}${MORE}\s+than\s+or\s+equal\s+to\b${THE}`, 'gi'), ' ≥ '],
  [new RegExp(String.raw`${IS}${LESS}\s+than\s+or\s+equal\s+to\b${THE}`, 'gi'), ' ≤ '],
  [new RegExp(String.raw`${IS}${MORE}\s+than\b${THE}`, 'gi'), ' > '],
  [new RegExp(String.raw`${IS}${LESS}\s+than\b${THE}`, 'gi'), ' < '],
  [/\bexceeds\b/gi, ' > '],
  [/\b(?:is|are)\s+at\s+least\b/gi, ' ≥ '],
  [/\b(?:is|are)\s+at\s+most\b/gi, ' ≤ '],
  [/\b(?:is\s+not\s+equal\s+to|isn['’]t\s+equal\s+to|does\s+not\s+equal|doesn['’]t\s+equal)\b/gi, ' ≠ '],
  [/\b(?:is|are)\s+(?:exactly\s+)?equal\s+to\b|\bequals\b|\b(?:is|are)\s+the\s+same\s+as\b/gi, ' = '],
  [/\b(?:times|multiplied\s+by)\b(?=\s*[\d(.])/gi, ' * '],
  [/\bdivided\s+by\b(?=\s*[\d(.])/gi, ' / '],
  [/\bplus\b(?=\s*[\d(.])/gi, ' + '],
  [/\bminus\b(?=\s*[\d(.])/gi, ' - '],
  [/(?<=\d\s?%)\s+of\s+(?=\$?\d)/gi, ' * '],
  [/\bhalf\s+of\s+(?=\$?\d)/gi, ' 0.5 * '], [/\btwice\s+(?=\$?\d)/gi, ' 2 * '],
  [/\b(?:falls|drops|is)\s+(?:below|under)\b(?=\s*[$\d])/gi, ' < '], [/\b(?:rises|is)\s+(?:above|over)\b(?=\s*[$\d])/gi, ' > '],
  // "2 mol is enough for the 2.5 mol needed", "2 covers 2.5", "2 mol is plenty: it needs 2.5 mol"
  [new RegExp(String.raw`\b(?:covers|(?:is|are)\s+(?:enough|plenty)\s+for)\b${THE}(?=\s+[\d.]+(?:\s+[\w%()]+){0,3}?\s+(?:needed|required)\b|\s+[\d.]+\s*(?:[.,;]|$))`, 'gi'), ' ≥ '],
  [/\b(?:is|are)\s+(?:enough|plenty)\s*(?:[:,;-]|because|since)\s*(?:it|you|we|they|the\s+\w+|[A-Z]\w*)\s+(?:only\s+)?(?:needs?|requires?)\s+(?=[\d.])/gi, ' ≥ '],
  // A verb after arithmetic: "12 / 4 is 8", "7 * 8 gives 54". Not "3 is 5 less than 8".
  [/(?<=[\d)%$\w]\s*[*/+]\s*\$?\d[\d.,]*(?:\s[a-zA-Z%]+)?|\d\s-\s\$?\d[\d.,]*(?:\s[a-zA-Z%]+)?)\s+(?:is|gives|makes|gives\s+you|comes\s+to)\s+(?=\$?-?[\d(])/gi, ' = '],
  // "2 x 3", "2x3", "4 mol x 3": a times sign.
  [/(?<=\d)x(?=\d)/gi, ' * '],
  [/(?<=[\d)a-z])\s+x\s+(?=[\d(.])/gi, ' * '],
];

// Plain arithmetic is the wrong test for these.
const OTHER_ARITHMETIC_RE = /\b(?:binary|hex(?:adecimal)?|octal|mod|modulo|modulus|modular|integer division|clock|base[- ]?\d+|vectors?|perpendicular|right angles?|resultant|matrix|matrices|overflow|floating[- ]point|string|concatenat\w*|logarithm\w*)\b/i;
// These change a value only a little, and only where they are said: a rounded
// quotient may look off, "2 × 3 = 7" may not.
const ROUNDING_RE = /\b(?:floor|ceiling|round(?:s|ed|ing)?|nearest|estimat\w*)\b/i;
/** √16 and "the square root of 16" as their value; other roots stay, and are skipped. */
const roots = (s) => s.replace(/(?:√\s*\(?|\b(?:the\s+)?square\s+root\s+of\s+)(\d+)(?!\d|\.\d)(\)?)/gi, (all, n, end) => {
  const r = Math.round(Math.sqrt(Number(n)));
  return r * r === Number(n) ? ` ${r} ${/\(/.test(all) ? '' : end}` : all;
});

const NOT_BEFORE = new Set(['of', 'or', 'to', 'from', 'by', 'per', 'between', 'sum', 'average', 'mean', 'log', 'ln', 'lg', 'sin', 'cos', 'tan', 'sec', 'csc', 'cot', 'arcsin', 'arccos', 'arctan', 'sqrt', 'root', 'abs', 'exp', 'max', 'min', 'squared', 'cubed', 'half', 'third', 'quarter', 'double', 'twice', ...LABEL_WORDS]);
const NOT_AFTER = new Set(['times', 'of', 'to', 'percent', 'hundred', 'thousand', 'million', 'billion', 'trillion', 'dozen', 'squared', 'cubed', 'factorial', 'more', 'less', 'fewer', 'per']);
// In front of a lone "3 = 7", any other word may be naming what 3 counts.
const CLAUSE_WORDS = new Set(['so', 'because', 'since', 'that', 'then', 'but', 'if', 'when', 'therefore', 'thus', 'means', 'gives', 'get', 'and']);

function addDim(a, b, sign) {
  const out = new Map(a);
  for (const [k, v] of b) {
    const n = (out.get(k) || 0) + sign * v;
    if (n) out.set(k, n); else out.delete(k);
  }
  return out;
}
const dimKey = (d) => [...d].map(([k, v]) => `${k}^${v}`).sort().join('·');

/** One side of a relation: { raw, base, dim, op, half, whole, units, vague } or null when it isn't plain arithmetic. */
function side(tokens) {
  let i = 0;
  const state = { op: false, whole: true, units: false, vague: false };
  const at = (t, v) => tokens[i] && tokens[i].t === t && (v === undefined || tokens[i].v === v);
  function sum() {
    let l = product();
    while (l && (at('op', '+') || at('op', '-'))) {
      const s = tokens[i].v === '+' ? 1 : -1;
      i += 1;
      const r = product();
      if (!r || dimKey(l.dim) !== dimKey(r.dim)) return null; // "2m + 3": m is a variable
      state.op = true;
      l = { raw: l.raw + s * r.raw, base: l.base + s * r.base, dim: l.dim };
    }
    return l;
  }
  function product() {
    let l = power();
    while (l) {
      const implicit = at('(') && i > 0 && (tokens[i - 1].t === 'num' || tokens[i - 1].t === ')');
      if (!implicit && !at('op', '*') && !at('op', '/')) return l;
      const divide = at('op', '/');
      if (!implicit) i += 1;
      const r = power();
      if (!r || (divide && r.raw === 0)) return null;
      state.op = true;
      if (divide) state.whole = false;
      l = divide
        ? { raw: l.raw / r.raw, base: l.base / r.base, dim: addDim(l.dim, r.dim, -1) }
        : { raw: l.raw * r.raw, base: l.base * r.base, dim: addDim(l.dim, r.dim, 1) };
    }
    return l;
  }
  function power() {
    const b = atom();
    if (!b || !at('op', '^')) return b;
    i += 1;
    let sign = 1;
    if (at('op', '-')) { sign = -1; i += 1; }
    if (!at('num') || tokens[i].unit || !Number.isInteger(tokens[i].value) || tokens[i].value > 40 || b.dim.size) return null;
    const p = sign * tokens[i].value;
    i += 1;
    state.op = true;
    if (p < 0) state.whole = false;
    return { raw: b.raw ** p, base: b.base ** p, dim: b.dim };
  }
  function atom() {
    if (at('op', '-') || at('op', '+')) {
      const s = tokens[i].v === '-' ? -1 : 1;
      i += 1;
      const v = power(); // -2^2 is -(2^2)
      return v && { raw: s * v.raw, base: s * v.base, dim: v.dim };
    }
    if (at('(')) {
      i += 1;
      const v = sum();
      if (!v || !at(')')) return null;
      i += 1;
      return v;
    }
    if (!at('num')) return null;
    const t = tokens[i];
    i += 1;
    if (t.places) state.whole = false;
    if (!t.unit) return { raw: t.value, base: t.value, dim: new Map() };
    if (t.info.dim === 'percent^1') { state.whole = false; return { raw: t.value, base: t.value / 100, dim: new Map() }; }
    state.units = true;
    if (t.unitGlued && t.unit.length === 1) state.vague = true; // "2m = 10"
    if (t.info.offset) return { raw: t.value, base: t.value, dim: new Map([[t.info.key, 1]]) };
    const dim = new Map(t.info.dim.split('·').map((p) => { const [k, v] = p.split('^'); return [k, Number(v)]; }));
    return { raw: t.value, base: t.value * t.info.factor, dim };
  }
  const v = sum();
  if (!v || i !== tokens.length || !Number.isFinite(v.raw)) return null;
  const lone = tokens.find((t) => t.t === 'num');
  return { ...v, ...state, dim: dimKey(v.dim), half: state.op ? 0 : lone.half, places: state.op ? 0 : lone.places, rest: state.op ? '' : lone.rest };
}

function equalEnough(a, b, l, r, loose) {
  if (close(a, b) || (a === 0 && b === 0)) return true;
  const diff = Math.abs(a - b);
  const size = Math.max(Math.abs(a), Math.abs(b));
  if (loose) return diff <= Math.max(0.05 * size, l.half, r.half);
  if (l.whole && r.whole) return false;
  if (diff <= 0.005 * size) return true;
  // Rounded to the decimals one side prints: "22/7 = 3.14", "2/3 = 0.7".
  return [l, r].some((x) => x.places > 0 && diff <= x.half * (1 + 1e-9) && diff <= 0.1 * size);
}

/** true | false | null (not something this code can judge) */
function holds(l, rel, r) {
  const sameDim = l.dim === r.dim;
  const oneBare = !sameDim && (l.dim === '' || r.dim === '');
  if (!sameDim && !oneBare) return null;
  if (oneBare && (l.vague || r.vague)) return null;
  if (rel === '=' || rel === '≈' || rel === '≠') {
    // "2 mol H2 = 1 mol O2" is a ratio from a reaction, not a claim of equality.
    if (l.rest && r.rest && l.rest !== r.rest) return null;
    if (oneBare && !l.op && !r.op) return null; // "1 mol = 6.02…": a definition
    const loose = rel === '≈';
    // Either reading may hold: "2 L × 1000 = 2000 mL" is how students write it.
    const eq = equalEnough(l.raw, r.raw, l, r, loose) || (sameDim && equalEnough(l.base, r.base, l, r, loose));
    return rel === '≠' ? !eq : eq;
  }
  const [a, b] = sameDim ? [l.base, r.base] : [l.raw, r.raw];
  const eq = close(a, b) || (a === 0 && b === 0);
  if (rel === '<') return !eq && a < b;
  if (rel === '>') return !eq && a > b;
  return eq || (rel === '≤' ? a < b : a > b);
}

/** Drops a bracket the run cut open: "(2.5 is less than 2)". */
function trimBrackets(run) {
  let out = run;
  const depth = () => out.reduce((n, t) => n + (t.t === '(' ? 1 : t.t === ')' ? -1 : 0), 0);
  while (out.length && out[0].t === '(' && depth() > 0) out = out.slice(1);
  while (out.length && out[out.length - 1].t === ')' && depth() < 0) out = out.slice(0, -1);
  return out;
}

const inRun = (t) => Boolean(t) && ['num', 'op', '(', ')'].includes(t.t);

function falseMathClaims(text, { context = '' } = {}) {
  if (OTHER_ARITHMETIC_RE.test(`${text} ${context}`)) return [];
  // One space at most (the phrases below allow gaps), and a new line ends a claim.
  let s = plainMath(text).replace(/[^\S\n]+/g, ' ').replace(/\n+/g, ' ; ');
  // "√16 is 8" reads as an equation; "4 is …" doesn't.
  s = roots(s.replace(/((?:√\s*\(?|square\s+root\s+of\s+)\d+\)?)\s+is\s+(?=-?\d)/gi, '$1 = '));
  const rounded = ROUNDING_RE.test(`${text} ${context}`);
  for (const [re, to] of PHRASES) s = s.replace(re, to);
  const tokens = tokenize(digitsForWords(s, { unitsOnly: true }));
  const out = [];
  tokens.forEach((rel, at) => {
    if (rel.t !== 'rel') return;
    let a = at;
    while (inRun(tokens[a - 1])) a -= 1;
    let b = at;
    while (inRun(tokens[b + 1])) b += 1;
    if (a === at || b === at) return;
    const before = tokens[a - 1];
    const after = tokens[b + 1];
    const first = tokens[a];
    if (first.t === 'op' && !(first.v === '-' && tokens[a + 1].glued)) return; // "2x + 3 = 7"
    const left = trimBrackets(tokens.slice(a, at));
    const right = trimBrackets(tokens.slice(at + 1, b + 1));
    if (before) {
      if (before.t === 'other' || (before.t === 'punct' && before.v === ':' && first.glued)) return;
      if (before.t === 'word') {
        if (first.glued || LONE_LETTER.test(before.v) || NOT_BEFORE.has(before.v)) return;
        const joined = before.v === 'and' && !(tokens[a - 2] && tokens[a - 2].t === 'punct'); // "3 and 5 = 4"
        const lone = left.filter((t) => t.t === 'num').length === 1;
        if (lone && (joined || (rel.v === '=' && !CLAUSE_WORDS.has(before.v)))) return;
      }
    }
    if (after) {
      if (after.t === 'other' || (after.t === 'punct' && after.v === ':')) return;
      if (after.t === 'word' && (after.glued || LONE_LETTER.test(after.v) || NOT_AFTER.has(after.v))) return;
    }
    const [l, r] = [side(left), side(right)];
    if (!l || !r) return;
    if (rounded && rel.v === '=' && !(l.whole && r.whole)) return;
    if (holds(l, rel.v, r) === false) out.push({ left: l.raw, relation: rel.v, right: r.raw });
  });
  // "3x = 15, so x = 3"
  for (const m of plainMath(text).matchAll(/(?<![\w.)^*/+-])(?<![)\w][ ]?[-+*/]\s*)(-?\d+(?:\.\d+)?)\s*\*?\s*([a-z])\s*=\s*(-?\d+(?:\.\d+)?)(?![\w.]*[\w/*^(]|\s*[-+*/(])[\s,;.]*(?:(?:so|and|then|therefore|thus|which means|meaning|means|or)\s+)*\2\s*=\s*(-?\d+(?:\.\d+)?)(?!\d|\.\d|\s*[-+*/(a-z])/g)) {
    const [k, c, x] = [m[1], m[3], m[4]].map(Number);
    if (!close(k * x, c) && Math.abs(k * x - c) > Math.abs(k) * 0.5 * 10 ** -((m[4].split('.')[1] || '').length || 9)) out.push({ left: k * x, relation: '=', right: c });
  }
  return out;
}

module.exports = Object.freeze({ evaluateExpression, toNumber, quantities, quantityEquals, falseMathClaims, plainMath, digitsForWords, MAX_EXPRESSION });
