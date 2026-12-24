'use strict';

/**
 * replyPipeline — the server's text transforms for a tutor reply, in one
 * place, so the SSE stream, the JSON reply and the saved message are the
 * same bytes.
 *
 * Order (each stage streams, holds back only what it can't decide yet, and
 * is chunk-boundary independent, so the chain is too):
 *   1. sourceTags (blocks_v1 clients) — "[SOURCE: label — url]" becomes
 *      "Source: label (domain)" (AUD-38). First, so the later stages see
 *      the text the student will read, and a tag is never split by a
 *      paragraph break before it is rewritten;
 *   2. quizShuffle (blocks_v1 clients) — reorders [Q] options, rewrites
 *      ANS (AUD-18);
 *   3. airyReflow — paragraph density, list and score lines (AUD-17).
 *
 * Spec R2 (`cutCoach`, every free-chat stream): the coach cut stage
 * (lib/coach/cutStage) runs BEFORE all of them. It forwards the answer and
 * captures a <merc_asks>/<merc_outcome> block, which never reaches a later
 * stage, a delta or the reply. The moment the block opens, the later stages'
 * held tails are flushed into that same push's output, so the whole answer
 * is out before the server sends `answer_done`. `pipeline.coach` is the cut
 * stage (null without `cutCoach`).
 *
 * R2 fixes: the safety cut (lib/safetyField) runs before everything else, the
 * coach cut included, for every reply. It takes the <merc_safety> field out
 * and lets the rest go on, so the two blocks may come in either order.
 * `pipeline.safety` is that stage.
 *
 * `holdQuestion` (a typed reply to a card): last, lib/coach/closingQuestion
 * keeps back a question the text ends in. `pipeline.question()` is what it
 * kept, once the answer is over; the caller sends it or drops it.
 *
 * `transformReply(text, opts)` is the one-shot form: push(text) + flush()
 * on a fresh pipeline, so the JSON path can't drift from the stream.
 */

const { createReflow } = require('./airyReflow');
const { createQuizShuffler } = require('./quizShuffle');
const { createSourceRewriter } = require('./sourceTags');
const { createCoachCut } = require('./coach/cutStage');
const { createSafetyCut } = require('./safetyField');
const { createQuestionHold } = require('./coach/closingQuestion');

/**
 * @param {object} opts
 * @param {number} opts.limit            reflow sentence limit (reflowLimit())
 * @param {boolean} [opts.rewriteSources] [SOURCE: …] → plain text (blocks_v1)
 * @param {boolean} [opts.shuffleQuiz]    reorder [Q] options (blocks_v1)
 * @param {boolean} [opts.keepQuotes]     Basics: hold a short quoted practice
 *                                        line whole (airyReflow)
 * @param {boolean} [opts.numberedLists]  Basics: "1." opens a list line
 *                                        (airyReflow; AUD-17 now does this
 *                                        for every caller)
 */
function createReplyPipeline({ limit, rewriteSources = false, shuffleQuiz = false, keepQuotes = false, numberedLists = false, cutCoach = false, holdQuestion = false }) {
  const stages = [];
  if (rewriteSources) stages.push(createSourceRewriter());
  if (shuffleQuiz) stages.push(createQuizShuffler());
  stages.push(createReflow({ limit, keepQuotes, numberedLists }));
  const hold = holdQuestion ? createQuestionHold() : null;
  if (hold) stages.push(hold);
  const coach = cutCoach ? createCoachCut() : null;
  const safety = createSafetyCut();
  let drained = false;

  function drain() {
    // Each stage's held tail goes through every stage after it.
    let carry = '';
    for (const stage of stages) carry = stage.push(carry) + stage.flush();
    return carry;
  }

  function push(chunk) {
    return pass(safety.push(chunk));
  }

  function pass(chunk) {
    let text = chunk;
    if (coach) {
      if (drained) { coach.push(text); return ''; }
      text = coach.push(text);
    }
    for (const stage of stages) text = stage.push(text);
    if (coach && coach.opened && !drained) {
      // The answer is over: release everything the later stages hold.
      drained = true;
      text += drain();
    }
    return text;
  }

  function flush() {
    // Drained by the coach cut or not, the safety cut still has to end.
    const last = pass(safety.flush());
    return last + flushRest();
  }

  function flushRest() {
    if (drained) return '';
    if (coach) {
      const tail = coach.flush();
      if (tail) {
        let text = tail;
        for (const stage of stages) text = stage.push(text);
        drained = true;
        return text + drain();
      }
    }
    drained = true;
    return drain();
  }

  return { push, flush, coach, safety, question: () => (hold ? hold.question() : '') };
}

function transformReply(text, opts) {
  const p = createReplyPipeline(opts);
  return p.push(String(text ?? '')) + p.flush();
}

module.exports = { createReplyPipeline, transformReply };
