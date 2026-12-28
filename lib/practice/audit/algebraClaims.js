'use strict';

/**
 * Spec R2 fixes, pass 2: clause rules for linear equations and percent
 * problems. Equations and arithmetic are already checked (text.js: an equation
 * must hold at the solution); what is left is what the bare numbers are said
 * to BE: the answer, the number to take from both sides, the discount, the new
 * price. Same rule as chemistry: a number that fits no role is rejected.
 */

const R = require('./rational');
const { reject, near } = require('./text');
const { FILL, RESULT, BY, lineUses, wordArithmetic, comparisons } = require('./arith');
const { pieces, free, opposites, linearProse, looseOperation, percentProse } = require('./prose');

const NEGATION_RE = /\b(?:not|never|no|none|without|neither|nor|rather than|instead|unless|except|false|wrong|incorrect|mistake)\b/;
const CONCLUSION_RE = /\b(?:so|therefore|thus|hence|final|finally|answer|overall|altogether)\b/;
const COPULA_RE = new RegExp(String.raw`(?:^|\s)(?:is|are|was|be|=|:|equals?|equal to|becomes|comes to|comes out to)\s+${FILL}$`);
const GET_RE = new RegExp(String.raw`(?:^|\s)(?:gets?|gives?|giving|got|leaves?|leaving|find|makes?)\s+${FILL}$`);
const clauses = (s) => s.split(/\s*[,;]\s*|\s+(?=(?:so|but|while|because|since|therefore|thus|although|which)\b)|\s+(?:and|then)\s+(?=(?:then |the |your |you |it |that )*(?:subtract|add|divide|multiply|the|you|it|that|VAR|[QE]\d))/).filter(Boolean);
const say = (p, items) => p.replace(/[QE](\d+)/g, (_, n) => items[n].text).replace(/VAR/g, 'x');

class Claims {
  constructor(trace) { this.trace = trace; this.lastValue = null; }

  sentence(s, items) {
    this.items = items;
    this.said = s; // before the operations in it were worked out
    const t = this.operations(wordArithmetic(s, items, this.trace));
    comparisons(t, items, () => null, this.lastValue);
    const marked = this.marked || t; // linear steps still marked T<n>
    for (const p of pieces(marked)) if (!this.prose(p, marked)) reject('unclear_clause', say(p.replace(/T(\d)/g, 'Q$1'), items));
    let done = '';
    for (const p of clauses(t)) {
      if (NEGATION_RE.test(p) && /[QE]\d/.test(p) && !/\bis not (?:less|more|fewer|greater|smaller|larger)\b/.test(p)) reject('negated_claim', say(p, items));
      this.clause(p, done);
      for (const m of p.matchAll(/([QE])(\d+)/g)) {
        const [x, before, after] = [items[m[2]], p.slice(0, m.index), p.slice(m.index + m[0].length)];
        if (!x.done && !(m[1] === 'E' ? this.expression(x, before, after, p) : this.number(x, before, after, p, t, done))) reject(x.role ? 'wrong_role' : 'unclear_clause', `${x.text} (${say(p, items)})`);
        this.lastValue = x;
        if (x.unit !== '%') this.lastAmount = x;
      }
      done += `${p} , `;
    }
  }
  operations(s) { return s; }
  /** May a clause without a number be shown? */
  prose() { return true; }
  /** An equation in x that holds and is built from the trace's numbers. */
  expression(x) { return Boolean(x.equal); }
  clause() {}
  finish() {}
}

// ── a x + b = c x + d ──────────────────────────────────────────────────────

class LinearAudit extends Claims {
  constructor(spec, model, trace) {
    super(trace);
    this.m = model;
    const { a, b, c, d, k, rhs } = model;
    const Z = R.ZERO;
    // Where a step may start when the text skipped a line: the problem and its
    // usual lines, with their own signs. A flipped sign (2x = -6 for -2x = 6)
    // counts only once the text has stated it (`state`).
    this.known = [[[a, b], [c, d]], [[k, b], [Z, d]], [[a, Z], [c, rhs]], [[k, Z], [Z, rhs]]].map((e) => e.map(([x, y]) => ({ k: x, c: y })));
    this.state = this.known[0]; // the equation as the reader has it now
  }
  prose(p, s) {
    // "Bring the 5 over" hides the step, and the sign, that the reader needs.
    if (/\b(?:mov|bring|carr|shift|slid|send)\w* (?:the |a |minus |plus |\+ |- )*(?:Q\d|number|constant)/.test(p) && !/\bstep\b|T\d/.test(p)) return false;
    if (!opposites(s)) return false;
    return free(p) ? linearProse(p, this.m) : !looseOperation(p);
  }
  same(v, ...list) { return list.some((w) => R.eq(v, w) || R.eq(v, R.neg(w))); }
  isX(q) { return near(q.v, this.m.x, q.err); }

  /** The plain numbers it helps to take from both sides. */
  get plains() { const { b, c, d } = this.m; return (R.isZero(c) ? [b] : [b, d]).filter((v) => !R.isZero(v)); }

  operations(raw) {
    // "take 8 away from both sides" is "subtract 8 from both sides"
    const s = raw.replace(/\btak(e|ing) (?:away )?([QE]\d+) (?:away |off )?(?=(?:from|on|of) (?:both|each|the two) sides?\b)/g, (_, end, q) => `subtract${end === 'ing' ? 'ing' : ''} ${q} `)
      // "add x to both sides": one x
      .replace(/\b((?:add|subtract)(?:ing)?) (?:the )?VAR (?=(?:from|to) (?:both|each|the two) sides?\b)/g, (_, verb) => {
        this.items.push({ text: 'x', hasVar: true, equal: false, k: R.ONE, v: R.ZERO, err: R.ZERO, unit: null });
        return `${verb} Q${this.items.length - 1} `;
      });
    const { a, c, k } = this.m;
    const poly = (x) => ({ k: x.k, c: x.v });
    // Taking r from both sides helps when r is a term that is there.
    const takes = (sign) => (x) => {
      const r = sign < 0 ? { k: R.neg(x.k), c: R.neg(x.v) } : poly(x);
      const ok = x.hasVar
        ? !x.equal && R.isZero(x.v) && [a, c].some((w) => !R.isZero(w) && R.eq(r.k, w))
        : this.plains.some((w) => R.eq(r.c, w));
      return ok && Object.assign((e) => e.map((p) => ({ k: R.sub(p.k, r.k), c: R.sub(p.c, r.c) })), { takes: r });
    };
    // The size is checked here, the sign in follow(): it depends on the
    // equation the step starts from.
    const scales = (divide) => (x) => {
      const by = divide ? k : R.div(R.ONE, k);
      if (x.hasVar || !this.same(x.v, by, R.ONE)) return null;
      const one = (v) => (divide ? R.div(v, x.v) : R.mul(v, x.v));
      return Object.assign((e) => e.map((p) => ({ k: one(p.k), c: one(p.c) })), { scale: x.v, divide });
    };
    const steps = [
      [String.raw`(?:subtract(?:ing|ed)?|take away|taking away|remov(?:e|ing))\s+(?:(?:the|a|by|\+|-)\s+)*`, takes(1)],
      [String.raw`add(?:ing)?\s+(?:(?:the|a|by|\+|-)\s+)*`, takes(-1)],
      [String.raw`(?:divid(?:e|ing)|undo(?:ing)? (?:the )?multipl[a-z]+)\s+(?:(?!by\b)[a-z]+\s+|[QE]\d+\s+){0,6}${BY}`, scales(true)],
      [String.raw`(?:multiply(?:ing)?|undo(?:ing)? (?:the )?divi[a-z]+)\s+(?:(?!by\b)[a-z]+\s+|[QE]\d+\s+){0,6}${BY}`, scales(false)],
    ];
    let t = s;
    for (const [cue, how] of steps) {
      t = t.replace(new RegExp(String.raw`\b${cue}[QE](\d+)`, 'g'), (all, n, offset) => {
        const x = this.items[n];
        if (x.equal) return all;
        x.step = how(x);
        if (!x.step) reject('wrong_operation', say(all, this.items));
        if (/^\s*(?:from|on|to)\s+(?:only )?(?:the |one )(?:left |right )?side\b/.test(t.slice(offset + all.length))) reject('wrong_operation', say(all, this.items));
        x.done = true;
        return all.replace(/[QE](\d+)$/, 'T$1');
      });
    }
    t = t.replace(/\bundo(?:ing)?\s+(?:(?:the|adding|addition|of|subtracting)\s+)*Q(\d+)/g, (all, n) => {
      const x = this.items[n];
      if (!this.plains.some((w) => R.eq(x.v, w)) && !(/^\d/.test(x.text) && this.same(x.v, k))) reject('wrong_operation', say(all, this.items));
      x.done = true;
      return 'undo step';
    });
    this.follow(t);
    this.marked = t;
    return t.replace(/T\d+/g, 'step');
  }

  /** "Subtract 7 from both sides: 3x = 15": the equation must be what the
   *  steps in this sentence turn a stated equation into. */
  follow(t) {
    let steps = [];
    let now = this.state;
    let seen = 0;
    const wrong = (rule) => reject(rule, say(t.replace(/T(\d+)/g, 'Q$1'), this.items));
    const same = (e, f) => e.every((p, i) => R.eq(p.k, f[i].k) && near(p.c, f[i].c, f[i].err));
    for (const m of t.matchAll(/([TE])(\d+)/g)) {
      const x = this.items[m[2]];
      const between = t.slice(seen, m.index);
      seen = m.index + m[0].length;
      if (m[1] === 'T') {
        if (!this.rightSign(x.step, now)) wrong('wrong_operation');
        // "x/4 = 8 when you add 3 to both sides": the step behind the line above.
        if (/\b(?:when|by|after|because|since|if)\b/.test(between) && /E\d+\s*$/.test(t.slice(0, seen - m[0].length - between.length))) continue;
        steps.push(x.step);
        now = x.step(now);
        continue;
      }
      if (!x.equal) continue;
      if (/\b(?:of|in|from)\s+$/.test(t.slice(0, m.index))) { now = this.state = [x.sides[0].v, x.sides[x.sides.length - 1].v]; continue; }
      const eq = [x.sides[0], x.sides[x.sides.length - 1]].map((e) => e.v);
      if (steps.length && ![this.state, ...this.known].some((e) => { const out = steps.reduce((v, f) => f(v), e); return same(out, eq) || same([out[1], out[0]], eq); })) wrong('wrong_step');
      steps = [];
      now = this.state = eq;
    }
    this.state = now;
  }

  /** "Divide by 2" for -2x = 6 is the classic slip: the number must be the one
   *  in front of x in the equation the reader has, sign included. */
  rightSign(step, eq) {
    if (step.scale === undefined) return true;
    const terms = eq.map((e) => e.k).filter((v) => !R.isZero(v));
    const [only] = terms.length === 1 ? terms : [this.m.k];
    if (R.eq(step.scale, step.divide ? only : R.div(R.ONE, only))) return true;
    return R.eq(step.scale, R.int(-1)) && only.n < 0n;
  }

  clause(p) {
    if (/\b(?:that|this|which|it) is (?:the |our |your |final )*(?:answer|solution)\b/.test(p)) {
      const x = this.lastValue;
      if (!x || (x.hasVar ? !(x.equal && x.sides.some((e) => e.hasVar && R.eq(e.v.k, R.ONE) && R.isZero(e.v.c))) : !this.isX(x))) reject('wrong_answer', x ? x.text : p);
    }
  }

  /** "3x", "3x + 7" on its own: the terms must be the equation's. */
  expression(x) {
    if (x.equal) return true;
    const { a, b, c, d, k } = this.m;
    return this.same(x.k, a, c, k) && (R.isZero(x.v) || this.same(x.v, b, d));
  }

  number(q, before, after, p, s, done) {
    const { a, b, c, d, k, rhs, x } = this.m;
    const real = (...list) => this.same(q.v, ...list.filter((w) => !R.isZero(w)));
    const role = (ok) => { q.role = true; return ok; };
    // "6 ÷ 2 = 3" on the way to x = -3
    if (!R.isZero(x) && near(q.v, R.neg(x), q.err) && !this.trace.some((e) => near(e.v, q.v, q.err)) && q.ops) return role(false);
    // "adding 5 cancels the -5"
    if (/\b(?:cancels?|cancell?ing|undoes|removes?|gets? rid of)(?: out)? the\s+$/.test(before)) {
      const taken = Object.values(this.items).map((y) => y.step).filter(Boolean);
      return role(taken.length > 0 && taken.every((f) => (f.takes ? R.eq(f.takes.c, q.v) : R.eq(q.v, f.divide ? f.scale : R.div(R.ONE, f.scale)))));
    }
    if (new RegExp(String.raw`\bcoefficients?\b.*(?:is|are|of|=|:)\s+${FILL}$|VAR (?:is|gets) multiplied by\s+${FILL}$|multipl(?:ies|ied|ying) VAR by\s+${FILL}$`).test(before) || /^\s*(?:(?:is|as) (?:the )?coefficient|(?:in front of|next to|times) VAR|(?:is )?multiply(?:ing)? VAR)/.test(after)) return role(real(a, c, k));
    if (new RegExp(String.raw`VAR (?:is|gets) divided by\s+${FILL}$`).test(before)) return role(real(R.div(R.ONE, k)));
    if (/\bconstants?\b/.test(before)) return role(real(b, d));
    if (/^\s*(?:is|was|being|gets) (?:then )?added\b/.test(after)) return role(this.plains.some((w) => R.eq(w, q.v)));
    if (/^\s*(?:is|was|being|gets) (?:then )?subtracted\b/.test(after)) return role(this.plains.some((w) => R.eq(R.neg(w), q.v)));
    if (new RegExp(String.raw`\b(?:plug(?:ging)?|substitut(?:e|ing)|put(?:ting)?|try|check|test)(?: in| back in)?\s+${FILL}$`).test(before) || /^\s*(?:back in|in |into|for VAR|works|checks|is (?:the |our )?(?:answer|solution|value))/.test(after)) return role(this.isX(q));
    if (/\b(?:each|both) sides?\b/.test(before) && COPULA_RE.test(before)) return role(R.eq(q.v, R.add(R.mul(a, x), b)));
    if (/\bsides?\b/.test(p)) return role(!(/\bstep\b/.test(done + before) && R.eq(q.v, d) && !R.isZero(b)) && real(d, rhs, R.add(R.mul(a, x), b), R.mul(a, x), R.mul(c, x)) && !/\b(?:answer|solution|VAR)\b/.test(p));
    if (/\b(?:answer|solution|VAR|value)\b/.test(before) || /^\s*(?:=|is|equals) VAR/.test(after)) return role(this.isX(q));
    if (q.equal && q.ops) return true; // true arithmetic, every number in the trace
    if (COPULA_RE.test(before) || GET_RE.test(before) || CONCLUSION_RE.test(p)) return role(this.isX(q));
    return !q.ops && real(a, b, c, d, k);
  }
}

// ── Percent ────────────────────────────────────────────────────────────────

const THING = '(?:price|value|cost|amount|number|total|bill|weight|score|population|height|length|size|count|salary|pay)';
const NOUNS = [
  ['final', String.raw`(?:sale|selling|final|new|discounted|reduced|marked up|marked down|ending|current)\s+${THING}|${THING} after|after the (?:discount|markup|sale|increase|decrease)|you (?:would |will )?pay|price you pay|price now|now costs?`],
  ['original', String.raw`(?:regular|full|starting|old|list|initial|first|store|wholesale)\s+${THING}|original(?:\s+${THING})?|${THING} before|before the (?:discount|markup|sale|increase|decrease)|the whole|whole`],
  ['change', String.raw`discount|savings?|markup|mark up|increase|decrease|difference|change|drop|rise|amount off|you save|tax|tip`],
  ['part', String.raw`part`],
  ['answer', String.raw`answer|result`],
];
const FIND_NOUN = NOUNS.map(([label, re]) => [label, new RegExp(String.raw`\b(?:${re})\b`)]);
/** The first thing a clause names: "the discount on the original price is …". */
function firstNoun(text) {
  const hits = FIND_NOUN.map(([label, re]) => [label, text.search(re)]).filter(([, i]) => i >= 0).sort((a, b) => a[1] - b[1]);
  return hits.length ? hits[0][0] : null;
}
const NOUN_START = NOUNS.map(([label, re]) => [label, new RegExp(String.raw`^\s*(?:(?:is|was|the|a|an|as|in|of)\s+)*(?:percent\s+)?(?:${re})\b`)]);
const PRE = [
  ['original', new RegExp(String.raw`\b(?:from|was|originally|started (?:at|with)|starts? (?:at|with)|out of|cost)\s+${FILL}$`)],
  ['final', new RegExp(String.raw`\b(?:to|now|pays?|paid|paying|ends? (?:up )?(?:at|with)|after)\s+${FILL}$`)],
  ['change', new RegExp(String.raw`\b(?:by|saves?|saving|discount of|markup of|increase of|decrease of|difference of|drop of|rise of|change of|up|down|dropped|fell|rose|grew|gained|gains|lost|added)\s+${FILL}$`)],
];
// "the shirt costs 80% of …" is about the new price, "you save 20% of …" about the change.
const FINAL_VERB_RE = /\b(?:costs?|sells? for|sold for|is now|now|worth|pay|pays|paying|keep|left with|is only|still)\s*(?:(?:is|only|just|still|now)\s*)*$/;
const CHANGE_VERB_RE = /\b(?:saves?|saving|(?:takes?|taking|knocks?) off|(?:drops?|fell|falls?|goes down|went down|goes up|went up|rises?|rose|increases?|decreases?|grows?|grew) by|adds?|adding|discount of|markup of|tip of|tax of)\s*(?:(?:only|just|another|an extra)\s*)*$/;
const NEUTRAL_VERB_RE = /(?:^|\b(?:find|finding|calculate|compute|take|get|multiply|figure out|work out|what is|is|means|first|then|need))\s*$/;
const UP_RE = /\b(?:increase[sd]?|increasing|rise[sn]?|rising|rose|grew|grow[sn]?|went up|goes up|gain(?:ed|s)?|markup|marked up)\b/;
const DOWN_RE = /\b(?:decrease[sd]?|decreasing|drop(?:s|ped)?|fell|falls?|decline[sd]?|went down|goes down|loss|discount(?:ed)?|reduced)\b/;

class PercentAudit extends Claims {
  constructor(spec, model, trace, label) {
    super(trace);
    this.spec = spec;
    this.m = model;
    this.label = label;
    this.given = new Set(spec.givens.map((g) => g.substance));
    // What each word means here, as fractions; percents are kept as decimals.
    const { whole, part, original, final, change, rateDec, restDec } = model;
    this.amount = { original: original || whole, final: final || null, change: change || null, part: part || null };
    this.percent = { original: R.ONE, final: restDec || null, change: rateDec, part: rateDec };
    this.amount.answer = label === 'rate' ? null : model[label];
    this.percent.answer = label === 'rate' ? rateDec : null;
  }
  /** firstNoun, plus "total": the bill with the tip, or the whole group. */
  noun(text) { return firstNoun(text.replace(/\b(?:what|how much|the price|price) (?:[a-z]+ ){0,4}?(?:costs?|is|are|sells for) now\b|\bnow\b/g, 'final price').replace(/\btotal\b(?: (?:price|cost|amount|bill|number))?/g, this.m.restDec ? 'final price' : 'whole')); }
  fits(q, label) {
    const isPct = q.unit === '%';
    const list = isPct ? [this.percent[label]] : [this.amount[label]];
    return list.some((v) => v && near(q.v, v, q.err));
  }

  /** A named amount as its exact value: "the discount", "the percent". */
  valueOf(phrase) {
    const w = phrase.replace(/^(?:(?:the|a|an|your|its|that|this|full) )+/, '');
    if (/\b(?:percent|percentage|decimal|rate)\b/.test(w)) return /\b(?:pay|left|remain\w*|still)\b/.test(w) ? this.percent.final : this.percent.change;
    const label = this.noun(w);
    if (label && label !== 'answer') return this.amount[label] || null;
    return /^(?:price|bill|cost|meal|amount|number)$/.test(w) ? this.amount.original : null;
  }
  prose(p) {
    // "$120, the new price": a name beside an amount has to be that amount's.
    const beside = /^(?:the|your) [a-z]+(?: [a-z]+)?$/.test(p) && new RegExp(String.raw`(?:Q(\d+) *, ${p}(?=\s*(?:[,;]|$))|(?:^|[,;] )${p} *, Q(\d+)(?=\s*(?:[,;]|$)))`).exec(this.said);
    const amount = beside && this.items[beside[1] || beside[2]];
    const named = amount && amount.unit !== '%' && !/\b(?:percent|rate|decimal)\b/.test(p) && this.valueOf(p);
    if (named && !near(amount.v, named, amount.err)) return false;
    // A discount is never added and a tax is never taken away, with a number
    // in the clause or not.
    const { method, up } = this.m;
    const adds = /\b(?:add(?:s|ed|ing)?|added to|on top of)\b/.test(p);
    const takes = /\b(?:subtract\w*|deduct\w*|tak(?:e|es|en|ing) .*\b(?:away|off)|remov\w*)\b/.test(p);
    if (up === false && adds && !/\badd them\b/.test(p)) return false;
    if (up && method !== 'change' && takes) return false;
    if (/\b(?:does not|do not|not) (?:matter|count|important)\b|\bignore\b|\bthan (?:nothing|zero)\b/.test(p)) return false;
    return percentProse(p, this.m, (w) => this.valueOf(w)); }

  /**
   * Percent change is always measured against the starting amount. Every way
   * of naming what it is divided by, compared with or a fraction of must lead
   * to that amount, and what is divided must be the change.
   */
  base(s) {
    const bad = (what) => reject('wrong_operation', say(what, this.items));
    const END = String.raw`(?=\s*(?:[,;:=]|$|\b(?:to (?:get|find)|and|so|then|gives?|which|that gives|you get|is Q|is|times)\b|\*))`;
    const ok = (phrase) => {
      const w = phrase.trim();
      const n = /^(?:(?:the|its|that|this|a) )*Q(\d+)/.exec(w);
      if (n) { const y = this.items[n[1]]; return near(y.v, this.m.original, y.err) || (R.eq(y.v, R.int(100)) && y.unit !== '%') || Boolean(y.done); }
      if (this.noun(w) !== 'original') return false;
      const q = /Q(\d+)/.exec(w);
      return !q || near(this.items[q[1]].v, this.m.original, this.items[q[1]].err);
    };
    for (const m of s.matchAll(new RegExp(String.raw`\bdivid(?:e|es|ed|ing)\s+((?:(?!by\b)[a-zQ\d]+\s+)*?)by\s+(.+?)${END}`, 'g'))) {
      if (/^operation|^step/.test(m[2])) continue;
      const what = m[1].trim();
      if (what && !PRONOUN_RE.test(what) && !/Q\d/.test(what) && this.noun(what) !== 'change') bad(m[0]);
      if (!ok(m[2])) bad(m[0]);
    }
    for (const m of s.matchAll(new RegExp(String.raw`(?:^|[=,;:]|\bis)\s*((?:[a-z]+\s+)+?)(?:\/|divided by)\s+(.+?)${END}`, 'g'))) if (this.noun(m[1]) !== 'change' || !ok(m[2])) bad(m[0]);
    for (const re of [
      String.raw`\bcompar(?:e|es|ed|ing)\s+(?:(?!to\b|with\b|against\b)[a-zQ\d]+\s+)*?(?:to|with|against)\s+(.+?)${END}`, String.raw`\b(?:relative to|measured against|based on|measured from|out of)\s+(.+?)${END}`,
      String.raw`\b(?:fraction|percent|percentage|part|share) of\s+(?!change\b|increase\b|decrease\b)(.+?)${END}`, String.raw`\b(?:uses?|using|with|take|treat)\s+(.+?)\s+as (?:the|a|your|its|our) (?:base|whole|starting point|reference|denominator)\b`,
      String.raw`\b(?:put|place|write|set) (?:.+ )?over (.+?)${END}`, String.raw`((?:\b[a-z]+ )?Q\d+) is (?:the|your|our) (?:base|whole|starting point)\b`,
      String.raw`\b(?:base|denominator|bottom(?: number)?) (?:is|must be|should be|has to be)\s+(?:always\s+)?(.+?)${END}`, String.raw`^(?:[a-z]+ )?((?:the )?[a-z]+ [a-z]+) is the base\b`,
    ]) for (const m of s.matchAll(new RegExp(re, 'g'))) if (!ok(m[1])) bad(m[0]);
  }

  operations(s) {
    const { method, rateDec, restDec } = this.m;
    if (method === 'change') this.base(s);
    this.shares(s);
    const reverse = method.startsWith('reverse_');
    const dec = [rateDec, restDec].filter(Boolean);
    return s.replace(new RegExp(String.raw`\b(multiply|multiplying|divide|dividing)\s+(?:(?!by\b)[a-z]+\s+|Q\d+\s+){0,6}${BY}Q(\d+)(\s*${RESULT}Q(\d+))?`, 'g'), (all, op, n, tail, r, offset, whole) => {
      const [x, times] = [this.items[n], op.startsWith('multip')];
      if (x.equal && x.ops) return all; // the line of arithmetic itself
      const is = (v) => v && near(x.v, v, x.err);
      const bad = () => reject('wrong_operation', say(all, this.items));
      const hundred = is(R.int(100)) && x.unit !== '%';
      const middle = all.slice(0, all.search(/\bby\b/));
      // "multiply the percent by 80", "change 25% to 0.25 and multiply by 80"
      const byAmount = /\b(?:decimal|percent|rate|it|that)\b|Q\d/.test(middle) || (!this.noun(middle) && [...whole.slice(0, offset).matchAll(/Q(\d+)/g)].some((m) => near(this.items[m[1]].v, rateDec, R.ZERO)));
      let ok = hundred && /\bpercent\b/.test(s);
      if (method === 'change') ok = hundred ? times || /\bpercent\b/.test(all) : !times && is(this.m.original);
      else if (!hundred) ok = times ? (!reverse && dec.some(is)) || (!reverse && byAmount && (is(this.m.whole) || is(this.m.original))) : reverse && is(method === 'reverse_of' ? rateDec : restDec);
      if (!ok || !lineUses(x, whole.slice(offset + all.length - (tail || '').length), this.items)) bad();
      // "Multiply by 0.25 to get the sale price" takes the wrong part.
      const goal = restDec && !reverse && times && dec.some(is) ? this.noun(s.slice(s.indexOf(all) + all.length).split(/[,;]/)[0]) : null;
      if ((goal === 'final' && !is(restDec)) || (goal === 'change' && !is(rateDec))) bad();
      if (r !== undefined) {
        const z = this.items[r];
        const fn = (v) => (times ? R.mul(v, x.v) : R.div(v, x.v));
        const target = z.unit === '%' && hundred ? R.mul(z.v, R.int(100)) : z.v;
        if (!this.trace.some((e) => near(fn(e.v), target, R.add(z.err, R.mul(R.abs(target), x.err))))) reject('false_arithmetic', say(all, this.items));
        Object.assign(z, { ops: 1, equal: true });
      }
      x.done = true;
      return `operation step ${tail || ''}`;
    }).replace(/\s+/g, ' ').trim();
  }

  /** "$60 is 75% of the original price", "75% of the original is $60". */
  shares(s) {
    const { rateDec, restDec } = this.m;
    for (const m of s.matchAll(/(?:Q(\d+)\s+(?:is|=|equals)\s+)?Q(\d+)\s+(of|\*|times)\s+(?:the|a|that|this|your|its)\s+(?=[a-z])/g)) {
      const [noun, ...tail] = s.slice(m.index + m[0].length).split(/\s+(?=(?:is|=|equals|gives)\b|=|,|and\b|so\b|to\b)/);
      const after = /^(?:is|=|equals|gives)\s+Q(\d+)/.exec(tail[0] || '') || /^[a-z ]+?, ?(?:which is|or|that is) Q(\d+)/.exec(s.slice(m.index + m[0].length));
      const [pct, whole] = [this.items[m[2]], this.items[m[1] || (after && after[1])]];
      const label = this.noun(noun) || (/^(?:of|reverse_of)$/.test(this.m.method) ? 'original' : null);
      if (!label || (pct.unit !== '%' && m[3] === 'of' && ![rateDec, restDec].some((v) => v && near(pct.v, v, pct.err)))) continue;
      // Every percent here is a percent of the starting amount.
      if (pct.unit === '%' && /^(?:final|change)$/.test(label)) reject('wrong_role', say(m[0], this.items));
      if (label === 'original' && !m[1] && !/^(?:of|reverse_of)$/.test(this.m.method) && !this.shareSubject(s, m.index, pct)) reject('wrong_role', say(s.slice(0, m.index) + m[0], this.items));
      if (!whole || !this.amount[label]) continue;
      if (!near(whole.v, R.mul(pct.v, this.amount[label]), R.add(whole.err, R.mul(pct.err, this.amount[label])))) reject('wrong_role', say(m[0], this.items));
      pct.done = true;
      whole.done = true;
    }
  }

  /** "<What> is Q% of the original": the new price (what is left of 100%) or
   *  the change (the rate). A share of nobody-knows-what is refused. */
  shareSubject(s, at, pct) {
    const lead = s.slice(0, at).split(/[,;:]|\b(?:so|because|since|means|and|then|but|therefore)\b/).pop();
    const is = (label) => { const v = this.percent[label]; return Boolean(v) && near(pct.v, v, pct.err); };
    const whole = near(pct.v, R.ONE, pct.err);
    const settle = (ok) => { if (ok) pct.done = true; return ok; };
    if (CHANGE_VERB_RE.test(lead)) return settle(is('change'));
    if (FINAL_VERB_RE.test(lead)) return settle(is('final'));
    // "The sale price, $84, is 70% of the original price"
    const label = this.noun(/^\s*is\s*$/.test(lead) ? s.slice(0, at).split(',')[0] : lead);
    if (label === 'final' || label === 'change') return settle(is(label));
    if (label === 'original') return whole;
    if (/Q\d+\s+(?:is|=|equals)\s*$/.test(lead) || /\b(?:it|that|this|which) (?:is|=|equals)\s*$/.test(lead)) return true; // compared with the amount in number()
    return NEUTRAL_VERB_RE.test(lead) && (is('final') || is('change'));
  }

  clause(p) {
    if (this.m.up !== undefined && (this.m.up ? DOWN_RE : UP_RE).test(p)) reject('wrong_direction', say(p, this.items));
    // "…, and that is the sale price"
    const ref = /\b(?:that|this|which|it) is (?:(?:the|our|your|how much|only|just)\s+)*(.+)$/.exec(p);
    if (ref && !/^\s*(?:[a-z]+\s+)*Q\d/.test(ref[1]) && !/Q\d/.test(p)) {
      const label = this.noun(ref[1]);
      if (label && !/\b(?:of|from)\b/.test(ref[1].split(firstWord(ref[1]))[0]) && !(this.lastValue && this.fits(this.lastValue, label))) reject('wrong_role', `${this.lastValue ? this.lastValue.text : ''} (${say(p, this.items)})`);
    }
  }

  number(q, before, after, p, s) {
    if (/^(?:of|reverse_of)$/.test(this.m.method) && q.unit !== '%') {
      // "20 of the 80 students", "there are 80 students"
      if (/^\s*of (?:them|those|these|the)\b/.test(after) && !/\bout\s*$/.test(before)) return this.fits(q, 'part');
      if (/Q\d+ of (?:the|those|these|all) $/.test(before) || new RegExp(String.raw`\bthere (?:are|were|is) ${FILL}$`).test(before)) return this.fits(q, 'original');
    }
    // "percent change = change / original * 100"
    if (this.m.method === 'change' && !q.unit && !q.ops && R.eq(q.v, R.int(100)) && /(?:\*|\bmultipl\w+ by|\btimes)\s*$/.test(before)) return true;
    // "so it is 75% of the original price"
    if (q.unit === '%' && !q.ops && new RegExp(String.raw`\b(?:it|that|this|which) is ${FILL}$`).test(before)) {
      const of = /^\s*of (?:the|its|that) (.+)$/.exec(after);
      if (of) { const label = this.noun(of[1]); return Boolean(label && this.amount[label] && this.lastAmount && near(this.lastAmount.v, R.mul(q.v, this.amount[label]), this.lastAmount.err)); }
    }
    const role = (label) => { q.role = true; return this.fits(q, label); };
    const { rateDec, restDec } = this.m;
    // "25% is 0.25", "25% means 25/100": the same number twice.
    const mates = [...s.matchAll(/Q(\d+)/g)].map((m) => this.items[m[1]]).filter((y) => y !== q && y.unit === '%');
    if (q.unit === null && (near(q.v, rateDec, q.err) || (restDec && near(q.v, restDec, q.err))) && mates.length) {
      const k = this.items.indexOf(q);
      const close = mates.sort((a, b) => Math.abs(this.items.indexOf(a) - k) - Math.abs(this.items.indexOf(b) - k))[0];
      if (near(close.v, q.v, R.add(q.err, close.err))) return true;
    }
    if (this.isGiven(q) && q.unit === '%' && !q.ops && /^\s*(?:is|means|equals|=|as)\s+(?:[a-z]+\s+){0,4}Q\d/.test(after)) return true; // what it is said to be is checked next
    // "80% is left", "find 8% of $50"
    if (restDec && !this.m.up && /^\s*(?:is|are) (?:left|what (?:is left|you pay))\b/.test(after)) return role('final');
    if (q.ops && !q.equal && /\b(?:find|calculate|figure out|work out|compute)\s+(?:the )?$/.test(before)) return this.fits(q, 'change') || this.fits(q, 'answer');
    const behind = NOUN_START.find(([, re]) => re.test(after));
    if (behind && !/^\s*of\b/.test(after)) return role(behind[0]);
    if (/^\s*off\b/.test(after)) return role('change');
    if (/^\s*as (?:many|much|large|big|high)\b/.test(after)) return role('final');
    if (/^\s*(?:more|less|higher|lower|cheaper)\b/.test(after)) return role('change');
    // "25 out of 100, or 0.25"
    if (/^\s*or\s+$/.test(before) && this.lastValue) return near(q.v, this.lastValue.v, R.add(q.err, this.lastValue.err));
    if (COPULA_RE.test(before)) {
      const same = /Q(\d+)\s+\S+\s+(?:[a-z]+\s+)*$/.exec(before);
      if (same && this.items[same[1]].unit === '%' && q.unit !== '%' && !/\bof\b/.test(before.slice(same.index))) return false; // "25% is 20"
      const label = this.noun(before.replace(/^.*\b(?:means(?: that)?|to (?:get|find)|gives?|for)\b/, '')) || (new RegExp(String.raw`^\s*(?:so |then |now )*(?:it|that|this|which)\b`).test(before) && this.lastNoun) || null;
      if (label) return role(label);
      if (this.fits(q, 'answer')) return true;
      return Boolean(q.equal && q.ops) || (/\b(?:whole|group|class|there|percent|rate)\b/.test(before) && this.isGiven(q));
    }
    const pre = PRE.find(([, re]) => re.test(before));
    if (pre && !(pre[0] === 'final' && /\b(?:add|added|adding|compared|equal|get|close|next|convert\w*|turn\w*|change)\b/.test(before))) return role(pre[0]);
    // "25% discount", "a discount of $20": the noun right in front.
    const front = FIND_NOUN.find(([, re]) => new RegExp(String.raw`(?:${re.source})\s+(?:(?:of|at|price|value)\s+)*${FILL}$`).test(before));
    if (front) return role(front[0]);
    if (q.equal && q.ops) return true;
    if (q.compared || this.fits(q, 'answer') || (this.percent.answer && !q.unit && near(q.v, this.percent.answer, q.err))) return true;
    if (GET_RE.test(before) || CONCLUSION_RE.test(p)) return false;
    return !q.ops && (this.isGiven(q) || (q.unit === '%' && near(q.v, R.ONE, q.err) && !/\b(?:turn|convert|write|change)\b/.test(p)));
  }
  isGiven(q) { return this.spec.givens.some((g) => (g.unit === '%' ? q.unit === '%' && near(q.v, R.div(g.value, R.int(100)), q.err) : q.unit !== '%' && near(q.v, g.value, q.err))); }
}
const PRONOUN_RE = /^(?:it|that|this|them|the result|the answer|that number|that amount|the amount|this amount)$/;
const firstWord = (t) => t.trim().split(' ')[0];

module.exports = { LinearAudit, PercentAudit };
