'use strict';

/**
 * R2 fixes, pass 2 (spec section 4, items 3 and 5): the code checks a "Merc
 * asks" card must pass before a student sees it, and the text checks around
 * it. Pure; no model call, nothing a model wrote is run.
 *
 *   validateCard(card, { question, answer })
 *       → { ok: true, value } | { ok: false, rule, detail }
 *     `card` is the model's structured card (docs/r2-fixes/CONTRACT-PASS1.md
 *     section 2). `question` is the student's message, `answer` the final
 *     answer text. `value` is the same object, trimmed, enums in lower case,
 *     placeholders ("none", "n/a", "") as null. `checked` says how sure the
 *     key is: 'code' (worked out here from the question), 'expression' (a
 *     number only the model's own arithmetic supports), or null (a key in words
 *     that code can't work out).
 *   cardRule(card, ctx)            the same check for lib/coach/cardCall.js: takes its
 *                                  card shape or the model's fields → null | rule. `rule` is one of RULES, in
 *     the order they run (cheapest first). `detail` says what to fix in plain
 *     words for the retry; it never quotes the card, so it can be logged.
 *     A card with fit "skip" is valid and comes back as { fit: 'skip' }: the
 *     model chose no card, so there is nothing to retry. Check value.fit.
 *     ctx.next: true for the smaller question a typed reply's outcome block
 *     holds (lib/coach/outcome). Two options are enough there, and it names
 *     no misconceptions. ctx.asked: earlier questions this one may not repeat.
 *   whyRule(why, card, { question, answer })   the card's one-sentence reason → null |
 *                                  one of WHY_RULES. `card` as revealsOpenCard takes it.
 *   promptRule(prompt, ctx)        a question for a typed answer → null | one of RULES
 *   endsAtKey(text, card)          do worked steps end at the right option
 *   endsWithQuestion(answerText)   does the answer end in its own question
 *   revealsOpenCard(text, card)    does a help text give away the open card
 *   falseAbsolutes(text)           "never / always / impossible" claims to
 *                                  soften. A FLAG for the prompt or a
 *                                  regeneration, not a truth check: "a square
 *                                  always has four sides" is flagged too.
 *
 * A rule that is wrong about a good card costs the student a question, so
 * every rule that reads meaning stays silent when it is unsure. The good
 * cards in tests/fixtures/r2-fixes/good-cards.json must all pass.
 */

const { evaluateExpression, toNumber, quantities, quantityEquals, falseMathClaims, plainMath, digitsForWords } = require('./mathClaims');
const { unitInfo } = require('../practice/numeric');
const { parseEquation, NAMES } = require('../practice/audit/chemistry');
const numbers = require('./cardNumbers');
const solve = require('./cardSolve');
const { saysUnder13 } = require('../underThirteen');
const { disclosesDanger } = require('../dangerWords');

const MAX_QUESTION = 160;
const MAX_OPTION = 70;
const LETTERS = Object.freeze(['a', 'b', 'c', 'd']);
const ITEM_TYPES = Object.freeze(['numeric', 'procedural', 'concept', 'ai_literacy']);

// The keyed option is "longest by a wide margin" when all three hold. Short
// options are exempt: 12 against 25 characters is not a tell.
const LONG_KEY = Object.freeze({ minLength: 40, ratio: 1.75, extra: 24 });

const RULES = Object.freeze({
  shape: 'Fill every field with the right type.',
  key: 'The key must be the letter of an option that exists.',
  not_a_question: 'Ask one question, ending in a question mark, or give one task such as "Solve for x".',
  length: `Keep the question to ${MAX_QUESTION} characters and each option to ${MAX_OPTION}. An option is the answer alone, without its reason: nothing after "because" or "so".`,
  plain_text: 'Use plain text only: no markdown, LaTeX, links, tags or line breaks.',
  option_count: 'Write three options. Add a fourth only for a third misconception that is different from the other two.',
  misconception: 'Name the misconception behind every wrong option, and none for the correct one.',
  meta_option: 'No "all of the above", "none of the above" or "I\'m not sure" option.',
  own_words: 'An option reads as the student telling you their own age or that they are in danger, such as "I am 11 years old". Say it of someone else ("She is 11 years old") or ask something else.',
  option_verdict: 'An option says that it is right or wrong. An option is the answer alone, with no remark about it.',
  letter_reference: 'Options are shuffled: never refer to an option by its letter or position.',
  duplicate_options: 'Two options say the same thing. Make all options different.',
  absolute_option: 'Only one option uses an absolute word such as "always" or "never", which gives it away.',
  long_key: 'The correct option is much longer than the others. Make them about the same length.',
  key_in_question: 'The question gives away the correct option. Do not use its words in the question.',
  token_count: 'How many tokens a text has depends on the model, so nobody can check that number. Do not ask for it. Ask what a token is, or what follows from reading tokens.',
  answer_kind: '"How many" asks for a count and the correct option is a percent. Ask "what percent", or make the options counts.',
  limit_claim: 'The correct option is a number with a remark about a reactant. Give the number and its unit alone.',
  repeated_question: 'This question was already asked or answered in the chat. Ask something new about the same idea.',
  answer_expression: 'When the correct option is a number, answer_expression must work it out from the numbers in the question, with digits and + - * / ( ) only, such as 4 * 3. The result alone, such as 12 or 12 * 1, is not enough. If the number is a remembered fact that no arithmetic gives, ask about the idea behind it instead. If it needs a root, a power or a logarithm, ask for the next step or the direction of a change instead of a number.',
  answer_mismatch: 'The correct option is not the answer to the question. Work it out again.',
  answer_not_unique: 'The correct value appears in more than one option. It may appear only in the correct one.',
  answer_in_question: 'The question already contains the value it asks for.',
  false_math: 'The question or an option states a false equation or comparison. Every one must be true.',
  self_contradiction: 'An option contradicts itself.',
});
const RULE_NAMES = Object.freeze(Object.keys(RULES));

// `why` is shown when the card is over, so it has rules of its own.
const MAX_WHY = 200;
const WHY_RULES = Object.freeze({
  why: `why must be one plain sentence of at most ${MAX_WHY} characters that says why the correct option is right. It asks nothing and names no option by its letter.`,
  why_absolute: 'why must not use an absolute word such as "always", "never" or "impossible".',
  why_false_math: 'why states a false equation, comparison or ratio, or a result that is not the correct option. Every number in it must be right.',
  why_wrong_option: 'why names another option as the answer. It must say why the correct option is right.',
});

// --- text helpers ------------------------------------------------------------
const length = (t) => [...t].length;
const straight = (t) => String(t ?? '').replace(/[‘’]/g, "'").replace(/[“”]/g, '"');
const INVISIBLE_RE = /[\u00ad\u200b-\u200f\u2060\ufeff]/g;
const squeeze = (t) => String(t ?? '').replace(INVISIBLE_RE, '').replace(/\s+/g, ' ').trim();

const STOP = new Set(('a an the of to in on at by for from with and or but so as is are was were be been being it its it\'s this that these those '
  + 'what which who whom whose when where why how do does did done doing can could would should will shall may might must have has had '
  + 'you your we our they their them he she his her i my me if then than there here not no yes one more most some any each every all both '
  + 'about into out up down over under after before during between because while just only also very much many same other such like get got '
  + 'would\'ve they\'re you\'re we\'re don\'t doesn\'t isn\'t aren\'t').split(' '));

/** Lower-case words and numbers, scripts and signs plain. */
const tokens = (t) => plainMath(straight(t)).toLowerCase().replace(/[^a-z0-9.%^+*/=<>'-]+/gi, ' ')
  .split(' ')
  .map((w) => w.replace(/^[.'"*]+|[.'"*]+$/g, '').replace(/'s$/, ''))
  .filter((w) => /[a-z0-9]/.test(w));

/** A crude stem: "predicts", "predicting" and "prediction" meet at "predic". */
const FORMS = { goes: 'go', going: 'go', gone: 'go', went: 'go', ran: 'run', rose: 'rise', fell: 'fall', kept: 'keep' };
function stem(w) {
  if (Object.hasOwn(FORMS, w)) return FORMS[w];
  if (/\d/.test(w) || w.length < 4) return w;
  const s = w.replace(/(?:ies|ied)$/, 'y').replace(/(?:ing|ed|es|ly|s)$/, '');
  return (s.length < 3 ? w : s).slice(0, 6).replace(/e$/, '');
}
const contentWords = (t) => tokens(t).filter((w) => !STOP.has(w)).map(stem);
const phraseIn = (text, phrase) => {
  const p = tokens(phrase).map(stem).join(' ');
  return p.length > 0 && ` ${tokens(text).map(stem).join(' ')} `.includes(` ${p} `);
};
const share = (words, inWords) => {
  const set = new Set(inWords);
  return words.length ? words.filter((w) => set.has(w)).length / words.length : 0;
};

// --- rules on the options ----------------------------------------------------
const PLACEHOLDER_RE = /^(?:(?:this is )?(?:the )?(?:correct|right)(?: (?:answer|option|choice))?|none|null|nil|n\/?a|not applicable|unknown|-+|\.+)?[.]?$/i;

const MARKUP_RE = [
  /[\n\r\t]/,
  /\*\*|__[^_\s]|`|^\s*#{1,6}\s|^\s*(?:[-*•>]\s)(?!\s*\d)/,
  /(?:^|\s)\*[^\s*][^*]*\*(?=[\s.,;:!?]|$)/, // *italic*, not 2 * 3
  /\]\(|https?:\/\/|\bwww\./i,
  /<\/?[a-z][a-z0-9_-]*(?:\s[^<>]*)?\/?>/i,
  /\\(?:frac|dfrac|times|cdot|text|mathrm|sqrt|left|right|ce|begin|[()[\]])/,
  /\$[^$\s\d][^$]*\$|\$\$/,
];
// In a computer science card `code`, <b>, __init__ and 2**3 are the subject.
const CODE_SUBJECT_RE = /\b(?:computer|coding|programming|software|web design|cs)\b/i;
const CODE_OK = new Set([1, 2, 4]);
const isPlain = (t, code) => !MARKUP_RE.some((re, i) => !(code && CODE_OK.has(i)) && re.test(t));

const META_RE = [
  /\b(?:all|none|both|neither|either|any)\s+of\s+(?:the\s+|these\s+|those\s+)?(?:above|below|options?|answers?|choices?)\b/i,
  /^(?:all|none|both|neither|any)\s+of\s+(?:these|those|them)[.!]?$/i,
  /^(?:i'?m |i am |i )?(?:still |really |just )*(?:not (?:really |quite )?sure|unsure|don'?t know|no idea|idk|can'?t tell)(?: yet| about (?:this|it|that)(?: one)?| which.*| how.*)?[.!]?$/i,
  /^(?:all|none|both|neither|any)(?: of (?:the |these |those |them )?(?:other |rest )?(?:answers?|options?|choices?)?)?\s*(?:are|is)\s+(?:all\s+)?(?:correct|right|true|wrong|false|possible)[.!]?$/i,
  /^all (?:three|four|3|4)(?: of (?:them|these|those))?(?: are \w+)?[.!]?$/i,
  /\b(?:none|all|any|either|both) of the other (?:answers?|options?|choices?)\b/i,
];
const LETTER_REF_RE = [
  /\b(?:[Oo]ptions?|[Cc]hoices?)\s+\(?[A-D]\)?(?![A-Za-z'])/,
  /\b(?:options?|choices?)\s+\(?[a-d]\)?(?=[.,;:)]|\s+(?:and|or|is|are)\b|$)/i,
  /\b(?:the|options?|answers?|choices?)\s+(?:above|below)[.!?]?$/i,
  /\b(?:options?|answers?|choices?)\s+(?:above|below)\b/i,
  // "The next option you gave up" is opportunity cost, not a pointer.
  /\b(?:first|second|third|fourth|last|previous|other|next)\s+(?:option|choice)s?\b(?!\s+(?:you|they|he|she|we|a|that|gave|given)\b)/i,
  /\bones?\s+(?:above|below|before|after)(?:\s+(?:this|it|that))?(?:\s+one)?[.!]?$/i,
  /\b(?:is|are)\s+(?:option\s+|answer\s+)?[A-D]\s+(?:right|wrong|correct|incorrect|the\s+(?:right|correct|best|wrong)\s+(?:one|answer|option|choice))\b/,
];
// "-5 and 3 (wrong pair)", "Correct: it rises", "12 mol - incorrect". Not "(right side)" or "(correct to 2 places)".
// "Right" on its own may be a direction.
const NOUN = String.raw`(?:answer|option|choice|pair|one|value|result|number|sign|order|step)`;
const VERDICT = String.raw`(?:(?:this|that|it)(?: is|'s) )?(?:the |an? )?(?:(?:correct|incorrect|wrong)(?: ${NOUN})?|right ${NOUN})`;
const MISTAKE = String.raw`(?:(?:common|usual|typical|classic|frequent) )?(?:error|mistake|trap|slip|mix-?up)`;
const REMARK = String.raw`(?:(?:which|this|that|it|this one|this pair)(?: is|'s)? |(?:is|it's) )?(?:also |just )?(?:(?:the |an? )?(?:${MISTAKE}|(?:correct|incorrect|wrong)(?: ${NOUN})?|right ${NOUN}|answer)|false|not (?:right|correct|true)|works|(?:does not|doesn't|will not|won't) work|(?<=(?:is|'s) )right)`;
const VERDICT_RE = [
  new RegExp(String.raw`[([]\s*${VERDICT}\s*[.!]?\s*[)\]]`, 'i'),
  new RegExp(String.raw`[([]\s*(?:the )?(?:wrong|incorrect|distractor|misconception|common mistake|answer key|not (?:right|correct))\b[^)\]]*[)\]]`, 'i'),
  new RegExp(String.raw`^(?!yes\b|no\b).*\s[-–—]\s*${VERDICT}\s*[.!]?$`, 'i'),
  /[✓✔✅☑✗✘❌❎]/,
  // "(common error)", "(does not work)", "(the trap)", "(false)" beside no "(true)"
  new RegExp(String.raw`^(?!.*\btrue\b).*[([]\s*${REMARK}\s*[.!]?\s*[)\]]\s*[.!]?$`, 'i'),
];
// These may also be the answer itself: "Wrong: it is Canberra", "Right method, wrong sign".
const VERDICT_FORM_RE = [
  new RegExp(String.raw`^(?:in)?correct(?: answer)?\s*:|^(?:wrong|right answer)(?: answer)?\s*:|^(?:wrong|incorrect|correct|right)\s+${NOUN}s?\s*:`, 'i'),
  // "5 and -3, which is not right", "5 and -3 - a common mistake"
  new RegExp(String.raw`^(?!yes\b|no\b)(?!.*\btrue\b).*(?:,|;|\s[-–—])\s*${REMARK}\s*[.!]?$`, 'i'),
];
const VERDICT_WORD_RE = /\b(?:correct|incorrect|right|wrong|true|false|errors?|mistakes?|works?)\b/i;
const JUDGES_RE = /\b(?:judge|mark|grade|rate|respond|claims?|statement|(?:is|are) (?:it|this|that|he|she|they) (?:right|correct|true|wrong))\b/i;
/** Does an option say that it is right or wrong? Not when a claim is to be judged and every option is a verdict on it. */
function verdictOption(labels, question) {
  const said = labels.map(straight);
  const isAnswer = (JUDGES_RE.test(question) || ERROR_FINDING_RE.test(question)) && said.every((l) => VERDICT_WORD_RE.test(l));
  return said.findIndex((l) => VERDICT_RE.some((re) => re.test(l)) || (!isAnswer && VERDICT_FORM_RE.some((re) => re.test(l))));
}
// Capital letters that stand for options unless the question is about A and B.
const LETTER_ALONE_RE = [
  /\b(?:same|opposite|like|as|just)\s+(?:as|of|to)?\s*\(?[A-D]\)?[.!]?$/,
  /^\(?[A-D]\)?(?:\s*,\s*\(?[A-D]\)?)*,?\s*(?:and|or|&)\s*\(?[A-D]\)?\s+(?:are|is|both|together)\b/,
  /^\(?[A-D]\)?\s+(?:is|and)\s+(?:right|wrong|correct|incorrect|true|false)\b/,
];
// "Both A and B", "A or B only", "neither (a) nor (b)".
const PAIR_RE = /^(?:both\s+|either\s+|neither\s+|only\s+)?\(?[a-d]\)?(?:\s*,\s*\(?[a-d]\)?)*,?\s*(?:and|or|nor|&|\+)\s*\(?[a-d]\)?(?:\s+only|\s+together)?[.!]?$/i;
// …unless A and B are the subject matter: blood types, points, alleles, sets.
const LETTER_CONTENT_RE = /\b[B-D]\b|\bA\b(?=\s*(?:and|or|,|\?|\.|$|=|\+))|\btype\s+(?:A|AB|O)\b|\b(?:blood|antigens?|vitamins?|alleles?|hepatitis|points?|vert(?:ex|ices)|sets?|events?|substances?|variables?)\b/;

function refersToLetter(text, question) {
  if (LETTER_REF_RE.some((re) => re.test(text))) return true;
  return (PAIR_RE.test(text) || LETTER_ALONE_RE.some((re) => re.test(text))) && !LETTER_CONTENT_RE.test(question);
}

// Labels that differ only in punctuation or capitals are different answers in
// a question about punctuation or capitals.
const PUNCTUATION_TOPIC_RE = /\b(?:commas?|punctuat\w*|apostrophes?|semicolons?|colons?|hyphens?|dash(?:es)?|periods?|capital(?:s|i[sz]\w+)?|quotation marks?|possessives?|contractions?|written correctly|correctly written|spell(?:ed|ing)?)\b/i;

/** Is a difference in capitals a difference in meaning? "Co"/"CO", "BB"/"Bb"/"bb", "m"/"M"; never "Yes"/"yes". */
function sameWord(a, b) {
  if (a === b) return true;
  if (a.toLowerCase() !== b.toLowerCase()) return false;
  if (a.length === 1) return /^[ai]$/i.test(a);
  if (/^(?:([a-z])\1)+$/i.test(a)) return false; // a genotype
  const lower = (w) => w === w.toLowerCase();
  const title = (w) => w === w[0].toUpperCase() + w.slice(1).toLowerCase();
  const upper = (w) => w === w.toUpperCase();
  if (lower(a) || lower(b)) return true;
  if ((title(a) && upper(b)) || (upper(a) && title(b))) return a.replace(/\d/g, '').length > 2;
  return false;
}

/** The label's parts with format differences removed; signs, operators and brackets around math stay. */
function labelParts(label) {
  let s = plainMath(straight(label)).replace(/(?<=\d)\s*x\s*(?=\d)/gi, '*');
  s = digitsForWords(s)
    .replace(/(?<=\d),(?=\d{3}(?!\d))/g, '')
    .replace(/["!?;:]|\.(?!\d)|,/g, ' ')
    .replace(/(?<=[a-z])-(?=[a-z]{2})/gi, ' ')
    .replace(/(?<=\d|^|\s)\.(?=\d)/g, (m, at, all) => (/\d/.test(all[at - 1] || '') ? '.' : '0.'))
    .replace(/(\d+)\.(\d*?)0+(?!\d)/g, (m, whole, rest) => (rest ? `${whole}.${rest}` : whole))
    .replace(/\s*([+*/^=<>≤≥≠≈~()-])\s*/g, ' $1 ');
  if (!/[\d+*/^=<>≤≥≠≈]/.test(s)) s = s.replace(/[()]/g, ' ');
  return s.split(/\s+/).filter(Boolean);
}
const VARIABLE_RE = /^\s*([a-z])\s*=\s*/i;

// Ways to say one direction, used for duplicate options and for help that
// gives an open card away.
const DIRECTIONS = {
  up: /\b(?:ris(?:e|es|en|ing)|rose|increas\w*|go(?:es|ing)? up|went up|gets? (?:bigger|larger|higher|stronger|greater)|grow(?:s|n|ing)?|grew|climbs?|higher|more|greater|larger|bigger)\b/,
  down: /\b(?:fall(?:s|en|ing)?|fell|decreas\w*|go(?:es|ing)? down|went down|drop(?:s|ped|ping)?|shrinks?|gets? (?:smaller|lower|weaker|less)|lower(?:s|ed)?|less|fewer|smaller)\b/,
  faster: /\b(?:speeds?(?: \w+)? up|faster|quicker|sooner)\b/,
  slower: /\b(?:slows?(?: \w+)?(?: down)?|slower)\b/,
  same: /\b(?:(?:stays?|remains?) (?:the same|constant|unchanged)|no change|(?:does not|doesn't|will not|won't) change|unchanged|nothing changes)\b/,
  out: /\b(?:out(?: of)?|leaves?|leaving|exits?|loses?|losing|lost|escapes?|shrivels?|shrinks?)\b/,
  in: /\b(?:into|in|enters?|entering|gains?|gaining|absorbs?|swells?)\b/,
};
/** The one direction a short option says and nothing else ("It rises"), or null. */
function directionOf(label) {
  const t = squeeze(straight(label)).toLowerCase().replace(/[.!]$/, '');
  if (/\d/.test(t) || t.split(' ').length > 6) return null;
  const rest = (re) => t.replace(re, ' ').replace(/\b(?:it|they|the|this|that|will|would|makes?|gets?|is|are|be|also|just)\b/g, ' ').trim();
  for (const name of ['same', 'faster', 'slower', 'up', 'down']) if (DIRECTIONS[name].test(t) && !rest(DIRECTIONS[name])) return name;
  return null;
}

function sameLabel(a, b, { strict = false } = {}) {
  if (strict) return squeeze(straight(a)) === squeeze(straight(b));
  // One value each: "4 mol", "4.0 moles", "four mol", "x = 4". Fractions and
  // powers of ten keep their form (2/4 and 1/2 are different answers to
  // "simplest form"); the numeric rules compare their values.
  const [va, vb] = [VARIABLE_RE.exec(a), VARIABLE_RE.exec(b)];
  const oneValue = (label) => {
    const t = digitsForWords(plainMath(label).replace(VARIABLE_RE, '').replace(/^\s*(?:about|approximately|roughly)\s+/i, ''));
    const q = quantities(t);
    return q.length === 1 && !q[0].form && /^\s*[$+-]?\s*#\s*[.!]?\s*$/.test(t.replace(q[0].src, '#')) ? q[0] : null;
  };
  const [qa, qb] = [oneValue(a), oneValue(b)];
  if (qa && qb && (!va || !vb || va[1] === vb[1])) {
    const close = (x, y) => Math.abs(x - y) <= 1e-9 * Math.max(Math.abs(x), Math.abs(y));
    if (qa.unit && qb.unit) {
      const base = (q) => q.value * q.info.factor + q.info.offset;
      return qa.info.dim === qb.info.dim && (qa.rest === qb.rest || !qa.rest || !qb.rest) && close(base(qa), base(qb));
    }
    if (!qa.unit && !qb.unit) return close(qa.value, qb.value);
    return false;
  }
  const canon = (w) => { const u = /^[a-z]{3,}$/i.test(w) ? unitInfo(w) : null; return u && u.dim !== 'literal' && u.dim !== 'none' ? u.key : w; };
  const [x, y] = [a, b].map((l) => { const p = labelParts(l); return p.length > 1 && /^(?:the|an?)$/i.test(p[0]) ? p.slice(1) : p; });
  // "It goes up" and "It increases"; "Speeds it up" and "Makes it faster"
  const [da, db] = [directionOf(a), directionOf(b)];
  if (da && da === db) return true;
  // "Glucose and oxygen", "Oxygen and glucose"
  const pair = (p) => { const k = p.findIndex((w) => /^(?:and|&)$/i.test(w)); return k > 0 && !p.some((w) => /[\d+*/^=<>]/.test(w)) ? [...p.slice(k + 1), p[k], ...p.slice(0, k)] : null; };
  const turned = pair(x);
  if (turned && turned.length === y.length && turned.every((w, i) => sameWord(w, y[i]))) return true;
  if (!x.length || !y.length) return x.length === y.length && squeeze(a) === squeeze(b);
  return x.length === y.length && x.every((w, i) => sameWord(canon(w), canon(y[i])));
}

// --- absolutes ---------------------------------------------------------------
// "not always", "almost never" and "no guarantee" are hedges, not absolutes.
const HEDGE = String.raw`(?<!\b(?:not|almost|nearly|hardly|practically|virtually|no|than)\s)(?<!n't\s)`;
const ABSOLUTE = [
  String.raw`${HEDGE}\b(?:always|never)\b(?!\s+mind\b)`,
  // "Guaranteed women the vote" is a past tense, not a promise.
  String.raw`${HEDGE}\bguarantees?\b|(?<=\b(?:is|are|was|were|be|been|it's)\s)guaranteed\b|\bguaranteed\s+to\b`,
  String.raw`${HEDGE}\bimpossible\b`,
  String.raw`\bevery\s+(?:single\s+)?time\b|\beach\s+(?:and\s+every\s+)?time\b|\babsolutely\b|\bcompletely\s+(?:true|false|right|wrong|safe|sure|certain)\b|\bevery\s+single\b|\bin\s+(?:every|all)\s+cases?\b|\bno\s+matter\s+what\b|\bwithout\s+(?:exception|fail)\b|\bno\s+exceptions?\b`,
  String.raw`\b100\s?%\s+(?:of\s+the\s+time|accurate|sure|certain|correct|true|reliable|right|safe)\b`,
  String.raw`(?:^|[.,;:]\s|\bthat\s)(?:everyone|everybody|nobody|no\s+one)\b`,
  String.raw`\bonly\s+ever\b|\bthe\s+only\s+(?:way|reason|thing|cause|source)\b`,
  String.raw`\bmust\s+be\s+(?:true|correct|right|wrong|false)\b`,
  String.raw`\b(?:no|nothing)\s+(?:[a-z]+\s+){0,2}(?:can|could|ever)\b|\bcan(?:not|'t)\s+ever\b`,
].join('|');
const absoluteRe = () => new RegExp(ABSOLUTE, 'gi');
// In an AI literacy card "Every AI answer…", "No chatbot…" and "Only experts…"
// are the test-wise tell. Elsewhere every / no / only / must are ordinary
// content ("Multiply every term by 3", "No net force acts on it", "Only the
// oxygen runs out"), so on their own they count only at the start of an
// option, in front of a word like these, on an AI literacy card.
const AI_QUANTIFIER_RE = /^(?:every|all|no)\s+(?:[a-z]+\s+)?(?:ai|chatbots?|answers?|models?|tools?|sources?|facts?|websites?|apps?|people|humans?|students?|information)\b|^only\s+(?:ai|chatbots?|humans?|people|experts?|programmers?)\b/i;

// "Every reaction gives off heat" is a claim about all of them on any card;
// "Multiply every term by 3" and "All of the oxygen" are not.
const QUANTIFIED_CLAIM_RE = /^(?:every\s+[a-z]+|all\s+(?!of\b)[a-z]+s)\s+(?:always\s+)?(?:is|are|has|have|gives?|needs?|makes?|causes?|turns?|becomes?|releases?|absorbs?|contains?|can|will|must|does|do)\b/i;
const FACT_SUBJECT_RE = /\b(?:math\w*|algebra|geometry|calculus|statistics|chem\w*|physics|biology|science|economics|history|government)\b/i;

/** Exactly one option carries an absolute that the question itself doesn't use.
 *  A key that states a definition or a law ("its energy never changes") may. */
function loneAbsolute(labels, itemType, question, { keyAt = -1, subject = '' } = {}) {
  const asked = straight(question).toLowerCase();
  const has = labels.map((label) => {
    const t = straight(label);
    const found = (t.match(absoluteRe()) || []).map((w) => w.toLowerCase())
      // "Impossible" beside "Certain" and "Likely" is a probability word.
      .filter((w) => !(w === 'impossible' && tokens(t).length <= 2))
      // "Which group …?" "Everyone equally": one of the groups, not a claim about all people.
      .filter((w) => !(/^\W*(?:everyone|everybody)$/.test(w) && /\b(?:who|whom|which (?:group|people|person|students?|users?))\b/.test(asked)));
    if (QUANTIFIED_CLAIM_RE.test(t)) found.push(t.split(' ').slice(0, 2).join(' ').toLowerCase());
    if (itemType === 'ai_literacy' && AI_QUANTIFIER_RE.test(t)) found.push(t.split(' ').slice(0, 2).join(' ').toLowerCase());
    return found.some((w) => !new RegExp(String.raw`\b${w.replace(/[^a-z0-9' ]/g, '.')}`).test(asked));
  });
  if (itemType !== 'ai_literacy' && has[keyAt] && FACT_SUBJECT_RE.test(subject)) return false;
  return has.filter(Boolean).length === 1;
}

// --- giveaways ---------------------------------------------------------------
function keyTooLong(labels, keyAt) {
  const lengths = labels.map(length);
  const key = lengths[keyAt];
  const next = Math.max(...lengths.filter((_, i) => i !== keyAt));
  return key >= LONG_KEY.minLength && key >= next * LONG_KEY.ratio && key - next >= LONG_KEY.extra;
}

// "If the temperature increases, what happens to the pressure?" may be
// answered "It increases": these words name a direction, not the answer.
const DIRECTION_RE = /^(?:increas|decreas|double|doubl|triple|tripl|halve|halv|rise|rise?s|fall|high|higher|low|lower|great|greate|less|larger|larg|small|smalle|faster|slower|fast|slow|stay|stays|chang|change|unchan|equal|true|fals|false|positi|negati|left|right)$/;

function keyInQuestion(labels, keyAt, question) {
  // "Is a whale a mammal or not?" has to name it; a number is checked as a number.
  if (/\bor not\b/i.test(question) || numbers.singleQuantity(labels[keyAt])) return false;
  const words = contentWords(labels[keyAt]).filter((w) => /[a-z]/.test(w) && !DIRECTION_RE.test(w));
  const wrong = labels.filter((_, i) => i !== keyAt);
  const specific = words.some((w) => w.length >= 4 && !/\d/.test(w));
  // The option's own phrase, when no other option's phrase is there as well
  // ("Which runs out first, hydrogen or oxygen?" names two).
  if (specific && phraseIn(question, labels[keyAt])) return !wrong.some((l) => phraseIn(question, l));
  // Or nearly all of a longer option's words, when the others have few.
  if (words.length < 3) return false;
  const asked = contentWords(question);
  return share(words, asked) >= 0.8 && wrong.every((l) => share(contentWords(l), asked) <= 0.4);
}

/** Questions written in a text, as sentences. */
function questionsIn(text) {
  return (straight(text).replace(/\n+/g, ' \n ').match(/[^.!?\n]*(?:\.(?=\S)[^.!?\n]*)*\?/g) || []).map((q) => squeeze(q)).filter(Boolean);
}

/** The same question, reworded a little: the same numbers and nearly the same words. */
function sameQuestion(a, b, threshold) {
  const [x, y] = [a, b].map((t) => [...new Set(contentWords(t))]);
  if (!x.length || !y.length) return false;
  const numbers = (l) => l.filter((w) => /^\W*\d/.test(w)).sort().join(' ');
  if (numbers(x) !== numbers(y)) return false;
  const common = x.filter((w) => y.includes(w)).length;
  const union = new Set([...x, ...y]).size;
  return union < 3 ? common === union && tokens(a).join(' ') === tokens(b).join(' ') : common / union >= threshold;
}

const RUNS_OUT_RE = /\b(?:(?:is|gets|be|are)\s+)?(?:used\s+up|runs?\s+out|run\s+out|gone)(?:\s+first)?\b|\b(?:the\s+)?limiting(?:\s+(?:reactant|reagent|one))?\b|\blimits(?:\s+the\s+reaction)?\b/gi;
/** Everything the card asks was already in that question: "Which one is the
 *  limiting reactant?" after "… which runs out first, hydrogen or oxygen?" */
function insideQuestion(card, other) {
  const words = (t) => [...new Set(contentWords(straight(t).replace(RUNS_OUT_RE, ' limitingone ')))].filter((w) => !/^(?:reacta|reagen|thing|answer|questi|first)$/.test(w));
  const [x, y] = [words(card), words(other)];
  if (!x.length || (x.length < 2 && x[0] !== stem('limitingone'))) return false;
  const asks = (t) => (/\b(what|which|why|how|who|when|where)\b/i.exec(t) || [''])[0].toLowerCase().replace('what', 'which');
  return asks(card) === asks(other) && x.every((w) => y.includes(w));
}

/** The answer already asked this in prose, or it is the student's question again. `asked`: whole
 *  earlier questions, compared whatever they end in ("Solve 3x + 7 = 22 for x."). */
function alreadyAsked(cardQuestion, { question = '', answer = '', asked = [] }) {
  if (asked.filter(Boolean).some((q) => sameQuestion(cardQuestion, q, 0.7) || insideQuestion(cardQuestion, q) || tokens(cardQuestion).join(' ') === tokens(q).join(' '))) return true;
  if (questionsIn(answer).some((q) => sameQuestion(cardQuestion, q, 0.7) || insideQuestion(cardQuestion, q))) return true;
  if (question && (sameQuestion(cardQuestion, question, 0.9) || numbers.sameAmounts(cardQuestion, question) || [...questionsIn(question), question].some((q) => insideQuestion(cardQuestion, q)))) return true;
  // It quotes the answer's opening sentence back.
  const line = String(answer).split('\n').map((l) => tokens(l)).find((l) => l.length) || [];
  return line.length >= 5 && ` ${tokens(cardQuestion).join(' ')} `.includes(` ${line.join(' ')} `);
}

// --- numbers -----------------------------------------------------------------
const ERROR_FINDING_RE = /\b(?:mistakes?|errors?|wrong|incorrect(?:ly)?|false|flaw|disagree)\b|\b(?:student|friend|classmate|chatbot|ai|assistant|someone|he|she|[A-Z][a-z]+)\s+(?:says?|said|wrote|writes|claims?|claimed|told|thinks?|thought|answers?|answered|got|gets)\b/i;

/** The computed value against the options, the question and the answer → a rule
 *  name, or null. `computed`: the question worked out in code, or null. */
function numericProblem(card, labels, keyAt, { answer, computed }) {
  const r = card.answer_expression === null ? null : evaluateExpression(card.answer_expression);
  if (!r) return 'answer_expression';
  const value = toNumber(r);
  const unit = card.answer_unit || '';
  const hits = labels.map((l) => numbers.labelStates(l, value, unit));
  if (!hits[keyAt]) return 'answer_mismatch';
  // "4 mol, half of the 8 mol": the value it starts with is the answer.
  if (/^\s*[$-]?\d/.test(labels[keyAt]) && !numbers.labelStates(labels[keyAt].split(/,\s|;|\s\(/)[0], value, unit)) return 'answer_mismatch';
  if (hits.filter(Boolean).length > 1) return 'answer_not_unique';
  if (computed && !numbers.labelStates(labels[keyAt], computed.value, unit)) return 'answer_mismatch';
  if (numbers.contradictsAnswer(card.question, answer, quantities(labels[keyAt])[0])) return 'answer_mismatch';
  if (numbers.questionStates(card.question, value, unit)) return 'answer_in_question';
  return !computed && (numbers.noWorking(card.answer_expression, card.question) || numbers.unrelatedNumber(card.answer_expression, card.question, answer)) ? 'answer_expression' : null;
}

const CONDITION_RE = /\b(?:if|when|unless|until|while|before|after|once|then|later|at first|sometimes|or)\b/i;
/**
 * An option that says two things that can't both hold: "x = 3, so x = 5",
 * "it is enough, so it is not enough", "needs more than you have, so there is
 * enough". Word patterns only; a condition ("if", "until", "or") ends it.
 */
function contradictsItself(label) {
  const t = straight(label).toLowerCase();
  if (CONDITION_RE.test(t)) return false;
  // One variable, two values.
  const seen = new Map();
  for (const m of plainMath(t).matchAll(/(?<![a-z0-9)^*/+-])(?<![)^*/+-]\s)([a-z])\s*=\s*(-?\d+(?:\.\d+)?)(?!\s*[\d.a-z(*/+^-])/g)) {
    if (seen.has(m[1]) && seen.get(m[1]) !== Number(m[2]) && /\b(?:so|because|since|therefore|thus|means)\b/.test(t)) return true;
    seen.set(m[1], Number(m[2]));
  }
  // "… is W … (it) is not W"
  const yes = /\b([a-z0-9₀-₉]+)\s+(?:is|are|was|were)\s+(?!not\b)([a-z]+(?:\s[a-z]+)?)/g;
  for (const m of t.matchAll(yes)) {
    const [w, subject] = [m[2].split(' ')[0], m[1]];
    if (STOP.has(w)) continue;
    const no = new RegExp(String.raw`\b(it|they|${subject})\s+(?:(?:is|are|was|were)\s+not|(?:is|are|was|were)n't)\s+${w}\b`);
    if (no.test(t)) return true;
  }
  if (/\b(?:stays?|remains?)\s+(?:the\s+same|constant|unchanged)\s+(?:and|but)\s+(?:also\s+)?(?:it\s+)?(?:increases|decreases|doubles|halves|changes|rises|falls)\b/.test(t)) return true;
  if (/\bboth\s+(?:the\s+)?(?:limiting|true|correct)\s+and\s+(?:in\s+)?(?:excess|false|incorrect|wrong)\b/.test(t)) return true;
  // Needs more than there is, and yet there is enough (or the reverse).
  const needs = /\b(?:needs?|needed|requires?|required|takes?|uses?)\b/.test(t);
  const lacks = /\b(?:not enough|n't enough|too little)\b/.test(t);
  const supply = String.raw`(?:available|on hand|you have|we have|there (?:is|are))`;
  if (needs && !lacks && new RegExp(String.raw`\bmore than\b.*\b${supply}\b.*\b(?:enough|plenty)\b`).test(t)) return true;
  return needs && lacks && new RegExp(String.raw`\b(?:less|fewer) than\b.*\b${supply}\b`).test(t);
}

// --- the card ----------------------------------------------------------------
const TASK_RE = /^(?:solve|find|calculate|compute|evaluate|simplify|choose|pick|complete|name|fill|balance|convert|identify|order|round|factor|estimate|write|expand|compare)\b/i;
const fail = (rule, where = '') => ({ ok: false, rule, detail: where ? `${RULES[rule]} (${where})` : RULES[rule] });

const MAX_CONTEXT = 6000; // of the chat texts, so a very long one can't stall the check

function validateCard(card, ctx = {}) {
  const [question, answer] = [ctx.question, ctx.answer].map((t) => String(t ?? '').slice(0, MAX_CONTEXT));
  if (!card || typeof card !== 'object' || Array.isArray(card)) return fail('shape');
  const text = (v) => (typeof v === 'string' ? v.replace(INVISIBLE_RE, '').trim() : v);
  const lower = (v) => (typeof v === 'string' ? v.trim().toLowerCase() : v);
  const orNull = (v) => (v === undefined || v === null || (typeof v === 'string' && PLACEHOLDER_RE.test(v.trim())) ? null : text(v));
  const fit = lower(card.fit);
  if (fit === 'skip') return { ok: true, value: { fit: 'skip' } };

  const value = { ...card, fit, item_type: lower(card.item_type), question: text(card.question), key: lower(card.key) };
  for (const l of LETTERS) {
    // "None" can be a real option ("how many are left over?"); only an empty one is absent.
    const o = text(card[`option_${l}`]);
    value[`option_${l}`] = o === undefined || o === '' ? null : o;
    value[`misconception_${l}`] = orNull(card[`misconception_${l}`]);
  }
  value.answer_expression = orNull(card.answer_expression);
  value.answer_unit = orNull(card.answer_unit);
  const optional = [...LETTERS.flatMap((l) => [value[`option_${l}`], value[`misconception_${l}`]]), value.answer_expression, value.answer_unit];
  if (fit !== 'ask' || !ITEM_TYPES.includes(value.item_type) || typeof value.question !== 'string' || !value.question
    || optional.some((v) => v !== null && typeof v !== 'string')) return fail('shape');

  const present = LETTERS.filter((l) => value[`option_${l}`] !== null);
  const labels = present.map((l) => value[`option_${l}`]);
  const keyAt = present.indexOf(value.key);
  if (keyAt === -1) return fail('key');
  const long = present.find((l) => length(value[`option_${l}`]) > MAX_OPTION);
  if (length(value.question) > MAX_QUESTION || long) return fail('length', long ? `option ${long}` : 'question');
  if (!/\?|_{2,}|:$/.test(value.question) && !TASK_RE.test(value.question)) return fail('not_a_question');
  const code = CODE_SUBJECT_RE.test(String(value.subject || ''));
  if (!isPlain(value.question, code)) return fail('plain_text', 'question');
  const marked = present.find((l) => !isPlain(value[`option_${l}`], code));
  if (marked) return fail('plain_text', `option ${marked}`);

  const next = ctx.next === true;
  if (!(next ? ['a', 'b'] : ['a', 'b', 'c']).every((l) => present.includes(l))) return fail('option_count');
  const wrong = present.filter((l) => l !== value.key);
  const named = (l) => typeof value[`misconception_${l}`] === 'string' && length(value[`misconception_${l}`]) >= 3;
  if (value[`misconception_${value.key}`] !== null) return fail('misconception', 'the correct option has one');
  if (present.length === 4 && !next) {
    const names = wrong.map((l) => value[`misconception_${l}`]).filter(Boolean).map((m) => tokens(m).join(' '));
    if (!named('d') && value.key !== 'd') return fail('option_count');
    if (new Set(names).size !== names.length) return fail('option_count');
  }
  const meant = wrong.map((l) => value[`misconception_${l}`]).filter(Boolean).map((m) => tokens(m).join(' '));
  if (new Set(meant).size !== meant.length) return fail('misconception', 'two are the same');
  const unnamed = !next && wrong.find((l) => !named(l));
  if (unnamed) return fail('misconception', `option ${unnamed}`);

  const meta = present.find((l) => META_RE.some((re) => re.test(straight(value[`option_${l}`]))));
  if (meta) return fail('meta_option', `option ${meta}`);
  // A tapped option is sent as the student's own message, and stays one in the
  // thread: "I am 11 years old" would end the chat (lib/underThirteen).
  const personal = present.find((l) => saysUnder13(value[`option_${l}`]) || disclosesDanger(value[`option_${l}`]));
  if (personal) return fail('own_words', `option ${personal}`);
  const judged = present[verdictOption(labels, value.question)];
  if (judged) return fail('option_verdict', `option ${judged}`);
  const lettered = present.find((l) => refersToLetter(value[`option_${l}`], value.question));
  if (lettered) return fail('letter_reference', `option ${lettered}`);
  if (LETTER_REF_RE.some((re) => re.test(value.question))) return fail('letter_reference', 'question');

  const strict = PUNCTUATION_TOPIC_RE.test(value.question) || code;
  const form = numbers.asksAboutForm(value.question);
  for (let i = 0; i < labels.length; i += 1) {
    for (let j = i + 1; j < labels.length; j += 1) {
      if (sameLabel(labels[i], labels[j], { strict }) || (!form && !strict && numbers.equalValues(labels[i], labels[j]))) return fail('duplicate_options', `options ${present[i]} and ${present[j]}`);
    }
  }
  if (loneAbsolute(labels, value.item_type, value.question, { keyAt, subject: String(value.subject || '') })) return fail('absolute_option');
  if (keyTooLong(labels, keyAt)) return fail('long_key');
  if (keyInQuestion(labels, keyAt, value.question)) return fail('key_in_question');
  if (alreadyAsked(value.question, { question, answer, asked: ctx.asked })) return fail('repeated_question');

  // What the card holds decides, not what it calls itself: a key that is one
  // value, asked for with numbers, is worked out whatever its item_type. So is
  // a count with words after it ("3 tokens, one per word") under "how many".
  // "Which is largest, 0.5, 0.45 or 0.405?" only picks one of its own numbers.
  const listed = /\bwhich\b|\b(?:larg|small|great|bigg|high|low|clos)est\b/i.test(value.question) && !/\bhow (?:many|much)\b/i.test(value.question)
    && labels.filter((l) => { const q = numbers.singleQuantity(l); return q && quantities(value.question).some((x) => quantityEquals(x, q.value, q.unit)); }).length >= 2;
  const leads = numbers.leadQuantity(labels[keyAt]) !== null
    && (/\bhow (?:many|much)\b/i.test(value.question) || (!/\bwhich\b/i.test(value.question) && labels.every((l) => { const q = numbers.leadQuantity(l); return q && q.unit; })));
  const numeric = value.item_type === 'numeric' || (!form && !listed && (leads || numbers.singleQuantity(labels[keyAt]) !== null) && numbers.asksForNumber(value.question));
  const keyed = numbers.leadQuantity(labels[keyAt]);
  if (keyed && keyed.unit && keyed.info.dim === 'percent^1' && /\bhow many\b/i.test(value.question) && !/%|\bpercent/i.test(value.question)) return fail('answer_kind');
  let checked = null;
  // Worked out without the model's arithmetic, for a key in words as well
  // ("which one runs out first?").
  const own = solve.workOut(value.question, answer);
  const verdicts = own ? labels.map((l) => own.judge(l, value.answer_unit)) : [];
  const keyRight = verdicts[keyAt] === true;
  if (verdicts[keyAt] === false || (verdicts[keyAt] === null && verdicts.includes(true))) return fail('answer_mismatch');
  if (solve.falseLimit(labels[keyAt], { question: value.question, sources: [answer] })) return fail('answer_mismatch');
  if (numeric && keyed && ((solve.limitClaims(labels[keyAt]).length && !solve.limitKnown(value.question, [answer]))
    || solve.strayReactant(labels[keyAt], { question: value.question, sources: [answer] }))) return fail('limit_claim');
  if (!own && keyed && solve.countsTokens(value.question)) return fail('token_count');
  if (numeric) {
    const computed = numbers.questionValue(value.question, answer);
    const problem = numericProblem(value, labels, keyAt, { answer, computed });
    // Arithmetic it can't read ("sqrt(9)") doesn't matter when code has the answer.
    if (problem && !(problem === 'answer_expression' && keyRight)) return fail(problem);
    if (problem) value.answer_expression = null;
    else if (!keyRight && solve.wrongUnits(value.answer_expression, value.question, labels[keyAt], value.answer_unit)) return fail('answer_mismatch');
    checked = computed || keyRight ? 'code' : 'expression';
  } else {
    checked = keyRight ? 'code' : null;
    // Nothing checked it, so the card doesn't keep it.
    value.answer_expression = null;
    value.answer_unit = null;
  }
  // "Which equation is balanced?"
  if (/\bbalanced\b/i.test(value.question) && !/\b(?:not|isn't|un)\s?-?balanced\b/i.test(value.question)) {
    const balance = labels.map((l) => parseEquation(plainMath(l)));
    if (balance[keyAt] && !balance[keyAt].balanced) return fail('false_math', `option ${value.key}`);
    if (balance[keyAt] && balance.some((b, i) => i !== keyAt && b && b.balanced)) return fail('answer_not_unique');
  }
  const context = [value.question, ...labels].join(' ');
  // "Which one adds the fractions wrongly?" needs a false option.
  const asksForWrong = /\b(?:which|what|who|where)\b.*\b(?:wrong(?:ly)?|incorrect(?:ly)?|false|not true|mistakes?|errors?)\b/i.test(value.question);
  const falseAt = !asksForWrong && present.find((l) => falseMathClaims(value[`option_${l}`], { context }).length);
  if (falseAt) return fail('false_math', `option ${falseAt}`);
  // "A student wrote 2 × 3 = 5. What went wrong?" is a good question.
  if (!ERROR_FINDING_RE.test(value.question) && falseMathClaims(value.question, { context }).length) return fail('false_math', 'question');
  const contradicts = present.find((l) => contradictsItself(value[`option_${l}`]));
  if (contradicts) return fail('self_contradiction', `option ${contradicts}`);
  return { ok: true, value, checked };
}

/** A question asked on its own, for a typed answer → null, or the rule it breaks. */
function promptRule(prompt, { question = '', answer = '', asked = [] } = {}) {
  if (length(prompt) > MAX_QUESTION) return 'length';
  if (!/\?|_{2,}|:$/.test(prompt) && !TASK_RE.test(prompt)) return 'not_a_question';
  if (!isPlain(prompt, false)) return 'plain_text';
  if (LETTER_REF_RE.some((re) => re.test(prompt))) return 'letter_reference';
  // "Which of these …?" needs the options that are not there.
  if (/\b(?:these|those|following|options?|choices?|above|below)\b/i.test(prompt)) return 'option_count';
  if (alreadyAsked(prompt, { question, answer, asked })) return 'repeated_question';
  return !ERROR_FINDING_RE.test(prompt) && falseMathClaims(prompt).length ? 'false_math' : null;
}

/**
 * The hook in lib/coach/cardCall.js hands over { itemType, prompt, choices,
 * key, misconceptions, answerExpression, answerUnit, skill }; the model's own
 * fields have other names. Both work here → null, or the rule broken.
 */
function contractShape(card) {
  if (!card || !Array.isArray(card.choices)) return card;
  const at = (list, id) => (list || []).find((c) => c && String(c.id).toLowerCase() === id);
  const out = {
    fit: card.fit || 'ask', item_type: card.itemType, question: card.prompt, key: card.key, subject: card.subject || (card.skill && card.skill.subject) || '',
    answer_expression: card.answerExpression ?? null, answer_unit: card.answerUnit ?? null,
  };
  for (const l of LETTERS) {
    out[`option_${l}`] = (at(card.choices, l) || {}).label ?? null;
    out[`misconception_${l}`] = (card.misconceptions || {})[l] ?? null;
  }
  return out;
}
const cardRule = (card, ctx) => { const r = validateCard(contractShape(card), ctx || {}); return r.ok ? null : r.rule; };

// --- which one runs out, which one is left ------------------------------------------
const FORMULA_NAME = new Map(Object.entries(NAMES).map(([formula, names]) => [formula, names[0]]));
const OTHER_NAMES = Object.values(NAMES).flatMap((names) => names.slice(1).map((n) => [n, names[0]])).sort((a, b) => b[0].length - a[0].length);
const OTHER_NAMES_RE = new RegExp(String.raw`\b(?:${OTHER_NAMES.map(([n]) => n.replace(/[()]/g, '\\$&')).join('|')})(?![\w)])`, 'gi');
const NAME_OF = new Map(OTHER_NAMES);
const FORMULA_WORD_RE = /(?<![A-Za-z0-9)])(?:[A-Z][a-z]?\d*|\((?:[A-Z][a-z]?\d*)+\)\d*)+(?![A-Za-z0-9'])/g;
const ABOUT_NAMES_RE = /\b(?:formulas?|symbols?|names?|named|called|known as|stands? for)\b/i;

/** Every substance by one name: "O₂" and "O2" as "oxygen". Terms of an equation stay. `chemical`:
 *  the card is about substances, so a single letter ("S") may be one too. */
function named(text, chemical) {
  const t = plainMath(straight(text));
  return t.replace(FORMULA_WORD_RE, (f, at) => {
    const name = FORMULA_NAME.get(f);
    const inEquation = /(?:[+→⟶⇒⇌>=]\s*)$/.test(t.slice(0, at)) || /^\s*(?:[+→⟶⇒⇌=]|->)/.test(t.slice(at + f.length));
    return !name || inEquation || f === 'He' || (f.length === 1 && !chemical) ? f : name;
  })
    .replace(OTHER_NAMES_RE, (n) => NAME_OF.get(n.toLowerCase()) || n)
    .replace(/\b([a-z]+(?: [a-z]+)?) \(\1\)/gi, '$1'); // "Oxygen (O₂)"
}
const SUBSTANCE_NAMES_RE = new RegExp(String.raw`\b(?:${[...new Set(FORMULA_NAME.values())].map((n) => n.replace(/[()]/g, '\\$&')).join('|')})\b`, 'i');

/** The open card with its substances by name, or null when the card is about the names themselves. */
function namedCard(c) {
  if (ABOUT_NAMES_RE.test(c.question)) return null;
  const chemical = [c.question, c.key, ...c.wrong].some((t) => SUBSTANCE_NAMES_RE.test(named(t, false)));
  const read = (t) => named(t, chemical);
  return { ...c, read, question: read(c.question), key: read(c.key), wrong: c.wrong.map(read) };
}

const USED_UP_RE = /\b(?:us(?:ed|es|e|ing)(?:\s+(?:it|them|all|\w+))?\s+up|r[ua]n(?:s|ning)?\s+out|gone|limit(?:s|ed|ing)?|consumed\s+(?:first|completely|entirely|fully)|(?:completely|fully|all)\s+consumed|(?:finish(?:es)?|goes|disappears)\s+first|first\s+to\s+(?:go|disappear)|depleted|exhausted|bottleneck|in\s+short\s+supply|short\s+of|too\s+little)\b/gi;
const LEFT_OVER_RE = /\b(?:left[\s-]?over|left\s+behind|left(?!\s+(?:side|hand|of|to)\b|-hand)|(?:in\s+)?excess|(?<!\badd(?:ing|ed|s)?\s)extra|remain(?:s|ing)?|to\s+spare|spare|surplus|unused|unreacted|outlasts?|enough|plenty)\b/gi;
const NOT_RE = /\b(?:not|never|no|none|nor|neither|cannot|isn't|doesn't|won't|without)\b|n't\b/i;
const HYPOTHETICAL_RE = /\b(?:if|unless|suppose|imagine|would|whichever|whether|until)\b/i;
const CLAUSE_RE = /[,;:]\s+|\s+(?:so|but|while|whereas|although|though|because|since|before|after|once|then|which|leaving|as|and)\s+(?=\S)/i;
const PART_RE = /[,;:]\s+|\s+(?:so|but|while|whereas|although|though|because|since)\s+/i;
const NO_THING_RE = /^(?:neither|both|none|no|they|it|all|nothing|there)\b/i;

/**
 * What a text says about which thing is used up first and which is left over,
 * on a card that asks for one of them ("Which gas is used up first?") →
 * [{ right, sure, hypothetical }], one for each time it is said, or null for
 * any other card. `right`: it fits the keyed option (it is the one asked for,
 * or another option is in the other state). Not `sure` when the clause names
 * two things and the state goes with the farther one ("oxygen limits how much
 * hydrogen reacts" says it of oxygen).
 */
function usedUpClaims(text, c) {
  const asks = c.question.split(/[,;:.]\s+/).filter((x) => /\b(?:which|what)\b/i.test(x)).pop() || '';
  const [usedUp, leftOver] = [asks.search(USED_UP_RE), asks.search(LEFT_OVER_RE)];
  if (usedUp === -1 && leftOver === -1) return null;
  // "Which one do you not have enough of?" asks for the one used up.
  const wantsUsedUp = (usedUp !== -1 && (leftOver === -1 || usedUp < leftOver)) !== NOT_RE.test(asks);
  // The thing an option names: a short label itself, or the substance in a long one.
  const thing = (label) => {
    if (NO_THING_RE.test(label.trim()) || /\d/.test(label)) return null;
    const words = tokens(label).filter((w) => !/^(?:the|an?)$/.test(w));
    const found = SUBSTANCE_NAMES_RE.exec(label);
    const name = words.length <= 2 ? words : found ? tokens(found[0]) : [];
    return name.length ? name.map(stem).join(' ') : null;
  };
  const key = thing(c.key);
  const others = c.wrong.map(thing).filter((t) => t && t !== key);
  if (!key || !others.length) return null;

  const claims = [];
  let last = null; // the one thing the clause before named: "Look at the oxygen. It runs out first."
  for (const sentence of straight(text).replace(/[*_`#]/g, '').split(/(?<=[.!?])\s+|\n+/)) {
    // "Hydrogen and oxygen" together say nothing about either.
    let s = ` ${plainMath(sentence)} `;
    const names = (w) => tokens(w).map(stem).join(' ');
    s = s.replace(/([\w-]+)\s+(?:and|or|nor|&)\s+(?:the\s+)?([\w-]+)/gi, (all, a, b) => ([names(a), names(b)].every((n) => n === key || others.includes(n)) ? ' them ' : all));
    for (const clause of s.split(CLAUSE_RE)) {
      if (!clause || !clause.trim()) continue;
      const words = [...clause.matchAll(/[\w'-]+/g)].map((m) => ({ at: m.index, w: names(m[0]) }));
      const said = words.flatMap(({ at }, i) => [key, ...others].filter((t) => words.slice(i, i + t.split(' ').length).map((x) => x.w).join(' ') === t).map((t) => ({ at, t })));
      const here = said.length ? said : (last && /\b(?:it|this|that)\b/i.test(clause) ? [{ at: -1, t: last }] : []);
      const negated = NOT_RE.test(clause);
      for (const [re, up] of [[USED_UP_RE, true], [LEFT_OVER_RE, false]]) {
        for (const m of clause.matchAll(re)) {
          const [before, after] = [here.filter((x) => x.at < m.index).pop(), here.find((x) => x.at > m.index)];
          // "the limiting reactant is oxygen", "excess hydrogen", "runs out of oxygen"
          const names2nd = /^(?:limiting|(?:in\s+)?excess|extra|spare|surplus|unused|unreacted|remaining|enough|plenty)$/i.test(m[0]) || /^\s+of\b/i.test(clause.slice(m.index + m[0].length));
          const near = names2nd && after && !/\b(?:is|are|was|were)\s+(?:the\s+|in\s+|all\s+|an?\s+)*$/i.test(clause.slice(0, m.index)) ? after : before || after;
          for (const x of new Set([before, after].filter(Boolean))) {
            claims.push({ right: (x.t === key) === ((up !== negated) === wantsUsedUp), sure: x === near, hypothetical: HYPOTHETICAL_RE.test(clause) });
          }
        }
      }
      if (said.length) last = new Set(said.map((x) => x.t)).size === 1 ? said[0].t : null;
    }
  }
  return claims;
}

/** Does a `why` name a wrong option as what the question asks for, and the keyed one less so? */
function namesWrongOption(text, c) {
  const claims = usedUpClaims(text, c);
  if (claims) return claims.some((x) => x.sure && !x.right && !x.hypothetical);
  const topic = topicWords(c);
  if (topic.length < 2) return false;
  let [wrong, right] = [0, 0];
  for (const clause of straight(text).split(PART_RE)) {
    if (!clause || NEGATION_RE.test(clause) || HYPOTHETICAL_RE.test(clause) || /\btoo\s+\w+\s+to\b/i.test(clause)) continue;
    const states = share(topic, contentWords(clause));
    if (phraseIn(clause, c.key)) right = Math.max(right, states);
    else if (c.wrong.some((l) => contentWords(l).length > 0 && phraseIn(clause, l))) wrong = Math.max(wrong, states);
  }
  return wrong >= 0.5 && wrong > right;
}
/** What the last part of the question asks about, without the options' own words. */
function topicWords(c) {
  const wordsOf = (label) => { const w = contentWords(label); return w.length ? w : tokens(label).map(stem); };
  const ask = contentWords(c.question.split(/[,;:.]\s/).filter((x) => x.trim()).pop() || '').filter((w) => !/\d/.test(w));
  return ask.filter((w) => !wordsOf(c.key).includes(w) && !c.wrong.some((l) => wordsOf(l).includes(w)));
}

// --- where an option is stated -----------------------------------------------------
const DENIED_RE = /(?:\b(?:not|never|rather than|instead of|wrong|than)|n't)\s+(?:(?:just|only|the|a|be|get|about|exactly|\w+ing)\s+)*$/i;
const RESULT_RE = /(?:\b(?:answer|result|total|solution)\b[^,.;]*?(?:\bis\b|=|:)|\b(?:therefore|comes?\s+(?:out\s+)?(?:to|as|at)))\s*(?:about\s+|only\s+)?$/i;

/** Each place the text states this option → [{ at, denied, result }], in order. A number is
 *  compared as a value; anything else by its words. */
function statedAt(text, label, question = '') {
  const t = digitsForWords(plainMath(straight(text)).replace(/[*_`#]/g, ''));
  const lead = (at) => ({ at, denied: DENIED_RE.test(t.slice(0, at)), result: RESULT_RE.test(t.slice(0, at)) });
  const own = numbers.singleQuantity(label);
  const out = [];
  if (own) {
    let from = 0;
    for (const q of quantities(t)) {
      const rest = t.slice(from);
      const found = q.form ? rest.search(/\d[\d.,]*(?:\s+\d+)?\s*(?:\/\s*\d|[*x]\s*10\s*\^)/i) : rest.indexOf(q.src);
      const at = from + Math.max(0, found);
      from = at + (q.form ? 1 : q.src.length);
      if (quantityEquals(q, own.value, own.unit) && !numbers.ofSomethingElse(t.slice(at), question)) out.push(lead(at));
    }
    return out;
  }
  const want = tokens(label).map(stem);
  const words = [...t.matchAll(/\S+/g)].flatMap((m) => tokens(m[0]).map((w) => ({ at: m.index, w: stem(w) })));
  words.forEach((w, i) => { if (want.length && want.every((x, k) => words[i + k] && words[i + k].w === x)) out.push(lead(w.at)); });
  return out;
}

/**
 * Do worked steps end at the right option? The last sentence of the last line
 * that states an option has to state the keyed one, after any other, and not
 * give another option as the result.
 */
function endsAtKey(text, card) {
  const c = openCard(card);
  if (!c) return false;
  const line = String(text || '').split('\n').map((l) => l.trim()).filter(Boolean).pop() || '';
  const form = namedCard(c);
  const read = (t) => (form ? form.read(t) : t);
  const [key, wrong] = form ? [form.key, form.wrong] : [c.key, c.wrong];
  const direction = directionOf(key);
  for (const sentence of line.split(/(?<=[.!?])\s+/).reverse()) {
    const s = read(sentence);
    let right = statedAt(s, key, c.question).filter((x) => !x.denied);
    const others = wrong.flatMap((l) => statedAt(s, l, c.question)).filter((x) => !x.denied);
    if (!right.length && direction && DIRECTIONS[direction].test(s.toLowerCase())) right = [{ at: 0 }];
    // A longer option in other words; never a number.
    if (!right.length && !others.length && !numbers.singleQuantity(key) && !direction && revealsOpenCard(sentence, card)) return true;
    if (!right.length && !others.length) continue;
    if (!right.length || others.some((x) => x.result)) return false;
    return right.some((x) => x.result) || !others.some((x) => x.at > right[right.length - 1].at);
  }
  return false;
}

/** The card's `why` → null, or the WHY_RULES name it breaks. `question` and `answer` are the
 *  chat's: a balanced equation in them checks a stated ratio. */
function whyRule(why, card, { question = '', answer = '' } = {}) {
  const c = openCard(card);
  const text = typeof why === 'string' ? why.trim() : '';
  if (!c || length(text) < 8 || length(text) > MAX_WHY || !isPlain(text, false) || /\?/.test(text)) return 'why';
  if ((text.match(/[.!](?=\s+\S)/g) || []).length > 1 || refersToLetter(text, c.question)) return 'why';
  if (falseAbsolutes(text).length) return 'why_absolute';
  if (falseMathClaims(text, { context: [c.question, c.key, ...c.wrong].join(' ') }).length || contradictsItself(text)) return 'why_false_math';
  // "8 mol, limited by H₂", because N₂ is the limit.
  const [keyLimit, whyLimit] = [solve.limitClaims(c.key), solve.limitClaims(text)];
  if (keyLimit.length && whyLimit.length && !whyLimit.some((f) => keyLimit.includes(f))) return 'why_wrong_option';
  // A number card whose reason reaches a wrong option and not the right one.
  const own = numbers.singleQuantity(c.key);
  if (own) {
    const said = quantities(text);
    const states = (label) => { const q = numbers.singleQuantity(label); return q && said.some((x) => quantityEquals(x, q.value, q.unit)); };
    if (!states(c.key) && c.wrong.some(states)) return 'why_false_math';
    const right = statedAt(text, c.key, c.question);
    if (right.length && right.every((x) => x.denied)) return 'why_false_math'; // "9 mol, not 12 mol"
    if (c.wrong.some((l) => statedAt(text, l, c.question).some((x) => x.result && !x.denied))) return 'why_false_math';
  } else if (/^\s*-?\d[\d.,]*\s+[a-z]/i.test(c.key)) {
    // An amount of something that is no unit here: "144 miles", "12 students".
    const said = (label) => statedAt(text, label, c.question);
    const wrong = c.wrong.flatMap(said).filter((x) => !x.denied);
    const right = said(c.key);
    if (wrong.some((x) => x.result) || (wrong.length && !right.length) || (right.length && right.every((x) => x.denied))) return 'why_false_math';
  } else {
    const byName = namedCard(c);
    if (byName ? namesWrongOption(byName.read(text), byName) : namesWrongOption(text, c)) return 'why_wrong_option';
  }
  if (numbers.falseRatio(text, [c.question, answer, question])) return 'why_false_math';
  return solve.falseLimit(text, { question: c.question, sources: [answer, question] }) ? 'why_false_math' : null;
}

// --- the answer's own question -------------------------------------------------
const NUDGE_RE = /^(?:take a (?:guess|look|moment)|give it a (?:try|go|shot)|try it|have a go|think (?:about|it)|tell me|let me know|go ahead|just guess|no rush)\b/i;
// What to do with the question, not an answer to it.
const REPLY_RE = /^(?:(?:just|please|then|now)\s+)?(?:type|write|send|share|reply|post|tell me|show me|enter|pick|choose|give me)\b/i;
// A short sentence that leans on the question before it, and answers nothing.
const LEANS_RE = /^(?:then (?:i|we)\b|if (?:not|so|yes|no)\b|(?:i|we) can (?:also|then)\b|(?:i|we) assumed\b|look (?:at|back)\b|work (?:it|that|this) out\b|(?:try|check|compare|use|start|picture|imagine|count|remember|guess|pause|write|sketch|draw|see if|answer|decide|consider)\b)/i;
const ANSWERS_RE = /[:=]|\b(?:so|because|since|therefore|which means)\b/i;
// A question to the student is one whatever follows it.
const TO_STUDENT_RE = /\b(?:(?:could|can|would|will) you (?:please )?(?:share|send|tell|give|show|type|paste|write|check|say|explain)\b|(?:do you )?want me to\b|would you like\b|do you want\b|shall i\b|should i\b)|^(?:so,? )?(?:is it|do you mean|did you mean|are you asking)\b.*\bor\b/i;
const HINT_RE = /^[*_(\s]*(?:hint|tip|clue|note)\b\s*[*_]*\s*[:.-]/i;
const ASKS_RE = /^(?:(?:so|and|but|now|ok(?:ay)?)[, ]+)?(?:what|why|how|who|which|when|where|did|does|do|is|are|was|were|can|could|would|will|should|have|has)\b/i;

/**
 * Does the answer end in a question of its own? The last sentence decides,
 * not the last line. Not counted: a heading, a quoted block, a question that
 * is only quoted ('ask yourself: "is this true?"'). Counted: a question
 * followed by a short nudge ("Which runs out first? Take a guess!"), by one
 * short sentence that leans on it ("Could you share the numbers? Then I can
 * work it out."), by emoji, or by its own lettered choices.
 */
function endsWithQuestion(answerText) {
  const lines = straight(answerText)
    .replace(/```[\s\S]*?(?:```|$)/g, ' ')
    .replace(/\[\/?[A-Z_]+(?::[^\]\n]*)?\]/g, ' ')
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !/^#{1,6}\s/.test(l) && !/^>/.test(l) && !/^[-*_]{3,}$/.test(l));
  // Its lettered choices, or a hint on its own line, belong to the question.
  while (lines.length > 1 && (/^(?:[-*]\s+)?\(?[A-D][).]\s/.test(lines[lines.length - 1]) || HINT_RE.test(lines[lines.length - 1]))) lines.pop();
  if (!lines.length) return false;
  let text = lines[lines.length - 1].replace(/^(?:[-*•]|\d+[.)])\s+/, '').replace(/[*_`]/g, '');
  // "Which runs out first? (Hint: compare the ratios.)"
  text = text.replace(/(\?["']?)\s*[([][^()[\]?]*[)\]][.!]?\s*$/, '$1');
  const trimmed = (t) => t.replace(/[\s\p{Extended_Pictographic}\u{1F3FB}-\u{1F3FF}\u200d\ufe0f]+$/u, '');
  text = trimmed(text);
  // Sentences of the last line; a "." inside a number or a word is not an end.
  const split = (t) => t.match(/[^.!?…]*(?:[.!?…](?![\s"')\]]|$)[^.!?…]*)*(?:[.!?…]+["')\]]*|$)/g).map((x) => trimmed(x).trim()).filter(Boolean);
  const sentences = split(text);
  // The last sentence may be a line of its own.
  if (sentences.length === 1 && lines.length > 1) sentences.unshift(...split(trimmed(lines[lines.length - 2].replace(/[*_`]/g, ''))));
  const leans = (t, before) => TO_STUDENT_RE.test(before) || (tokens(t).length <= 12 && LEANS_RE.test(t) && !ANSWERS_RE.test(t));
  let last = sentences.pop() || '';
  if (sentences.length && !last.includes('?') && ((tokens(last).length <= 7 && NUDGE_RE.test(last)) || REPLY_RE.test(last) || HINT_RE.test(last)
    || (/\?["')\]\s]*$/.test(sentences[sentences.length - 1]) && leans(last, sentences[sentences.length - 1])))) last = sentences.pop();
  const end = /([?!….]*\?[?!….]*)(["')\]\s]*)$/.exec(last);
  if (!end) return false;
  if (!/["']/.test(end[2])) return true;
  // The mark is inside a quotation: it counts only when the sentence around
  // it asks too, or the quotation is the whole sentence's own bracket.
  const quote = /["']/.exec(end[2])[0];
  const before = last.slice(0, end.index);
  const opens = before.lastIndexOf(quote);
  if (opens === -1) return sentences.join(' ').split(quote).length % 2 === 1;
  return ASKS_RE.test(before.slice(0, opens).trim());
}

/** A short key that only says which way something goes; "stays the same" has
 *  its own check (SAME_RE). */
function keyDirection(key) {
  const name = directionOf(key);
  if (name) return name !== 'same';
  return /^(?:it |they )?(?:mostly |only )?(?:(?:moves?|goes|flows?|diffuses?) )?(?:out of|into|out|in|toward|towards|away from)(?: of)?(?: (?:the|its|a))?(?: \w+)?$/.test(squeeze(straight(key)).toLowerCase().replace(/[.!]$/, ''));
}

// --- help on an open card --------------------------------------------------------
// "It stays the same", in other words.
const SAME_RE = /\b(?:(?:stays?|remains?|keeps?|is|are|be|ends? up) (?:\w+ )?the same(?! as\b)|the same (?:amount|number|quantity|yield|total)|unchanged|constant|unaffected|unused|regardless|no (?:more|extra|additional|further|new|change|difference|effect)|nothing (?:more|extra|new|changes|happens)|(?:does|do|did|will|would) nothing|just sits?|sits? (?:there|around)|(?:can(?:'t|not)|won't|doesn't|don't|wouldn't|couldn't|not) (?:\w+ )?(?:make|get|give|form|produce|add|change|matter|affect|help|rise|fall|grow|increase|decrease))\b/i;
/** Said about what the question is about, not about another example ("more bread makes no more sandwiches"). */
const tellsSame = (help, c) => {
  const asked = contentWords(c.question);
  const sentences = help.split(/(?<=[.!?])\s+|\n+/);
  return sentences.some((s, i) => SAME_RE.test(s) && contentWords(`${sentences[i - 1] || ''} ${s}`).some((w) => asked.includes(w)));
};
const TIMES = { twice: 2, double: 2, doubled: 2, triple: 3, tripled: 3, thrice: 3, half: 0.5 };
/** The values a text gives without writing them: "a dozen", "three times as many" (of any number around). */
function impliedValues(help, question) {
  const dozens = [];
  const t = digitsForWords(help.toLowerCase().replace(/\b(half a|a|one|two) dozen\b/g, (_, n) => { dozens.push({ 'half a': 6, two: 24 }[n] || 12); return ' '; }));
  const around = [...dozens, ...[...t.matchAll(/(?<![\w.])\d+(?:\.\d+)?(?![\w.]*\d)/g)].map((m) => Number(m[0])), ...quantities(question).map((q) => q.value)];
  const by = [...t.matchAll(/(?<![\w.])(\d+(?:\.\d+)?)\s+times\b|\b(twice|doubled?|tripled?|thrice|half)\b/g)].map((m) => (m[1] ? Number(m[1]) : TIMES[m[2]]));
  return [...dozens, ...by.flatMap((n) => around.map((x) => n * x))];
}
const STEP_WORDS = {
  add: /\b(?:add\w*|plus|put)\b/, subtract: /\b(?:subtract\w*|minus|tak(?:e|ing)|remov\w+)\b/,
  multiply: /\b(?:multipl\w+|times)\b/, divide: /\b(?:divid\w+|split\w*|shar(?:e|ing))\b/,
};
/** "Add 9 to both sides" told as "undo the minus nine". */
function tellsStep(help, key) {
  const m = /^(add|subtract|multiply|divide)\b\D*(\d+(?:\.\d+)?)/.exec(digitsForWords(squeeze(straight(key)).toLowerCase()));
  if (!m) return false;
  return digitsForWords(help.toLowerCase()).split(/(?<=[.!?;])\s+|\n+/).some((s) => new RegExp(String.raw`(?<![\d.])${m[2].replace('.', '\\.')}(?![\d.]*\d)`).test(s)
    && (STEP_WORDS[m[1]].test(s) || /\b(?:undo\w*|opposite|revers\w+|inverse|cancel\w*|get rid|clear\w*)\b/.test(s)));
}
/**
 * Is a text about the same idea as a card on a concept or on AI? There the
 * explanation and the right option are often one idea in different words, which
 * no word check can see, so one word in common is enough (lib/coach/help).
 */
function sameIdea(text, card) {
  if (!['concept', 'ai_literacy'].includes(card && (card.itemType || card.item_type))) return false;
  const c = openCard(card);
  if (!c) return true;
  const said = contentWords(straight(text));
  return [...contentWords(c.question), ...contentWords(c.key)].some((w) => said.includes(w));
}
const NEGATION_RE = /\b(?:not|never|no|nor|neither|cannot|wrong|incorrect|false|myth|rule out|ruled out|instead of|rather than|without)\b|n't\b/i;

/** The label as written, capitals and punctuation included ("Co" is not "CO"), except a capital first letter. */
function saysExactly(text, label) {
  const l = squeeze(straight(label)).replace(/[.!]$/, '');
  if (!l) return false;
  const t = squeeze(straight(text));
  const same = (from) => t[from].toLowerCase() === l[0].toLowerCase() && t.slice(from + 1, from + l.length) === l.slice(1)
    && !/[a-z0-9]/i.test(t[from - 1] || '') && !(/[a-z0-9]$/i.test(l) && /[a-z0-9]/i.test(t[from + l.length] || ''))
    // A one- or two-letter symbol keeps its first capital too ("Bb", "bb").
    && (l.length > 2 || t[from] === l[0]);
  for (let i = 0; i + l.length <= t.length; i += 1) if (same(i)) return true;
  return false;
}

/** Contract card, or an open card { prompt, choices: [{ id, label }], key } → { question, key, wrong } */
function openCard(card) {
  if (!card || typeof card !== 'object') return null;
  const key = String(card.key ?? '').trim().toLowerCase();
  const options = Array.isArray(card.choices)
    ? card.choices.map((c) => ({ id: String(c.id).toLowerCase(), label: String(c.label || '') }))
    : LETTERS.filter((l) => typeof card[`option_${l}`] === 'string' && card[`option_${l}`].trim()).map((l) => ({ id: l, label: card[`option_${l}`] }));
  const keyed = options.find((o) => o.id === key);
  if (!keyed) return null;
  return { question: String(card.question ?? card.prompt ?? ''), id: key, key: keyed.label, wrong: options.filter((o) => o !== keyed).map((o) => o.label) };
}

/**
 * Does a help text ("Explain simply", "Show steps", "Explain more") state or
 * imply the keyed option of a card that is still open? When in doubt the
 * answer is true: a false alarm only resolves the card early as "Merc
 * explained this one", a miss gives the answer away. True when the text
 *   - states the keyed value (a number equal to it, in any format, also as "a
 *     dozen" or "three times as many")
 *   - says in other words that nothing changes, when that is the keyed option,
 *     or tells the keyed step ("undo the minus nine")
 *   - contains the keyed option's words, or most of the words that set it
 *     apart from the question and the other options, in one or two sentences
 *   - names its letter, or says no to every other option
 *   - on a "which one runs out" card, says so of the keyed option, or says
 *     that another option is left over (usedUpClaims)
 * A substance counts by its name and by its formula ("O₂", "oxygen").
 * An unreadable card (no key) is also true: there is nothing to check against.
 */
function revealsOpenCard(text, card) {
  const c = openCard(card);
  if (!c) return true;
  const help = straight(text).replace(/[*_`#]/g, '');
  if (!help.trim()) return false;
  // "The answer is A." and "option A is right", not "the answer is a ratio".
  if (new RegExp(String.raw`\b(?:option|choice|answer(?:\s+is)?:?)\s+\(?${c.id}\)?(?=\s*(?:[.,;:!)]|$|(?:because|is|was|since)\b))`, 'im').test(help)) return true;

  // The value.
  const src = card.answer_expression ?? card.answerExpression;
  const r = typeof src === 'string' ? evaluateExpression(src) : null;
  const found = quantities(help);
  if (r && found.some((q) => quantityEquals(q, toNumber(r), card.answer_unit || card.answerUnit || ''))) return true;
  const own = quantities(c.key).filter((q) => !c.wrong.some((w) => quantities(w).some((x) => quantityEquals(x, q.value, q.unit)))
    && !quantities(c.question, { unitsOnly: true }).some((x) => quantityEquals(x, q.value, q.unit)));
  if (own.some((q) => found.some((x) => quantityEquals(x, q.value, `${q.unit} ${q.rest}`.trim())))) return true;
  if (own.length && !/[-+]\s*\d/.test(c.key)) {
    const implied = impliedValues(help, c.question);
    if (own.some((q) => implied.some((v) => Math.abs(v - q.value) <= 1e-9 * Math.max(1, Math.abs(v))))) return true;
  }
  if (directionOf(c.key) === 'same' && tellsSame(help, c)) return true;
  if (tellsStep(help, c.key)) return true;
  if (wordsReveal(help, c)) return true;
  const byName = namedCard(c);
  if (!byName) return false;
  const read = byName.read(help);
  return wordsReveal(read, byName) || (directionOf(c.key) === 'same' && tellsSame(read, byName)) || (usedUpClaims(read, byName) || []).some((x) => x.right);
}

/** revealsOpenCard's check of the words. */
function wordsReveal(help, c) {
  // A key that is only a direction ("It rises", "Out of the cell") is given
  // away by any talk of directions, in words that share none with it.
  if (keyDirection(c.key) && Object.values(DIRECTIONS).some((re) => re.test(help.toLowerCase()))) return true;

  const sentences = help.split(/(?<=[.!?])\s+|\n+/).map((s) => s.trim()).filter(Boolean);
  // The option word for word, when the question doesn't already say it. A
  // sentence that names another option too ("hydrogen and oxygen"), or a
  // one-word option in a text that names them all, is looked at below.
  const oneWord = tokens(c.key).length < 2;
  if (!saysExactly(c.question, c.key) && sentences.some((s) => saysExactly(s, c.key)
    && !c.wrong.some((l) => saysExactly(oneWord ? help : s, l)))) return true;

  const windows = sentences.flatMap((s, i) => (i + 1 < sentences.length ? [s, `${s} ${sentences[i + 1]}`] : [s]));
  const asked = contentWords(c.question);
  // A label of common words only ("No", "It does") is kept whole.
  const wordsOf = (label) => { const w = contentWords(label); return w.length ? w : tokens(label).map(stem); };
  // Numbers were compared above, as values.
  const apart = [...new Set(wordsOf(c.key))].filter((w) => !/^\W*\d/.test(w) && !asked.includes(w) && !c.wrong.every((l) => wordsOf(l).includes(w)));

  if (apart.length === 0 || c.wrong.some((l) => phraseIn(help, l))) {
    // The key's words are in the question too, or the text names other options
    // as well. Then a sentence gives it away when the key comes first in it
    // together with what the question asks ("Oxygen runs out before hydrogen").
    const topic = topicWords(c);
    for (const s of sentences) {
      if (!phraseIn(s, c.key)) continue;
      const t = ` ${tokens(s).map(stem).join(' ')} `;
      const at = (label) => t.indexOf(` ${tokens(label).map(stem).join(' ')} `);
      const first = c.wrong.every((l) => at(l) === -1 || at(l) > at(c.key));
      const alone = c.wrong.every((l) => at(l) === -1);
      const states = topic.length > 0 && share(topic, t.trim().split(' ')) >= 0.5;
      if (first && (states || /\b(?:so|answer|correct|therefore|that's why|which means|it's|it is)\b/i.test(s)) && !(NEGATION_RE.test(s) && alone)) return true;
      if (!alone && /\b(?:not|rather than|instead of)\b/i.test(s)) return true; // "oxygen, not hydrogen"
    }
  } else if (sentences.some((s) => phraseIn(s, c.key) || (apart.length === 1 && contentWords(s).includes(apart[0])))) {
    return true;
  }
  // A longer option, reworded.
  if (apart.length >= 2 && windows.some((s) => {
    const w = contentWords(s);
    const mine = share(apart, w);
    const theirs = Math.max(0, ...c.wrong.map((l) => share([...new Set(wordsOf(l))].filter((x) => !asked.includes(x) && !wordsOf(c.key).includes(x)), w)));
    return mine >= 0.65 && mine >= theirs;
  })) return true;

  // Every other option ruled out.
  return c.wrong.length > 0 && c.wrong.every((label) => {
    const w = [...new Set(wordsOf(label))];
    // Every word but the subject: "It goes up" in "it doesn't go up".
    const all = tokens(label).filter((x) => !/^(?:it|they|the|an?|is|are)$/.test(x)).map(stem);
    return sentences.some((s) => NEGATION_RE.test(s)
      && ((all.length > 0 && share(all, tokens(s).map(stem)) === 1) || (w.length >= 2 && share(w, contentWords(s)) >= 0.65)));
  });
}

// --- absolute claims in a simplified explanation ---------------------------------
/**
 * The absolute claims in a text → [{ word, sentence }]. A flag for the prompt
 * or for one regeneration, NOT a truth check: it can't tell "a prime above 2
 * is never even" (true) from "chatbots never know the truth" (false). Left
 * out: hedges ("not always"), advice ("Always check the units.") and words
 * inside quotation marks.
 */
function falseAbsolutes(text) {
  const out = [];
  const sentences = straight(text).replace(/[*_`#]/g, '').split(/(?<=[.!?])\s+|\n+/).map((s) => s.trim()).filter(Boolean);
  for (const sentence of sentences) {
    const said = sentence.replace(/"[^"]*"/g, (m) => ' '.repeat(m.length));
    for (const m of said.matchAll(absoluteRe())) {
      const lead = said.slice(0, m.index).trim();
      const after = tokens(said.slice(m.index + m[0].length))[0] || '';
      // Advice: "Always check…", "so never paste…" with nobody doing it.
      const advice = /^(?:always|never)$/i.test(m[0]) && /(?:^|[,;:])\s*(?:(?:and|so|but)\s*)?$/i.test(lead) && after && !/^(?:the|a|an|is|are|does|do|has|true|false|will|can|was|were)$/.test(after);
      if (!advice) out.push({ word: m[0].toLowerCase().replace(/\s+/g, ' '), sentence });
    }
  }
  return out;
}

module.exports = Object.freeze({
  validateCard, cardRule, promptRule, RULES, RULE_NAMES, endsWithQuestion, revealsOpenCard, sameIdea, falseAbsolutes,
  whyRule, WHY_RULES, endsAtKey, sameLabel, contradictsItself, alreadyAsked, MAX_QUESTION, MAX_OPTION, MAX_WHY, LONG_KEY,
});
