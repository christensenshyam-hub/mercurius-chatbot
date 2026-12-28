'use strict';

/**
 * What the student asked for on an answer-first thread, read from their own
 * words (spec R2 §5.1). Pure, deterministic, no model call.
 *
 *   directRequest(text)  → 'just_answer' | 'show_steps' | 'explain_simply' | null
 *                          "Just the answer", "show the steps", "explain that
 *                          directly": honoured for this turn, no card, no
 *                          preference change.
 *   cardAnswerRequest(text) → 'named' | 'bare' | null: a direct request for the
 *                          answer to the question on a card. 'named' says which
 *                          question ("what was the answer to your question?"),
 *                          'bare' doesn't ("what's the answer?").
 *   asksCardAnswer(text, { payload, replies }) → whether it is about the open
 *                          card of that token payload.
 *   guideRequest(text)   → true for "help me solve it without showing the
 *                          answer", "don't tell me the answer", "let me figure
 *                          it out": today's question-first coaching for that
 *                          problem.
 *   guidedThread(turns, { hasImage }) → whether the latest problem is being
 *                          worked question-first: the newest user turn (up to
 *                          GUIDE_LOOKBACK) that asks either way decides; a
 *                          direct request ends it ("keep the result hidden
 *                          until requested"). A new photo that doesn't ask for
 *                          guidance is a fresh question.
 *   unsureReply(text)    → true for a card reply that is only "I don't know"
 *                          (Pass 2: same as the "I'm not sure" tap).
 *   noCardTurn(text)     → 'greeting' | 'support' | null: a greeting, thanks or
 *                          a question about the app gets an answer and no
 *                          learning card.
 *
 * The chips on a card send an explicit ChatRequest.directive instead; these
 * patterns cover the same requests typed.
 */

const { endsWithQuestion } = require('./cardValidators');

const GUIDE_LOOKBACK = 6;

const norm = (t) => String(t || '').toLowerCase().replace(/[’‘`]/g, "'").replace(/\s+/g, ' ').trim();

const SHOW_STEPS_RE = /\b(?:show|give|walk) (?:me )?(?:all )?(?:the |your )?(?:steps|working|work|full solution)\b|\bstep[- ]by[- ]step\b|\bshow (?:me )?how (?:you|to) (?:got|get|solved?) (?:it|that|this)\b/;
const EXPLAIN_SIMPLY_RE = /\bexplain (?:it |that |this )?(?:simply|more simply|simpler|like i'?m (?:5|five|a kid))\b|\b(?:simpler|easier) (?:explanation|version|words)\b|\bin (?:plain|simple) (?:english|words)\b|\bexplain (?:it |that |this )?directly\b/;
const JUST_ANSWER_RE = /\bjust (?:the|give me the|tell me the|want the|need the) (?:final )?answer\b|\b(?:answer|result) only\b|\bjust (?:give|tell) me (?:it|the answer)\b|(?:^|[,;:.!-] ?|\band )(?:please )?no (?:more )?(?:questions?|quiz(?:zing)?)(?: please)?[.!]*$|\bskip the (?:question|quiz)\b|(?:^|[,;:.!-] ?|\band )(?:please )?don'?t (?:quiz|ask) me(?: (?:any )?(?:questions?|anything))?(?: please)?[.!]*$/;

const GUIDE_RE = /\bwithout (?:showing|giving|telling|revealing) (?:me )?(?:the |my |your )?(?:answer|solution|result)\b|\b(?:don'?t|do not|dont) (?:just )?(?:tell|give|show) me (?:the |my )?(?:answer|solution|result)\b|\blet me (?:figure|work) (?:it |this |that )?out\b|\blet me (?:try|solve|do) (?:it |this |that )?(?:myself|on my own|by myself|first)\b|\bi (?:want|wanna|'d like) to (?:solve|figure out|work out|do) (?:it|this|that) (?:myself|on my own|by myself)\b|\bguide me (?:first|without)\b|\bhints? only\b|\bonly (?:a )?hints?\b|\bjust (?:a |give me a )?hint\b/;

// A turn that starts a new problem of its own: a task or question opener
// with nothing that points back at the current one ("it", "this", "the next
// step", "how do I…"). It ends a typed "help me solve it without the answer"
// (that request covers "that problem", spec §5.1). When unsure it does not
// match, so the guided problem keeps its answer hidden.
const NEW_PROBLEM_RE = /^(?:please |now |ok(?:ay)? |next,? |new question:? )?(?:differentiate|integrate|solve|find|calculate|compute|simplify|factor(?:i[sz]e)?|evaluate|expand|prove|define|convert|balance|graph|derive|what(?:'s| is| are| was| were| does| did| causes?| happened)|why|how (?:does|did|is|are|many|much|long|far)|who|when|where|which|explain|describe|compare|summari[sz]e|analy[sz]e)\b/;
const BACK_REF_RE = /\b(?:it|its|this|that|these|those|next|step|steps|hint|again|then|i|i'm|me|my|we|answer|right|wrong|correct|same)\b/;

const GREETING_RE = /^(?:hi|hey|hello|yo|sup|hiya|howdy|good (?:morning|afternoon|evening)|thanks|thank you|thx|ty|ok(?:ay)?|cool|bye|goodbye|see ya|gn|good night)(?: (?:merc|mercurius|there|so much|a lot))?[\s!.?😊🙂👋]*$/u;
const SUPPORT_RE = /\b(?:delete|erase|reset|clear) (?:my |all )?(?:data|chats?|history|account|progress)\b|\b(?:privacy|data) (?:policy|settings)\b|\bwho (?:made|built|created) (?:you|this app|mercurius)\b|\bare you (?:chatgpt|gpt|claude|an ai|a bot|real|human)\b|\bwhat (?:ai|model) (?:are you|is this|do you use)\b|\bhow (?:do i|to) (?:use|turn off|turn on|change|switch|report|delete)\b.*\b(?:app|mode|button|setting|notifications?|reminders?|reply|data)\b|\breport (?:a|this) (?:bug|problem|reply)\b/;

function directRequest(text) {
  const t = norm(text);
  if (!t) return null;
  if (GUIDE_RE.test(t)) return null;
  if (SHOW_STEPS_RE.test(t)) return 'show_steps';
  if (EXPLAIN_SIMPLY_RE.test(t)) return 'explain_simply';
  if (JUST_ANSWER_RE.test(t)) return 'just_answer';
  return null;
}

// A question of Merc's, not one the student brought ("question 4 on my worksheet").
const HIS_QUESTION = String.raw`(?:(?:your|ur|merc'?s) (?:\w+ ){0,2}?(?:question|quiz|card|check)|(?:the|that) (?:last |earlier |first )?(?:quiz|card|check)|(?:the|that) (?:last |earlier |first )?question (?:that )?(?:you|merc)\b)`;
const RIGHT_ONE = String.raw`(?:(?:right |correct |actual |real |final )?(?:answer|solution)|(?:right|correct) (?:one|option|choice))`;
const ASKING = String.raw`(?:what(?:'?s| is| was| were)|(?:tell|give|show) me|(?:want|need|like)(?: to (?:know|see))?)`;
const NAMED_RE = new RegExp(String.raw`\b${ASKING} (?:the )?${RIGHT_ONE} (?:(?:was|is) )?(?:to|for|on|in|of) ${HIS_QUESTION}|\b(?:what|which) (?:one |option |choice |answer )?(?:was|is) (?:right|correct) (?:to|for|on|in|of) ${HIS_QUESTION}|(?:^|\b(?:you|please|just) )answer ${HIS_QUESTION}`);
const NOT_YET_RE = /\b(?:don'?t|do not|never) (?:just )?(?:want|need|tell|show|give)\b/;
const BARE_RE = new RegExp(String.raw`(?:^|[,.!?] |^(?:so|ok|okay|wait|but|and|idk|hey|merc|please|just|can you|could you|i|ok but|ok so|so just|can you just|please just|ok just|i just) )(?:${ASKING} (?:the )?${RIGHT_ONE}|(?:what|which) (?:one|option|choice|answer) (?:was|is) (?:right|correct)|just the answer)(?: (?:then|again|please|anyway|now|to (?:it|that|this)(?: one)?|was|is)){0,3}[\s.!?]*$`);

function cardAnswerRequest(text) {
  const t = norm(text);
  if (!t || t.length > 160 || GUIDE_RE.test(t) || NOT_YET_RE.test(t)) return null;
  const named = NAMED_RE.exec(t);
  if (named) {
    // What follows may only place it ("… you asked before"): a question of
    // theirs after it, or "question 4", is what they want answered.
    const rest = t.slice(named.index + named[0].length);
    return /[:\d]|\bmy\b/.test(rest) || rest.split(' ').length > 8 ? null : 'named';
  }
  return BARE_RE.test(t) ? 'bare' : null;
}

/**
 * `replies`: Merc's replies in the thread, oldest first. A bare "what's the
 * answer?" is about the card only while nothing was asked after it: the card's
 * own answer is the last reply, or the replies since are to the card itself
 * (one a turn). "Your question" is another one when the last reply, not the
 * card's, ended by asking something.
 */
function asksCardAnswer(text, { payload, replies = [] }) {
  const asked = cardAnswerRequest(text);
  if (!asked || !payload) return false;
  const start = String((payload.src || {}).a || '').trim().slice(0, 200);
  const since = start ? [...replies].reverse().findIndex((r) => String(r).trim().startsWith(start)) : -1;
  if (since !== -1 && since <= (Number(payload.turn) || 0)) return true;
  return asked === 'named' && !endsWithQuestion(replies[replies.length - 1] || '');
}

function guideRequest(text) {
  return GUIDE_RE.test(norm(text));
}

/** A new problem of its own (see NEW_PROBLEM_RE). */
function newProblem(text) {
  const t = norm(text);
  return NEW_PROBLEM_RE.test(t) && !BACK_REF_RE.test(t);
}

/**
 * `turns`: the user turns' text, oldest first (the latest last). Returns true
 * when the newest turn that asks either way asks to be guided.
 */
function guidedThread(turns, { hasImage = false } = {}) {
  const list = Array.isArray(turns) ? turns : [];
  const latest = list[list.length - 1];
  if (guideRequest(latest)) return true;
  if (directRequest(latest)) return false;
  // A new photo, or a new problem typed, is a fresh question unless it asks
  // for guidance itself.
  if (hasImage || newProblem(latest)) return false;
  for (let i = list.length - 2, n = 0; i >= 0 && n < GUIDE_LOOKBACK - 1; i -= 1, n += 1) {
    if (guideRequest(list[i])) return true;
    if (directRequest(list[i])) return false;
    // Guidance asked before a new problem was about the earlier one.
    if (newProblem(list[i])) return false;
  }
  return false;
}

// Pass 2: a typed card reply that is only "I don't know" (spec §5.4) is the
// same as the "I'm not sure" tap: one concrete clue and a smaller task.
// Whole-message only, so "I don't know why it doubles, is it the 2?" is a
// real answer the follow-up reply reads.
const UNSURE_TEXT_RE = /^(?:(?:i'?m|i am) (?:not sure|unsure|stuck|lost|confused)|not sure|unsure|no idea|no clue|idk|dunno|i (?:don'?t|do not|dont) know|i (?:have|got) no (?:idea|clue)|i (?:don'?t|do not|dont) (?:get|understand) (?:it|this|that))(?: (?:tbh|sorry|honestly|either|at all|really))?[\s.!?😕🤷]*$/u;

function unsureReply(text) {
  return UNSURE_TEXT_RE.test(norm(text));
}

function noCardTurn(text) {
  const t = norm(text);
  if (!t) return null;
  if (GREETING_RE.test(t)) return 'greeting';
  if (SUPPORT_RE.test(t)) return 'support';
  return null;
}

module.exports = Object.freeze({ directRequest, cardAnswerRequest, asksCardAnswer, guideRequest, guidedThread, newProblem, noCardTurn, unsureReply, GUIDE_LOOKBACK });
