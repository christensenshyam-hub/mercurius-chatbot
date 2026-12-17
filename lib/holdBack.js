'use strict';

/**
 * Which free-chat turns are held back whole for the answer guard
 * (retention audit 2026-12-16, finding 1: "Scope it + show status").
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
 *     are the turns a give-away happens on, however long the stall.
 *
 * Never in debate or discussion: they argue positions and talk ideas through,
 * and a held-back debate turn was the silent case the audit measured.
 *
 * Why three student turns: a homework exchange is the problem, then one or
 * two turns of their working on it ("i got 2x = 8", "then x is 4?"), and each
 * of those still reads as problem work on its own, so the window slides along
 * with the work. Past that, a turn with no math, no writing words and no push
 * has moved on, and streams. The push rule keeps a long run of "idk" held
 * back. The detectors are homeworkGuard's own, unchanged.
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
  return homeworkGuard.pushesOnHomework(latest)
    && (homeworkIn(turns, { problemWork }) || (problemWork && turns.some((t) => t.photo)));
}

module.exports = {
  shouldHoldBack,
  studentTurns,
  HOLD_BACK_STUDENT_TURNS,
  NO_HOLD_BACK_MODES,
};
