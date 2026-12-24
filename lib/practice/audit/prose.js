'use strict';

/**
 * Spec R2 fixes, pass 2: clauses that state no number. "Tax is subtracted
 * from the price" or "adding to one side doesn't change the other" would
 * otherwise go out under a "Checked" label, because there is no number to
 * check. So every clause without a number must be one of the forms below, and
 * true where the form can be worked out; anything else is rejected ("hydrogen
 * turns into nitrogen" has no number and no word a list could catch).
 * Rejecting costs only the prose: the student then sees the computed steps.
 */

const R = require('./rational');

const LEAD_RE = /^(?:(?:so|and|but|then|now|next|first|second|third|last|finally|also|because|since|therefore|thus|that means(?: that)?|this means(?: that)?|that is why|remember(?: that| to)?|just|let us|do not forget to|we|you|i|can|could|should|will|need to|have to|must|want to|still|even|once|after|when|while|if|to|by|in order to|start by|begin by|try to|this way|again|here|always|instead|step|equation) )+/;
const strip = (p) => {
  const t = `${p} `.replace(LEAD_RE, '').trim();
  return t.replace(/ (?:first|now|again|too|as well|instead|next)$/, '');
};
const free = (p) => !/[QET]\d/.test(p);
/** The pieces of a clause that say something of their own. */
const pieces = (s) => s.split(/\s*[,;:]\s*|\s+(?=(?:so|but|while|whereas|because|since|therefore|thus|although|though|which|and|then|when|if)\b)/).map((x) => x.trim()).filter(Boolean);

// Connecting words that claim nothing about the problem.
const CHECK = String.raw`(?:check(?: (?:it|this|that|the answer|the result|your answer|your work))?|to check)`;
const CONNECTING = [
  new RegExp(`^${CHECK}$`), /^(?:ask|look|look at it|work backward|work through it|find out|see)$/, /^(?:one|another|a quick|an easy) way(?: to (?:do|see|think about) (?:it|this|that))?$/,
  /^(?:it|this|that|everything|the answer) (?:works(?: out)?|checks(?: out)?|fits)$/, /^(?:they|both|the two)(?: numbers)? (?:match|agree)$/, /^(?:which |it |that )?(?:matches|agrees|works|checks out)$/,
  /^there are (?:two|three|four) (?:steps|parts)(?: here| to this)?$/, /^(?:work )?step by step$/, /^from (?:there|here)$/, /^(?:go|work) (?:one|a) step at a time$/, /^(?:the )?(?:answer|result)$/, /^round(?:ed)?(?: (?:it|that|the answer|the result))?$/, /^(?:in )?total$/,
];
const connecting = (t) => CONNECTING.some((re) => re.test(t));

// ── Operations and their opposites ─────────────────────────────────────────

const OP = {
  add: 'add(?:s|ed|ing|ition)?|plus', subtract: 'subtract(?:s|ed|ing|ion)?|minus|take away|taking away',
  multiply: 'multipl(?:y|ies|ied|ying|ication)|times', divide: 'divid(?:e|es|ed|ing)|division',
};
const ANY_OP = Object.values(OP).join('|');
const OPPOSITE = { add: 'subtract', subtract: 'add', multiply: 'divide', divide: 'multiply' };
const opOf = (w) => Object.keys(OP).find((k) => new RegExp(`^(?:${OP[k]})$`).test(w));

/** "To undo subtraction, add …", "division undoes multiplication" → false when the pair is wrong. */
function opposites(s) {
  const ok = (a, b) => OPPOSITE[opOf(a)] === opOf(b);
  for (const m of s.matchAll(new RegExp(String.raw`\bundo(?:ing)? (?:the |a |this |that )?(${ANY_OP})\b(?:(?! undo| ${ANY_OP}).){0,30}? (${ANY_OP})\b`, 'g'))) if (!ok(m[1], m[2])) return false;
  for (const m of s.matchAll(new RegExp(String.raw`\b(${ANY_OP})(?: (?:by )?[QT]\d+)? (?:is the (?:opposite|inverse|reverse) of|undoes|reverses|cancels(?: out)?) (?:the )?(${ANY_OP})\b`, 'g'))) if (!ok(m[1], m[2])) return false;
  for (const m of s.matchAll(new RegExp(String.raw`\b(?:the )?(?:opposite|inverse|reverse) of (?:the )?(${ANY_OP}) is (${ANY_OP})\b`, 'g'))) if (!ok(m[1], m[2])) return false;
  for (const m of s.matchAll(new RegExp(String.raw`\b(${ANY_OP}) is undone by (${ANY_OP})\b`, 'g'))) if (!ok(m[1], m[2])) return false;
  return true;
}

const SIDES = '(?:both sides|each side|the two sides)(?: of the equation)?';
const ONE = String.raw`(?:the )?(?:same )?(?:number|amount|value|thing)`;
const LINEAR_FORMS = [
  /^(?:(?:the|our|your) )?(?:goal|idea|aim|plan|point) is to (?:get|have|isolate|leave|find) (?:the )?VAR(?: terms?)?(?: alone| by itself| on its own| on one side| together)*$/,
  /^(?:want|get|isolate|leaves?|leaving|solve for|find)(?: to (?:get|isolate|have|find))? (?:the )?VAR(?: terms?)?(?: alone| by itself| on its own| on one side| together)*(?: on (?:the )?(?:left|right|one side)(?: side)?)?$/,
  /^(?:get|collect|move|gather|put|bring) (?:all )?(?:of )?(?:the )?(?:VAR terms|terms with VAR|numbers|plain numbers|constants)(?: together)?(?: (?:to|on|onto) (?:the |one |the other )?(?:same |left |right |other )?(?:side|left|right)?)?$/,
  /^(?:the )?(?:VAR terms|numbers|plain numbers|constants)(?: (?:to|on) (?:the |one )?(?:other |left |right )?(?:side|left|right)?)?$/,
  new RegExp(String.raw`^(?:do|use|doing) (?:the )?(?:opposite|inverse|reverse)(?: operations?)?(?: (?:to|on) ${SIDES})?$`),
  new RegExp(String.raw`^(?:do|doing) (?:the )?(?:same|same thing|same operation|same step) (?:to|on) ${SIDES}(?: to keep (?:it|the equation|them|things) (?:balanced|equal|true))?$`),
  /^(?:whatever|what) you do to one side(?: of the equation)?$/,
  /^(?:must |have to |need to |should )?(?:also )?do (?:it |the same |the same thing )?to the other(?: side)?$/,
  /^(?:keeps?|keeping) (?:the equation|both sides|it|the two sides) (?:balanced|equal|true)$/,
  /^(?:both|the two) sides (?:are equal|match|agree|are the same|come out equal)$/,
  /^(?:which |it |that )?match(?:es)? the (?:left|right|other) side$/, /^the (?:left|right) side (?:matches|equals) the (?:left|right|other) side$/,
  new RegExp(String.raw`^(?:add|adding|subtract|subtracting) ${ONE} (?:to|from) ${SIDES}$`), new RegExp(String.raw`^(?:divide|dividing|multiply|multiplying) ${SIDES} by ${ONE}$`),
  /^undo(?:ing)? (?:the )?step$/, new RegExp(String.raw`^undo(?:ing)? (?:the )?(?:${ANY_OP})$`), new RegExp(String.raw`^(?:${ANY_OP}) (?:is the (?:opposite|inverse|reverse) of|undoes|reverses) (?:the )?(?:${ANY_OP})$`),
  new RegExp(String.raw`^the (?:opposite|inverse|reverse) of (?:the )?(?:${ANY_OP}) is (?:${ANY_OP})$`),
  /^(?:adding and subtracting|addition and subtraction|multiplying and dividing|multiplication and division) are (?:opposites|opposite operations|inverse operations)$/,
  /^(?:simplify|combine like terms|simplify both sides|look at both sides|check both sides|check that both sides (?:are equal|match))$/,
  /^(?:the )?(?:left|right) side$/,
];

const SIGNED = /^a (positive|negative)(?: number)? (?:divided by|times|multiplied by) a (positive|negative)(?: number)? (?:is|gives|makes|equals)(?: always)?(?: a)? (positive|negative)(?: number)?$/;

/** "Undo the multiplication first": the operation has to be in the equation, and
 *  the plain numbers come off before the number in front of the variable. */
function undoes(p, m) {
  const said = new RegExp(String.raw`\bundo(?:ing)? (?:the )?(${ANY_OP})\b(?! undo)`).exec(p);
  if (!said) return true;
  const op = opOf(said[1]);
  const plain = [m.b, m.d].filter((v) => !R.isZero(v));
  const scales = !R.eq(m.k, R.ONE);
  // 3x is undone by dividing; x/4 is a division, and (2/3)x can be read as either.
  if (op === (m.k.d === 1n ? 'divide' : 'none')) return false;
  if (op === 'multiply' || op === 'divide') return scales && !(plain.length && !R.isZero(m.b) && /\bfirst\b|\bstart\b|\bbegin\b/.test(p));
  return [m.a, m.c].every((v) => !R.isZero(v)) || (!R.isZero(m.b) && (m.b.n > 0n) === (op === 'add'));
}

/** → true when the clause may be shown. `m` is solve.js's linearModel. */
function linearProse(p, m) {
  const t = strip(p);
  if (!t || !free(p) || connecting(t)) return true;
  const sign = SIGNED.exec(t);
  if (sign) return (sign[1] === sign[2]) === (sign[3] === 'positive');
  const said = /^(?:VAR|the answer|the solution|the result) (?:is|must be|will be|has to be) (positive|negative)$/.exec(t);
  if (said) return (said[1] === 'positive') === (R.cmp(m.x, R.ZERO) > 0);
  return LINEAR_FORMS.some((re) => re.test(t)) && opposites(t) && undoes(p, m);
}

/** A clause WITH numbers in it: every operation it names must be one that was
 *  checked, not "adding a number to one side gives 4x = 24". */
function looseOperation(p) {
  const t = p.replace(new RegExp(String.raw`(?:\bto )?\bundo(?:es|ing)? (?:the |a )?(?:${ANY_OP})\b`, 'g'), '');
  const near = String.raw`(?:(?:the|a|by|then|both|each|sides?|from|to|of|on|and|it|is|are|being|gets?|\+|-|\(|VAR|away|also|first|same|number|you) )*`;
  for (const m of t.matchAll(new RegExp(String.raw`\b(?:${ANY_OP})\b`, 'g'))) {
    const [before, after] = [t.slice(0, m.index), t.slice(m.index + m[0].length).trimStart()];
    if (!new RegExp(String.raw`^${near}(?:step|[QET]\d|operation)`).test(after) && !new RegExp(String.raw`(?:step|[QET]\d+) ${near}$`).test(before)) return true;
  }
  return false;
}

// ── Percent ────────────────────────────────────────────────────────────────

const AMOUNT_NAME_RE = /^(?:the |your |a )?(?:[a-z]+ )?(?:price|cost|bill|discount|tax|tip|markup|change|difference|increase|decrease|amount|number|value|total|whole|part|original|savings)$/;
const PRONOUN_RE = /^(?:it|that|this|them|the result|the answer|that number|this number|that amount|this amount|the amount)$/;

/**
 * `value(phrase)` → the exact value of "the original price", "the discount",
 * "the percent", or null. Works the statement out and compares.
 */
function percentProse(p, m, value) {
  const t = strip(p);
  if (!t || !free(p) || connecting(t)) return true;
  const known = [m.whole, m.part, m.original, m.final, m.change, m.rateDec, m.restDec].filter(Boolean);
  const useful = (v) => known.some((w) => R.eq(v, w));
  const start = m.method === 'change' ? [m.change] : m.method === 'reverse_of' ? [m.part] : m.method.startsWith('reverse_') ? [m.final] : [];
  const factors = m.method.startsWith('reverse_') || m.method === 'change' ? [] : [m.rateDec, m.restDec, m.whole, m.original].filter(Boolean);
  // "Find the discount". A name on its own ("the sale price, $84, …") is checked by PercentAudit.
  const name = t.replace(/^(?:find|work out|calculate|get|figure out|use) /, '');
  if (AMOUNT_NAME_RE.test(name) && value(name) && (!/^use /.test(t) || start.length + factors.length === 0 || [...start, ...factors, m.original].some((v) => v && R.eq(v, value(name))))) return true;
  const work = (op, a, b) => (op === '/' ? !R.isZero(b) && R.div(a, b) : op === '*' ? R.mul(a, b) : op === '-' ? R.sub(a, b) : R.add(a, b));
  /** One operation on two named amounts; a pronoun is any amount that fits. */
  const holds = (op, x, y) => {
    const read = (w, any) => (w === undefined || PRONOUN_RE.test(w) ? any : value(w) ? [value(w)] : []);
    const any = op === '/' ? start : op === '*' ? factors : [m.change].filter(Boolean);
    const scaling = op === '/' || op === '*';
    const [as, bs] = [read(x, scaling ? any : []), read(y, any)];
    return as.some((a) => bs.some((b) => { const v = work(op, a, b); return v && v.n > 0n && useful(v); }));
  };
  let g = /^subtract(?:ing)? (.+?) from (.+)$/.exec(t) || /^tak(?:e|ing) (.+?) (?:off|from|away from) (?:of )?(.+)$/.exec(t);
  if (g) return holds('-', g[2], g[1]);
  g = /^add(?:ing)? (.+?) to (.+)$/.exec(t);
  if (g) return holds('+', g[2], g[1]);
  g = /^divid(?:e|ing) (?:(.+?) )?by (.+)$/.exec(t);
  if (g) return holds('/', g[1], g[2]);
  g = /^multiply(?:ing)? (?:(.+?) )?by (.+)$/.exec(t);
  if (g) return holds('*', g[1], g[2]);
  g = /^(.+?) (?:is|are|gets?|will be) (added (?:on )?to|subtracted from|taken (?:off|from|away from)) (?:of )?(.+)$/.exec(t);
  if (g) return holds(g[2].startsWith('added') ? '+' : '-', g[3], g[1]);
  g = /^(.+?) (?:=|is|equals) (.+?) (\/|\*|-|\+|divided by|times|minus|plus) (.+)$/.exec(t);
  if (g) {
    const [out, a, b] = [value(g[1]), value(g[2]), value(g[4])];
    const op = { 'divided by': '/', times: '*', minus: '-', plus: '+' }[g[3]] || g[3];
    const v = out && a && b && work(op, a, b);
    return Boolean(v) && R.eq(v, out);
  }
  g = /^(.+?) (?:is|was|must be|should be|has to be|will be) (?:always )?(less|lower|smaller|more|higher|greater|bigger|larger) than (.+)$/.exec(t);
  if (g) {
    const [a, b] = [value(g[1]), value(g[3])];
    return Boolean(a && b) && (/^(?:less|lower|smaller)$/.test(g[2]) ? R.cmp(a, b) < 0 : R.cmp(a, b) > 0);
  }
  if (/^(?:subtract|take it off)$/.test(t)) return Boolean(m.original) && !m.up;
  if (/^add(?: them)?$/.test(t)) return Boolean(m.restDec) && m.up;
  if (t === 'multiply') return factors.length > 0;
  if (t === 'divide') return start.length > 0;
  // What a division or a comparison is made against: PercentAudit.base().
  if (/^(?:(?:the )?percent (?:change|increase|decrease) )?compares? (?:.+ )?(?:to|with) .+$|^(?:use|using) .+ as the (?:base|whole)$|^(?:as )?the (?:base|whole)$|^the base is .+$|^.+ is the base$|^relative to .+$|^as a fraction of .+$|^out of .+$/.test(t)) return true;
  if (m.method === 'change' && /^not (?:by )?(?:the )?(?:new|final|ending|sale|current) \w+$/.test(t)) return true;
  return [
    /^operation step(?: to (?:get|find) (?:the )?(?:new|sale|final|original|starting) (?:price|amount|value|number))?$/, /^(?:the )?(?:sale|new|final) price is what you pay(?: after the (?:discount|markup|tax|tip))?$/, /^let the (?:whole|original) be the unknown$/,
    /^(?:put|place|write) (?:.+ )?over .+$/, /^(?:turn|change|convert|write) (?:it|that|this|the decimal) (?:in)?to a percent(?:age)?$/, /^multiply by the whole$/,
    /^percent means (?:per|out of|for every|in percent form)(?: in percent form)?$/, /^(?:change|turn|convert|write) (?:the )?percent(?:age)? (?:in)?to a decimal$/, /^write (?:the )?percent(?:age)? as a decimal$/,
    /^(?:find|calculate|figure out|work out|get) (?:the )?(?:tax|tip|percent(?: (?:change|increase|decrease|discount|markup))?|percentage)$/,
    /^(?:the )?(?:tax|tip|percent(?: (?:change|increase|decrease))?)$/, /^the percent (?:as a decimal|is the rate)$/,
  ].some((re) => re.test(t));
}

// ── Chemistry ──────────────────────────────────────────────────────────────

const LIMITER = '(?:limiting (?:reactant|reagent))';
const MUCH = String.raw`how much (?:of )?(?:product|the product|S\d+|the S\d+)(?: (?:that |we |you )?(?:can |could |will )?(?:be )?(?:forms?|make|made|get|is made|produced?))?`;
const CHEM_FORMS = [
  /^REACTION$/, /^(?:to )?(?:use|using|react)(?: up)? (?:all of )?(?:the )?S\d+$/, /^(?:start with |look at |use )?(?:from )?the balanced (?:equation|reaction)$/, /^check each (?:reactant|one)$/, /^(?:the )?reaction (?:stops|ends|is over)$/, /^(?:find|work out|calculate) (?:the )?(?:amount of )?product$/,
  /^find how much S\d+ (?:the |all (?:of )?the )?S\d+ needs$/,
  /^(?:the |a )?(?:balanced )?(?:equation|reaction)(?: is)?(?: REACTION)?$/, /^(?:compare|look at|use|set up|write|find|check)(?: \w+){0,3} (?:mole )?ratio(?: (?:of|between|from) .+)?$/,
  /^(?:use|using|find|look up|get|need|know|with) the (?:molar mass|mole ratio|coefficients?)(?: (?:of|for) S\d+)?(?: as (?:a|the) conversion factor)?$/,
  /^the coefficients (?:are|give|show|tell|mean)(?: you| us)? (?:a |the )?(?:ratio of moles|mole ratios?|moles)(?: (?:that |which )?reacts?)?$/, /^not (?:a ratio of |the )?(?:grams|mass(?:es)?)$/,
  /^(?:the )?(?:number of )?moles (?:=|is|are|equals?) (?:the )?(?:mass|grams|number of grams) (?:\/|divided by) (?:the )?molar mass$/,
  /^(?:the )?(?:mass|grams|number of grams) (?:=|is|are|equals?) (?:the )?(?:number of )?moles (?:\*|times) (?:the )?molar mass$/,
  /^operation step(?: operation step)*(?: (?:to (?:get|find)|gives?|giving|for) (?:the )?(?:number of )?(?:moles?|grams|mass|molecules|atoms|particles|amount|product)(?: of (?:S\d+|product))?)?$/,
  /^compare (?:them|the two|what you have with what (?:the equation calls for|you need|is needed)|the (?:results|two results|amounts of product))$/,
  /^more than (?:that|enough)$/, /^have (?:more|less|fewer) than (?:that|enough)$/,
  // Limiting reactant. Which substance it is: ChemAudit.qualitative.
  new RegExp(String.raw`^(?:find|identify|look for|figure out|work out|which is|what is) (?:which (?:reactant|one) is )?(?:the )?limiting(?: reactant| reagent)?$`),
  /^(?:find |ask |see |check |figure out )?which (?:reactant|one) (?:runs out|is used up|gets used up)(?: first)?$/,
  // ChemAudit.named has worked this one out.
  /^(?:the )?(?:number of )?(?:mass|grams|moles|molecules|atoms|particles)(?: of S\d+)? (?:divided by|times|multiplied by|\/|\*) (?:the )?(?:molar mass|grams per mole|avogadro number)(?: of S\d+)?(?: (?:gives|is|=|equals) (?:the )?(?:number of )?(?:mass|grams|moles|molecules|atoms|particles))?$/,
  /^(?:the )?(?:equation|reaction|S\d+) (?:makes?|gives?|produces?|needs|uses|forms) (?:twice|half|double|triple) as (?:many|much)(?: moles)?(?: of)? S\d+ as S\d+$/,
  new RegExp(String.raw`^(?:the )?(?:limiting (?:reactant|reagent)|S\d+) (?:decides|determines|controls|sets|limits) (?:${MUCH}|the (?:amount|yield) of (?:product|S\d+)|the reaction)$`),
  new RegExp(String.raw`^(?:the )?${LIMITER} is (?:the )?(?:one|reactant)(?: that| which)? (?:runs out(?: first)?|(?:is|gets) used up(?: first)?|makes (?:less|the least|the smaller amount of) product)$`),
  new RegExp(String.raw`^(?:that |this |which )?(?:makes?|means?|making|it is|is|so)? ?(?:the )?(?:S\d+|it)? ?(?:is |must be |will be )?(?:the )?(?:limiting(?: reactant| reagent| one)?|(?:in )?excess(?: reactant| reagent)?|left over|leftover)(?: here| in this (?:reaction|problem|case))?(?: at the end)?$`),
  new RegExp(String.raw`^(?:the )?(?:${LIMITER}|limiting one|excess one|excess reactant|excess reagent) is (?:the )?S\d+$`),
  /^(?:the )?(?:S\d+|it) (?:(?:will|actually) )?(?:runs? out|is used up|gets used up|is gone|is completely used up)(?: first| completely)?$/, /^(?:the )?(?:S\d+|it) limits? the reaction$/,
  /^S\d+ is the reactant that (?:limits|decides|determines) .+$/, /^(?:suppose|imagine|assume) all (?:of )?the S\d+ (?:reacts|is used up|gets used up)$/,
  /^(?:the )?(?:S\d+|it) (?:(?:can|could|would|will|only) )*(?:gives?|makes?|produces?|forms?|yields?) (?:the )?(?:smaller|less|least|smallest|lower|lowest|larger|more|bigger|greater)(?: (?:amount|number))?(?: of)?(?: product| S\d+)?(?: than (?:the )?S\d+(?: (?:does|could|would|can))?)?$/,
  /^(?:the )?(?:S\d+|it) has the (?:smaller|lower|larger|bigger) (?:result|value|share|quotient)$/,
  /^the (?:smaller|lower)(?: (?:number|amount|one|result|value))?(?: of the two)? (?:wins|is the real one|is what (?:you |we )?(?:actually )?(?:get|forms|forms)|is the answer|is the one that (?:counts|forms))$/,
  /^there is (?:not |more than )?enough (?:of )?(?:the )?S\d+(?: (?:for|to use) (?:all (?:of )?)?(?:the )?S\d+)?$/, /^there is (?:extra|leftover|more than enough) S\d+(?: left over)?$/,
  /^(?:have|there is|you have) (?:less|fewer|more)(?: moles| mol)?(?: of)? S\d+ than (?:(?:what )?(?:you|we|it) needs?|is needed|needed|the S\d+ needs)$/,
  /^S\d+ (?:needs|requires|makes?|gives?) (?:twice|half|double|triple) as (?:many|much)(?: moles)?(?: of)? S\d+$/,
  /^(?:the )?S\d+ needs (?:more|less) S\d+ than (?:you have|there is|is available)$/,
  /^S\d+ (?:left|used|needed|available)(?: over)?$/, /^(?:the )?(?:other|rest of the) S\d+ (?:is|stays) (?:left over|unreacted)$/, /^some (?:of the )?S\d+ is left over$/,
  /^S\d+ is not limiting$/, /^no longer limiting$/, /^nothing (?:left|more) (?:for it )?to react with$/,
];

/** `convert(from, to)`: is that a step of this problem? `roleOf(S<n>)`: 'limiting', 'excess', 'reactant', 'product' or null. */
function chemProse(p, { convert, roleOf }) {
  const t = strip(p).replace(/^that /, '');
  if (!t || !free(p) || connecting(t)) return true;
  if (/^(?:the )?S\d+$/.test(t)) return true;
  // Only the limiting reactant: the other one is not used up, and does not decide the product.
  const decides = /^(?:the )?(S\d+) (?:reacts|is used|gets used) (?:completely|fully)$/.exec(t) || /^use (?:the )?(S\d+) to (?:find|get|work out|calculate) (?:the )?(?:amount of )?product$/.exec(t);
  if (decides) return roleOf(decides[1]) === 'limiting';
  const kind = /^the (?:two )?(reactants?|products?) (?:is|are) (S\d+)$/.exec(t);
  if (kind) return (kind[1].startsWith('product') ? ['product'] : ['limiting', 'excess', 'reactant']).includes(roleOf(kind[2]));
  const by = /^use the molar mass(?: of S\d+)? to (.+)$/.exec(t);
  const of = [...new Set(t.match(/\bS\d+\b/g))];
  if (by && of.length > 1) return false; // the molar mass of one, the moles of another
  if (by) return chemProse(by[1], { convert, roleOf });
  const go = /^(?:go|get|convert|change|switch|turn|move)(?: from)? (?:the )?(grams|mass|moles|molecules|atoms|particles)(?: of S\d+)? (?:in)?to (?:the )?(grams|mass|moles|molecules|atoms|particles)(?: of S\d+)?$/.exec(t);
  if (go) return convert(go[1], go[2]);
  const goes = /^(grams|mass|moles|molecules|atoms|particles) (?:go|turn|change|convert)(?:es|s)? (?:in)?to (grams|mass|moles|molecules|atoms|particles)(?: (?:when )?(?:by |you )*operation step)?$/.exec(t);
  if (goes) return convert(goes[1], goes[2]);
  const find = /^(?:find|get|calculate) (?:the )?(?:number of )?(moles|grams|mass|molecules|atoms)(?: of S\d+)?$/.exec(t);
  if (find) return find[1] === 'moles' || convert('moles', find[1]);
  if (/^convert (?:both |each |everything )?to moles$/.test(t)) return convert('grams', 'moles') || convert('molecules', 'moles');
  return CHEM_FORMS.some((re) => re.test(t));
}

module.exports = { pieces, free, opposites, linearProse, looseOperation, percentProse, chemProse };
