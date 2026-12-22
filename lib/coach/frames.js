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
 *   coach_followup       → {type:'coach_state', status:'open'|'finished'|'explained', cardId, turn,
 *                           prompt?, choices?, kind?, practiceOffer, invalidated?, token}
 *                          on the SAME card (never a second card)
 *
 * Pass 2 (spec §5.4): where a reply moves the exchange is decided HERE, in
 * code (decideFollowup). The model's <merc_outcome> block is read only for
 * what the server can't know itself (how a typed reply went), and clamped:
 *
 *   - a tap on a card whose key the server sealed is assessed in code
 *     (chosen === key → correct, else incorrect); "I'm not sure" (tap, or a
 *     typed "I don't know") is unsure; nothing else is ever a miss
 *   - misses = consecutive incorrect/unsure; 'unclear' never counts
 *   - correct → finished + practiceOffer (one-sentence insight; never a
 *     second question, never "mastered")
 *   - MAX_MISSES misses in a row, or the MAX_REPLIES-th reply, or a typed
 *     request for direct help → explained (+ practiceOffer); a correct
 *     reply still finishes at the limit, and a limit only seen after the
 *     call (a typed second miss) is 'explained' only when the model's
 *     outcome says it explained, else 'finished' (+ practiceOffer)
 *   - "you were wrong" (assessment merc_wrong) → finished, invalidated:true,
 *     no offer, no miss: the client drops the card and anything derived
 *     from that answer
 *   - a refusal or crisis hand-off → finished, no offer
 *   - a malformed block → finished, no offer (text kept); no block at all →
 *     open at turn + 1 (Pass 1's behavior: the reply continues in words)
 *   - otherwise continue: open at turn + 1, with the model's smaller next
 *     question (prompt, choices, a sealed key) when it passes the card rules
 */

const token = require('./token');
const { parseOutcome } = require('./outcome');

const MAX_REPLIES = 3;
const MAX_MISSES = 2;
const CARD_KEY_PURPOSE = 'card-key';

// Older preview builds hold one of these for a card that failed ("Retry
// question"). No frame carries one any more.
function retryToken({ sessionId, messageId, question, answer }) {
  return token.sign({ typ: 'retry', mid: messageId, src: { q: question, a: answer } }, { sessionId });
}

// What the device must never read, sealed inside the signed token: the keyed
// choice's id and, on a card from lib/coach/cardCall, the mistake behind each
// wrong choice. The limit keeps the longest card's token under
// token.MAX_TOKEN_CHARS (tests/coachCardCall.test.js).
const MAX_MISCONCEPTION_BYTES = 140;
function sealKey(key, sessionId, misconceptions = null) {
  if (!key) return undefined;
  const mis = Object.fromEntries(Object.entries(misconceptions || {}).map(([id, text]) => [id, token.clipBytes(text, MAX_MISCONCEPTION_BYTES)]));
  return token.seal(Object.keys(mis).length ? { key, mis } : key, { sessionId, purpose: CARD_KEY_PURPOSE });
}

/** The card's keyed choice id from a token payload, or null (no key, or not ours). */
function cardKey(payload, sessionId) {
  if (!payload || typeof payload.ks !== 'string') return null;
  const r = token.unseal(payload.ks, { sessionId, purpose: CARD_KEY_PURPOSE });
  if (!r.ok) return null;
  // A plain id: the smaller question after a miss, and cards saved before this.
  const key = typeof r.payload === 'string' ? r.payload : r.payload && r.payload.key;
  return (payload.choices || []).includes(key) ? key : null;
}

/** The `coach` frame for an open card (lib/coach/cardCall's result). */
function openCardFrame({ parsed, requestId, messageId, sessionId, question, answer, bankEligible }) {
  const cardId = token.newCardId();
  const choices = parsed.card.choices;
  const ks = sealKey(parsed.key, sessionId, parsed.misconceptions);
  const signed = token.sign({
    typ: 'card',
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
    ...(parsed.skill ? { sk: parsed.skill } : {}),
    ...(ks ? { ks } : {}),
  }, { sessionId });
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
 *   forceExplain the reply must be the worked explanation (the 3rd reply,
 *               or a second miss the server can already see)
 *   lastChance  one miss so far and the server can't judge this reply: the
 *               note says to explain if this one misses too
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
  // A reply the server knows is right finishes, even at the reply limit
  // (spec §5.4 "Correct … Finish"): only a miss or an unjudged reply is
  // forced into the worked explanation.
  const forceExplain = assessment !== 'correct'
    && (replies >= MAX_REPLIES || misses >= MAX_MISSES || (seenMiss && misses + 1 >= MAX_MISSES));
  return {
    assessment,
    keyed: Boolean(key),
    chosen: choiceId && choiceId !== 'unsure' ? label(choiceId) : null,
    keyLabel: key ? label(key) : null,
    forceExplain,
    lastChance: !forceExplain && assessment === null && misses + 1 >= MAX_MISSES,
  };
}

/**
 * The next state of a card after one reply (pure). `outcome` is
 * lib/coach/outcome.parseOutcome's result ({ok:false, reason:'missing'} when
 * the reply had no outcome block).
 * → { turn, replies, misses, status, offer, invalidated, next, reason }
 */
function decideFollowup(payload, { pre = {}, outcome = { ok: false, reason: 'missing' }, direct = false, closed = false } = {}) {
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
    : pre.assessment !== 'correct' && (replies >= MAX_REPLIES || (Number(p.misses) || 0) >= MAX_MISSES);
  if (assessment === 'correct' && !forced) return { ...done, status: 'finished', offer: true, reason: 'correct' };
  if (forced) return { ...done, status: 'explained', offer: true, reason: 'limit' };
  if (replies >= MAX_REPLIES || misses >= MAX_MISSES) {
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

/** The coach_state frame for a reply to the card in `p` (the verified token payload). */
function followupFrame({ p, decision, requestId, messageId, sessionId }) {
  const next = decision.status === 'open' ? decision.next : null;
  // The next turn's question and choices: the model's smaller question when
  // it passed the card rules, else the same question answered in words.
  const choices = next ? next.choices : [];
  const ks = next ? sealKey(next.key, sessionId) : undefined;
  const signed = token.sign({
    typ: 'card', mid: p.mid, cid: p.cid, turn: decision.turn, replies: decision.replies, misses: decision.misses,
    status: decision.status,
    kind: next ? next.kind : 'short_text',
    choices: choices.map((c) => c.id),
    card: next ? { prompt: next.prompt, labels: choices.map((c) => c.label) } : { prompt: (p.card || {}).prompt, labels: [] },
    src: p.src,
    ...(p.sk ? { sk: p.sk } : {}),
    ...(ks ? { ks } : {}),
  }, { sessionId });
  return {
    type: 'coach_state',
    v: 1,
    requestId,
    messageId: p.mid,
    replyMessageId: messageId,
    cardId: p.cid,
    turn: decision.turn,
    status: decision.status,
    ...(next ? { prompt: next.prompt, kind: next.kind, choices } : {}),
    practiceOffer: decision.offer && p.sk ? { skill: p.sk } : null,
    ...(decision.invalidated ? { invalidated: true } : {}),
    token: signed,
  };
}

/**
 * Notes the failed check behind a frame that doesn't show it, for
 * validationCode (the call log). Not enumerable: it is never sent.
 */
function withFailedCheck(frame, code) {
  return Object.defineProperty(frame, 'failedCheck', { value: code });
}

/** The visible answer's last line is a question (markdown and closing quotes aside). */
function endsWithQuestion(answer) {
  const lines = String(answer || '').split('\n').map((l) => l.trim()).filter(Boolean);
  const last = lines.length ? lines[lines.length - 1] : '';
  return /\?[\s*_"'”’)\]]*$/.test(last);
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
 * @param {?object} o.coachReply  { payload, direct, pre } on coach_followup (`direct`: the typed
 *                                reply asked for direct help, so the card closes 'explained';
 *                                `pre`: preAssess())
 */
function buildCoachFrame(o) {
  const { route, card, block, failure, answer, question, requestId, messageId, sessionId, coachReply } = o;
  if (route.policy === 'coach_followup' && coachReply && coachReply.payload) {
    const p = coachReply.payload;
    const closed = Boolean(o.refused || o.closed);
    // Only an outcome block counts; a <merc_asks> block on a follow-up (a
    // second card) is never used.
    const outcome = !failure && block && block.tag === 'merc_outcome'
      ? parseOutcome(block.raw, { answer: (p.src || {}).a || '' })
      : { ok: false, reason: 'missing' };
    const direct = Boolean(coachReply.direct);
    const decision = decideFollowup(p, { pre: coachReply.pre || {}, outcome, direct, closed });
    const frame = followupFrame({ p, decision, requestId, messageId, sessionId });
    // decideFollowup reads the outcome on every reply but these two.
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
 *   { series: 'reply', status: open|finished|explained|invalidated } — a `coach_state` frame
 *
 * `card` is what buildCoachFrame was given.
 * Coverage over eligible answers = card{open} / (card{open} + card{none,model}
 * + card{none,dropped} + card{none,cut_off}).
 */
function frameMetricLabels(frame, { card = null } = {}) {
  if (!frame || typeof frame !== 'object') return null;
  if (frame.type === 'coach_state') {
    return { series: 'reply', status: frame.invalidated ? 'invalidated' : String(frame.status) };
  }
  if (frame.type !== 'coach') return null;
  if (frame.status === 'open') return { series: 'card', status: 'open', reason: 'none' };
  return { series: 'card', status: 'none', reason: frame.reason || (card && card.reason) || 'model' };
}

/**
 * A card reply's frame as the call log's validation code (lib/callLog):
 * outcome_missing | outcome_malformed when the server needed the model's
 * outcome block and it didn't parse, else reply_<status>. Null for any other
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
  buildCoachFrame, noCardReason, endsWithQuestion, openCardFrame, retryToken, nextState, decideFollowup, preAssess, cardKey, followupFrame, frameMetricLabels,
  MAX_REPLIES, MAX_MISSES, CARD_KEY_PURPOSE,
});
