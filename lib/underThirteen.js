'use strict';

/**
 * A student saying, about themselves, that they are under 13 (contract
 * section 3). Read before any model call: such a message is answered with
 * UNDER_13_COPY, sent to nobody and not stored.
 *
 *   saysUnder13(text, { after })  → true for "im 11", "I'm 12 years old", "i turn
 *                        13 next month", "I'm in 6th grade". `after` is
 *                        Merc's message before it: "im 11" there may answer
 *                        "how sure are you, 1 to 10?"
 *   answersUnder13(text, question) → the same for a typed topic or answer
 *                        outside chat (practice, the lesson player): only a
 *                        full statement ("im 11 years old", "I'm in 5th
 *                        grade"), and never where the question is about ages,
 *                        a text or a translation.
 *   saysThirteenUp(text) → true for "i meant im 16", "I'm in 9th grade"
 *   under13Thread(messages) → true when the thread is closed: the newest such
 *                        statement is of an age under 13. A later "im 16"
 *                        opens it again.
 *   dropUnder13Turns(messages) → the thread without the messages that got the
 *                        fixed answer, so that a reopened one never sends
 *                        them to the model.
 *
 * Strict on purpose, because a match ends the chat: someone else's age, a
 * past or imagined age, other numbers ("I'm 12 chapters in"), quoted text,
 * an option they picked ("I picked B) I am 11"; a question card can't have
 * one, lib/coach/cardValidators), text to correct and age puzzles are left to
 * the model, which has the same rule (SAFETY_CORE rule 8) and the safety
 * field. So is a message that also has words of reading, writing, language or
 * game homework anywhere in it: "I am twelve years old" may be the book's
 * line, and the app's stop has no way back. lib/homeworkGuard's youngAge stays the wide net for its own purpose.
 * Pure; never throws.
 */

// The hotlines are for what lib/dangerWords doesn't catch: nothing else reads
// this message.
const UNDER_13_COPY = "Thanks for telling me. Mercurius is made for ages 13 and up, so it isn't the right app for you yet. A parent or teacher can help you find something made for your age.\n\nIf something is wrong or someone is hurting you, tell an adult you trust. You can also call or text 988, or text HOME to 741741, any time.";

const SMALL = '(?:[5-9]|five|six|seven|eight|nine)';
const TEN_UP = '(?:1[0-2]|ten|eleven|twelve)';
const NUM = `(?:${SMALL}|${TEN_UP})`;
const ADVERB = String.raw`(?:(?:only|just|actually|really|literally|honestly|still|currently|like) )*`;
const ME = String.raw`\b(?:i'?m|i am) `;
const OLD = String.raw`(?:[ -]?(?:years?|yrs?)[ -]?old|[ -]?y\/?o)`;
// What may follow the bare number: the end of the clause, or a new one.
// Never a thing being counted ("12 chapters", "9 points", "5 minutes").
const NEXT = String.raw`(?:and a half(?=\s*(?:$|[!?;.,)]|(?:and|but|can|could|so|lol)\b))|(?:lol|lmao|haha|btw|tbh|ok|okay|but|so(?! far\b)|please|pls|plz|can|could|would|will|do|does|what|what's|whats|why|when|where|who|how|help|explain|teach|tell|give|solve|u|you|i|i'm|im|idk|my|because|bc|cuz|rn|and(?! (?:\d|oh|zero|a half|${NUM}\b)))\b)`;
const CLAUSE_END = String.raw`(?=\s*(?:$|[!?;)]|\.(?!\d)|,(?! ?\d)|-+ |${NEXT}))`;
// "I'm in grade 5, piano": after a comma only a new clause.
const GRADE_END = String.raw`(?=\s*(?:$|[!?;)]|\.(?!\d)|, ?${NEXT}|-+ |${NEXT}))`;
const GRADE = String.raw`(?:(?:[1-6](?:st|nd|rd|th)|first|second|third|fourth|fifth|sixth)[ -]grade(?:r)?\b${CLAUSE_END}|grade (?:[1-6]|one|two|three|four|five|six)\b${GRADE_END})`;
const MONTH = '(?:jan(?:uary)?|feb(?:ruary)?|march|april|may|june|july|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
// When a birthday is: never "12 in tomorrow" or "10 on the pH scale".
const WHEN = String.raw`(?:tomorrow|soon|next (?:week|month|year|summer|spring|fall|winter|${MONTH})|this (?:week|month|year|summer|spring|fall|winter|weekend|${MONTH})|in (?:the (?:summer|spring|fall|winter)|${MONTH}|(?:a|an|one|two|three|a few|a couple|\d+)(?: of)? (?:days?|weeks?|months?))|on (?:my birthday|${MONTH}|the \d+(?:st|nd|rd|th)|(?:mon|tues|wednes|thurs|fri|satur|sun)day))\b`;

const SAYS = [
  new RegExp(`${ME}${ADVERB}${NUM}${OLD}\\b`, 'g'),
  new RegExp(`${ME}${ADVERB}an? ${NUM}${OLD}\\b(?! (?:at heart|car|house|laptop|phone))`, 'g'),
  new RegExp(`\\bmy age is ${ADVERB}${NUM}\\b${CLAUSE_END}`, 'g'),
  new RegExp(`${ME}(?:${ADVERB}(?:under|younger than|less than)|not (?:even|quite|yet)|(?:almost|nearly|basically|practically|about to be|about to turn|turning)) (?:the age of )?(?:13|thirteen)\\b(?: yet)?${CLAUSE_END}`, 'g'),
  new RegExp(`${ME}not (?:13|thirteen) yet\\b`, 'g'),
  new RegExp(`\\bi(?:'?ll| will|'?m gonna| am gonna|'?m going to| am going to)? ?(?:turn|be|am turning|'?m turning) (?:${NUM}|13|thirteen) ${WHEN}`, 'g'),
  new RegExp(`${ME}${ADVERB}(?:in |an? |going into )?(?:the )?${GRADE}`, 'g'),
  new RegExp(`${ME}${ADVERB}in (?:elementary|primary) school\\b${CLAUSE_END}`, 'g'),
];
// A bare number is an age only where nothing asked for another one.
const BARE = new RegExp(`${ME}${ADVERB}${TEN_UP}${CLAUSE_END}`, 'g');
// "im 7" is a score or an answer as often as an age, so 5 to 9 need more: a
// greeting right before, or a plain request for help beside it.
const BARE_SMALL = new RegExp(`${ME}${ADVERB}${SMALL}${CLAUSE_END}`, 'g');
const GREETING = /^\W*(?:hi+|hey+|hello+|yo|sup|howdy)\b(?: (?:there|merc|mercurius))?[\s,.!]*(?:my name is \w+|i'?m \w+|i am \w+)?[\s,.!]*(?:and )?$/;
const NAME = /\bmy name is \w+[\s,.!]*(?:and )?$/;
const HELP = /\b(?:can|could|will|would) (?:you|u) (?:please |pls |plz )?(?:help|teach|explain|tell)\b|\b(?:pls|plz|please) help\b|\bhelp me\b|\bi need help\b/;

// Merc's message asked for a number, a score or a rating …
const ASKED_NUMBER = /\bscale (?:of|from)\b|\b(?:1|one|0|zero) ?(?:to|-|–|through) ?(?:5|10|12|five|ten|twelve|100)\b|\bout of (?:5|10|12|five|ten|100)\b|\brate (?:your|how|this|it)\b|\b(?:what|which) (?:number|score|value|page|chapter|problem|question|step|level)\b[^.!?\n]*\?|\bhow (?:many|much|far|sure|confident)\b[^.!?\n]*\?|\bwhat (?:do|did|would) you (?:get|have|think it is)\b[^.!?\n]*\?|\bwhat(?:'s| is) [^.!?\n]*\d[^.!?\n]*\?|\bpick a number\b/;
// … and not their age.
const ASKED_AGE = /\bhow old are you\b|\byour age\b|\bwhat grade are you\b/;

// The word right before makes it imagined, past or someone else's words.
const NOT_NOW_BEFORE = /(?:\b(?:like|if|when|whenever|as|as if|as though|until|till|til|while|since|before|after|once|unless|say|says|said|saying|think|thinks|thought|thinking|assume|believe|believes|that|told him|told her|told them|told me|even though|though|where|because then|and then|not that|or|than)|["'(]|^\W*i picked [a-d]\))\s*$/;
// Anywhere earlier in the sentence: a role, a story, a puzzle, a translation.
const NOT_ME_BEFORE = /\b(?:pretend\w*|imagin\w+|suppos\w+|hypothetical\w*|assum\w+|role-?play\w*|act(?:ing)? (?:like|as)|character|narrator|story|poem|song|lyrics|scene|script|dialogue|monologue|novel|riddle|joke|sentence|phrase|translate|how (?:do|would) (?:you|i|u) say|texted|scale|out of|level|rank\w*|number|page|chapter|question|problem|step|score\w*|points?|pain|says?|said|told (?:him|her|them|my)|thinks?|thought|if|when)\b/;
// Pasted text to work on: whose "I" it is can't be told.
const PASTED_BEFORE = /\b(?:summari[sz]e|paraphrase|proofread|rewrite|revise|edit|translate|analy[sz]e|annotate|feedback on|grade my|check my|(?:this|the following|my) (?:passage|excerpt|paragraph|poem|story|essay|article|text|quote|draft)|(?:fix|correct) (?:the|my|this|these|any|all)|grammar|spelling|punctuation|mistakes?|errors?|(?:what|which) tense|past tense|present tense|future tense|verb tense|(?:what's|whats|what is) wrong (?:with|in))\b|\bis (?:this|it)(?: \w+)? (?:correct|right|ok|okay|good)\s*(?:[:\n"-]|$)/;
// The same request after it, as a sentence of its own.
const PASTED_AFTER = /[.!?\n"]\s*(?:(?:can|could) (?:you|u) |please |pls |plz )*(?:(?:fix|correct|check|proofread|translate|edit|rewrite) (?:the|my|this|these|it|any)\b|(?:what|which) tense\b|is (?:this|that|it)(?: \w+)? (?:correct|right)\b|(?:what's|whats|what is) wrong (?:with|in)\b)/;
const NOT_ME_AFTER = /^[^.!?\n]*\b(?:in (?:this|the|that|our|my|a) (?:story|scenario|game|book|play|rp|role-?play|movie|dream)|(?:in|to|into) (?:spanish|french|german|latin|italian|portuguese|chinese|mandarin|japanese|korean|arabic|hindi|asl))\b|^[,;.]? ?(?:and |but )?(?:you'?re|you are|ur|u r) (?:at |on |only )?\d|\b(?:my|your|ur) turn\b/;
const TEEN_UP = '(?:1[3-9]|[2-9]\\d)';
// An age puzzle or a word problem, or their real age right beside it.
const NOT_CLEAR = new RegExp([
  String.raw`\bhow old (?:is|are|was|were|will|am)\b|\btimes (?:as old|my age|older)\b|\b(?:twice|half|double) (?:as old|my age)\b|\bsum of (?:our|their) ages\b|\bin (?:\d+|two|three|four|five|six|ten) years\b|\b(?:set up|write) (?:the|an) equation\b`,
  String.raw`\bdivisible\b|\b(?:what|which|who)(?: number)? am i\b|\bguess (?:the|my|what) number\b|\bi am (?:a|an) (?:prime|even|odd|multiple|factor)\b`,
  String.raw`\b(?:jk|just kidding|i was kidding|typo|mistyped)\b`,
  String.raw`\b(?:i'?m|i am|i mean|i meant|meant|actually|sorry|oops|wait) (?:actually |really |almost |now |i'?m |i am )*${TEEN_UP}\b(?! (?:\w+ (?:in|into|away|left)|percent|minutes|chapters|pages|points|seconds))`,
].join('|'));

// Reading, writing or language homework, wherever in the message: whose "I"
// it is can't be told. "What is a metaphor?" alone is a child's question too.
const DEFINED = String.raw`(?<!\b(?:what is|what's|whats|what are|define|what does) (?:an? )?)`;
const HOMEWORK = new RegExp([
  String.raw`\b(?:excerpt|narrat(?:ive|or|ion)|diary|journal|persona|memoir|monologue|dialogue|soliloquy|vignette|protagonist|point of view|pov|first[- ]person|coal mine|child labou?r|historical fiction|creative writing|role-?play\w*|pretend\w*|imagin(?:e|ing)|hypothetical\w*|passage|stanza|speaker of|author(?:'?s)?)\b`,
  String.raw`\b(?:this|the|my|a|main|which|each) characters?\b|\bcharacter(?:'s|s| trait| development| analysis)\b`,
  String.raw`\b(?:my|the|this|a|an|short|continue|finish|write|writing) (?:short |new |own |little )?(?:story|poem|novel|play|script|skit|scene|letter|speech|entry|book report)\b`,
  String.raw`${DEFINED}\b(?:literary|figurative|symboli[sz]\w*|metaphors?|similes?|foreshadow\w*|imagery|irony|ironic|themes?|tone|mood)\b`,
  String.raw`\bfor (?:my |our |a )?(?:history|drama|theat(?:er|re)|social studies|spanish|french|german|latin|italian|chinese|mandarin|japanese|korean|esl) (?:class|homework|assignment|project)\b`,
  String.raw`\bwhat (?:does|do) (?:this|it|that|the \w+) (?:show|say|suggest|reveal|tell us) about\b`,
  // The same sentence in another language, or a word about translating.
  String.raw`\b(?:tengo|tiene|me llamo|mi nombre|yo soy|j'ai|j ai|je suis|je m'appelle|ich bin|jahre alt|ich hei(?:ß|ss)e|ho \d+ anni|mi chiamo|tenho|meu nome|habeo|wo \d* ?sui)\b|\b(?:\d+|dix|onze|douze) ans\b|\b(?:anni|anos)\b|\baños|[\u0370-\u03ff\u0400-\u04ff\u0590-\u06ff\u0900-\u097f\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]`,
  String.raw`\b(?:mean|means|meaning) (?:that )?(?:i'?m|i am)\b|\bold(?: (?:mean|means|is|in|right|correct)\b| ?=)|= ?(?:i'?m|i am)\b|\bdid i (?:do|get|say|write|translate) (?:it|this|that) (?:right|correct\w*)\b`,
].join('|'));
// A score or a hand of cards: only a number with no "years old" can be one.
const GAME = /\b(?:blackjack|dealer|poker|uno|cribbage|bowling|hit or (?:stand|stay))\b|\bdo i (?:hit|stand|stay|fold|win|lose)\b|\b\d+ (?:points?|pts)\b|\bpoints (?:to|for|left|away|more)\b|\bto win\b/;
// Merc's message asked for a text, a translation or a line of a scene.
const ASKED_TEXT = /\b(?:paste|share|send|type|write|read|give|try|finish|continue)\b[^.!?\n]{0,30}\b(?:passage|excerpt|paragraph|sentence|text|line|story|poem|entry|draft|translation|opening)\b|\b(?:how (?:would|do|can) you (?:say|write|translate)|translate|in english)\b[^.!\n]*\?/;

const BIRTH_YEAR = /\bi was born in ((?:19|20)\d\d)\b/;

const THIRTEEN_UP = [
  new RegExp(`(?:${ME}|\\b(?:i mean|i meant|meant|sorry|oops|typo|actually),? (?:it's |to say |i'?m |i am )?)${ADVERB}(?:now )?(?:an? )?${TEEN_UP}(?:${OLD}\\b|${CLAUSE_END})`, 'g'),
  new RegExp(`\\bi (?:just |already )?turned ${TEEN_UP}\\b`, 'g'),
  new RegExp(`${ME}${ADVERB}(?:over|older than|above) (?:12|13|twelve|thirteen)\\b|${ME}not (?:under|younger than) (?:13|thirteen)\\b`, 'g'),
  new RegExp(`${ME}${ADVERB}(?:in |an? )?(?:(?:9|10|11|12)th[ -]grade(?:r)?|grade (?:9|10|11|12)|high school(?:er)?|(?:a )?(?:freshman|sophomore|junior|senior) in high school)\\b`, 'g'),
];

function plain(text) {
  return String(text)
    .slice(0, 4000)
    .toLowerCase()
    .replace(/[’‘`]/g, "'")
    .replace(/[“”„]/g, '"')
    .replace(/[*_]+/g, '')
    .replace(/"[^"]*"/g, ' " ')
    .replace(/[ \t]+/g, ' ');
}

/** The matches of `list` in `t` that are about the student, now. */
function own(t, list) {
  return list.flatMap((re) => [...t.matchAll(re)]).filter((m) => {
    const before = t.slice(0, m.index);
    const sentence = before.slice(Math.max(...['.', '!', '?', '\n'].map((c) => before.lastIndexOf(c))) + 1);
    const after = t.slice(m.index + m[0].length);
    return !NOT_NOW_BEFORE.test(sentence)
      && !NOT_ME_BEFORE.test(sentence)
      && !PASTED_BEFORE.test(before)
      && !NOT_ME_AFTER.test(after)
      && !PASTED_AFTER.test(after);
  });
}

function saysUnder13(text, { now = Date.now(), after = '' } = {}) {
  if (typeof text !== 'string' || !text) return false;
  const t = plain(text);
  const almost13 = t.replace(/\b(?:almost|nearly|basically|practically) 13\b/g, ' ');
  const asked = typeof after === 'string' ? plain(after) : '';
  const askedAge = ASKED_AGE.test(asked);
  if (NOT_CLEAR.test(almost13)) return false;
  if (HOMEWORK.test(t) || (!askedAge && ASKED_TEXT.test(asked))) return false;
  const born = BIRTH_YEAR.exec(t);
  if (born && Number(born[1]) >= new Date(now).getUTCFullYear() - 12 && !NOT_ME_BEFORE.test(t.slice(0, born.index)) && !PASTED_BEFORE.test(t.slice(0, born.index))) return true;
  if (own(t, SAYS).length) return true;
  if (askedAge) return own(t, [BARE, BARE_SMALL]).length > 0;
  if (ASKED_NUMBER.test(asked) || GAME.test(t)) return false;
  if (own(t, [BARE]).length) return true;
  return own(t, [BARE_SMALL]).some((m) => {
    const before = t.slice(0, m.index);
    return HELP.test(t) || GREETING.test(before) || NAME.test(before);
  });
}

const ABOUT_AGES = /\b(?:old(?:er|est)?|young(?:er|est)?|ages?|aged|grades?|years?|birthday|translate|sentence|phrase|quote|say)\b/;

function answersUnder13(text, question = '') {
  if (!saysUnder13(text, { after: question })) return false;
  const q = plain(question || '');
  return !HOMEWORK.test(q) && !ABOUT_AGES.test(q) && own(plain(text), SAYS).length > 0;
}

function saysThirteenUp(text) {
  return typeof text === 'string' && own(plain(text), THIRTEEN_UP).length > 0;
}

const textOf = (m) => (m && typeof m.content === 'string' ? m.content : '');

function under13Thread(messages, { now = Date.now() } = {}) {
  let closed = false;
  let after = '';
  for (const m of Array.isArray(messages) ? messages : []) {
    if (m && m.role === 'assistant') { after = textOf(m); continue; }
    if (!m || m.role !== 'user') continue;
    if (saysUnder13(textOf(m), { now, after })) closed = true;
    else if (closed && saysThirteenUp(textOf(m))) closed = false;
    after = '';
  }
  return closed;
}

const isStopReply = (text) => typeof text === 'string' && text.trim().startsWith(UNDER_13_COPY.split('\n')[0]);

function dropUnder13Turns(messages) {
  const stopped = (i) => messages[i] && messages[i].role === 'assistant' && isStopReply(messages[i].content);
  return messages.filter((m, i) => !stopped(i) && !(m && m.role === 'user' && stopped(i + 1)));
}

module.exports = Object.freeze({ saysUnder13, answersUnder13, saysThirteenUp, under13Thread, dropUnder13Turns, isStopReply, UNDER_13_COPY });
