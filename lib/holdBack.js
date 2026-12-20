'use strict';

/**
 * Which free-chat turns are held back whole for the answer guard
 * (retention audit 2026-12-16, finding 1: "Scope it + show status").
 * Spec R2: question-first turns only; an answer-first turn (lib/coach/routing)
 * is never held back, its answer streams as written.
 *
 * A held-back turn streams nothing until the whole reply is written and
 * checked (lib/homeworkGuard; the rewrite itself is unchanged). That is what
 * stops answer give-aways, so it stays, but it used to fire on any turn of a
 * thread that had EVER looked like homework, read from Merc's own replies as
 * much as the student's, and in every mode. One worked example from Merc in a
 * debate silenced the rest of that thread.
 *
 * Now a turn is held back only on the student's own recent turns:
 *
 *   - this turn's photo, or a re-attached photo of theirs in the window;
 *   - a problem to work, a writing request, or a problem the guard arms on,
 *     in the student's last HOLD_BACK_STUDENT_TURNS turns (this one
 *     included). Merc's replies are never read;
 *   - this turn pushing or stalling on homework ("idk", "just tell me", "is
 *     that good?") when any turn of theirs in the thread was homework. Those
 *     are the turns a give-away happens on, however long the stall;
 *   - this turn asking anything at all ("so whats x", "tell me", "then
 *     what", "can you check if x is 4", a "?") while a problem the guard
 *     arms on is still open in the student's own thread (they haven't stated
 *     its answer), however far back it is (after a photo, the problem Merc's
 *     first reply restates, as the guard reads it). The push detectors only
 *     know the classic phrasings, and a reply to any question on an open
 *     problem can hand over its answer (review of the scoping, 2026-12-17:
 *     "whats the final answer" on the 4th turn of 3x + 5 = 20 streamed
 *     "x = 5" unchecked).
 *
 * Never in debate or discussion: they argue positions and talk ideas through,
 * and a held-back debate turn was the silent case the audit measured.
 *
 * Why three student turns: a homework exchange is the problem, then one or
 * two turns of their working on it. Many working turns read as problem work
 * on their own ("i got 2x = 8") and slide the window along; many don't ("hmm
 * ok", "the 5"), which is why the two rules above don't depend on the window.
 * Past it, a turn with no math, no writing words, no push and no question
 * on an open problem has moved on, and streams; so does a question once the
 * problem is solved, or in a thread whose only homework is unarmed problem
 * work (the guard has no answer check for it; a push there still holds).
 * The detectors are homeworkGuard's own, unchanged.
 */

const homeworkGuard = require('./homeworkGuard');
const { REATTACHED_PHOTO_NOTE } = require('./photoReattach');

const HOLD_BACK_STUDENT_TURNS = 3;
const NO_HOLD_BACK_MODES = new Set(['debate', 'discussion']);

const isImageBlock = (b) => Boolean(b) && b.type === 'image';

/** A user turn as text plus whether it carries a photo. */
function studentTurn(m) {
  if (typeof m.content === 'string') return { text: m.content, photo: false };
  const blocks = Array.isArray(m.content) ? m.content : [];
  const words = blocks
    .filter((b) => b && b.type === 'text' && typeof b.text === 'string' && b.text !== REATTACHED_PHOTO_NOTE)
    .map((b) => b.text)
    .join('\n');
  return { text: words, photo: blocks.some(isImageBlock) };
}

/** The student's turns in the thread, oldest first; assistant turns dropped. */
function studentTurns(messages) {
  return (Array.isArray(messages) ? messages : [])
    .filter((m) => m && m.role === 'user')
    .map(studentTurn);
}

const asUserThread = (turns) => turns.map((t) => ({ role: 'user', content: t.text }));

/** The guard's own detectors, on student turns only (no Merc restatement). */
function homeworkIn(turns, { problemWork = true } = {}) {
  const thread = asUserThread(turns);
  if (problemWork && homeworkGuard.looksLikeProblemWork(thread)) return true;
  if (homeworkGuard.writingThread(thread)) return true;
  return homeworkGuard.studentProblems(thread).length > 0
    || Boolean(homeworkGuard.wordProblemNumbers(thread))
    || homeworkGuard.quadraticProblems(thread).length > 0
    || homeworkGuard.systemProblems(thread).length > 0;
}

/**
 * A problem the answer guard still checks a reply against, read from the
 * student's own turns across the whole thread: one it arms on whose answer
 * they have not stated (the detectors drop a solved one), or a distribution
 * product their latest line got wrong. After a photo of theirs the problem
 * is only in Merc's first reply, which restates it (PHOTOS), so then, and
 * only then, that restatement is read too, as the guard reads it (on a
 * safety turn as well: an armed problem always held a turn back). Writing
 * threads aren't counted: they never "solve", and their pushes ("make it
 * better", "just write it") are the push rule's.
 */
function openProblem(messages, turns) {
  const thread = turns.some((t) => t.photo)
    ? messages.filter((m) => m && (m.role === 'user' || m.role === 'assistant'))
      .map((m) => (m.role === 'user' ? { role: 'user', content: studentTurn(m).text } : m))
    : asUserThread(turns);
  return homeworkGuard.studentProblems(thread).length > 0
    || Boolean(homeworkGuard.wordProblemNumbers(thread))
    || homeworkGuard.quadraticProblems(thread).length > 0
    || homeworkGuard.systemProblems(thread).length > 0
    || homeworkGuard.correctionValues(thread).length > 0;
}

// Any question or request for more, in the student's words: wider than
// homeworkGuard.pushesOnHomework on purpose, since it is only read while a
// problem is still open (openProblem), where any of these can be answered
// with the answer.
const ASKS_RE = /\?|\bwhat(?:'s|s| is| was| are| does| do| did| would| will| about| now| next)?\b|\bhow\b|\bwhy\b|\bwhich\b|\btell me\b|\bthen what\b|\band then\b|\bnext\b|\bcheck\b|\bfinish\b|\banswers?\b|\bequals?\b|\bsolve\b|\bhelp\b|\bexplain\b|\bshow\b|\bis (?:it|x|y|that|this|the)\b|\b(?:right|correct)\b|\bcan (?:u|you)\b|\bplease\b|\bpls\b|\bplz\b/;
const asks = (text) => ASKS_RE.test(String(text ?? '').toLowerCase().replace(/[’‘`]/g, "'"));

/**
 * Whether this turn's reply is held back whole for the answer guard.
 *
 * `messages` is the thread as it goes to the model (re-attached photos as
 * content arrays), the new turn last. `mode` is the session's chat mode,
 * `hasImage` whether this turn carries a photo, `safetyBudget` whether this
 * message is a safety topic (lib/responseQuality.needsSafetyBudget): as
 * before, such a turn is not counted as problem work or a photo, though a
 * writing request or an armed problem still holds it back. The caller still
 * gates on its own guardOn (no lessons, no safety turns, the flag).
 */
function shouldHoldBack(messages, { mode = 'socratic', hasImage = false, safetyBudget = false, window = HOLD_BACK_STUDENT_TURNS } = {}) {
  if (NO_HOLD_BACK_MODES.has(mode)) return false;
  const turns = studentTurns(messages);
  if (turns.length === 0) return false;
  const recent = turns.slice(-Math.max(1, window));
  const problemWork = !safetyBudget;
  if (problemWork && (hasImage || recent.some((t) => t.photo))) return true;
  if (homeworkIn(recent, { problemWork })) return true;
  const latest = recent[recent.length - 1].text;
  if (asks(latest) && openProblem(messages, turns)) return true;
  return homeworkGuard.pushesOnHomework(latest)
    && (homeworkIn(turns, { problemWork }) || (problemWork && turns.some((t) => t.photo)));
}

module.exports = {
  shouldHoldBack,
  studentTurns,
  HOLD_BACK_STUDENT_TURNS,
  NO_HOLD_BACK_MODES,
};
