'use strict';

/**
 * Spec R2 fixes, pass 2: reads prose for the numeric audit. Every number in a
 * text comes out as a number with its unit and substance; arithmetic written
 * in signs or words is worked out exactly and compared; what is left of each
 * sentence is a plain string with placeholders that chem.js / algebra.js
 * match their clause rules on:
 *
 *   "4 mol of nitrogen needs 4 × 3 = 12 mol H2." →  "Q0 needs Q1"
 *
 *   Q<n>  a quantity (one number, or a line of arithmetic and its result)
 *   E<n>  an equation in the variable (linear problems), already checked
 *   S<n>  a substance on its own        VAR  the variable on its own
 *   REACTION  the balanced equation, checked against the problem's
 *
 * Digits inside formulas (N2, H₂O), list numbers and "step 2" are not
 * quantities. Anything that can't be read (LaTeX, an unknown digit or symbol,
 * "half", "a dozen") fails the audit: a wrong reading must never pass.
 */

const R = require('./rational');
const chem = require('./chemistry');

const MAX_TEXT = 4000;

/** Thrown inside the auditor; auditExplanation turns it into { ok:false }. */
class Reject extends Error {
  constructor(rule, found) { super(rule); this.rule = rule; this.found = String(found ?? '').trim().slice(0, 120); }
}
const reject = (rule, found) => { throw new Reject(rule, found); };

// ── Characters ─────────────────────────────────────────────────────────────

const SUP = { '⁰': '0', '¹': '1', '²': '2', '³': '3', '⁴': '4', '⁵': '5', '⁶': '6', '⁷': '7', '⁸': '8', '⁹': '9', '⁻': '-', '⁺': '+' };
const FRACTIONS = { '½': '1/2', '⅓': '1/3', '⅔': '2/3', '¼': '1/4', '¾': '3/4', '⅕': '1/5', '⅖': '2/5', '⅗': '3/5', '⅘': '4/5', '⅙': '1/6', '⅚': '5/6', '⅛': '1/8', '⅜': '3/8', '⅝': '5/8', '⅞': '7/8' };
const CONTRACTIONS = [
  [/\bcan't\b/gi, 'can not'], [/\bcannot\b/gi, 'can not'], [/\bwon't\b/gi, 'will not'], [/n't\b/gi, ' not'],
  [/\b(it|that|there|what|here|who)'s\b/gi, '$1 is'], [/\blet's\b/gi, 'let us'], [/'re\b/gi, ' are'], [/'ve\b/gi, ' have'], [/'ll\b/gi, ' will'], [/'d\b/gi, ' would'], [/'m\b/gi, ' am'], [/'s\b/gi, ''],
];

function normalize(text) {
  let t = String(text ?? '');
  if (t.length > MAX_TEXT) reject('unreadable', 'too long');
  t = t.replace(/[⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺]+/g, (run) => `^${[...run].map((c) => SUP[c]).join('')}`)
    .replace(/(\d)\s?([½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞])/g, (_, d, f) => `${d} ${FRACTIONS[f]}`)
    .replace(/[½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]/g, (f) => FRACTIONS[f]);
  t = chem.plain(t).normalize('NFKC')
    .replace(/[\u200b-\u200d\u2060\ufeff\u00ad]/g, '')
    .replace(/[‘’ʼ]/g, "'").replace(/["“”„]/g, ' ')
    .replace(/\*\*|__/g, '')
    .replace(/\s*[—―]\s*|\s+--\s+/g, ', ')
    .replace(/[−–‐‑‒]/g, '-').replace(/[×⋅·∙✕✖]/g, '*').replace(/[÷∕⁄]/g, '/')
    .replace(/[→⟶➔➝⇒⇌]|<=>|=+>|-+>/g, ' -> ').replace(/≤/g, '<=').replace(/≥/g, '>=')
    .replace(/[≈≃≅≐]/g, '=').replace(/~\s*(?=[\d$.])/g, '').replace(/[✓✔✅]/g, '');
  if (/[\\`{}[\]_|<>](?<![<>])/.test(t) || /<\/?[a-z]/i.test(t)) reject('unreadable', /[\\`{}[\]_|]|<\/?[a-z]/i.exec(t)[0]);
  // What is still not plain ASCII could be a digit, a sign or a number word we
  // would miss ("neuf"), so it is not guessed at. Same for "IX".
  const odd = /[^\x20-\x7e\n\r\t]|\b[IVX]{2,}\b(?!\))/.exec(t);
  if (odd) reject('unreadable', odd[0]);
  for (const [re, to] of CONTRACTIONS) t = t.replace(re, to);
  // List numbers, only at a line's start and only counting up from 1.
  // One that starts with a number ("1. 4 mol N2") counts only when a 2. follows.
  let next = 1;
  const listed = /^\s*\(?1[.):]\s/m.test(t) && /^\s*\(?2[.):]\s/m.test(t);
  t = t.split(/\r?\n/).map((line) => {
    const m = (next === 1 && !listed ? /^\s*\(?(\d{1,2})[.):]\s+(?=[A-Za-z(])/ : /^\s*\(?(\d{1,2})[.):]\s+(?=[A-Za-z(\d$])/).exec(line);
    if (m && Number(m[1]) === next) { next++; return line.slice(m[0].length); }
    return line.replace(/^\s*[-*•]\s+/, '');
  }).map((line) => line.trim()).filter(Boolean).map((line) => (/[.!?:;,]$/.test(line) ? line : `${line}.`)).join(' ');
  return t.replace(/\bstep\s+(?:\d{1,2}|one|two|three|four|five|six)\b\s*[:.),-]?(?!\s*(?:mol|gram|g\b|[*/=+%-]))/gi, 'step, ')
    .replace(/\bapprox\./gi, 'about').replace(/\b(?:per|out of) (?:a |one |every )?hundred\b/gi, 'in percent form').replace(/\b(?:e\.g|i\.e)\./gi, ' ').replace(/\s+/g, ' ').trim();
}

// ── Tokens ─────────────────────────────────────────────────────────────────

const ONES = { zero: 0, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15, sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19 };
const TENS = { twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, seventy: 70, eighty: 80, ninety: 90 };
// Amounts written as words that we don't turn into numbers.
const VAGUE_RE = /^(?:half|halve[sd]?|halves|halving|quarters?|twice|thrice|doubl(?:e|es|ed|ing)|tripl(?:e|es|ed|ing)|quadruple[sd]?|dozens?|hundreds?|thousands?|millions?|billions?|thirds|fourths|fifths|sixths|eighths|tenths|hundredths|couple|pair)$/;
// "the two reactants", "two steps": a count of things, not a quantity.
const COUNT_NOUN = String.raw`(?:reactants?|sides?|amounts?|numbers?|steps?|parts?|products?|values?|substances?|chemicals?|elements?|ways?|terms?|ratios?|results?|answers?|equations?|operations?|prices?|quantities|totals?|things?|reagents?|gases|moves?)\b`;

const SCI = String.raw`(?:\s*(?:\*|x)\s*10\s*\^\s*\(?\s*([+-]?\d{1,2})\s*\)?|e([+-]?\d{1,2})(?!\d|\.\d))`;
const NUM_RE = new RegExp(String.raw`(\d{1,3}(?:,\d{3})+(?!\d|,\d)|\d+)?(\.\d+)?${SCI}?`, 'iy');
const MIXED_RE = /(\d+) (\d+)\/(\d+)(?!\d|\.\d|\/)/y;
const FRAC_RE = /(\d+)\/(\d+)(?!\d|\.\d|\/)/y;
const WORD_RE = /[a-z]+(?:'[a-z]+)?/iy;
const FORMULA_RE = /[A-Z][A-Za-z0-9()]*/y;
const FRACTION_WORDS = { half: '1/2', third: '1/3', quarter: '1/4', fourth: '1/4', fifth: '1/5', tenth: '1/10' };
// "half of the 4 mol", "one fourth of $120": exact, unlike "about half of that".
const WORD_FRACTION_RE = /(?:(?:one|a)[- ])?(half|third|quarter|fourth|fifth|tenth) of (?:the |all |your )*(?=\$?\d)/iy;

const UNIT_RULES = [
  ['g/mol', /(?:g|grams?)\s*(?:\/|per|for (?:each|every)|in (?:each|every|one|a))\s*(?:1\s*)?mol(?:e)?\b(?!\s*ratio)|g\s*\*?\s*mol\s*\^\s*\(?-1\)?/iy],
  ['particles/mol', /(?:particles|molecules|atoms|formula units|units)\s*(?:\/|per|for (?:each|every)|in (?:each|every|one|a))\s*mol(?:e)?\b|(?:\/\s*|per )mol(?:e)?\b|mol\s*\^\s*\(?-1\)?/iy],
  ['mol', /mol(?:e|es|s)?\b/iy],
  ['g', /g(?:rams?)?\b/iy],
  ['formula units', /formula units?\b/iy], ['particles', /particles?\b/iy], ['molecules', /molecules?\b/iy], ['atoms', /atoms?\b/iy],
];
// Symbols as they are written: "2 Mg", "2 K" and "3 C" are substances, "2 mg"
// is a mass. readUnit tries the problem's own formulas first.
const BAD_UNIT_RE = /(?:[kmµu]g|[km]mol|m?[lL]|k?J|k?Pa|atm|torr|K|C|k|c|m|cm|mm|nm|°\s?[cCfF])(?![A-Za-z0-9])/y;
const BAD_UNIT_WORD_RE = /(?:kilograms?|milligrams?|lit(?:er|re)s?|degrees?|ions?|electrons?|seconds?|minutes?|hours?)\b/iy;

const at = (re, s, i) => { re.lastIndex = i; return re.exec(s); };

/**
 * ctx: { chemistry, variable, formulas: [formula], alias: { word: formula } }.
 * Returns flat tokens: num | subst | var | op | cmp | arrow | word | punct.
 */
function tokenize(text, ctx) {
  const out = [];
  const names = ctx.chemistry ? nameTable(ctx.formulas) : [];
  let i = 0;
  let spaced = false;
  const push = (tok) => { out.push({ sp: spaced, ...tok }); spaced = false; };
  const last = () => out[out.length - 1];
  const readUnit = (tok) => {
    const gap = /\s*-?\s*/y; // "4-mol sample"
    const g = at(gap, text, i);
    const j = i + (g ? g[0].length : 0);
    if (text[j] === '%') { tok.unit = '%'; i = j + 1; return; }
    const pct = at(/percent\b/iy, text, j);
    if (pct) { tok.unit = '%'; i = j + pct[0].length; return; }
    const usd = !ctx.chemistry && at(/dollars?\b/iy, text, j);
    if (usd) { tok.unit = '$'; i = j + usd[0].length; return; }
    if (at(/cents?\b|percentage\b/iy, text, j)) reject('unreadable_number', `${tok.text} ${text.slice(j, j + 10)}`);
    if (!ctx.chemistry) return;
    for (const [unit, re] of UNIT_RULES) {
      const m = at(re, text, j);
      if (m && m[0]) { tok.unit = unit; i = j + m[0].length; return; }
    }
    if (readFormula(text, j, ctx.formulas)) return;
    const bad = at(BAD_UNIT_RE, text, j) || at(BAD_UNIT_WORD_RE, text, j);
    if (bad) reject('wrong_unit', `${tok.text} ${bad[0]}`);
  };
  const number = (tok) => { readUnit(tok); push({ t: 'num', ...tok }); };

  while (i < text.length) {
    const c = text[i];
    if (c === ' ') { spaced = true; i++; continue; }
    if (ctx.chemistry) {
      const hit = names.find(([re]) => at(re, text, i));
      if (hit && !/[A-Za-z0-9]/.test(text[i - 1] || ' ')) { push({ t: 'subst', f: hit[1] }); i += at(hit[0], text, i)[0].length; continue; }
      const f = readFormula(text, i, ctx.formulas);
      if (f && !/[A-Za-z]/.test(text[i - 1] || ' ')) { push({ t: 'subst', f }); i += f.length; continue; }
    }
    const money = c === '$' || c === '£' || c === '€';
    if (money || /[\d.]/.test(c)) {
      const j = money ? at(/.\s*/y, text, i)[0].length + i : i;
      const tok = readNumber(text, j);
      if (tok) {
        i = j + tok.text.length;
        if (money) { if (c !== '$') reject('wrong_unit', c); tok.unit = '$'; push({ t: 'num', ...tok }); } else number(tok);
        if (/[A-Za-z]/.test(text[i] || ' ') && !last().unit && !(ctx.variable && new RegExp(`^${ctx.variable}(?![a-z])`, 'i').test(text.slice(i))) && !(ctx.chemistry && readFormula(text, i, ctx.formulas)) && !/^x\s*[\d(]/.test(text.slice(i))) reject('unreadable_number', text.slice(i - tok.text.length, i + 6));
        continue;
      }
      if (money) reject('unreadable_number', c);
    }
    if (/[a-z]/i.test(c)) {
      if (ctx.variable && c.toLowerCase() === ctx.variable && !/[a-z]/i.test(text[i + 1] || ' ') && !(c.toLowerCase() === 'x' && isTimes(text, i))) { push({ t: 'var' }); i++; continue; }
      const m = at(WORD_RE, text, i);
      const w = m[0].toLowerCase();
      if (/\d/.test(text[i + m[0].length] || ' ') && w !== 'x') reject('unreadable_number', text.slice(i, i + m[0].length + 4));
      if (w === 'x') { push({ t: 'op', op: '*' }); i += 1; continue; }
      const part = at(WORD_FRACTION_RE, text, i);
      if (part) {
        push({ t: 'num', text: part[0].replace(/ of .*$/i, ''), value: R.parse(FRACTION_WORDS[part[1].toLowerCase()]), ulp: R.ZERO, sf: 0, unit: null, word: true });
        push({ t: 'op', op: '*' });
        i += part[0].length;
        continue;
      }
      if (VAGUE_RE.test(w) && !/^double[- ]check/i.test(text.slice(i))) {
        if (!(ctx.chemistry && /^(?:(?:twice|double|triple)\b|half as (?:many|much)\b)/i.test(text.slice(i)))) reject('unreadable_number', w);
      }
      if (/^(?:one|two|three|a)[- ](?:half|third|quarter|fourth|fifth|tenth)\b/i.test(text.slice(i))) reject('unreadable_number', text.slice(i, i + 12));
      const n = numberWord(text, i, w, last());
      if (n) { i += n.text.length; number(n); continue; }
      push({ t: 'word', w });
      i += m[0].length;
      continue;
    }
    if (text.startsWith('->', i)) { push({ t: 'arrow' }); i += 2; continue; }
    const cmp = at(/[<>]=?/y, text, i);
    if (cmp) { push({ t: 'cmp', op: cmp[0] }); i += cmp[0].length; continue; }
    if ('+-*/^()='.includes(c)) push({ t: 'op', op: c });
    else if ('.!?;:,'.includes(c)) push({ t: 'punct', p: c });
    else if (c === '%' || c === '#' || c === '&' || c === '@') reject('unreadable', text.slice(Math.max(0, i - 8), i + 2));
    i++;
  }
  return out;
}

/** "x" as a times sign: a number (with unit) before it and one after it. */
const isTimes = (text, i) => /[\d)%]\s+$|\d\s*(?:mol|g)\s+$/.test(text.slice(Math.max(0, i - 12), i)) && /^\s+[\d($.]/.test(text.slice(i + 1, i + 6));

function readFormula(text, i, known) {
  const m = at(FORMULA_RE, text, i);
  if (!m) return null;
  for (let len = m[0].length; len > 0; len--) {
    const f = m[0].slice(0, len);
    if (/[A-Za-z0-9]/.test(text[i + len] || ' ')) continue;
    if (known.includes(f)) return f;
    // A word ("In", "He", "As") is a formula only when nothing else fits.
    if ((/\d/.test(f) || /[A-Z].*[A-Z]/.test(f)) && chem.atomsOf(f)) return f;
  }
  return null;
}

/** [regex, formula] for every name we know, the problem's own first. */
function nameTable(formulas) {
  const rows = [];
  for (const f of new Set([...formulas, ...Object.keys(chem.NAMES)])) {
    for (const name of chem.NAMES[f] || []) rows.push({ f, name, own: formulas.includes(f) });
  }
  rows.sort((a, b) => b.name.length - a.name.length || b.own - a.own);
  return rows.map(({ f, name }) => [new RegExp(`${name.replace(/[()]/g, '\\$&')}\\b`, 'iy'), f]);
}

function readNumber(text, i) {
  const mixed = at(MIXED_RE, text, i);
  if (mixed && Number(mixed[2]) < Number(mixed[3])) {
    return { text: mixed[0], value: R.add(R.int(mixed[1]), R.parse(`${mixed[2]}/${mixed[3]}`)), ulp: R.ZERO, sf: 0 };
  }
  const frac = at(FRAC_RE, text, i);
  if (frac && Number(frac[2]) !== 0) {
    return { text: frac[0], value: R.parse(frac[0]), ulp: R.ZERO, sf: 0, parts: [frac[1], frac[2]].map((p) => ({ text: p, ...R.readDecimal(p) })) };
  }
  const m = at(NUM_RE, text, i);
  if (!m || (m[1] === undefined && m[2] === undefined)) return null;
  const exp = m[3] || m[4];
  const read = R.readDecimal(`${m[1] || ''}${m[2] || ''}${exp ? `e${exp}` : ''}`);
  return read ? { text: m[0], ...read } : reject('unreadable_number', m[0]);
}

/** "four", "twenty-five" as a number, or null when it isn't a quantity. */
function numberWord(text, i, w, prev) {
  let value = ONES[w];
  let len = w.length;
  if (TENS[w] !== undefined) {
    value = TENS[w];
    const m = /^[- ](one|two|three|four|five|six|seven|eight|nine)\b/i.exec(text.slice(i + len));
    if (m) { value += ONES[m[1].toLowerCase()]; len += m[0].length; }
  }
  if (value === undefined) return null;
  const rest = text.slice(i + len).replace(/^[- ]+/, '');
  const before = prev && prev.t === 'word' ? prev.w : '';
  if (value === 1) {
    // "the limiting one", "one side": a pronoun. A number only before a unit,
    // a substance or a sign, or at the end of "x equals one".
    const counted = /^(?:mol|moles?|grams?|g|particle|molecule|atom|formula unit)\b|^[*/=+]|^(?:times|plus|minus|divided)\b/i.test(rest) || /^[A-Z][a-z]?\d/.test(rest);
    const stated = /^(?:[.,;!?)]|$)/.test(rest) && (/^(?:is|equals|be|by|to|get|gives|becomes|times|of|than|plus|minus)$/.test(before) || (prev && prev.t === 'op'));
    if (!counted && !stated) return null;
  } else if (new RegExp(`^${COUNT_NOUN}`, 'i').test(rest)) return null;
  else if (/^(?:the|these|those|both)$/.test(before) && value === 2 && !/^(?:mol|g|gram|particle|molecule|atom|percent|dollar)/i.test(rest) && !/^[A-Z][a-z]?\d/.test(rest)) return null;
  return { text: text.slice(i, i + len), value: R.int(value), ulp: R.ONE, sf: 0 };
}

// ── Arithmetic ─────────────────────────────────────────────────────────────
// A value is k·x + c; `err` is how far c may be off because a number in it was
// written rounded. Only k = 0 values are ever multiplied together.

const OPERATOR_WORDS = [[['times'], '*'], [['multiplied', 'by'], '*'], [['divided', 'by'], '/'], [['plus'], '+'], [['minus'], '-'], [['over'], '/']];
const EQUAL_WORDS = [['which', 'is', 'equal', 'to'], ['is', 'equal', 'to'], ['equal', 'to'], ['which', 'equals'], ['equals'], ['equal']];
const IS_WORDS = [
  ['comes', 'out', 'to'], ['has', 'to', 'be'], ['turns', 'out', 'to', 'be'], ['comes', 'to'], ['which', 'is'], ['which', 'gives'], ['which', 'makes'], ['which', 'leaves'], ['that', 'is'], ['that', 'gives'],
  ['must', 'be'], ['should', 'be'], ['would', 'be'], ['will', 'be'], ['to', 'get'], ['you', 'get'], ['we', 'get'], ['and', 'get'], ['is'], ['are'], ['gives'], ['makes'], ['leaves'], ['giving'],
];
const SKIP = new Set(['only', 'just', 'exactly', 'about', 'approximately', 'roughly', 'still', 'then', 'now', 'also']);

const words = (toks, i, list) => list.every((w, k) => toks[i + k] && toks[i + k].t === 'word' && toks[i + k].w === w);

/**
 * The longest arithmetic expression at toks[i], or null. `value(num)` returns
 * { v, err } for a number token (and rejects one that is not in the trace).
 */
function readExpr(toks, start, ctx) {
  let i = start;
  const info = { nums: [], ops: 0, hasVar: false };
  let depth = 0;
  const peek = () => toks[i];
  const isOp = (op) => peek() && peek().t === 'op' && peek().op === op;

  function wordOp() {
    if (!peek() || peek().t !== 'word') return null;
    for (const [list, op] of OPERATOR_WORDS) if (words(toks, i, list)) return { op, len: list.length };
    if (peek().w === 'of' && info.nums.length && info.nums[info.nums.length - 1].unit === '%' && toks[i - 1] === info.nums[info.nums.length - 1]) {
      let j = i + 1;
      while (toks[j] && toks[j].t === 'word' && /^(?:the|a|all|total|of|those|these|that)$/.test(toks[j].w)) j++;
      if (toks[j] && toks[j].t === 'num' && toks[j].unit !== '%') return { op: '*', len: j - i };
    }
    if (ctx.percent && words(toks, i, ['out', 'of'])) {
      let j = i + 2;
      while (toks[j] && toks[j].t === 'word' && /^(?:the|a|every|each|original|whole|total)$/.test(toks[j].w)) j++;
      return { op: '/', len: j - i };
    }
    // "0.25 of 80"
    if (ctx.percent && peek().w === 'of' && toks[i - 1].t === 'num' && !toks[i - 1].unit && !toks[i - 1].parts && R.cmp(toks[i - 1].value, R.ONE) < 0 && toks[i + 1] && toks[i + 1].t === 'num') return { op: '*', len: 1 };
    return null;
  }
  const attempt = (fn) => { const save = [i, info.nums.length, info.ops, info.hasVar]; const r = fn(); if (!r) { [i, , info.ops, info.hasVar] = save; info.nums.length = save[1]; } return r; };

  function primary() {
    const t = peek();
    if (!t) return null;
    let v = null;
    if (t.t === 'num') {
      i++;
      info.nums.push(t);
      v = { k: R.ZERO, ...ctx.value(t) };
      if (ctx.variable && peek() && peek().t === 'var') { if (R.isZero(v.c)) reject('number_not_in_trace', t.text); i++; info.hasVar = true; v = { k: v.c, c: R.ZERO, err: R.ZERO }; info.scaled = true; }
    } else if (t.t === 'var') { i++; info.hasVar = true; v = { k: R.ONE, c: R.ZERO, err: R.ZERO }; } else if (isOp('(')) {
      v = attempt(() => { i++; const e = sum(); if (!e || !isOp(')')) return null; i++; return e; });
    }
    if (v && isOp('^')) return attempt(() => null) || reject('unreadable_number', 'power');
    return v;
  }
  function unary() {
    if (++depth > 200) reject('unreadable', 'too deep');
    if (isOp('-') || isOp('+')) {
      const minus = isOp('-');
      return attempt(() => { i++; const v = unary(); return v && (minus ? { k: R.neg(v.k), c: R.neg(v.c), err: v.err } : v); });
    }
    return primary();
  }
  function product() {
    let left = unary();
    while (left) {
      const next = peek();
      const w = wordOp();
      const op = isOp('*') || isOp('/') ? { op: next.op, len: 1 } : w && '*/'.includes(w.op) ? w : null;
      const touching = !op && isOp('(') && !next.sp && toks[i - 1] && (toks[i - 1].t === 'num' || (toks[i - 1].t === 'op' && toks[i - 1].op === ')'));
      const group = !op && next && next.t === 'var' && toks[i - 1] && toks[i - 1].t === 'op' && toks[i - 1].op === ')'; // "(1/3)x"
      if (!op && !touching && !group) break;
      const l = left;
      const r = attempt(() => { if (op) i += op.len; const v = unary(); return v && { v }; });
      if (!r) break;
      info.ops++;
      left = op && op.op === '/' ? quotient(l, r.v) : times(l, r.v);
    }
    return left;
  }
  function sum() {
    let left = product();
    while (left) {
      const w = wordOp();
      const op = isOp('+') || isOp('-') ? { op: peek().op, len: 1 } : w && '+-'.includes(w.op) ? w : null;
      if (!op) break;
      // "4 mol N2 + 9 mol H2" lists two amounts; it doesn't add them.
      const [a, b] = [toks[i - 1], toks[i + op.len]];
      if (a.t === 'num' && b && b.t === 'num' && a.subst && b.subst && a.subst !== b.subst) break;
      const l = left;
      const r = attempt(() => { i += op.len; const v = product(); return v && { v }; });
      if (!r) break;
      info.ops++;
      const v = op.op === '-' ? { k: R.neg(r.v.k), c: R.neg(r.v.c), err: r.v.err } : r.v;
      left = { k: R.add(l.k, v.k), c: R.add(l.c, v.c), err: R.add(l.err, v.err) };
    }
    return left;
  }
  const v = sum();
  if (!v) return null;
  const simple = info.nums.length === 1 && info.ops === 0 && !info.hasVar ? info.nums[0] : null;
  return { v, next: i, start, simple, ...info };
}

function times(a, b) {
  if (!R.isZero(a.k) && !R.isZero(b.k)) reject('unreadable', 'a power of the variable');
  const err = R.add(R.add(R.mul(R.abs(a.c), b.err), R.mul(R.abs(b.c), a.err)), R.mul(a.err, b.err));
  return { k: R.add(R.mul(a.k, b.c), R.mul(b.k, a.c)), c: R.mul(a.c, b.c), err };
}
function quotient(a, b) {
  if (!R.isZero(b.k)) reject('unreadable', 'divided by the variable');
  const low = R.sub(R.abs(b.c), b.err);
  if (R.isZero(b.c) || R.cmp(low, R.ZERO) <= 0) reject('false_arithmetic', 'division by zero');
  const err = R.div(R.add(R.mul(R.abs(a.c), b.err), R.mul(R.abs(b.c), a.err)), R.mul(R.abs(b.c), low));
  return { k: R.div(a.k, b.c), c: R.div(a.c, b.c), err };
}

const near = (a, b, err) => R.cmp(R.abs(R.sub(a, b)), err) <= 0;

/** Are two sides of "=" equal? In a linear problem, equal at the solution. */
function sidesEqual(a, b, ctx) {
  const worth = (e) => (e.hasVar ? { c: R.add(R.mul(e.v.k, ctx.solution), e.v.c), err: e.v.err } : e.v);
  const [x, y] = [worth(a), worth(b)];
  if (near(x.c, y.c, R.add(x.err, y.err))) return true;
  // "0.25 × 100 = 25%": the 100 already turned it into a percent.
  const has100 = (e) => e.nums.some((n) => !n.unit && R.eq(n.value, R.int(100)));
  const raw = (e, f) => e.simple && e.simple.unit === '%' && has100(f) && near(e.simple.value, worth(f).c, R.add(worth(f).err, e.v.err));
  return Boolean(raw(b, a) || raw(a, b));
}

/** The words or sign for "=" at toks[i] → how many tokens, or 0. */
function equalsAt(toks, i, cur, ctx, inEquation) {
  const t = toks[i];
  if (!t) return 0;
  if (t.t === 'op' && t.op === '=') return 1;
  const comma = t.t === 'punct' && t.p === ',' && toks[i + 1] && toks[i + 1].t === 'word' && toks[i + 1].w === 'which' ? 1 : 0;
  const j = i + comma;
  const hit = EQUAL_WORDS.find((list) => words(toks, j, list));
  if (hit) return comma + hit.length;
  const is = IS_WORDS.find((list) => words(toks, j, list));
  if (!is) return 0;
  const len = comma + is.length;
  if (cur.ops || cur.hasVar) return inEquation && ctx.variable ? 0 : len;
  const after = toks[i + len];
  // "$30 is one fourth of $120"
  if (after && after.t === 'num' && after.word) return len;
  // "20 is 25% of 80"
  if (/^(?:is|are)$/.test(is[0]) && after && after.t === 'num' && after.unit === '%') {
    const e = readExpr(toks, i + len, ctx);
    if (e && e.ops) return len;
  }
  return 0;
}

/**
 * One sentence → { s: placeholder string, items }. Rejects false arithmetic,
 * numbers outside the trace (through ctx.value) and a wrong reaction.
 */
function reduceSentence(toks, ctx, items) {
  const out = [];
  let i = 0;
  const add = (item, letter) => { out.push(`${letter}${items.length}`); items.push(item); };
  while (i < toks.length) {
    const rx = ctx.chemistry && reactionAt(toks, i);
    if (rx) {
      if (!ctx.reaction || !chem.sameEquation(rx.eq, ctx.reaction)) reject('wrong_equation', chem.equationText(rx.eq));
      out.push('REACTION'); i = rx.next; continue;
    }
    const e = startsExpr(toks, i) ? readExpr(toks, i, ctx) : null;
    if (!e) {
      const t = toks[i];
      if (t.t === 'subst') add({ subst: t.f }, 'S');
      else if (t.t === 'var') out.push('VAR');
      else out.push(t.t === 'word' ? t.w : t.t === 'arrow' ? (ctx.chemistry ? 'gives' : ', so') : t.op === '(' || t.op === ')' ? ',' : t.op === '+' ? 'and' : t.op || t.p);
      i++;
      continue;
    }
    const sides = [e];
    let { next } = e;
    for (;;) {
      const cur = sides[sides.length - 1];
      const len = equalsAt(toks, next, cur, ctx, sides.some((x) => x.hasVar) && sides.length > 1);
      if (!len) break;
      let j = next + len;
      while (toks[j] && toks[j].t === 'word' && SKIP.has(toks[j].w)) j++;
      const r = startsExpr(toks, j) && readExpr(toks, j, ctx);
      if (!r) break;
      const [a, b] = [cur.simple, r.simple];
      // "36 g H2O = 2 mol H2O" is a conversion, judged by its parts.
      if (ctx.chemistry && a && b && (a.unit !== b.unit || a.subst !== b.subst) && a.unit && b.unit) break;
      if (!sidesEqual(cur, r, ctx)) reject('false_arithmetic', show(toks, cur.start, r.next));
      sides.push(r);
      ({ next } = r);
    }
    const simple = [...sides].reverse().find((x) => x.simple);
    const main = simple || sides[sides.length - 1];
    const nums = sides.flatMap((x) => x.nums);
    const pctOnly = main.nums.every((n) => n.unit === '%'); // 25% of 80 is not a percent
    const tail = main.simple || [...main.nums].reverse().find((n) => (n.unit && (pctOnly || n.unit !== '%')) || n.subst) || {};
    const ops = sides.reduce((n, x) => n + x.ops, 0) + nums.filter((n) => n.parts).length;
    const hasVar = sides.some((x) => x.hasVar);
    if (hasVar && !nums.length) out.push('VAR');
    else {
      add({
        v: main.v.c, k: main.v.k, err: main.v.err, unit: tail.unit || null, subst: tail.subst || null, ops, equal: sides.length > 1, sides, hasVar, nums,
        text: show(toks, i, next), one: Boolean(main.simple && main.simple.one),
      }, hasVar ? 'E' : 'Q');
      if (main.simple && main.simple.adj) out.push(main.simple.adj);
    }
    i = next;
  }
  return out.join(' ').replace(/\s+/g, ' ').trim();
}

const startsExpr = (toks, i) => {
  const t = toks[i];
  if (!t) return false;
  return t.t === 'num' || t.t === 'var' || (t.t === 'op' && '(-+'.includes(t.op));
};
const show = (toks, a, b) => toks.slice(a, b).map((t) => (t.t === 'num' ? `${t.unit === '$' ? '$' : ''}${t.text.trim()}${t.unit && t.unit !== '$' ? (t.unit === '%' ? '%' : ` ${t.unit}`) : ''}${t.subst ? ` ${t.subst}` : ''}` : t.t === 'subst' ? t.f : t.t === 'var' ? 'x' : t.w || t.op || t.p || '->')).join(' ');

/** "N2 + 3 H2 -> 2 NH3" starting at toks[i]. */
function reactionAt(toks, i) {
  const side = (from) => {
    const terms = [];
    let j = from;
    for (;;) {
      const t = toks[j];
      if (!t) return null;
      if (t.t === 'num' && t.subst && !t.unit) terms.push({ formula: t.subst, coef: Number(t.text) });
      else if (t.t === 'subst') terms.push({ formula: t.f, coef: 1 });
      else return null;
      j++;
      if (toks[j] && toks[j].t === 'op' && toks[j].op === '+') j++;
      else return { terms, next: j };
    }
  };
  const left = side(i);
  if (!left || !toks[left.next] || toks[left.next].t !== 'arrow') return null;
  const right = side(left.next + 1);
  if (!right || [...left.terms, ...right.terms].some((x) => !Number.isInteger(x.coef) || x.coef < 1)) return null;
  return { eq: { left: left.terms, right: right.terms }, next: right.next };
}

// ── Sentences ──────────────────────────────────────────────────────────────

// Words between "mol of" and the substance; the second group says something
// about the amount, so it stays in the sentence.
const PLAIN_ADJ = new Set(['of', 'sample', 'the', 'your', 'that', 'this', 'our', 'pure', 'solid', 'liquid', 'gaseous', 'all', 'its']);
const ROLE_ADJ = new Set(['excess', 'leftover', 'remaining', 'unreacted', 'unused', 'extra', 'available', 'needed', 'required', 'given']);

/** Joins "4 mol of the leftover N2" and "a mole of N2" into one number token. */
function attach(toks, ctx) {
  const out = [];
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i];
    const prev = out[out.length - 1];
    if (t.t === 'word' && /^(?:gas|metal)$/.test(t.w) && prev && (prev.t === 'subst' || prev.subst)) continue;
    // "hydrogen (H2)" names it twice.
    const f = t.t === 'subst' ? t.f : t.t === 'num' ? null : undefined;
    if (f && toks[i + 1] && toks[i + 1].op === '(' && toks[i + 2] && toks[i + 2].t === 'subst' && toks[i + 2].f === f && toks[i + 3] && toks[i + 3].op === ')') { toks.splice(i + 1, 3); }
    const one = (len, unit, formula) => { out.push({ t: 'num', sp: true, value: R.ONE, ulp: R.ZERO, sf: 0, text: '1', unit, subst: formula, one: true }); i += len; };
    // "grams per mole" with no number is a unit, not an amount.
    if (t.t === 'word' && ctx.chemistry && /^(?:a|each|every|per)$/.test(t.w) && !(t.w === 'per' && prev && prev.t === 'word' && /^(?:grams?|particles|molecules|atoms)$/.test(prev.w))) {
      const [n1, n2, n3] = [toks[i + 1], toks[i + 2], toks[i + 3]];
      const mole = n1 && n1.t === 'word' && /^mol(?:e)?$/.test(n1.w) && !(n2 && n2.t === 'word' && /^(?:ratio|to|bridge)$/.test(n2.w));
      if (mole && n2 && n2.t === 'word' && n2.w === 'of' && n3 && n3.t === 'subst') { if (t.w !== 'a') out.push(t); one(3, 'mol', n3.f); continue; }
      if (mole && n2 && n2.t === 'subst') { if (t.w !== 'a') out.push(t); one(2, 'mol', n2.f); continue; }
      if (mole) { if (t.w !== 'a') out.push(t); one(1, 'mol', null); continue; }
      if (t.w !== 'a' && n1 && n1.t === 'subst') { out.push(t); one(1, null, n1.f); if (toks[i + 1] && toks[i + 1].t === 'word' && /^molecules?$/.test(toks[i + 1].w)) i++; continue; }
    }
    if (t.t !== 'num' || !ctx.chemistry || t.unit === '%' ) { out.push(t); continue; }
    const tok = { ...t };
    let j = i + 1;
    while (toks[j] && toks[j].t === 'word' && (PLAIN_ADJ.has(toks[j].w) || ROLE_ADJ.has(toks[j].w))) { if (ROLE_ADJ.has(toks[j].w)) tok.adj = toks[j].w; j++; }
    const target = toks[j];
    if (target && target.t === 'subst' && (t.unit || j === i + 1)) {
      tok.subst = target.f;
      i = j;
      const u = toks[i + 1];
      if (u && u.t === 'word' && /^(?:molecules?|atoms?|particles)$/.test(u.w) && !t.unit) { tok.unit = u.w.replace(/s?$/, 's'); i++; }
      if (toks[i + 1] && toks[i + 1].op === '(' && toks[i + 2] && toks[i + 2].t === 'subst' && toks[i + 2].f === tok.subst && toks[i + 3] && toks[i + 3].op === ')') i += 3;
    } else if (toks[i + 1] && toks[i + 1].w === 'of' && t.unit) {
      // "6 mol of product", "9 mol of the limiting reactant".
      const said = toks.slice(i + 2, i + 5).filter((x) => x.t === 'word').map((x) => x.w).join(' ');
      const alias = Object.entries(ctx.alias || {}).find(([name]) => new RegExp(`^(?:the |our |this |your )*${name}\\b`).test(said));
      if (alias && alias[1]) { tok.subst = alias[1]; const last = alias[0].split(' ').pop(); i = toks.findIndex((x, n) => n > i && x.t === 'word' && x.w === last); } else if (!/^(?:(?:it|them|this|that|anything|something|any substance)\b.*|each|the reaction|the)?$/.test(said)) reject('wrong_substance', `${t.text} ${t.unit} of ${said}`);
      // "all 8 mol of it reacts"
      else if (/^(?:it|them)\b/.test(said)) i += 2;
      delete tok.adj;
    } else delete tok.adj;
    out.push(tok);
  }
  return out;
}

/** "12.01 + 2(16.00) = 44.01 g/mol" → "44.01 g/mol" when the parts are the
 *  atoms of one of the problem's formulas and add up. Anything else stays, and
 *  then fails: atomic masses are not in the trace. */
const ATOM_TERM = String.raw`(?:\d{1,2} ?(?:\*|x) ?|\d{1,2} ?\( ?)?\d{1,3}\.\d{1,3}\)?(?: ?(?:\*|x) ?\d{1,2}(?![\d.]))?`;
const ATOM_SUM_RE = new RegExp(String.raw`(?<![\d.])${ATOM_TERM}(?: ?\+ ?${ATOM_TERM}){1,6} ?= ?(?=(\d{1,3}\.\d{1,2}) ?(?:g/mol|grams? per mole))`, 'g');
function molarSums(text, ctx) {
  return text.replace(ATOM_SUM_RE, (all, total) => {
    const terms = all.replace(/=\s*$/, '').split('+').map((term) => {
      const nums = term.match(/\d+(?:\.\d+)?/g);
      const mass = nums.find((n) => n.includes('.'));
      return { mass: R.parse(mass), places: mass.split('.')[1].length, count: Number(nums.find((n) => n !== mass) || 1) };
    });
    const fits = ctx.formulas.some((f) => {
      const atoms = Object.entries(chem.atomsOf(f) || {});
      const left = [...terms];
      for (const [el, count] of atoms) {
        const k = left.findIndex((x) => x.count === count && near(x.mass, R.parse(chem.ATOMIC_MASS[el]), R.div(R.pow10(-Math.min(x.places, 2)), R.int(2))));
        if (k < 0) return false;
        left.splice(k, 1);
      }
      return atoms.length > 0 && !left.length;
    });
    const sum = terms.reduce((acc, x) => R.add(acc, R.mul(x.mass, R.int(x.count))), R.ZERO);
    return fits && near(sum, R.parse(total), R.parse('0.02')) ? '' : all;
  });
}

/** Token lists, one per sentence. */
function sentences(text, ctx) {
  const plain = normalize(text);
  const all = attach(tokenize(ctx.chemistry ? molarSums(plain, ctx) : plain, ctx), ctx);
  const out = [[]];
  for (const t of all) {
    if (t.t === 'punct' && '.!?'.includes(t.p)) { if (out[out.length - 1].length) { out[out.length - 1].question = t.p === '?'; out.push([]); } } else out[out.length - 1].push(t);
  }
  return out.filter((s) => s.length);
}

module.exports = { Reject, reject, normalize, sentences, reduceSentence, reactionAt, near };
