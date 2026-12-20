'use strict';

/**
 * Builds the one coaching frame an answer-first turn sends after
 * `answer_done` (docs/spec-r2/API.md). Pure apart from minting ids and
 * signing tokens (lib/coach/token).
 *
 *   answer_first + card  → {type:'coach', status:'open', card, skill, bankEligible, token}
 *                          | {type:'coach', status:'unavailable', reason, retryToken}
 *                          | {type:'coach', status:'none'}   (model wrote kind "none", or a refusal)
 *   answer_first no card,
 *   direct               → {type:'coach', status:'none'}
 *   coach_followup       → {type:'coach_state', status:'open'|'explained', cardId, turn, token, …}
 *                          on the SAME card (never a second card); a refused reply or
 *                          a crisis hand-off closes it ('finished', turn + 1) on both
 *                          sides, so no reply to it can be stuck or reopen it
 *
 * Limits live here, in code: MAX_REPLIES student replies per card (the reply
 * that reaches it is answered with a worked explanation and the card closes,
 * status 'explained'), MAX_MISSES misses in a row do the same. Pass 1 has no
 * per-reply assessment yet (the follow-up's <merc_outcome> block is Pass 2),
 * so `misses` is carried but never raised here.
 */

const token = require('./token');
const { parseCard } = require('./card');

const MAX_REPLIES = 3;
const MAX_MISSES = 2;

function retryToken({ sessionId, messageId, question, answer }) {
  return token.sign({ typ: 'retry', mid: messageId, src: { q: question, a: answer } }, { sessionId });
}

/** The `coach` frame for a validated card (also used by "Retry question"). */
function openCardFrame({ parsed, requestId, messageId, sessionId, question, answer, bankEligible }) {
  const cardId = token.newCardId();
  const choices = parsed.card.choices;
  const signed = token.sign({
    typ: 'card',
    mid: messageId,
    cid: cardId,
    turn: 0,
    replies: 0,
    misses: 0,
    status: 'open',
    choices: choices.map((c) => c.id),
    card: { prompt: parsed.card.prompt, labels: choices.map((c) => c.label) },
    src: { q: question, a: answer },
  }, { sessionId });
  return {
    type: 'coach',
    v: 1,
    requestId,
    messageId,
    status: 'open',
    card: { cardId, turn: 0, kind: parsed.card.kind, prompt: parsed.card.prompt, choices },
    skill: parsed.skill,
    bankEligible: Boolean(bankEligible && parsed.skill),
    token: signed,
  };
}

function nextState(payload, { direct = false } = {}) {
  const replies = (Number(payload.replies) || 0) + 1;
  const misses = Number(payload.misses) || 0;
  // A typed "just the answer" / "show the steps" reply is answered directly
  // and finishes the exchange (spec §9 follow-up: "Respect a request for a
  // direct explanation immediately").
  const explained = direct || replies >= MAX_REPLIES || misses >= MAX_MISSES;
  return { replies, misses, turn: (Number(payload.turn) || 0) + 1, status: explained ? 'explained' : 'open' };
}

/**
 * @param {object} o
 * @param {object} o.route        lib/coach/routing result
 * @param {?object} o.block       cut stage block() ({tag, raw}) or null
 * @param {?string} o.failure     'missing' when the card stream failed after answer_done
 * @param {boolean} o.refused     the model refused
 * @param {boolean} [o.closed]    the reply is a crisis hand-off: no card, and a card
 *                                it answers a reply to closes
 * @param {boolean} [o.quiet]     a sensitive turn: a missing or failed card is 'none'
 *                                (no "Retry question"), never 'unavailable'
 * @param {string} o.answer       the visible answer (the saved reply)
 * @param {string} o.question     the student's latest text (or a photo marker)
 * @param {?string} o.requestId
 * @param {string} o.messageId    this answer's server id
 * @param {string} o.sessionId
 * @param {?object} o.coachReply  { payload, direct } on coach_followup (`direct`: the typed
 *                                reply asked for direct help, so the card closes 'explained')
 */
function buildCoachFrame(o) {
  const { route, block, failure, refused, answer, question, requestId, messageId, sessionId, coachReply } = o;
  const closed = Boolean(refused || o.closed);
  const quiet = Boolean(closed || o.quiet);
  if (route.policy === 'coach_followup' && coachReply && coachReply.payload) {
    const p = coachReply.payload;
    // A refusal or a crisis hand-off ends the exchange: the card closes
    // (a later turn, so the app applies it), and its token is closed too.
    const next = closed
      ? { ...nextState(p), status: 'finished' }
      : nextState(p, { direct: Boolean(coachReply.direct) });
    const signed = token.sign({
      typ: 'card', mid: p.mid, cid: p.cid, turn: next.turn, replies: next.replies, misses: next.misses,
      status: next.status, choices: p.choices, card: p.card, src: p.src,
    }, { sessionId });
    return {
      type: 'coach_state',
      v: 1,
      requestId,
      messageId: p.mid,
      replyMessageId: messageId,
      cardId: p.cid,
      turn: next.turn,
      status: next.status,
      practiceOffer: null,
      token: signed,
    };
  }
  const none = { type: 'coach', v: 1, requestId, messageId, status: 'none' };
  if (!route.card || closed) return none;
  const unavailable = (reason) => quiet ? none : ({
    type: 'coach', v: 1, requestId, messageId, status: 'unavailable', reason,
    retryToken: retryToken({ sessionId, messageId, question, answer }),
  });
  if (failure) return unavailable(failure);
  const raw = block && block.tag === 'merc_asks' ? block.raw : null;
  const parsed = parseCard(raw, { answer });
  if (parsed.status === 'none') return none;
  if (parsed.status === 'unavailable') return unavailable(parsed.reason);
  return openCardFrame({ parsed, requestId, messageId, sessionId, question, answer, bankEligible: route.bank });
}

module.exports = Object.freeze({ buildCoachFrame, openCardFrame, retryToken, nextState, MAX_REPLIES, MAX_MISSES });
