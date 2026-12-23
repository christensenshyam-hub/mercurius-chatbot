'use strict';

/**
 * Spec R2 fixes, pass 2: what each clause of a chemistry explanation CLAIMS,
 * checked against the computed problem. The trap this exists for: with 4 mol
 * N2 and 9 mol H2 (N2 + 3 H2 -> 2 NH3), "4 mol N2 needs 9 mol H2" uses only
 * numbers that are in the trace, but 9 is what you HAVE and 12 is what is
 * NEEDED. So a number is accepted only in a role its clause gives it:
 *
 *   have     has, given, start with, available        what you start with
 *   need     needs, requires, reacts with             for the amount it is said
 *                                                     to react with, by ratio
 *   use      uses, consumes                           what the reaction uses up
 *   make     makes, produces, forms                   from one reactant, or the
 *                                                     real amount when it names
 *                                                     both or neither
 *   left     left over, remaining, excess
 *   answer   the answer is, total, theoretical yield
 *   base     "4 mol N2 needs …", "for 4 mol N2", "from 4 mol N2"
 *
 * A clause that fits none of these is rejected ("unclear_clause"): the student
 * then sees the computed steps instead, so a doubt costs only the prose.
 */

const R = require('./rational');
const { reject, near } = require('./text');
const { FILL, RESULT, lineUses, wordArithmetic, comparisons } = require('./arith');
const { pieces, chemProse } = require('./prose');

const AUX = String.raw`(?:(?:is|are|was|were|be|been|being|would|will|can|could|may|has|have|that|which|still|also|then|actually|only|just|all|gets?|getting|to|remains?|completely|fully|now|initially)\s+)*`;
const MAKES = 'makes?|making|made|produc(?:es?|ed|ing)|forms?|formed|forming|yields?|yielding|yielded|creat(?:es?|ed|ing)';

// Cues in front of an amount, most specific first.
const BEFORE = [
  ['base', String.raw`to (?:fully |completely )?react(?: completely| fully)? with|to (?:fully |completely )?(?:use|consume|react|burn)(?: up)?`],
  ['tomake', String.raw`to (?:make|produce|form|get)`],
  ['need', String.raw`(?:have|has|had|needs?) to (?:have|be)|needs?|needed|needing|requires?|required|requiring|calls? for|demands?|takes?|must have|reacts?(?: completely| fully| exactly| only)? with|reacting with|combines? with`],
  ['use', String.raw`uses?(?: up)?|used(?: up)?|consum(?:es?|ed|ing)`],
  ['left', String.raw`leav(?:es?|ing)|left with|left over|leftover|remaining|excess|unreacted|unused|extra`],
  ['make', MAKES],
  ['get', String.raw`giv(?:es?|ing)|gets?|getting|equals|results? in`],
  ['have', String.raw`have|has|had|having|given|start(?:s|ed|ing)?(?: out)? with|beg[aiu]n(?:ning|s)?(?: with)?|there (?:is|are)|available|contains?|supplied|provided|only|out of`],
  ['base', String.raw`with|for|for every|for each|every|each|per|from|if|reacting|react|using|burning|burn|when|starting from`],
].map(([role, cue]) => [role, new RegExp(String.raw`(?:^|\s)(?:${cue})\s+${FILL}$`)]);

// Cues right behind an amount.
const AFTER = [
  ['left', String.raw`(?:left|leftover|remaining|remains?|excess|extra|unreacted|unused|in excess|stays?|too much)\b`],
  ['need', String.raw`(?:needed|required|necessary|(?:you|we|it) (?:would |will )?(?:need|require)s?)(?! ${FILL}[QS]\d)\b`],
  ['use', String.raw`(?:used|consumed|gone)\b`],
  ['make', String.raw`(?:produced|formed|made|created|(?:forms?|results?|(?:you|we) (?:would |can |could |will )?(?:make|get))(?! ${FILL}[QS]\d))\b`],
  ['have', String.raw`(?:available|given|supplied|provided|present|on hand|to start|to work with|at the start|(?:you|we) (?:actually |really )?(?:have|start with|started with|were given|are given))(?! ${FILL}Q\d)\b`],
].map(([role, cue]) => [role, new RegExp(String.raw`^\s*${AUX}${cue}`)]);

const SUBJECT_RE = new RegExp(String.raw`^\s*(?:(?:alone|by itself|can|could|would|will|only|also|then|completely|fully|all|and|the|S\d+|to|is|enough|are|that|which|actually)\s+)*(?:needs?|requires?|reacts?|reacting|uses?|using|consumes?|takes?|combines?|calls?|gives?|giving|${MAKES}|for every|for each|per)\b`);

// "the amount of H2 needed is 12 mol": the role stands before "is".
const COPULA_RE = new RegExp(String.raw`(?:^|\s)(?:is|are|was|were|=|:|equals|comes to|comes out to|must be|would be|will be|should be|becomes)\s+${FILL}$`);
const NOUNS = [
  ['answer', /\b(?:answer|final|total|theoretical yield|yield|maximum)\b/], ['left', /\b(?:left|leftover|excess|remaining|remainder|remains|unreacted|unused)\b/],
  ['need', /\b(?:needed|need|needs|required|requirement|necessary)\b/], ['use', /\b(?:used|consumed)\b/], ['make', /\b(?:produced|made|formed|product|makes|make)\b/],
  ['have', /\b(?:available|have|given|start|starting)\b/], ['coef', /\bcoefficients?\b/],
];

const HYPOTHETICAL_RE = /\b(?:suppose|imagine|assume|could|can|would|if|enough|alone|by itself|possible|potential|potentially|might|up to|at most)\b/;
const CONCLUSION_RE = /\b(?:so|therefore|thus|hence|final|finally|total|actually|answer|overall|altogether|really)\b/;
const NEGATION_RE = /\b(?:not|never|no|none|nothing|without|neither|nor|rather than|instead|unless|except|false|wrong|incorrect|mistake|myth)\b/;
const VERB_RE = new RegExp(String.raw`\b(?:needs?|requires?|reacts?|uses?|consumes?|have|has|gives?|leaves?|leaving|is|are|remains?|runs?|${MAKES})\b`);
const LIMIT_RE = /\b(?:determines?|decides?|controls?|stops?|limiting|limits?|run out|runs out|ran out|running out|gone first|used up first|used up completely|completely used up|all used up|gets used up|is used up|(?:is|are) (?:all )?gone)\b/;
const EXCESS_RE = /\b(?:in excess|excess|left over|leftover|left|remains?|remaining)\b/;

// "4 mol N2 and 9 mol H2 react completely": nothing of either is left.
const ALL_GONE_RE = /\b(?:reacts?|reacted|consumed|combines?|used)(?: \w+ing)? (?:up )?(?:completely|fully|entirely|totally|exactly|perfectly|in full)\b|\b(?:completely|fully|entirely|totally|all) (?:reacts?|reacted|consumed|combines?|used)\b/;

// "the 9 mol H2 that 4 mol N2 needs": the verb comes after both amounts.
const NEEDED_BY_RE = /^\s*(?:(?:you|we) (?:start with|have)\s+)?(?:(?:is|are|exactly|just|only|what|that|which|the|all|amount|your|enough|for)\s+)*[QS](\d+)(?: S\d+)?\s+(?:(?:would|will)\s+)?(?:needs?|requires?|uses?|takes?|consumes?|calls? for)\s*(?:$|(?:to|is|was)\b)/;
const GIVEN_WORD_RE = new RegExp(String.raw`\s(?:given|available|supplied|provided|starting|initial)(\s+${FILL})$`);

const TIMES = { half: R.parse('1/2'), twice: R.int(2), double: R.int(2), triple: R.int(3) };
const PARTICLE_UNITS = ['particles', 'molecules', 'atoms', 'formula units'];
// A reason that is about size alone. It holds only beside what is NEEDED, a
// share per coefficient, or the product each amount makes.
const SIZE_RE = /\b(?:not (?:as )?(?:much|many)|hardly any|(?:too|so) (?:little|few)|fewer|fewest|less|least|small(?:er|est)|lower|lowest|bigger|biggest|larg(?:er|est)|great(?:er|est)|more|most|heavier|heaviest|lighter|lightest)\b/;
const FAIR_RE = /\b(?:needs?|needed|require[sd]?|required|calls? for|takes?|enough|per|shares?|divid\w*|results?|quotient|products?|makes?|made|produces?|forms?|gives?|yields?|do not have|does not have)\b/;

const chunks = (s) => {
  // Clauses: punctuation, joining words, and "and" between two full clauses.
  const parts = s.split(/\s*[,;]\s*|\s+(?=(?:so|but|while|whereas|because|since|therefore|thus|although|though|however|which)\b)/).filter(Boolean);
  return parts.flatMap((p) => {
    const out = [];
    let rest = p;
    for (let from = 0; ;) {
      const k = rest.indexOf(' and ', from);
      if (k < 0) break;
      const [l, r] = [rest.slice(0, k), rest.slice(k + 5)];
      if (VERB_RE.test(l) && /^(?:(?:the|your|all|only|then|that|this|so) )*(?:Q\d+|S\d+|you|we|it|there|REACTION)\b/.test(r) && VERB_RE.test(r.replace(/^(?:\S+ ){0,1}/, ''))) { out.push(l); rest = r; from = 0; } else from = k + 5;
    }
    return [...out, rest];
  });
};

class ChemAudit {
  constructor(spec, model, answer) {
    this.spec = spec;
    this.m = model;
    this.answer = answer;
    this.limiting = spec.kind === 'limiting_reactant';
    this.lastSubstance = null;
    this.items = [];
    this.madeOther = null; // "8 mol NH3 (from N2)" stated
    this.madeReal = false;
    this.didDivide = this.spec.givens.some((g) => g.unit === 'g');
    this.didTimes = spec.target.unit === 'g';
    this.isReactant = (f) => Boolean(model.eq) && model.eq.left.some((x) => x.formula === f);
    this.isProduct = (f) => Boolean(model.eq) && model.eq.right.some((x) => x.formula === f);
  }

  // ── Amounts ──────────────────────────────────────────────────────────────
  /** Is q the amount "n moles of f", in the unit it is written in? */
  is(q, n, f) {
    if (!n || (q.subst && q.subst !== f)) return false;
    const { k } = this.m;
    const inG = () => k.mass(f) && near(q.v, R.mul(n, k.mass(f)), q.err);
    if (q.unit === 'mol') return near(q.v, n, q.err);
    if (q.unit === 'g') return inG();
    if (q.unit === null) return near(q.v, n, q.err);
    if (/^(?:particles|molecules|atoms|formula units)$/.test(q.unit)) return !this.limiting && near(q.v, R.mul(n, k.avogadro), q.err);
    return false;
  }
  other(f) { return this.limiting ? this.m.reactants.find((x) => x !== f) : null; }
  /** Moles of q, whatever unit it is written in, with its rounding. */
  moles(q, f) {
    const by = q.unit === 'g' ? this.m.k.mass(f) : /^(?:mol)$/.test(q.unit || 'mol') || !q.unit ? R.ONE : this.m.k.avogadro;
    return { v: R.div(q.v, by), err: R.div(q.err, by) };
  }
  /** Do two amounts of different substances fit the balanced equation? */
  inRatio(q, f, b, g) {
    const { coef } = this.m;
    if (!coef || !coef[f] || !coef[g] || f === g) return false;
    const [x, y] = [this.moles(q, f), this.moles(b, g)];
    return near(R.div(x.v, coef[f]), R.div(y.v, coef[g]), R.add(R.div(x.err, coef[f]), R.div(y.err, coef[g])));
  }
  isCoef(q, f) {
    const c = this.m.coef && this.m.coef[f];
    return Boolean(c) && q.unit !== 'g' && (R.eq(q.v, c) || q.one);
  }

  // ── One sentence ─────────────────────────────────────────────────────────
  sentence(s, items) {
    this.beforeItems = this.nowItems;
    this.items = items;
    const text = this.operations(s);
    const parts = chunks(text);
    this.before = this.now || ''; // the sentence before, with names spelled out
    this.now = '';
    this.parts = parts;
    this.ratios(text);
    this.comparisons(text);
    this.reasons(text);
    const role = (id) => {
      const f = items[id.slice(1)].subst;
      if (this.limiting && this.m.reactants.includes(f)) return f === this.m.limiting ? 'limiting' : 'excess';
      return this.isReactant(f) ? 'reactant' : this.isProduct(f) ? 'product' : null;
    };
    for (const p of pieces(text)) {
      if (!chemProse(p, { roleOf: role, convert: (from, to) => this.converts(from, to) })) reject('unclear_clause', this.words(p));
    }
    parts.forEach((p) => this.negation(p));
    parts.forEach((p, n) => this.qualitative(p, n, text));
    // Two passes: first the role each amount is given, then whether it is true.
    const found = [];
    parts.forEach((p, n) => {
      for (const m of p.matchAll(/Q(\d+)/g)) found.push({ q: items[m[1]], id: m[0], part: n, at: m.index, p });
    });
    for (const x of found) x.role = this.roleOf(x);
    found.forEach((x, n) => this.inherit(x, n, found));
    for (const x of found) this.substanceOf(x, found, text);
    for (const x of found) this.check(x, found, text);
    const names = [...text.matchAll(/[QS](\d+)/g)].map((m) => items[m[1]].subst || (found.find((x) => x.id === m[0]) || {}).f).filter(Boolean);
    if (names.length) this.lastSubstance = names[names.length - 1];
    this.now = text;
    this.nowItems = items;
  }

  roleOf(x) {
    const { p, id, at, q } = x;
    if (q.done) return 'done';
    if (q.unit === 'g/mol' || q.unit === 'particles/mol') return 'constant';
    const after = p.slice(at + id.length);
    const behind = AFTER.find(([, re]) => re.test(after));
    // "needs the 9 mol H2 you have" makes two claims about one amount.
    const word = GIVEN_WORD_RE.test(p.slice(0, at)); // "needs the available 9 mol H2"
    if (word || (behind && behind[0] === 'have')) {
      const verb = BEFORE.find(([, re]) => re.test(p.slice(0, at).replace(GIVEN_WORD_RE, '$1')));
      if (verb && /^(?:need|use)$/.test(verb[0])) { x.also = 'have'; return verb[0]; }
    }
    if (behind) return behind[0];
    if (/^\s*(?:is |are )?(?:not )?enough\b/.test(after)) return 'base';
    let before = p.slice(0, at);
    // "only 2 mol of CH4 can react"
    if (/^\s*(?:(?:can|could|will|actually|be) )*(?:react(?:s|ed)?|burn(?:s|ed)?|combine|used|used up)\s*$/.test(after) && !/\b(?:if|all|when|once)\b/.test(p)) return 'use';
    // "You have Q0 and Q1": the second amount belongs to the same verb.
    for (;;) {
      const cut = before.replace(/Q\d+(?: S\d+)?(?: and| or| with| plus)?\s+(?:and |or )?(?:only |just |the )?$/, '');
      if (cut === before || !/(?:and|or|plus|with)\s+(?:only |just |the )?$/.test(before)) break;
      before = cut;
    }
    const cue = BEFORE.find(([, re]) => re.test(before));
    if (SUBJECT_RE.test(after) && !(cue && /^(?:need|use|left|have|make|tomake)$/.test(cue[0]))) return 'base';
    if (/\bat least\s+$/.test(before) && !BEFORE[2][1].test(before)) reject('unclear_clause', p);
    if (cue) return cue[0] === 'use' && /\bif\b/.test(before) ? 'base' : cue[0];
    const cop = COPULA_RE.exec(before);
    if (cop) {
      const lead = before.slice(0, cop.index);
      const noun = NOUNS.map(([role, re]) => { const all = [...lead.matchAll(new RegExp(re, 'g'))]; return [role, all.length ? all[all.length - 1].index : -1]; })
        .sort((a, b) => b[1] - a[1])[0];
      if (noun[1] >= 0) return noun[0];
      if (/\b(?:that|this|it|which)(?: all| also)?$/.test(lead.trim())) return 'get';
      if (/\b(?:moles?|mol|mass|grams|amount|number|S\d+)\b/.test(lead)) return 'stated';
    }
    return null;
  }

  /** "Q0 and Q1 make Q2": Q0 takes the role of Q1; ", and Q1" of the one before. */
  inherit(x, n, found) {
    if (x.role) return;
    const next = found[n + 1];
    const after = x.p.slice(x.at + x.id.length);
    if (next && next.part === x.part && /^\s*(?:and|or|plus|with)\s+(?:the |only )?$/.test(x.p.slice(x.at + x.id.length, next.at))) { x.role = next.role === 'done' ? null : next.role; if (x.role) return; }
    const prev = found[n - 1];
    if (prev && prev.part === x.part - 1 && prev.role && prev.role !== 'done' && prev.role !== 'base' && /^(?:and |plus )?(?:only |the )?$/.test(x.p.slice(0, x.at)) && !after.trim() && prev.p.endsWith(prev.id)) x.role = prev.role;
  }

  /** Which substance an amount without one is about. */
  substanceOf(x, found, text) {
    const { q, p, at, role } = x;
    if (q.subst) { x.f = q.subst; return; }
    const lead = p.slice(0, at);
    const mention = [...lead.matchAll(/[SQ](\d+)/g)].map((m) => ({ f: this.items[m[1]].subst, id: m[0], end: m.index + m[0].length })).filter((y) => y.f).pop();
    const behind = (q.unit ? /^\s*(?:of |the )*S(\d+)/ : /^\s*(?:of |for |from |the )*S(\d+)/).exec(p.slice(at + x.id.length));
    if (behind) x.f = this.items[behind[1]].subst;
    else if ((role === 'need' || role === 'use') && mention && this.limiting && SUBJECT_RE.test(lead.slice(mention.end))) x.f = this.other(mention.f);
    else if (role === 'make' || role === 'tomake') x.f = this.limiting ? this.m.products[0] : this.m.B;
    else if (role === 'left' && !mention) x.f = this.limiting ? this.m.excess : null;
    else if (role === 'answer') x.f = this.answer.substance;
    else if (mention) x.f = mention.f;
    else {
      const k = text.indexOf(x.id);
      const before = [...text.slice(0, k).matchAll(/[SQ](\d+)/g)].map((m) => this.items[m[1]].subst).filter(Boolean).pop();
      const y = found.find((z) => z.id === x.id);
      x.f = before || (y && this.lastSubstance) || null;
    }
  }

  // ── Is the claim true? ───────────────────────────────────────────────────
  check(x, found, text) {
    const { q, role, p } = x;
    if (role === 'done') return;
    const bad = (rule = 'wrong_role') => reject(rule, `${q.text} (${p.replace(/[QSE](\d+)/g, (_, n) => this.items[n].text || this.items[n].subst)})`);
    if (role === 'constant') return void (this.constant(x) || bad('wrong_value'));
    if (this.perMole(x, found)) return;
    if (this.ratioText(q)) return;
    // A bare line of true arithmetic ("6 / 2 * 3 = 9") claims nothing more.
    if (!role && q.equal && q.ops && !q.unit && !q.subst) {
      if (this.limiting) for (const [f, from] of Object.entries(this.m.made)) if (near(q.v, from[this.m.excess], q.err)) this.noteMade(f, false);
      return;
    }
    if (role === 'coef') return void ((x.f && this.m.coef && this.m.coef[x.f] && R.eq(q.v, this.m.coef[x.f])) || bad());
    if (q.compared && !role && !q.unit && this.comparable(q, q.compared)) return;
    if (!x.f) {
      const fits = this.substances().filter((f) => { x.f = f; const ok = this.truth(x, found); x.f = null; return ok; });
      if (fits.length !== 1) bad(role ? 'wrong_role' : 'unclear_clause');
      return;
    }
    // A pair straight from the equation: "1 mol N2 reacts with 3 mol H2".
    if (this.isCoef(q, x.f) && role !== 'have' && role !== 'answer' && role !== 'left') {
      const others = found.filter((y) => y !== x && y.f && y.f !== x.f && y.role !== 'done' && this.m.coef[y.f]);
      // "For every mole of O2, two moles of water form": the pair spans a comma.
      const pair = others.filter((y) => y.part === x.part).sort((a, b) => Math.abs(a.at - x.at) - Math.abs(b.at - x.at))[0]
        || others.find((y) => Math.abs(y.part - x.part) === 1);
      const counts = (y) => Boolean(y.unit) && y.unit !== 'mol';
      const { coef } = this.m;
      if (pair && pair.q.unit !== 'g' && (!q.unit || !pair.q.unit || counts(q) === counts(pair.q))
        && near(R.div(q.v, coef[x.f]), R.div(pair.q.v, coef[pair.f]), R.add(q.err, pair.q.err))) return;
    }
    const by = NEEDED_BY_RE.exec(p.slice(x.at + x.id.length));
    if (by && this.limiting && this.m.reactants.includes(x.f)) {
      const y = this.items[by[1]];
      if (y.subst !== x.f && !(y.nums ? this.inRatio(q, x.f, y, y.subst || this.other(x.f)) : this.is(q, this.m.need[x.f], x.f))) bad();
    }
    if (x.also && !this.truth({ ...x, role: x.also }, found)) bad();
    if (!this.truth(x, found, text)) bad(role ? 'wrong_role' : 'unclear_clause');
  }

  /** Two numbers worth comparing: what one reactant has and needs, the two
   *  shares, or what each reactant could make. */
  comparable(p, q) {
    if (!this.limiting) return false;
    const { reactants: [a, b], have, need, share, made } = this.m;
    const pairs = [[have[a], need[a]], [have[b], need[b]], [share[a], share[b]], ...Object.values(made).map((o) => [o[a], o[b]])];
    const is = (x, v) => near(x.v, v, x.err);
    return pairs.some(([x, y]) => (is(p, x) && is(q, y)) || (is(p, y) && is(q, x)));
  }
  /** "2 mol H2O / 1 mol O2" written out as the ratio, not worked out. */
  ratioText(q) {
    const [n, d] = q.nums;
    const { coef } = this.m;
    return Boolean(coef) && q.nums.length === 2 && !q.equal && q.ops === 1 && n.subst && d.subst && n.subst !== d.subst && n.unit === d.unit && n.unit !== 'g'
      && R.eq(q.v, R.div(n.value, d.value)) && R.eq(n.value, coef[n.subst] || R.ZERO) && R.eq(d.value, coef[d.subst] || R.ZERO);
  }
  substances() { return this.limiting ? [...this.m.reactants, ...this.m.products] : [...new Set([this.m.A, this.m.B])]; }

  truth(x, found) { return this.limiting ? this.limitingTruth(x, found) : this.conversionTruth(x, found); }

  /** Amounts of the other substance this one is said to go with. */
  bases(x, found) {
    const same = found.filter((y) => y !== x && y.role === 'base' && y.f && y.f !== x.f);
    const here = same.filter((y) => y.part === x.part);
    if (here.length) {
      const ahead = here.filter((y) => y.at < x.at);
      return ahead.length ? ahead : here;
    }
    // "For 4 mol N2, you need …"; "If all 4 mol N2 reacts, …".
    const earlier = same.filter((y) => y.part < x.part);
    if (!earlier.length) return [];
    const { part, at } = earlier[earlier.length - 1];
    // Once "4 mol N2 needs 12 mol H2" is said, a later amount is not about it.
    const used = found.some((y) => (y.part > part || (y.part === part && y.at > at)) && y.part < x.part && (y.role === 'make' || y.role === 'need'));
    const over = this.parts.slice(part + 1, x.part + 1).some((p) => /^(?:so|but|therefore|thus)\b/.test(p));
    return used || over ? [] : earlier.filter((y) => y.part === part);
  }

  limitingTruth(x, found) {
    const { q, f, role, p } = x;
    const { have, need, left, limiting: L, excess: X } = this.m;
    const reactant = this.m.reactants.includes(f);
    const bases = this.bases(x, found);
    switch (role) {
      case 'have': return reactant && this.is(q, have[f], f);
      case 'base': return reactant && (this.is(q, have[f], f) || this.is(q, need[f], f)) && (!this.is(q, need[f], f) || this.is(q, have[f], f) || this.usedInRatio(x, found));
      case 'need':
        if (!reactant) return false;
        return bases.length === 1 ? this.inRatio(q, f, bases[0].q, bases[0].f) && (this.is(q, need[f], f) || this.is(q, have[f], f)) : this.is(q, need[f], f);
      case 'use': {
        if (!reactant) return false;
        if (bases.length === 1) return this.inRatio(q, f, bases[0].q, bases[0].f);
        // "The nitrogen will use up 9 mol of hydrogen": all of the nitrogen.
        const who = [...p.slice(0, x.at).matchAll(/S(\d+)/g)].map((m) => this.items[m[1]].subst).filter((g) => this.m.reactants.includes(g)).pop();
        if (/\b(?:would|if)\b/.test(p) || (who && who !== f)) return this.is(q, need[f], f);
        return this.is(q, f === L ? have[L] : need[X], f);
      }
      case 'left': return reactant && this.is(q, left[f], f);
      case 'tomake':
      case 'make': return this.madeTruth(x, found, bases);
      case 'get':
        if (!reactant) return this.madeTruth(x, found, bases);
        // "With 4 mol N2, that is 12 mol H2"; but N2 doesn't "give" H2.
        if (bases.length && !q.ops && (bases[0].part === x.part || !this.inRatio(q, f, bases[0].q, bases[0].f))) return false;
        return this.is(q, need[f], f) || (this.is(q, have[f], f) && this.m.given[f].unit !== 'mol') || this.is(q, left[f], f);
      case 'answer':
        return this.isAnswer(q, f);
      case 'stated':
      default:
        return this.unclassified(x, found, bases);
    }
  }

  usedInRatio(x, found) { return found.some((y) => y !== x && y.part === x.part && y.f && y.f !== x.f && this.inRatio(x.q, x.f, y.q, y.f)); }

  isAnswer(q, f) {
    const { substance, exact, unit } = this.answer;
    if (!exact || f !== substance) return false;
    if (q.unit && q.unit !== unit) return false;
    this.noteMade(f, true);
    return near(q.v, exact, q.err);
  }

  noteMade(f, real) { if (this.limiting && this.m.products.includes(f)) { if (real) this.madeReal = true; else this.madeOther = true; } }

  madeTruth(x, found, bases) {
    const { q, f, p } = x;
    const { made, limiting: L } = this.m;
    if (!made[f]) return false;
    const real = this.is(q, made[f][L], f);
    let from = null;
    if (bases.length === 1) {
      if (!this.inRatio(q, f, bases[0].q, bases[0].f)) return false;
      from = bases[0].f;
    } else if (!bases.length) {
      const lead = p.slice(0, x.at);
      const m = new RegExp(String.raw`(?:(?:from|using|with|if|all)\s+(?:(?:all|of|the|your)\s+)*S(\d+)|S(\d+)\s+(?:(?:alone|by itself|can|could|would|will|only|:)\s+)*(?:gives?|${MAKES}|:|would|could|can))`).exec(lead);
      // "Using the nitrogen, you could make 8 mol."
      const ahead = !m && !/S\d/.test(lead) && /^(?:and |but )?(?:using|with|from|if|for|starting)\b[^Q]*?S(\d+)[^QS]*$/.exec(this.parts[x.part - 1] || (/\bwould\b/.test(p) && /^(?:suppose|imagine|assume)\b/.test(this.before) && this.before.replace(/^\w+/, 'if')) || '');
      if (m) from = this.items[m[1] || m[2]].subst;
      else if (ahead) from = (this.parts[x.part - 1] ? this.items : this.beforeItems)[ahead[1]].subst;
      else if (q.nums.length > 1 && !real) from = this.sourceOf(q, f);
    }
    if (from && made[f][from]) {
      if (!this.is(q, made[f][from], f)) return false;
      if (!real && CONCLUSION_RE.test(p) && !HYPOTHETICAL_RE.test(p)) return false;
      this.noteMade(f, real);
      return true;
    }
    if (!real) return false;
    this.noteMade(f, true);
    return true;
  }

  /** "4 × 2 = 8 mol NH3": which reactant's amount the arithmetic started from. */
  sourceOf(q, f) {
    return this.m.reactants.find((r) => this.is(q, this.m.made[f][r], f) && q.nums.some((n) => n.subst !== f && this.is({ v: n.value, err: n.err, unit: n.unit, subst: n.subst }, this.m.have[r], r)));
  }

  unclassified(x, found, bases) {
    const { q, f, p } = x;
    if (this.isAnswer(q, f)) return true;
    // The result of true arithmetic, when it is not just a number we were given.
    if (q.equal && q.ops) {
      const { need, left } = this.m;
      if (this.m.products.includes(f)) return this.madeTruth(x, found, bases);
      if (!q.unit && near(q.v, this.m.share[f], q.err)) return true;
      return this.is(q, need[f], f) || this.is(q, left[f], f) || (this.m.given[f].unit !== 'mol' && this.is(q, this.m.have[f], f));
    }
    if (q.compared) return this.substances().includes(f) && [this.m.have[f], this.m.need[f], ...Object.values((this.m.made || {})[f] || {})].some((n) => n && this.is(q, n, f));
    // "N2: 4 mol" and "S0 is 4 mol" say nothing about which amount it is.
    return /^\s*(?:the )?S\d+ :\s*Q\d+\s*$/.test(p) && this.m.reactants.includes(f) && this.is(q, this.m.have[f], f);
  }

  conversionTruth(x, found) {
    const { q, f, role } = x;
    const { A, B, nA, nB } = this.m;
    if (role === 'left') return false;
    if (role === 'answer') return this.isAnswer(q, f);
    if (role === 'have' && f !== A) return false;
    if (this.m.eq && (role === 'need' || role === 'use') && !this.isReactant(f)) return false;
    if (this.m.eq && role === 'make' && !this.isProduct(f)) return false;
    if (f !== A && f !== B) return false;
    if (!this.is(q, f === A ? nA : nB, f)) return false;
    // "1 mol O2 makes 6 mol H2O": true amounts, but not of each other.
    return this.bases(x, found).every((b) => b.f === f || !this.m.coef[b.f] || this.inRatio(q, f, b.q, b.f));
  }

  /** 18.02 g/mol, 6.022 × 10^23 per mole. */
  constant(x) {
    const { q, p, at } = x;
    if (q.unit === 'particles/mol') return near(q.v, this.m.k.avogadro, q.err);
    let f = q.subst;
    if (!f) {
      const ids = [...p.matchAll(/[SQ](\d+)/g)].filter((m) => this.items[m[1]] !== q && this.items[m[1]].subst);
      const close = ids.sort((a, b) => Math.abs(a.index - at) - Math.abs(b.index - at))[0];
      f = close ? this.items[close[1]].subst : null;
    }
    return (f ? [f] : this.substances()).some((s) => this.m.k.mass(s) && near(q.v, this.m.k.mass(s), q.err));
  }

  /** "1 mol of H2O is 18.02 g", "one mole holds 6.022 × 10^23 molecules". */
  perMole(x, found) {
    const isOne = (y) => y.q.unit === 'mol' && R.eq(y.q.v, R.ONE) && !y.q.ops;
    const { k } = this.m;
    const size = (y, f) => (y.q.unit === 'g' ? k.mass(f) && near(y.q.v, k.mass(f), y.q.err) : /^(?:particles|molecules|atoms|formula units)$/.test(y.q.unit || '') && near(y.q.v, k.avogadro, y.q.err));
    const mate = found.find((y) => y !== x && y.part === x.part && (isOne(x) !== isOne(y)) && (!x.q.subst || !y.q.subst || x.q.subst === y.q.subst)
      && size(isOne(x) ? y : x, x.q.subst || y.q.subst || x.f || y.f || this.m.A || this.lastSubstance));
    return Boolean(mate);
  }

  // ── Arithmetic in words ──────────────────────────────────────────────────
  /** "Multiply 4 by 3 to get 12", "divide by the molar mass". */
  operations(s) {
    // Only what is left over is found by taking away.
    if (!this.limiting && (/\b(?:subtract\w*|minus|take away)\b/.test(s) || [...s.matchAll(/Q(\d+)/g)].some((m) => / [-−–] /.test(this.items[m[1]].text)))) reject('wrong_operation', this.words(s));
    this.named(s);
    for (const m of s.matchAll(/Q(\d+)/g)) if (/^(?:g|mol)$/.test(this.items[m[1]].unit || '')) this.lastAmount = this.items[m[1]];
    let t = wordArithmetic(s, this.items, this.trace);
    // "multiply by 3 (to get 12 mol H2)"
    t = t.replace(new RegExp(String.raw`\b(multipl|divid)(?:y|ying|ied|es?|ing|ed)\s+(?:(?!by\b)[a-z]+\s+|S\d+\s+){0,6}by\s+(?:(?:the|its|molar|mole|ratio|mass|number|coefficient|avogadro|of|,)\s+)*Q(\d+)(\s*${RESULT}Q(\d+))?`, 'g'), (all, op, a, tail, r, offset, whole) => {
      const x = this.items[a];
      if (x.equal && x.ops) return all;
      if (!lineUses(x, whole.slice(offset + all.length - (tail || '').length), this.items)) reject('unclear_clause', this.words(whole));
      if (x.unit === 'g/mol' || x.unit === 'particles/mol') { if (!this.constant({ q: x, p: all, at: 0 })) reject('wrong_value', x.text); this.direction(op, x.unit, all); } else if (r === undefined && !this.usefulFactor(op === 'multipl', x)) reject('wrong_operation', this.words(all));
      if (r !== undefined) {
        const z = this.items[r];
        const start = this.trace.find((e) => e.role !== 'ratio' && e.role !== 'coefficient' && near(op === 'divid' ? R.div(e.v, x.v) : R.mul(e.v, x.v), z.v, R.add(z.err, R.mul(R.abs(z.v), x.err))));
        if (!start) reject('false_arithmetic', `${x.text}, ${z.text}`);
        Object.assign(z, { ops: 1, equal: true, nums: [...x.nums, ...z.nums] });
      }
      x.done = true;
      return `operation step Q${a} ${tail || ''}`;
    });
    if (/\bmolar mass \* (?:the )?mass\b|\bmass \* (?:the )?molar mass\b|\bmoles? \/ (?:the )?molar mass\b|\bmolar mass \/ (?:the )?mass\b/.test(t)) reject('wrong_operation', this.words(t));
    t = t.replace(/\b(?:multipl|divid)(?:y|ying|e|ing)\s+(?:(?!by\b)[a-zSQ\d]+\s+){0,8}?by\s+(?:(?:the|its|their|each|own|molar|mole|mass|ratio|number|coefficients?|avogadro|of|to(?= (?:the )?S\d)|for|S\d+|product)(?=\s|$)\s*)+/g, 'operation step ');
    return t.replace(/\s+/g, ' ').trim();
  }

  // ── Operations named without a number ────────────────────────────────────
  /** Is "grams to moles" a step of this problem? */
  converts(from, to) {
    const kind = (w) => (/^(?:grams|mass)$/.test(w) ? 'g' : w === 'moles' ? 'mol' : 'p');
    const has = (units) => this.spec.givens.some((g) => units.includes(g.unit));
    const wants = (units) => units.includes(this.spec.target.unit);
    const [a, b] = [kind(from), kind(to)];
    const start = { g: () => has(['g']), p: () => has(PARTICLE_UNITS) };
    const end = { g: () => wants(['g']), p: () => wants(PARTICLE_UNITS) };
    if (a === 'mol') return b !== 'mol' && end[b]();
    return start[a]() && (b === 'mol' || (a !== b && end[b]()));
  }

  /** What a phrase stands for: g, mol, p (particles), M (molar mass), A
   *  (Avogadro), coef, ratio, num, any (it, that, nothing), or null. */
  kindOf(phrase) {
    const w = phrase.trim();
    const ids = [...w.matchAll(/[QS](\d+)/g)].map((m) => this.items[m[1]]);
    const names = [...w.matchAll(/S(\d+)/g)].map((m) => this.items[m[1]].subst);
    if (/^product$|\bof (?:the )?product$/.test(w) && this.limiting && this.m.products.length === 1) names.push(this.m.products[0]);
    const q = /Q(\d+)/.exec(w);
    if (/\bmolar mass\b|\bgrams per\b|\bmass of (?:one|a) mole\b/.test(w)) return { kind: 'M', f: names[0] || null };
    if (/\bavogadro\b/.test(w)) return { kind: 'A' };
    if (/\bratio\b/.test(w)) return { kind: 'ratio', names };
    if (/\bcoefficients?\b/.test(w)) return { kind: 'coef', f: names[0] || null, own: /\bcoefficients\b|\b(?:its|their|own)\b/.test(w) };
    if (q) {
      const x = this.items[q[1]];
      const kind = { g: 'g', mol: 'mol', 'g/mol': 'M', 'particles/mol': 'A' }[x.unit] || (PARTICLE_UNITS.includes(x.unit) ? 'p' : 'num');
      return { kind, f: x.subst || names[0] || null, q: x };
    }
    if (/\bnumber of (?:atoms|molecules)\b/.test(w)) return { kind: names.length ? null : 'p' };
    if (/\bmol(?:es?)?\b/.test(w)) return { kind: 'mol', f: names[0] || null };
    if (/\b(?:mass|grams?)\b/.test(w)) return { kind: 'g', f: names[0] || null };
    if (/\b(?:molecules|atoms|particles)\b/.test(w)) return { kind: 'p', f: names[0] || null };
    if (!w || /^(?:(?:it|that|this|them|the result|the answer|each|each amount|both|both amounts|the amounts?|each number|step|operation)\s*)+$/.test(w)) return { kind: 'any', f: null };
    return ids.length === 1 && /^(?:the )?S\d+$/.test(w) ? { kind: 'any', f: names[0] } : { kind: null };
  }

  /**
   * Every "divide / multiply (X) by Y" and "X divided by Y", with or without
   * a number: grams go to moles by dividing by the molar mass, moles to grams
   * by multiplying, and the coefficient you go TO is on top. What can't be
   * read is refused.
   */
  named(s) {
    const END = String.raw`(?=\s*(?:[,;:=/*]|$|\b(?:to (?:get|find|give|make)|and|so|that|then|which|gives?|giving|you get|is|for|(?:first|next))\b))`;
    const VERBS = [
      [String.raw`\b(multipl|divid)(?:y|ies|ying|e|es|ing)\s+(?!by\b)((?:(?!by\b|and\b|or\b)(?:[a-z]+|[QS]\d+)\s+){1,8}?)by\s+(.+?)${END}`, 0],
      [String.raw`\b(multipl|divid)(?:y|ies|ying|e|es|ing)\s+()by\s+(.+?)${END}`, 0],
      [String.raw`((?:(?:[a-z]+|[QS]\d+)\s+){1,6}?)(divided by|multiplied by|times(?! as\b)|\/|\*)\s+(.+?)${END}`, 1],
    ];
    for (const [re, passive] of VERBS) {
      for (const m of s.matchAll(new RegExp(re, 'g'))) {
        const divide = /^(?:divid|\/)/.test(passive ? m[2] : m[1]);
        const before = (passive ? m[1] : m[2]).replace(/^.*\b(?:=|is|are|equals?|so|and|then|the number is)\s+/, '');
        if (/^step|^operation/.test(m[3])) continue;
        this.operate(divide, this.kindOf(before), this.kindOf(m[3]), s.slice(m.index + m[0].length), m[0], s.slice(0, m.index));
      }
    }
  }

  operate(divide, x, y, rest, all, lead) {
    const bad = (rule = 'wrong_operation') => reject(rule, this.words(all));
    if (y.kind === 'num' || (y.kind && y.q && y.kind !== 'M' && y.kind !== 'A' && x.kind === 'num')) return; // numbers: worked out in operations()
    if (!x.kind || !y.kind) bad('unclear_clause');
    // The result: "to get 18.02 g H2O", "gives moles".
    const said = /^\s*,?\s*(?:(?:and|so|then|to|which|that|this|you|we|it|will|gets?|find|gives?|giving|makes?|is|=|:|,|the|number|of|a|an|about)\s+)*(Q\d+|moles?|mol|grams?|mass|molecules|atoms|particles)\b/.exec(rest);
    let out = said ? this.kindOf(said[1]) : null;
    if (out && /^(?:M|A|num)$/.test(out.kind)) out = null; // "by Avogadro's number, 6.022 × 10^23"
    const goal = this.spec.target;
    if (y.kind === 'coef' || y.kind === 'ratio' || x.kind === 'coef' || x.kind === 'ratio') return void this.byCoefficient(divide, x, y, out, bad);
    const table = divide ? { gM: 'mol', pA: 'mol' } : { molM: 'g', Mmol: 'g', molA: 'p', Amol: 'p' };
    let from = x.kind;
    if (from === 'any' || from === 'num') {
      if (y.kind !== 'M' && y.kind !== 'A') bad();
      from = divide ? (y.kind === 'M' ? 'g' : 'p') : 'mol';
      // "0.500 mol O2 makes 1.00 mol H2O. Divide by …" starts from moles.
      const near = [...lead.matchAll(/Q(\d+)/g)].map((m) => this.items[m[1]]).filter((q) => q.unit === 'g' || q.unit === 'mol').pop() || this.lastAmount;
      if (x.kind === 'any' && near && y.kind === 'M' && (near.unit === 'g' ? 'g' : 'mol') !== from && !(near.unit === 'mol' && R.eq(near.v, R.ONE))) bad();
    }
    const result = table[from + y.kind];
    if (!result || (out && out.kind !== result)) bad();
    const start = divide ? this.spec.givens.some((g) => (y.kind === 'A' ? PARTICLE_UNITS : ['g']).includes(g.unit)) : (result === 'g' ? goal.unit === 'g' : PARTICLE_UNITS.includes(goal.unit));
    if (!start) bad();
    // Whose molar mass: of what is weighed at that end.
    const f = y.f || x.f;
    if (y.f && ((x.f && x.f !== y.f) || (out && out.f && out.f !== y.f))) bad();
    if (f && (y.kind === 'M' || x.kind === 'M')) {
      const ends = divide ? this.spec.givens.filter((g) => g.unit === 'g').map((g) => g.substance) : [goal.substance];
      if (!ends.includes(f)) bad();
    }
  }

  byCoefficient(divide, x, y, out, bad) {
    const { A, B } = this.m;
    if (x.kind === 'coef' && y.kind === 'coef') { if (!divide || this.limiting || x.f !== B || y.f !== A) bad(); return; }
    if (y.kind === 'ratio') {
      if (!y.names.length) return;
      const [top, bottom] = divide ? [...y.names].reverse() : y.names;
      if (!bottom || y.names.length !== 2 || (this.limiting ? !(x.f === bottom || (out && out.f === top)) : top !== B || bottom !== A)) bad();
      return;
    }
    if (y.kind !== 'coef' || !/^(?:mol|any|num)$/.test(x.kind)) bad();
    if (out && out.kind === 'g') bad();
    if (!y.f) { if (!(divide && y.own)) bad('unclear_clause'); return; }
    if (this.limiting) {
      const ok = divide ? this.m.reactants.includes(y.f) && (x.f ? x.f === y.f : true) : (out && out.f ? out.f === y.f : Boolean(x.f) && x.f !== y.f);
      if (!ok) bad();
    } else if (A === B || y.f !== (divide ? A : B)) bad();
  }

  /** "Because there are fewer moles of it", "it has the smaller coefficient",
   *  "the excess reactant decides": the usual wrong ideas about limiting. */
  reasons(s) {
    if (!this.limiting) return;
    const bad = (rule = 'false_rule') => reject(rule, this.words(s));
    if (/\b(?:excess|leftover|remaining|other) (?:reactant|reagent|one)\b(?: \w+){0,2} (?:decides?|determines?|controls?|sets|limits?|runs? out|gets? used up|is used up)\b/.test(s)) bad();
    if (/\blimiting (?:reactant|reagent)\b(?: (?!and\b|so\b|S\d)\w+){0,4} (?:left over|leftover|in excess|remains?|remaining)\b/.test(s)) bad();
    if (/\b(?:small|big|larg|low|high|great)(?:er|est) (?:coefficient|molar mass|mass|formula)\b/.test(s)) bad();
    // "fewer moles of Ca than O2", against what is there.
    for (const m of s.matchAll(/\b(less|fewer|more)\s+(?:(moles?|mol|grams?|mass)\s+)?(?:of\s+)?(?:the\s+)?S(\d+)\s+than\s+(?:(?:moles?|mol|grams?|of|the|there is|there are)\s+)*S(\d+)(?!\s+(?:needs?|requires?|does|could|can|would|makes?))/g)) {
      const { have, k } = this.m;
      const [f, g] = [this.items[m[3]].subst, this.items[m[4]].subst];
      if (!have[f] || !have[g]) continue; // products: comparisons()
      const size = (h) => (/^(?:gram|mass)/.test(m[2] || '') ? R.mul(have[h], k.mass(h)) : have[h]);
      const c = R.cmp(size(f), size(g));
      if (m[1] === 'more' ? c <= 0 : c >= 0) bad('false_comparison');
    }
    // "7 mol NO needs 3.5 mol O2. You have less than that."
    const that = /\bhave (more|less|fewer) than (?:that|this)\b/.exec(s);
    if (that) {
      const here = [...s.slice(0, that.index).matchAll(/Q(\d+)/g)].map((m) => this.items[m[1]]);
      const q = (here.length ? here : this.beforeItems || []).filter((x) => x.subst && x.unit === 'mol').pop();
      const have = q && this.m.have[q.subst];
      if (!have || (that[1] === 'more' ? R.cmp(have, q.v) <= 0 : R.cmp(have, q.v) >= 0)) bad('false_comparison');
    }
    // "3 mol O2 is less than 5 mol Ca": the two amounts say nothing until each
    // is set against what the other needs.
    const [a, b] = this.m.reactants;
    const { have } = this.m;
    if (/\b(?:so|because|since|therefore|that means|which means)\b/.test(s)) {
      for (const [q, r] of [...s.matchAll(/Q(\d+)/g)].map((m) => this.items[m[1]]).filter((q) => q.compared).map((q) => [q, q.compared])) {
        if (q.unit !== 'g' && this.is(q, have[a], a) && this.is(r, have[b], b) && q.subst && r.subst && !this.comparable({ ...q, v: q.v }, r)) bad();
      }
    }
    if (!LIMIT_RE.test(s)) return;
    const before = this.before || '';
    const fair = FAIR_RE.test(s) || (/\bthan (?:that|this)\b/.test(s) && /\b(?:needs?|requires?|uses?)\b/.test(before)) || (/\b(?:smaller|lower) (?:amount|number|one)(?: of (?:product|S\d+))? is Q\d/.test(s) && /\b(?:makes?|gives?|forms?|produces?)\b/.test(before));
    if (SIZE_RE.test(s.replace(/\b(?:no|any) (?:more|longer)\b/g, '')) && !fair) {
      // "3 is less than 4" is fine for the two shares, not for the two amounts.
      const pairs = [...s.matchAll(/Q(\d+)/g)].map((m) => this.items[m[1]]).filter((q) => q.compared);
      if (!pairs.length || pairs.some((q) => !this.comparable(q, q.compared))) bad();
    }
    if (/\bonly\b[^,;]*Q\d/.test(s) && !fair && !FAIR_RE.test(before) && /\b(?:because|since|as)\b/.test(s)) bad();
  }

  /** Times the coefficient you go to, divided by the one you come from. */
  usefulFactor(times, x) {
    const { coef, A, B } = this.m;
    if (!coef) return false;
    const is = (v) => near(x.v, v, x.err);
    if (this.limiting) return Object.values(coef).some(is) || (times && Object.values(coef).some((c) => Object.values(coef).some((d) => is(R.div(c, d)))));
    return A !== B && (times ? is(coef[B]) || is(R.div(coef[B], coef[A])) : is(coef[A]) || is(R.div(coef[A], coef[B])));
  }

  /** Grams → moles divides by the molar mass; moles → grams multiplies. */
  direction(op, unit, found) {
    const u = unit === 'g/mol' ? ['g'] : ['particles', 'molecules', 'atoms', 'formula units'];
    const ok = op === 'divid' ? this.spec.givens.some((g) => u.includes(g.unit)) : u.includes(this.spec.target.unit);
    if (!ok) reject('wrong_operation', found.replace(/[QS](\d+)/g, (_, n) => this.items[n].text || this.items[n].subst));
  }

  // ── Ratios, comparisons, words without numbers ───────────────────────────
  ratios(s) {
    const { coef } = this.m;
    const pairOk = (p, q, f, g) => coef && coef[f] && coef[g] && R.eq(R.mul(p.v, coef[g]), R.mul(q.v, coef[f]));
    const done = (...qs) => { for (const q of qs) q.done = true; };
    for (const m of s.matchAll(/Q(\d+)\s*(?::|to)\s*Q(\d+)(?:\s*(?::|to)\s*Q(\d+))?/g)) {
      const [p, q, r] = [m[1], m[2], m[3]].map((n) => n && this.items[n]);
      if (!/\bratio\b/.test(s) && m[0].includes('to')) continue;
      if ([p, q].some((x) => x.ops || (x.unit && x.unit !== 'mol')) || p.unit !== q.unit) continue;
      if (r) {
        const c = this.m.eq && [...this.m.eq.left, ...this.m.eq.right].map((t) => R.int(t.coef));
        if (!c || c.length !== 3 || ![p, q, r].every((x, i) => R.eq(x.v, c[i]))) reject('wrong_ratio', m[0]);
        done(p, q, r); continue;
      }
      let [f, g] = [p.subst, q.subst];
      if (!f && !g) {
        const names = [...s.slice(0, m.index).matchAll(/S(\d+)/g)].map((x) => this.items[x[1]].subst).slice(-2);
        const behind = [...s.slice(m.index + m[0].length).matchAll(/S(\d+)/g)].map((x) => this.items[x[1]].subst).slice(0, 2);
        [f, g] = names.length === 2 ? names : behind.length === 2 ? behind : [null, null];
      }
      const all = coef ? Object.keys(coef) : [];
      const ok = f && g ? pairOk(p, q, f, g) : all.some((a) => all.some((b) => a !== b && pairOk(p, q, a, b)));
      if (!ok) reject('wrong_ratio', `${p.text} to ${q.text}`);
      done(p, q);
    }
    // "nitrogen needs 3 times as much hydrogen"
    for (const m of s.matchAll(/S(\d+) (?:needs|requires|takes) Q(\d+) times as (?:many|much)\s+(?:(?:moles?|of)\s+)*S(\d+)(?!\s+(?:as|than))/g)) {
      if (!pairOk(this.items[m[2]], { v: R.ONE }, this.items[m[3]].subst, this.items[m[1]].subst)) reject('wrong_ratio', this.words(m[0]));
      done(this.items[m[2]]);
    }
    for (const m of s.matchAll(/\b(half|twice|double|triple|Q(\d+) times) (?:as (?:many|much)|the (?:number|amount|moles) of)\s+(?:(?:moles?|mol|molecules|of|the)\s+)*S(\d+)\s+(?:as|of|than)\s+(?:(?:there is|there are|moles?|mol|of|the)\s+)*S(\d+)/g)) {
      const n = m[2] ? this.items[m[2]] : { v: TIMES[m[1]] };
      const [f, g] = [this.items[m[3]].subst, this.items[m[4]].subst];
      if (!pairOk(n, { v: R.ONE }, f, g)) reject('wrong_ratio', m[0]);
      if (m[2]) done(n);
    }
    // "O2 needs twice as many moles of NO": NO per O2.
    let named = 0;
    for (const m of s.matchAll(/S(\d+)\s+(?:needs|requires|takes|makes|gives|produces|forms)\s+(half|twice|double|triple) (?:as (?:many|much)|the (?:number|amount|moles) of)\s+(?:(?:moles?|mol|of|the)\s+)*S(\d+)(?!\s+(?:as|of|than))/g)) {
      if (!pairOk({ v: TIMES[m[2]] }, { v: R.ONE }, this.items[m[3]].subst, this.items[m[1]].subst)) reject('wrong_ratio', this.words(m[0]));
      named++;
    }
    if ((s.match(/\b(?:half|twice|double|triple)\b/g) || []).length - named > (s.match(/\b(?:half|twice|double|triple) (?:as (?:many|much)|the (?:number|amount|moles) of)\s+(?:(?:moles?|mol|molecules|of|the)\s+)*S\d+\s+(?:as|of|than)\s+(?:(?:there is|there are|moles?|mol|of|the)\s+)*S\d+/g) || []).length) reject('unreadable_number', 'twice');
    // "The coefficients are 1, 3 and 2"
    const list = /\bcoefficients?\b[^Q]*Q(\d+)\s*,\s*Q(\d+)\s*,?\s*(?:and )?\s*Q(\d+)/.exec(s);
    if (list && this.m.eq) {
      const c = [...this.m.eq.left, ...this.m.eq.right].map((t) => R.int(t.coef));
      const qs = list.slice(1, 4).map((n) => this.items[n]);
      if (c.length !== 3 || !qs.every((q, i) => R.eq(q.v, c[i]))) reject('wrong_ratio', qs.map((q) => q.text).join(', '));
      done(...qs);
    }
  }

  comparisons(s) {
    comparisons(s, this.items, (word, l, side) => {
      const f = l ? l.subst || this.lastOf(s, l) : null;
      const n = f && this.limiting ? (word === 'need' ? this.m.need[f] : this.m.have[f]) : null;
      return n ? { v: n, err: R.ZERO, unit: l.unit && 'mol', side } : null;
    }, this.lastItem);
    const all = [...s.matchAll(/Q(\d+)/g)];
    if (all.length) this.lastItem = this.items[all[all.length - 1][1]];
    // "You have less H2 than you need", "N2 makes more NH3 than H2 does"
    for (const m of s.matchAll(/\b(less|fewer|more)\s+(?:(?:moles?|mol|of|the)\s+)*S(\d+)\s+than\s+(?:(?:what|the|amount|that|you|we|it|is|are|S\d+)\s+)*(needs?|needed|required|requires?|available|have)\b/g)) {
      const f = this.items[m[2]].subst;
      if (!this.limiting || !this.m.reactants.includes(f)) reject('unclear_clause', m[0]);
      const less = m[1] !== 'more';
      const haveLess = R.cmp(this.m.have[f], this.m.need[f]) < 0;
      const saysNeed = /\bneeds?\b|\brequires?\b/.test(s.slice(0, m.index)) && /available|have/.test(m[3]);
      if ((saysNeed ? !less : less) !== haveLess) reject('false_comparison', this.words(m[0]));
    }
    for (const m of s.matchAll(new RegExp(String.raw`S(\d+)\s+(?:(?:can|could|would|will|only|alone)\s+)*(?:gives?|${MAKES})\s+(?:the )?(less|fewer|smaller|least|smallest|more|most|larger|greater)\b`, 'g'))) {
      if (!this.limiting) continue;
      const f = this.items[m[1]].subst;
      if (this.m.reactants.includes(f) && (/^(?:less|fewer|smaller|least|smallest)$/.test(m[2]) ? this.m.limiting : this.m.excess) !== f) reject('false_comparison', this.words(m[0]));
    }
  }
  words(t) { return t.replace(/[QSE](\d+)/g, (_, n) => this.items[n].text || this.items[n].subst); }
  lastOf(s, item) {
    const k = s.indexOf(`Q${this.items.indexOf(item)}`);
    return [...s.slice(0, k).matchAll(/[QS](\d+)/g)].map((m) => this.items[m[1]].subst).filter(Boolean).pop() || this.lastSubstance;
  }

  negation(p) {
    if (!NEGATION_RE.test(p)) return;
    const qs = [...p.matchAll(/Q(\d+)/g)].map((m) => this.items[m[1]]);
    if (!qs.length) return;
    const lack = /\b(?:do|does|did) not (?:actually )?have (?:the |all )?(?:of )?Q(\d+)/.exec(p);
    if (lack && this.limiting && qs.length === 1) {
      const f = qs[0].subst || this.lastOf(this.parts.join(' , '), qs[0]);
      if (f && this.is(qs[0], this.m.need[f], f) && R.cmp(this.m.need[f], this.m.have[f]) > 0) { qs[0].done = true; return; }
    }
    if (/\bnot (?:nearly |quite )?enough\b/.test(p) || /\bis not (?:less|more|fewer|greater|smaller|larger)\b/.test(p)) return;
    reject('negated_claim', this.words(p));
  }

  /** Limiting, excess, enough, used up: claims about a substance by name. */
  qualitative(p, n, text) {
    const said = /\banswer (?:is|:|=) (?:therefore |the )*S(\d+)\b/.exec(p);
    if (said && this.spec.target.quantity === 'limiting' && this.items[said[1]].subst !== this.m.limiting) reject('wrong_answer', this.words(p));
    const limit = LIMIT_RE.test(p);
    const enough = /\benough\b|\bplenty of\b/.test(p);
    const excess = !limit && EXCESS_RE.test(p);
    if (/\b(?:fewer|less|least|fewest|smallest|smaller|lower)\s+(?:(?:number|amount|of|the)\s+)*(?:moles|mol|grams|mass|reactant)\b/.test(text) && LIMIT_RE.test(text) && !/\b(?:product|coefficient|coefficients|ratio|needed|need|needs|makes?|per|divid\w*|than)\b/.test(text) && !/S\d/.test(p.replace(LIMIT_RE, ''))) reject('false_rule', this.words(text));
    if (this.limiting && (/\b(?:neither|both|everything|no limiting)\b/.test(p) && (limit || /\breacts?\b|\buses?\b|\bused\b/.test(p)) && !/Q\d/.test(p) || /\bnothing\b.*\bleft\b/.test(p))) reject('wrong_limiting_reactant', this.words(p));
    if (this.limiting && ALL_GONE_RE.test(p) && !HYPOTHETICAL_RE.test(p)) this.allGone(p);
    if (!limit && !enough && !excess) {
      // "All of the N2 reacts" as a fact.
      const all = /\ball (?:of )?(?:the )?(S\d+|Q\d+) (?:reacts|is used|gets used|is consumed)/.exec(p);
      if (all && this.limiting && !HYPOTHETICAL_RE.test(text)) {
        const x = this.items[all[1].slice(1)];
        const f = x.subst || this.lastOf(this.parts.join(' , '), x);
        if (!f) reject('unclear_clause', this.words(p));
        this.claim('limiting', f, false, p);
      }
      return;
    }
    if (!this.limiting) {
      if (limit || excess) { if (/S\d/.test(p) && !/\bexcess\b/.test(p)) reject('unclear_clause', this.words(p)); }
      return;
    }
    if (/\bif\b/.test(p) && limit) reject('unclear_clause', this.words(p));
    const no = (p.match(/\b(?:not|never|no longer|no)\b/g) || []).length % 2 === 1 || /\bneither\b/.test(p);
    const f = this.aboutWhom(p, n, limit, excess);
    if (!f) return;
    this.claim(limit ? 'limiting' : 'excess', f, no, p);
  }

  /** Only the limiting reactant reacts completely; the other one does in the
   *  amount the ratio gives it ("3 mol N2 and 9 mol H2 react completely"). */
  allGone(p) {
    const { excess: X, need, reactants } = this.m;
    const verb = ALL_GONE_RE.exec(p);
    const said = [...p.slice(0, verb.index).matchAll(/[SQ](\d+)/g)].map((m) => this.items[m[1]]);
    // "4 mol N2 reacts completely with 12 mol H2" says what it takes.
    if (said.length < 2 && /^\s*(?:up )?with\b[^,;]*Q\d/.test(p.slice(verb.index + verb[0].length))) return;
    const about = said.length ? said : [...p.matchAll(/[SQ](\d+)/g)].map((m) => this.items[m[1]]);
    if (!said.length && !about.length && /\b(?:both|they|reactants|everything)\b/.test(p)) reject('wrong_limiting_reactant', this.words(p));
    for (const x of about) {
      const f = x.subst || (reactants.includes(this.lastOf(this.parts.join(' , '), x)) ? this.lastOf(this.parts.join(' , '), x) : null);
      if (f === X && !(x.nums && this.is(x, need[X], X))) reject('wrong_limiting_reactant', this.words(p));
    }
  }

  aboutWhom(p, n, limit, excess) {
    const name = (id) => this.items[id].subst;
    const cue = limit ? LIMIT_RE.exec(p) : excess ? EXCESS_RE.exec(p) : /\benough\b|\bplenty of\b/.exec(p);
    const tail = p.slice(cue.index + cue[0].length);
    // "the limiting reactant is H2", "runs out of H2", "excess N2", "enough H2"
    const after = /^\s*(?:(?:reactant|reagent|one|first|here|of|the|is|must be|has to be|will be|:|=|not|therefore|then|when|once|as soon as|all|moles?|mol|over|in|this|reaction|problem|case|by|amount)\s+)*(?:S|Q)(\d+)/.exec(tail);
    if (after && name(after[1]) && this.m.reactants.includes(name(after[1]))) return name(after[1]);
    const before = [...p.slice(0, cue.index).matchAll(/[SQ](\d+)/g)].map((m) => name(m[1])).filter((f) => this.m.reactants.includes(f));
    if (before.length) return new Set(before).size === 1 || !/\band\b/.test(p) ? before[limit || !/^.*Q\d+/.test(p) ? before.length - 1 : 0] : reject('unclear_clause', this.words(p));
    // "so it runs out first"
    if (/\b(?:it|that|this|which)\b/.test(p.slice(0, cue.index)) || /^(?:so|making|which|and)\b/.test(p)) {
      const said = this.parts.slice(0, n).join(' ');
      const back = [...said.matchAll(/[SQ](\d+)/g)].map((m) => name(m[1])).filter((f) => this.m.reactants.includes(f));
      return back.pop() || (/\bit\b|\bthis\b|\bthat\b/.test(p) && this.m.reactants.includes(this.lastSubstance) ? this.lastSubstance : null);
    }
    return null;
  }

  claim(kind, f, negated, p) {
    if (!this.m.reactants.includes(f)) return;
    const isLimiting = f === this.m.limiting;
    if ((kind === 'limiting') === (isLimiting !== negated)) return;
    reject(kind === 'limiting' ? 'wrong_limiting_reactant' : 'wrong_excess', this.words(p));
  }

  finish() {
    if (this.madeOther && !this.madeReal && this.spec.target.quantity === 'produced') reject('wrong_answer', 'only the amount the other reactant could make is stated');
  }
}

module.exports = { ChemAudit };
