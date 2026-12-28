'use strict';

/**
 * Spec R2 fixes, pass 2: is the model's spec really the question the student
 * reads? The computed answer is only worth trusting if it is, so anything that
 * can't be tied to the question's own words fails (the item then goes out as
 * "AI-written, not checked", or is written again).
 *
 *   validateSpec(spec, questionText) → { ok: true, spec } | { ok: false, rule, found? }
 *
 * rules: shape, equation (unreadable), unbalanced, equation_mismatch,
 *   givens (wrong set for this kind), given_missing (a given isn't in the
 *   question with that number, unit and substance), extra_number (the question
 *   states a number the spec lacks), molar_mass, target (not what is asked),
 *   method (percent wording doesn't fit the method), tie, unreadable.
 */

const R = require('./rational');
const chem = require('./chemistry');
const { parseSides } = require('./linear');
const { readSpec } = require('./read');
const { isParticle, amounts, limitingModel, percentTarget } = require('./solve');
const { Reject, reject, normalize, sentences, reactionAt, near } = require('./text');

const ASKS_RE = /\b(?:what|how|which|find|calculate|determine|compute|solve|identify|work out)\b/;
const UNIT_WORDS = { mol: 'moles?|mol|amount', g: 'grams?|g|mass', particles: 'particles?', molecules: 'molecules?', atoms: 'atoms?', 'formula units': 'units' };

// A change to the amounts that the spec has no place for ("then twice as much is pumped in").
const TWIST_RE = /\b(?:twice|doubl\w*|tripl\w*|halv\w*|half|another|additional|extra|more|less|fewer|then|later|again|instead|remov\w*|leak\w*|escap\w*|actual|percent\w*)\b/;
const CONDITION_RE = /\b(?:if|assum(?:e|es|ing)|suppos(?:e|ing)|imagine|provided|unless|when|once|until|given that)\b([^.,;?]*)/g;

/** Does a limiting reactant question ask about the two amounts as they are? */
function plainSetup(q, eq, quantity) {
  const text = q.text.toLowerCase();
  if (TWIST_RE.test(text) || /\b(?:enough|plenty|unlimited|all)\b/.test(text)) return false;
  const asks = q.asks.toLowerCase();
  // The excess reactant may be named only where what is left of it is asked.
  if (/\bexcess\b/.test(quantity === 'left_over' ? text.replace(/\bexcess (?:reactant|reagent)\b|\bin excess\b/g, '') : text)) return false;
  if (/\b(?:not|never|neither|isn't|doesn't|won't)\b/.test(asks)) return false;
  if (quantity === 'limiting' && /\b(?:how (?:many|much)|left\w*|remain\w*|(?:what|which) products?)\b/.test(asks)) return false;
  // "How much could the N2 make?" is about one reactant alone.
  if (quantity === 'produced' && eq.left.filter((x) => ` ${q.asks} `.includes(` ${x.formula} `)).length === 1) return false;
  return [...q.text.matchAll(CONDITION_RE)].every(([, said]) => /#\d/.test(said) || /\b(?:complet\w*|finish\w*|over|ends?|stops?|done)\b/.test(said)
    || /^ (?:they|these|the two|both)\b[^.]*\breact/.test(said) || eq.left.every((x) => said.includes(x.formula)));
}

/** The question as plain words, with "#0" for its first number and so on. */
function read(question, ctx) {
  const nums = [];
  const reactions = [];
  const lines = sentences(question, ctx).map((toks) => {
    const out = [];
    let subst = null;
    for (let i = 0; i < toks.length; i++) {
      const rx = ctx.chemistry && reactionAt(toks, i);
      if (rx) { reactions.push(rx.eq); out.push('REACTION'); i = rx.next - 1; continue; }
      const t = toks[i];
      if (t.t === 'num') {
        // "nitrogen (4 mol)"
        const inBrackets = toks[i - 1] && toks[i - 1].op === '(' && toks[i - 2] && toks[i - 2].t === 'subst';
        nums.push({ ...t, subst: t.subst || (inBrackets ? toks[i - 2].f : null), near: t.subst || subst });
        out.push(`#${nums.length - 1}`);
        if (t.subst) subst = t.subst;
      } else if (t.t === 'subst') { subst = t.f; out.push(t.f); } else out.push(t.w || t.op || t.p || (t.t === 'var' ? 'VAR' : ''));
    }
    const s = out.join(' ').replace(/\s+/g, ' ').trim();
    return { s, asks: Boolean(toks.question) || ASKS_RE.test(s.toLowerCase()) };
  });
  return { nums, reactions, lines, text: lines.map((l) => l.s).join(' . '), asks: lines.filter((l) => l.asks).map((l) => l.s).join(' . ') };
}

/** Pairs every number in the question with one given, both ways. */
function matchNumbers(nums, givens, same) {
  const left = [...givens];
  for (const n of nums) {
    const i = left.findIndex((g) => R.eq(g.value, n.value) && same(n, g));
    if (i < 0) reject(givens.some((g) => R.eq(g.value, n.value)) ? 'given_missing' : 'extra_number', n.text);
    n.given = left[i];
    left.splice(i, 1);
  }
  if (left.length) reject('given_missing', left[0].quantity);
}

function checkChemistry(spec, question) {
  const limiting = spec.kind === 'limiting_reactant';
  const eq = spec.equation ? chem.parseEquation(spec.equation) : null;
  if (spec.equation && !eq) reject('equation', spec.equation);
  if (eq && !eq.balanced) reject('unbalanced', spec.equation);
  const have = amounts(spec);
  const { target } = spec;
  const species = eq ? [...eq.left, ...eq.right].map((x) => x.formula) : [have[0] && have[0].substance];
  for (const g of spec.givens) {
    if (g.unit === 'particles/mol') { if (!near(g.value, R.parse(chem.AVOGADRO), R.parse('0.01e23'))) reject('molar_mass', g.quantity); continue; }
    if (!g.substance || !species.includes(g.substance) || !chem.atomsOf(g.substance)) reject('givens', g.substance);
    if (g.unit === 'g/mol') { const m = chem.molarMass(g.substance); if (!near(g.value, m, R.mul(m, R.parse('0.01')))) reject('molar_mass', g.quantity); } else if (!have.includes(g)) reject('givens', g.quantity);
    if (isParticle(g.unit) && g.unit !== 'particles' && g.unit !== chem.particleWord(g.substance)) reject('givens', g.unit);
  }
  if (limiting) {
    if (!eq) reject('equation');
    if (eq.left.length !== 2 || have.length !== 2 || new Set(have.map((g) => g.substance)).size !== 2 || !have.every((g) => eq.left.some((x) => x.formula === g.substance) && !isParticle(g.unit))) reject('givens');
    const ok = { limiting: () => true, produced: () => eq.right.some((x) => x.formula === target.substance), left_over: () => eq.left.some((x) => x.formula === target.substance) }[target.quantity];
    if (!ok || !ok() || (target.quantity !== 'limiting' && target.unit !== 'mol' && target.unit !== 'g')) reject('target');
    const m = limitingModel(spec);
    if (m.tie) reject('tie');
    if (target.quantity === 'left_over' && target.substance !== m.excess) reject('target', target.substance);
  } else {
    if (have.length !== 1) reject('givens');
    const [g] = have;
    if (target.quantity !== 'amount' || !target.substance || !(target.unit === 'mol' || target.unit === 'g' || isParticle(target.unit))) reject('target');
    if (isParticle(target.unit) && target.unit !== 'particles' && target.unit !== chem.particleWord(target.substance)) reject('target', target.unit);
    if (target.substance === g.substance ? target.unit === g.unit : !eq || !species.includes(target.substance)) reject(eq ? 'target' : 'equation');
  }

  const ctx = { chemistry: true, formulas: species, alias: {} };
  const q = read(question, ctx);
  for (const rx of q.reactions) {
    const written = chem.parseEquation(chem.equationText(rx)) || { balanced: false };
    const key = (side) => side.map((x) => x.formula).sort().join();
    if (!eq || key(rx.left) !== key(eq.left) || key(rx.right) !== key(eq.right) || ((written.balanced || [...rx.left, ...rx.right].some((x) => x.coef > 1)) && !chem.sameEquation(rx, eq))) reject('equation_mismatch', chem.equationText(rx));
  }
  // With no equation in the question, its substances must at least all be
  // named there, and be few enough that only one balance is possible.
  const crossing = limiting || target.substance !== have[0].substance;
  if (crossing && !q.reactions.length) {
    const named = new Set([...species].filter((f) => new RegExp(`(?:^| )${f.replace(/[()]/g, '\\$&')}(?: |$)`).test(q.text) || q.nums.some((n) => n.subst === f)));
    if (species.length > 3 || named.size !== species.length) reject('equation_mismatch', 'not in the question');
  }
  matchNumbers(q.nums, spec.givens, (n, g) => (n.unit === g.unit) && (g.unit === 'particles/mol' || n.subst === g.substance || (g.unit === 'g/mol' && !n.subst && (n.near === g.substance || spec.givens.filter((x) => x.unit === 'g/mol').length === 1))));

  if (limiting && !plainSetup(q, eq, target.quantity)) reject('target');
  if (target.quantity === 'limiting') { if (!/\blimit(?:ing|s)?\b|\bruns? out\b|\bused up first\b/.test(q.asks)) reject('target'); return; }
  const unit = UNIT_WORDS[target.unit];
  const f = target.substance.replace(/[()]/g, '\\$&');
  const gone = /\b(?:left|leftover|remains?|remaining|excess|unreacted|unused)\b/;
  if (target.quantity === 'left_over') {
    if (!gone.test(q.asks) || !new RegExp(`\\b(?:${unit}|much)\\b`).test(q.asks) || (target.unit === 'g' && !new RegExp(`\\b(?:${unit})\\b`).test(q.asks))) reject('target');
    return;
  }
  const close = new RegExp(`\\b(?:${unit})(?: [a-z]+){0,4} ${f}(?: |$)|\\bhow much ${f} .*\\b(?:${unit})\\b`);
  const same = !limiting && target.substance === have[0].substance;
  if (same ? !new RegExp(`\\b(?:${unit})\\b`).test(q.asks) : !close.test(q.asks)) reject('target', target.substance);
}

/** The equation as the question writes it, cut out of the text. */
function findEquation(text, variable) {
  const ok = new RegExp(`[\\d.+\\-*/() ${variable}${variable.toUpperCase()}]`);
  const found = [];
  let rest = text;
  for (let i = text.indexOf('='); i >= 0; i = text.indexOf('=', i + 1)) {
    let [a, b] = [i, i + 1];
    while (a > 0 && ok.test(text[a - 1])) a--;
    while (b < text.length && ok.test(text[b])) b++;
    const right = text.slice(i + 1, b).replace(/[.\s]+$/, '');
    const words = text.slice(a, i).trimStart().split(' ');
    let hit = null;
    for (let k = 0; k < words.length && !hit; k++) { const left = words.slice(k).join(' '); hit = parseSides(`${left}=${right}`) && { sides: parseSides(`${left}=${right}`), raw: `${left}=${text.slice(i + 1, i + 1 + right.length)}` }; }
    if (!hit) reject('equation_mismatch', text.slice(a, b));
    found.push(hit.sides);
    rest = rest.replace(hit.raw, ' EQUATION ');
  }
  return { found, rest };
}

// findEquation's EQUATION reads as the word "equation" here.
const EQ = '(?:(?:the|this) )?(?:linear )?equation(?: equation)?';
const ASK_VAR_RE = new RegExp(String.raw`^(?:(?:if|given(?: that)?|when|for|in|using|from) (?:${EQ}) )?(?:then )?(?:${[
  String.raw`solve(?: (?:${EQ}))?(?: for VAR)?(?: (?:in )?(?:${EQ}))?`,
  String.raw`(?:what is|find|determine|calculate|compute|work out|give) (?:the )?(?:exact )?(?:value of )?VAR`,
  String.raw`what (?:does|must|should) VAR (?:equal|be)`,
  String.raw`(?:what|which) (?:value|number) (?:of|for) VAR (?:makes|solves|satisfies) (?:${EQ})(?: true)?`,
  String.raw`(?:what is|find) the solution (?:to|of|for) (?:${EQ})`,
].join('|')})(?: (?:if|when|in|given(?: that)?|where|from|(?:that )?(?:makes|solves|satisfies)) (?:${EQ})(?: (?:is )?true)?)?(?:(?: rounded)? to the nearest [a-z]+(?: [a-z]+)?)?$`);
const TOGETHER_RE = /\b(?:all|altogether|total|together|both|each|every|per|day|week|left|remain\w*|other)\b/;

/** Does every asking sentence ask for the unknown: by its letter, or by the
 *  one thing the question counts with it ("x tickets … how many tickets")? */
function asksForVariable(lines) {
  const plain = (t) => t.replace(/[^A-Za-z ]+/g, ' ').replace(/\b(?!VAR\b)[A-Za-z]+\b/g, (w) => w.toLowerCase()).replace(/\s+/g, ' ').trim();
  const all = lines.map((l) => ({ s: plain(l.s), asks: l.asks }));
  const counted = (s) => {
    const m = /^(?:(?:if|given(?: that)?|when) (?:the |this )?equation )?how many ((?:[a-z]+ ){1,4}?)(?:did|does|do|were|was|are|can|will|has|have|had) ?([a-z]+)?\b/.exec(s);
    if (!m || TOGETHER_RE.test(s) || TWIST_RE.test(s)) return false;
    const noun = new RegExp(`\\bVAR (?:(?:is|be|equals|represents|stands for) the number of )?${m[1].trim()}(?: of\\b|$)`);
    const said = lines.map((l) => l.s).join(' . ').split(/ ?[.,;:] ?/).map(plain).filter((t) => noun.test(t));
    if (said.length !== 1 || TOGETHER_RE.test(said[0]) || TWIST_RE.test(all.map((l) => l.s).join(' '))) return false;
    // "How many tickets did Ben buy?" when x is what Ana bought.
    return !m[2] || /^(?:he|she|it|you|i|there|bought|sold|made|used|the)$/.test(m[2]) || new RegExp(`\\b${m[2]}\\b`).test(said[0]);
  };
  const last = all.map((l) => l.asks).lastIndexOf(true);
  return last >= 0 && all.every((l, i) => (l.asks ? ASK_VAR_RE.test(l.s) || counted(l.s) : i < last || !(TWIST_RE.test(l.s) || /\b(?:add|subtract|multiply|divide|sum|plus|minus|times|not)\b/.test(l.s))));
}

function checkLinear(spec, question) {
  const eq = spec.equation && parseSides(spec.equation);
  if (!eq) reject('equation', spec.equation);
  if (spec.target.quantity !== 'value') reject('target');
  if (spec.target.substance && spec.target.substance !== eq.variable) reject('target', spec.target.substance);
  const { found, rest } = findEquation(normalize(question), eq.variable);
  if (found.length !== 1) reject('equation_mismatch');
  const [q] = found;
  if (q.variable !== eq.variable || !['a', 'b', 'c', 'd'].every((k) => R.eq(q[k], eq[k]))) reject('equation_mismatch');
  const r = read(rest, { variable: eq.variable, formulas: [] });
  if (r.nums.length) reject('extra_number', r.nums[0].text);
  // The model may list the equation's own numbers as givens; no others.
  for (const g of spec.givens) if (![eq.a, eq.b, eq.c, eq.d].some((v) => R.eq(R.abs(v), g.value))) reject('given_missing', g.quantity);
  if (!ASKS_RE.test(r.text.toLowerCase()) || /VAR [-+*/^]|\b(?:squared?|cubed?|reciprocal|opposite|negative|steps?|first)\b/.test(r.text) || !asksForVariable(r.lines)) reject('target');
}

const PERCENT_GIVENS = { of: ['rate', 'whole'], reverse_of: ['part', 'rate'], change: ['final', 'original'], discount: ['original', 'rate'], markup: ['original', 'rate'], reverse_discount: ['final', 'rate'], reverse_markup: ['final', 'rate'] };
const DOWN = String.raw`(?:discount(?:ed)?|off|reduc(?:ed|tion|es)|marked down|markdown|decreas(?:e|ed|es)|drop(?:s|ped)?|falls?|fell|lower(?:ed)?|less|down)`;
const UP = String.raw`(?:mark(?:ed|s)? up|markup|mark-up|increas(?:e|ed|es)|raises?|raised|rises?|rose|grows?|grew|more|higher|up|tax|tip|adds?|gratuity)`;
const near2 = (w) => new RegExp(String.raw`PCT (?:[a-z]+ ){0,2}?${w}\b|\b${w} (?:[a-z]+ ){0,3}?(?:of |by )?PCT(?: |$)`);

function checkPercent(spec, question) {
  const { method, givens, target } = spec;
  if (!method) reject('shape', 'method');
  if (givens.map((g) => g.substance).sort().join() !== PERCENT_GIVENS[method].join()) reject('givens');
  const by = Object.fromEntries(givens.map((g) => [g.substance, g]));
  const plain = givens.filter((g) => g.substance !== 'rate');
  if ((by.rate && by.rate.unit !== '%') || plain.some((g) => g.unit !== null && g.unit !== '$') || new Set(plain.map((g) => g.unit)).size !== 1) reject('givens');
  if (/discount/.test(method) && R.cmp(by.rate.value, R.int(100)) >= 0) reject('givens');
  if (method === 'change' && R.eq(by.original.value, by.final.value)) reject('givens');
  if (/^(?:discount|markup)$/.test(method) ? !['final', 'change'].includes(target.quantity) : target.quantity !== percentTarget(spec)) reject('target');

  const q = read(question, { percent: true, formulas: [] });
  matchNumbers(q.nums, givens, (n, g) => (n.unit || null) === (g.unit || null));
  const label = (s) => s.toLowerCase().replace(/#(\d+)/g, (_, i) => (q.nums[i].unit === '%' ? 'PCT' : q.nums[i].given.substance.toUpperCase()));
  const [text, asks] = [label(q.text), label(q.asks)];
  const bad = (rule = 'method') => reject(rule, question.slice(0, 80));
  const [down, up] = [near2(DOWN).test(text), near2(UP).test(text)];
  const asksOld = /\b(?:original(?:ly)?|before|regular|starting|old|list|first|initial)\b/.test(asks.replace(/\b(?:before|excluding) tax\b/g, ''));
  if (/\b(?:another|additional|then|twice|each|per|every|both|coupon)\b/.test(text) && !/^(?:of|reverse_of)$/.test(method)) bad();

  if (method === 'change') {
    const words = /\bpercent(?:age)?\b/.test(asks) && /\b(?:chang|increas|decreas|drop|rise|rose|gr[eo]w|fell|fall|declin|discount|mark|reduc)/.test(asks);
    const order = /\bfrom (?:[a-z]+ ){0,3}ORIGINAL\b.*\bto (?:[a-z]+ ){0,3}FINAL\b|\bto (?:[a-z]+ ){0,3}FINAL\b.*\bfrom (?:[a-z]+ ){0,3}ORIGINAL\b/.test(text)
      || (/ORIGINAL.*FINAL/.test(text) && /\b(?:to|now|new|later|after|this year|today|sale|sells?|next|becomes?|then)\b.*FINAL|FINAL (?:[a-z]+ ){0,2}(?:now|later|this year|today)/.test(text.slice(text.indexOf('ORIGINAL'))) && !/\bnow (?:[a-z]+ ){0,3}ORIGINAL/.test(text));
    if (!words || !order) bad();
    const goesUp = R.cmp(by.final.value, by.original.value) > 0;
    if ((goesUp ? /\bpercent(?:age)? (?:of )?(?:decrease|discount|drop|reduction|loss)/ : /\bpercent(?:age)? (?:of )?(?:increase|markup|gain|growth)/).test(asks)) bad('target');
    return;
  }
  if (method === 'of' || method === 'reverse_of') {
    if (/\b(?:discount|off|sale|marked|markup|original(?:ly)?|tax|tip|not|rest|left|remain\w*|other|others|without|except|more|less|fewer|than|increas\w*|decreas\w*)\b/.test(text)) bad();
    const whole = /\b(?:what|which|a|the) number\b|\bwhole\b|\bin all\b|\bin total\b|\baltogether\b|\btotal\b|\bhow many (?:[a-z]+ ){1,3}(?:are|were) (?:there|in)\b/;
    const isOf = /PCT of (?:[a-z]+ ){0,4}WHOLE\b/.test(text) || /\b(?:there (?:are|were|is)|has|have|had|contains?|class of|group of|total of|sample of|survey of) (?:[a-z]+ ){0,2}WHOLE\b.*PCT/.test(text);
    if (method === 'of' ? !isOf || /\b(?:what|which) number\b|\bin all\b|\baltogether\b/.test(asks) || !/\bwhat is\b|\bhow (?:many|much)\b|\bfind\b|\bcalculate\b|\bwhat number is\b/.test(asks.replace(/what number is PCT/, 'what is PCT'))
      : !(/PART (?:[a-z]+ ){0,4}(?:is|are|represents?|equals?|makes? up|or) (?:[a-z]+ ){0,2}PCT of\b/.test(text) || /PCT of (?:what|which|a|the|some) (?:[a-z]+ ){0,2}(?:is|are|equals?|=) PART\b/.test(text)) || !whole.test(asks)) bad();
    return;
  }
  const wantsUp = method.endsWith('markup');
  if (wantsUp ? !up || down : !down || (up && !/\boff\b|\bdiscount\b/.test(text))) bad();
  const reverse = method.startsWith('reverse_');
  if (reverse !== asksOld) bad('target');
  if (reverse) {
    if (!/\b(?:after|now|sale|discounted|reduced to|including|includes|with|paid|pays|sells?|new)\b/.test(text)) bad();
    return;
  }
  // The number given must be the price before, not after, the change.
  if (/\bafter (?:[a-z]+ ){0,2}PCT\b[^.]*ORIGINAL|\b(?:now|sale price|discounted|on sale for|reduced to|marked (?:up|down) to|new price)\b[^.]{0,20}ORIGINAL/.test(text)) bad();
  const askChange = /\bhow much (?:money )?(?:is|was|will be|of a) (?:the )?(?:discount|markup|increase|decrease|tax|tip|reduction)\b|\bamount of (?:the )?(?:discount|markup|increase|decrease|tax|tip)\b|\bsav(?:e|ed|ings)\b|\bhow much (?:did|does|will) (?:[a-z]+ ){1,5}(?:increase|decrease|rise|drop|go up|go down)\b|\bwhat is the (?:discount|markup|tax|tip|increase|decrease)\b(?! price)/.test(asks);
  const askFinal = /\b(?:sale|final|new|selling|total|discounted) (?:price|cost|value|amount|bill|total|number|salary|pay|population|enrollment)\b|\bhow (?:much|many)\b.*\b(?:pay|cost|costs|after|now|total)\b|\bprice after\b|\bafter the (?:discount|markup|sale|increase|decrease)\b|\bwhat (?:is|will be) the (?:total|price)\b/.test(asks);
  if (target.quantity === 'change' ? !askChange || askFinal : !askFinal || askChange) bad('target');
}

const CHECKS = { limiting_reactant: checkChemistry, mole_conversion: checkChemistry, linear_equation: checkLinear, percent: checkPercent };

function validateSpec(raw, questionText) {
  const spec = readSpec(raw);
  if (!spec) return { ok: false, rule: 'shape' };
  if (typeof questionText !== 'string' || !questionText.trim()) return { ok: false, rule: 'unreadable' };
  try {
    CHECKS[spec.kind](spec, questionText);
  } catch (e) {
    if (e instanceof Reject) return { ok: false, rule: e.rule === 'unreadable_number' || e.rule === 'wrong_unit' || e.rule === 'wrong_substance' ? 'unreadable' : e.rule, ...(e.found && e.found !== 'undefined' ? { found: e.found } : {}) };
    throw e;
  }
  // Exact values stay inside; what we hand back is plain JSON.
  return { ok: true, spec: { ...spec, givens: spec.givens.map(({ quantity, unit, substance }) => ({ quantity, unit, substance })) } };
}

module.exports = { validateSpec };
