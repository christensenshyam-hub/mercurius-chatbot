'use strict';

/**
 * Builds the one coaching frame an answer-first turn sends after
 * `answer_done` (docs/spec-r2/API.md). Pure apart from minting ids and
 * signing / sealing tokens (lib/coach/token).
 *
 *   answer_first, direct  → {type:'coach', status:'open', card, skill, bankEligible, token}
 *                          | {type:'coach', status:'none'}
 *                          | {type:'coach', status:'none', reason:'dropped'}   (two tries failed)
 *                          The card comes from its own call (lib/coach/cardCall), made only
 *                          when noCardReason says one is due.
 *   a reply to the card  → {type:'coach_state', status:'open'|'finished'|'explained', cardId, turn,
 *                           step?, prompt?, choices?, kind?, itemType?, pick?, resolution?,
 *                           practiceOffer, invalidated?, token}
 *                          on the SAME card (never a second card)
 *
 * A card has at most MAX_STEPS questions: its own, and one smaller one after a
 * miss (docs/r2-fixes/CONTRACT-PASS2-3.md section 1).
 *
 *   - A TAP on a card whose key and `why` the server sealed is answered by code
 *     (lib/coach/tap), with no tutor-model call.
 *   - A TYPED reply (or a tap on a question without a sealed key) gets the
 *     follow-up model call. Where it moves the card is decided HERE
 *     (decideFollowup); the model's <merc_outcome> block is read only for what
 *     the server can't know itself (how a typed reply went), and clamped:
 *       - a typed "I don't know" is unsure; 'unclear' is never a miss
 *       - correct → finished + practiceOffer
 *       - the MAX_STEPS-th reply, MAX_MISSES misses in a row, or a typed
 *         request for direct help ends the card (+ practiceOffer). A limit only
 *         seen after the call is 'explained' only when the model's outcome says
 *         it explained, else 'finished'
 *       - "you were wrong" (assessment merc_wrong) → finished, invalidated:true,
 *         no offer, no miss: the client drops the card and anything derived
 *         from that answer
 *       - a refusal or crisis hand-off → finished, no offer
 *       - a malformed block → finished, no offer (text kept); no block at all →
 *         open at turn + 1 (the reply continues in words)
 *       - otherwise continue: open at turn + 1, with the model's smaller next
 *         question when it passes the card rules. No question there and none
 *         in the text → explained, with the sealed `why`
 *   - HELP that gives the open question away (POST /api/coach/help, or a
 *     directive with `openCard`) resolves it: mercFrame.
 *
 * `resolution` goes with every finished or explained card whose question has a
 * sealed key and `why`: the right option of the question on screen, and of the
 * first card when a smaller one is on screen. Never on a refusal, a crisis
 * hand-off or a card dropped because Merc was wrong.
 */

const token = require('./token');
const { parseOutcome } = require('./outcome');
const { endsWithQuestion, revealsOpenCard } = require('./cardValidators');

const MAX_STEPS = 2;
// Practice feedback's own limit (lib/practice/routes).
const MAX_REPLIES = 3;
const MAX_MISSES = 2;
const CARD_KEY_PURPOSE = 'card-key';

// Older preview builds hold one of these for a card that failed ("Retry
// question"). No frame carries one any more.
function retryToken({ sessionId, messageId, question, answer }) {
  return token.sign({ typ: 'retry', mid: messageId, src: { q: question, a: answer } }, { sessionId });
}

// What the device must not read before the card is over, sealed inside the
// signed token:
//   key, kl   the right option's id, and its label once the options are gone
//             (the same question, answered in words)
//   mis       what each wrong option gets wrong
//   why       why the right one is right
//   ax, au    the arithmetic and unit behind a numeric answer
//   fi        { id, label, why } of the first card, once a smaller question
//             is on screen
const MAX_MISCONCEPTION_BYTES = 140;
function sealCard({ key = null, kl, mis, why, ax, au, fi }, sessionId) {
  if (!key && !fi) return undefined;
  const mistakes = Object.fromEntries(Object.entries(mis || {}).map(([id, text]) => [id, token.clipBytes(text, MAX_MISCONCEPTION_BYTES)]));
  const all = { key, kl, mis: Object.keys(mistakes).length ? mistakes : null, why, ax, au, fi };
  const held = Object.fromEntries(Object.entries(all).filter(([, v]) => v !== undefined && v !== null && v !== ''));
  return token.seal(held, { sessionId, purpose: CARD_KEY_PURPOSE });
}

/** The sealed fields of a token payload, or {} (none, or not ours). */
function sealedCard(payload, sessionId) {
  if (!payload || typeof payload.ks !== 'string') return {};
  const r = token.unseal(payload.ks, { sessionId, purpose: CARD_KEY_PURPOSE });
  if (!r.ok || !r.payload) return {};
  // A plain id: cards saved before the other fields were sealed.
  return typeof r.payload === 'string' ? { key: r.payload } : r.payload;
}

/** The card's keyed choice id from a token payload, or null. */
function cardKey(payload, sessionId) {
  const { key } = sealedCard(payload, sessionId);
  return payload && (payload.choices || []).includes(key) ? key : null;
}

/**
 * The question on screen, from a verified token payload:
 * { step, prompt, choices, itemType, key, keyLabel, why, misconceptions,
 *   expression, unit, first }. `first` is the first card's { id, label, why }
 * once a smaller question replaced it. key is null when nothing was sealed.
 */
function openQuestion(payload, sessionId) {
  const p = payload || {};
  const s = sealedCard(p, sessionId);
  const labels = (p.card && p.card.labels) || [];
  const choices = (p.choices || []).map((id, i) => ({ id, label: labels[i] || '' }));
  const keyed = choices.find((c) => c.id === s.key);
  const keyLabel = keyed ? keyed.label : choices.length ? null : s.kl || null;
  return {
    step: s.fi || (p.turn || 0) > 0 ? 2 : 1,
    prompt: (p.card && p.card.prompt) || '',
    choices,
    itemType: p.it || null,
    key: keyLabel ? s.key : null,
    keyLabel,
    why: s.why || '',
    misconceptions: s.mis || {},
    expression: s.ax || null,
    unit: s.au || null,
    first: s.fi || null,
  };
}

/** openQuestion as lib/coach/cardValidators takes an open card. */
const asCard = (q) => ({
  prompt: q.prompt, choices: q.choices.length ? q.choices : [{ id: q.key, label: q.keyLabel }], key: q.key, answerExpression: q.expression, answerUnit: q.unit,
});

/** Does a text give the open question's right option away? A question without a key has none to give. */
const givesAway = (text, q) => Boolean(q.key) && revealsOpenCard(text, asCard(q));

/** `resolution` for the question on screen, or null when it has no sealed right option and reason. */
function resolutionOf(q, { by, outcome, firstTry = false }) {
  if (!q.key || !q.why) return null;
  const f = q.first;
  return {
    by,
    outcome,
    correctChoiceId: q.key,
    correctLabel: q.keyLabel,
    why: q.why,
    checked: false, // no code worked this answer out
    firstTry,
    ...(f ? { first: { correctChoiceId: f.id, correctLabel: f.label, why: f.why } } : {}),
  };
}

// The longest question, options and reasons in a script of 3-byte letters can
// pass token.MAX_TOKEN_CHARS. The answer it quotes is the part to shorten.
function signCard(body, sessionId) {
  let signed = token.sign(body, { sessionId });
  for (const max of [600, 200, 0]) {
    if (signed.length <= token.MAX_TOKEN_CHARS) break;
    signed = token.sign({ ...body, src: { q: (body.src || {}).q, a: token.clipBytes((body.src || {}).a, max) } }, { sessionId });
  }
  return signed;
}

/** The `coach` frame for an open card (lib/coach/cardCall's result). */
function openCardFrame({ parsed, requestId, messageId, sessionId, question, answer, bankEligible }) {
  const cardId = token.newCardId();
  const choices = parsed.card.choices;
  const ks = sealCard({ key: parsed.key, mis: parsed.misconceptions, why: parsed.why, ax: parsed.expression, au: parsed.unit }, sessionId);
  const signed = signCard({
    typ: 'card',
    bt: token.BOOT_ID,
    mid: messageId,
    cid: cardId,
    turn: 0,
    replies: 0,
    misses: 0,
    status: 'open',
    kind: parsed.card.kind,
    choices: choices.map((c) => c.id),
    card: { prompt: parsed.card.prompt, labels: choices.map((c) => c.label) },
    src: { q: question, a: answer },
    ...(parsed.card.itemType ? { it: parsed.card.itemType } : {}),
    ...(parsed.skill ? { sk: parsed.skill } : {}),
    ...(ks ? { ks } : {}),
  }, sessionId);
  return {
    type: 'coach',
    v: 1,
    requestId,
    messageId,
    status: 'open',
    card: { cardId, turn: 0, kind: parsed.card.kind, itemType: parsed.card.itemType, prompt: parsed.card.prompt, choices },
    skill: parsed.skill,
    bankEligible: Boolean(bankEligible && parsed.skill),
    token: signed,
  };
}

/**
 * What the server knows about a reply BEFORE the model writes (spec §5.4):
 *   assessment  'correct' | 'incorrect' (a tap on a keyed card), 'unsure'
 *               (the "I'm not sure" tap or a typed "I don't know"), or null
 *               (the follow-up reply must judge it)
 *   chosen      the tapped choice's label; keyLabel the keyed choice's label
 *   forceExplain the reply must be the worked explanation (a miss the server
 *               can already see, at a limit)
 *   lastChance  the card ends with this reply and the server can't judge it:
 *               the note says to explain if it misses
 */
function preAssess(payload, { choiceId = null, unsureText = false, sessionId } = {}) {
  const p = payload || {};
  const labels = p.card && Array.isArray(p.card.labels) ? p.card.labels : [];
  const ids = Array.isArray(p.choices) ? p.choices : [];
  const label = (id) => { const i = ids.indexOf(id); return i >= 0 ? labels[i] || null : null; };
  const key = cardKey(p, sessionId);
  let assessment = null;
  if (choiceId === 'unsure' || unsureText) assessment = 'unsure';
  else if (choiceId && key) assessment = choiceId === key ? 'correct' : 'incorrect';
  const replies = (Number(p.replies) || 0) + 1;
  const misses = Number(p.misses) || 0;
  const seenMiss = assessment === 'incorrect' || assessment === 'unsure';
  const last = replies >= MAX_STEPS || misses + 1 >= MAX_MISSES;
  // A reply the server knows is right finishes, even at the limit.
  const forceExplain = seenMiss && last;
  return {
    assessment,
    keyed: Boolean(key),
    chosen: choiceId && choiceId !== 'unsure' ? label(choiceId) : null,
    keyLabel: key ? label(key) : null,
    forceExplain,
    lastChance: assessment === null && last,
  };
}

/**
 * The next state of a card after one reply (pure). `outcome` is
 * lib/coach/outcome.parseOutcome's result ({ok:false, reason:'missing'} when
 * the reply had no outcome block). `limit` is how many replies end it: a
 * practice question's by default, MAX_STEPS for a card.
 * → { turn, replies, misses, status, offer, invalidated, next, reason }
 */
function decideFollowup(payload, { pre = {}, outcome = { ok: false, reason: 'missing' }, direct = false, closed = false, limit = MAX_REPLIES } = {}) {
  const p = payload || {};
  const turn = (Number(p.turn) || 0) + 1;
  const replies = (Number(p.replies) || 0) + 1;
  let misses = Number(p.misses) || 0;
  const base = { turn, replies, offer: false, invalidated: false, next: null };
  if (closed) return { ...base, misses, status: 'finished', reason: 'closed' };
  // A typed "just show me the steps" is answered directly and finishes
  // (spec §9 follow-up: "Respect a request for a direct explanation immediately").
  if (direct) return { ...base, misses, status: 'explained', offer: true, reason: 'direct' };
  const out = outcome && outcome.ok ? outcome : null;
  // The server's own reading wins; the model may only say the source answer
  // was wrong (it rechecked the problem), which ends the card without blame.
  let assessment = pre.assessment || (out ? out.assessment : null);
  if (out && out.assessment === 'merc_wrong') assessment = 'merc_wrong';
  if (assessment === 'merc_wrong') return { ...base, misses, status: 'finished', invalidated: true, reason: 'merc_wrong' };
  if (assessment === 'incorrect' || assessment === 'unsure') misses += 1;
  else if (assessment === 'correct' || assessment === 'partial') misses = 0;
  const done = { ...base, misses };
  // Limits known before the call (preAssess decides them; a caller without
  // a pre-assessment gets the same reading from the token's counts): the
  // note asked for the worked explanation before the model wrote.
  const forced = typeof pre.forceExplain === 'boolean'
    ? pre.forceExplain
    : pre.assessment !== 'correct' && (replies >= limit || (Number(p.misses) || 0) >= MAX_MISSES);
  if (assessment === 'correct' && !forced) return { ...done, status: 'finished', offer: true, reason: 'correct' };
  if (forced) return { ...done, status: 'explained', offer: true, reason: 'limit' };
  if (replies >= limit || misses >= MAX_MISSES) {
    // A limit reached only after the call (a typed second miss): the
    // sequence ends either way, but it is "explained" only when the model
    // said it gave the explanation. Otherwise it closes as finished (the
    // card never claims "Merc explained this one"), with the offer;
    // "Show steps" is still there for the steps.
    if (out && out.outcome === 'explain') return { ...done, status: 'explained', offer: true, reason: 'limit' };
    return { ...done, status: 'finished', offer: true, reason: 'limit' };
  }
  if (!out && outcome && outcome.reason === 'malformed') return { ...done, status: 'finished', reason: 'malformed' };
  if (out && out.outcome === 'explain') return { ...done, status: 'explained', offer: true, reason: 'explain' };
  // A miss the server saw itself (a keyed tap, "I'm not sure") is never
  // closed by the model's say-so: it continues (in words) until the limits.
  if (out && out.outcome === 'finish' && !(pre.assessment === 'incorrect' || pre.assessment === 'unsure')) {
    return { ...done, status: 'finished', offer: true, reason: 'finish' };
  }
  if (out && out.outcome === 'finish') return { ...done, status: 'open', next: null, reason: 'continue' };
  return { ...done, status: 'open', next: out ? out.next : null, reason: 'continue' };
}

/** Kept for Pass 1 callers and tests: the limits-only transition. */
function nextState(payload, { direct = false } = {}) {
  const d = decideFollowup(payload, { direct });
  return { replies: d.replies, misses: d.misses, turn: d.turn, status: d.status };
}

/**
 * The coach_state frame after a reply to the card in `p` (the verified token
 * payload). `decision` is { turn, replies, misses, status, offer, invalidated,
 * next }; `next` is the smaller question's { kind, prompt, choices, key, why,
 * itemType?, misconceptions?, expression?, unit? }. `resolution` and `pick` are
 * sent as they are.
 */
function followupFrame({ p, decision, requestId, messageId, sessionId, resolution = null, pick = null }) {
  const next = decision.status === 'open' ? decision.next : null;
  const q = openQuestion(p, sessionId);
  // The next turn's question and choices: the smaller question, else the same
  // question answered in words (its key stays sealed, for the resolution).
  const choices = next ? next.choices : [];
  let ks;
  if (next) {
    ks = sealCard({
      key: next.key, mis: next.misconceptions, why: next.why, ax: next.expression, au: next.unit,
      fi: q.first || (q.key && q.why ? { id: q.key, label: q.keyLabel, why: q.why } : null),
    }, sessionId);
  } else if (decision.status === 'open') {
    ks = sealCard({ key: q.key, kl: q.keyLabel, why: q.why, ax: q.expression, au: q.unit, fi: q.first }, sessionId);
  }
  const itemType = next ? next.itemType : p.it;
  const signed = signCard({
    typ: 'card', mid: p.mid, cid: p.cid, turn: decision.turn, replies: decision.replies, misses: decision.misses,
    status: decision.status,
    kind: next ? next.kind : 'short_text',
    choices: choices.map((c) => c.id),
    card: next ? { prompt: next.prompt, labels: choices.map((c) => c.label) } : { prompt: (p.card || {}).prompt, labels: [] },
    src: p.src,
    ...(itemType ? { it: itemType } : {}),
    ...(p.sk ? { sk: p.sk } : {}),
    ...(ks ? { ks } : {}),
  }, sessionId);
  return {
    type: 'coach_state',
    v: 1,
    requestId,
    messageId: p.mid,
    ...(messageId ? { replyMessageId: messageId } : {}),
    cardId: p.cid,
    turn: decision.turn,
    status: decision.status,
    ...(next ? { step: MAX_STEPS, prompt: next.prompt, kind: next.kind, choices, ...(next.itemType ? { itemType: next.itemType } : {}) } : {}),
    ...(pick ? { pick } : {}),
    ...(resolution ? { resolution } : {}),
    practiceOffer: decision.offer && p.sk ? { skill: p.sk } : null,
    ...(decision.invalidated ? { invalidated: true } : {}),
    token: signed,
  };
}

/** The open card, resolved because help gave its answer away ("Merc explained this one"). */
function mercFrame({ p, requestId, sessionId }) {
  return followupFrame({
    p,
    requestId,
    sessionId,
    decision: { turn: (p.turn || 0) + 1, replies: p.replies || 0, misses: p.misses || 0, status: 'explained', offer: true, next: null },
    resolution: resolutionOf(openQuestion(p, sessionId), { by: 'merc', outcome: 'explained' }),
  });
}

/**
 * The open card after help that left it open: the same question at the same
 * turn, with a token that says help was used (no "first try" any more).
 */
function helpedFrame({ p, requestId, sessionId }) {
  const q = openQuestion(p, sessionId);
  return {
    type: 'coach_state',
    v: 1,
    requestId,
    messageId: p.mid,
    cardId: p.cid,
    turn: p.turn,
    status: 'open',
    ...(q.first ? { step: MAX_STEPS } : {}),
    ...(q.choices.length ? { prompt: q.prompt, kind: p.kind, choices: q.choices, ...(p.it ? { itemType: p.it } : {}) } : {}),
    practiceOffer: null,
    token: signCard({ ...p, hp: 1 }, sessionId),
  };
}

/**
 * Notes the failed check behind a frame that doesn't show it, for
 * validationCode (the call log). Not enumerable: it is never sent.
 */
function withFailedCheck(frame, code) {
  return Object.defineProperty(frame, 'failedCheck', { value: code });
}

/**
 * Why an answer gets no card call, or null when one is due:
 *   not_asked  the route wants none (a direct request, a greeting, an app
 *              question, a safety turn, a reply to a card)
 *   safety     a refusal (the API's, or one in words), a crisis hand-off, or
 *              a sensitive topic (lib/coach/quiet and the checks beside it)
 *   cut_off    the answer didn't end by itself (max_tokens, a time limit)
 *   model      the answer ends in its own question, so that is this turn's
 *              question: it asked for a missing detail
 */
function noCardReason({ route, sensitive = false, stopReason, answer }) {
  if (!route.card) return 'not_asked';
  if (sensitive) return 'safety';
  if (stopReason !== 'end_turn') return 'cut_off';
  return endsWithQuestion(answer) ? 'model' : null;
}

/** Where a typed card reply (or a tap code can't judge) moves the card. */
function decideReply({ coachReply, block = null, failure = null, closed = false }) {
  const p = coachReply.payload;
  // Only an outcome block counts; a <merc_asks> block on a follow-up (a
  // second card) is never used. The question on screen counts as already
  // asked, so the next one can't repeat it.
  const outcome = !failure && block && block.tag === 'merc_outcome'
    ? parseOutcome(block.raw, { question: (p.src || {}).q || '', answer: `${(p.src || {}).a || ''}\n\n${(p.card || {}).prompt || ''}`, asked: [(p.card || {}).prompt] })
    : { ok: false, reason: 'missing' };
  return { outcome, decision: decideFollowup(p, { pre: coachReply.pre || {}, outcome, direct: Boolean(coachReply.direct), closed, limit: MAX_STEPS }) };
}

/**
 * A reply that was to go on, with no next question in its block (or a bad one)
 * and none at the end of its text: the student would have nothing to answer.
 * The card is explained with its sealed reason instead. `text` is the reply as
 * the student has it. A reply with no block at all stays open, as before.
 */
function outOfQuestions({ outcome, decision }, { payload, text, sessionId }) {
  return outcome.ok && decision.status === 'open' && !decision.next && !endsWithQuestion(text) && Boolean(openQuestion(payload, sessionId).why);
}

/** What a typed reply's text still needs when the card ends for lack of a question: its reason. Else ''. */
function closingReason({ coachReply, block = null, text, sessionId }) {
  const { why } = openQuestion(coachReply.payload, sessionId);
  return outOfQuestions(decideReply({ coachReply, block }), { payload: coachReply.payload, text, sessionId }) && !text.includes(why) ? why : '';
}

/**
 * What to do with a closing question a typed reply's text ends in
 * (lib/coach/closingQuestion): null to keep it, because it is the only
 * question the student has, else what to show when it was the whole text.
 */
function dropClosingQuestion({ coachReply, block = null, failure = null, sessionId }) {
  const { decision } = decideReply({ coachReply, block, failure });
  if (decision.status === 'open') return decision.next ? "Let's take a smaller step." : null;
  return openQuestion(coachReply.payload, sessionId).why || 'That finishes this question.';
}

/**
 * @param {object} o
 * @param {object} o.route        lib/coach/routing result
 * @param {?object} [o.card]      what came of the card: lib/coach/cardCall's result, or
 *                                { status: 'none', reason } with noCardReason's word
 * @param {?object} [o.block]     a card reply's outcome block: cut stage block() ({tag, raw}) or null
 * @param {?string} [o.failure]   'missing' when a card reply's stream failed after its text
 * @param {boolean} [o.refused]   the model refused
 * @param {boolean} [o.closed]    the reply is a crisis hand-off: a card it answers closes
 * @param {string} o.answer       the visible answer (the saved reply)
 * @param {string} o.question     the student's latest text (or a photo marker)
 * @param {?string} o.requestId
 * @param {string} o.messageId    this answer's server id
 * @param {string} o.sessionId
 * @param {?object} o.coachReply  { payload, direct, pre, choiceId } on coach_followup (`direct`: the typed
 *                                reply asked for direct help, so the card closes 'explained';
 *                                `pre`: preAssess())
 */
function buildCoachFrame(o) {
  const { route, card, block, failure, answer, question, requestId, messageId, sessionId, coachReply } = o;
  if (route.policy === 'coach_followup' && coachReply && coachReply.payload) {
    const p = coachReply.payload;
    const closed = Boolean(o.refused || o.closed);
    const reply = decideReply({ coachReply, block, failure, closed });
    const { outcome } = reply;
    const ends = outOfQuestions(reply, { payload: p, text: answer, sessionId });
    const decision = ends ? { ...reply.decision, status: 'explained', offer: true, reason: 'no_question' } : reply.decision;
    const direct = Boolean(coachReply.direct);
    const pre = coachReply.pre || {};
    const over = decision.status !== 'open' && !closed && !decision.invalidated;
    const right = !direct && (pre.assessment || (outcome.ok ? outcome.assessment : null)) === 'correct';
    const pick = coachReply.choiceId && pre.assessment ? { choiceId: coachReply.choiceId, result: pre.assessment } : null;
    const frame = followupFrame({
      p, decision, requestId, messageId, sessionId, pick,
      resolution: over ? resolutionOf(openQuestion(p, sessionId), { by: direct ? 'merc' : 'student', outcome: right ? 'correct' : 'explained' }) : null,
    });
    // decideFollowup reads the outcome on every reply but these two.
    if (ends) return withFailedCheck(frame, 'outcome_no_question');
    return outcome.ok || direct || closed ? frame : withFailedCheck(frame, `outcome_${outcome.reason}`);
  }
  if (card && card.status === 'open') {
    return openCardFrame({ parsed: card, requestId, messageId, sessionId, question, answer, bankEligible: route.bank });
  }
  return {
    type: 'coach', v: 1, requestId, messageId, status: 'none', ...(card && card.status === 'dropped' ? { reason: 'dropped' } : {}),
  };
}

/**
 * Coarse metric labels for the coaching frame one turn sent (Spec R2 Pass 4,
 * spec §10 "coverage"). No text, no ids, no subject. Two series, so a
 * follow-up's `coach_state{open}` is never counted as a card that opened:
 *
 *   { series: 'card',  status: open|none, reason }  — a `coach` frame
 *       reason on open: 'none'; on none: noCardReason's word, 'model' (also
 *       when the card call itself said no question fits), or 'dropped' (two
 *       tries failed).
 *   { series: 'reply', status: open|finished|explained|invalidated, by?, outcome? } —
 *       a `coach_state` frame, with its resolution's `by` and `outcome`
 *
 * `card` is what buildCoachFrame was given.
 * Coverage over eligible answers = card{open} / (card{open} + card{none,model}
 * + card{none,dropped} + card{none,cut_off}).
 */
function frameMetricLabels(frame, { card = null } = {}) {
  if (!frame || typeof frame !== 'object') return null;
  if (frame.type === 'coach_state') {
    const { by, outcome } = frame.resolution || {};
    return { series: 'reply', status: frame.invalidated ? 'invalidated' : String(frame.status), ...(by ? { by, outcome } : {}) };
  }
  if (frame.type !== 'coach') return null;
  if (frame.status === 'open') return { series: 'card', status: 'open', reason: 'none' };
  return { series: 'card', status: 'none', reason: frame.reason || (card && card.reason) || 'model' };
}

/**
 * A card reply's frame as the call log's validation code (lib/callLog):
 * outcome_missing | outcome_malformed when the server needed the model's
 * outcome block and it didn't parse, outcome_no_question when the reply was
 * to go on and had no usable question, else reply_<status>. Null for any other
 * frame: nothing in an answer is checked, and the card call reports its own
 * code (lib/structured). Takes the frame buildCoachFrame returned, not a copy
 * (withFailedCheck).
 */
function validationCode(frame) {
  if (!frame || frame.type !== 'coach_state') return null;
  return frame.failedCheck || `reply_${frame.invalidated ? 'invalidated' : frame.status}`;
}

module.exports = Object.freeze({
  validationCode,
  buildCoachFrame, noCardReason, endsWithQuestion, openCardFrame, retryToken, nextState, decideFollowup, preAssess, cardKey, openQuestion, asCard, givesAway, resolutionOf,
  dropClosingQuestion, closingReason, followupFrame, mercFrame, helpedFrame, frameMetricLabels, MAX_STEPS, MAX_REPLIES, MAX_MISSES, CARD_KEY_PURPOSE,
});
