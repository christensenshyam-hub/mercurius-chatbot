'use strict';

/**
 * lib/coach/closingQuestion.js — a typed card reply may not end in a question
 * of its own when the card has the next one, or is over (docs/r2-fixes/
 * CONTRACT-PASS2-3.md section 1). Whether it does is only known from the
 * outcome block after the text, so the question is held back until then.
 *
 *   createQuestionHold() → a reply pipeline stage (lib/replyPipeline):
 *     push(text) → the text up to the last sentence that is over and is not
 *                  part of a closing question
 *     flush()    → the rest, without a closing question
 *     question() → the closing question held back, or ''
 * The caller writes question() to the student or drops it.
 */

const { endsWithQuestion } = require('./cardValidators');

// The end of a sentence or a line, with the space after it.
const END_RE = /(?:[.!?…]["'”’)\]*_]*(?=\s)|\n)\s*/g;

function createQuestionHold() {
  let held = '';
  let asked = '';

  // Where the closing question starts in `held`, reading the sentences that
  // end at `ends`; null when there is none.
  function questionAt(ends) {
    let from = null;
    let start = 0;
    for (const end of ends) {
      if (from !== null && !endsWithQuestion(held.slice(from, end))) from = null;
      if (from === null && endsWithQuestion(held.slice(start, end))) from = start;
      start = end;
    }
    return from;
  }
  const take = (n) => { const out = held.slice(0, n); held = held.slice(n); return out; };

  return {
    push(text) {
      held += text;
      // The space after the last sentence may still be arriving.
      const ends = [...held.matchAll(END_RE)].map((m) => m.index + m[0].length).filter((n) => n < held.length);
      if (!ends.length) return '';
      return take(questionAt(ends) ?? ends[ends.length - 1]);
    },
    flush() {
      const ends = [...held.matchAll(END_RE)].map((m) => m.index + m[0].length).filter((n) => n < held.length);
      const from = held.trim() ? questionAt([...ends, held.length]) : null;
      const out = from === null ? take(held.length) : take(from);
      asked = held;
      held = '';
      return out;
    },
    question: () => asked,
  };
}

module.exports = Object.freeze({ createQuestionHold });
