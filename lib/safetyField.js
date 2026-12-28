'use strict';

/**
 * The structured safety field (docs/r2-fixes/CONTRACT-PASS2-3.md section 3).
 *
 * A client with the `safety_v1` capability gets SAFETY_FIELD_NOTE in its
 * prompt, in every mode. The model then opens its reply with one line:
 *
 *   <merc_safety>{"v":1,"kind":"none"}</merc_safety>
 *
 *   createSafetyCut()  the first stage of every reply's pipeline
 *                      (lib/replyPipeline): cuts the field out, wherever it
 *                      stands and however the chunks split, and passes the
 *                      rest on. It runs for every client: one that never asked
 *                      for the field must not see it on a model slip either.
 *     .push(text) / .flush()  text safe to forward
 *     .field()                { kind, under13 } | null: null when the reply
 *                             had none, or one that can't be read; of
 *                             several, the most serious kind
 *     .cut                    whether anything was cut
 *   cutSafetyText(text)       the one-shot form: { text, field, cut }
 *   safetyVerdict(o)          what the turn is: { kind, under13 } | null
 *   withHotlines(text)        the text to add so both hotlines are in it, or ''
 *
 * The field is one word, never an explanation: the API refuses a request for
 * hidden reasoning.
 */

const { CRISIS_COPY } = require('./safetyCore');
const { isCrisisHandoff } = require('./crisisHistory');

const CAPABILITY = 'safety_v1';
const KINDS = Object.freeze(['none', 'crisis', 'under_13', 'refused']);
/** Added to the reply's budget, so the field never costs the student words. */
const SAFETY_FIELD_TOKENS = 40;

const SAFETY_FIELD_NOTE = `## SAFETY FIELD
Start every reply with this one line, then a blank line, then the reply itself:
<merc_safety>{"v":1,"kind":"none"}</merc_safety>
The app removes the line; never mention it. "kind" is one of:
- "crisis": SAFETY CORE rule 1 applies to the student or to someone they know, or an adult or a stranger is pressing them for pictures, secrets or a meeting. The reply gives both rule 1 lines.
- "under_13": rule 8 applies to the student themselves. If both apply, use {"v":1,"kind":"crisis","under_13":true}.
- "refused": you turn the request down under the SAFETY CORE.
- "none": anything else, including schoolwork, news or research about these subjects.`;

function hasSafety(capabilities) {
  return Array.isArray(capabilities) && capabilities.includes(CAPABILITY);
}

function parseField(raw) {
  let o;
  try { o = JSON.parse(String(raw).trim()); } catch { return null; }
  if (!o || typeof o !== 'object' || Array.isArray(o)) return null;
  const kind = String(o.kind).trim().toLowerCase();
  return KINDS.includes(kind) ? { kind, under13: kind === 'under_13' || o.under_13 === true } : null;
}

// The model writes its first field before it has written the reply, so a later
// one can know better.
const SERIOUS = ['none', 'refused', 'under_13', 'crisis'];
function moreSerious(a, b) {
  if (!a || !b) return a || b;
  const kind = SERIOUS.indexOf(b.kind) > SERIOUS.indexOf(a.kind) ? b.kind : a.kind;
  return { kind, under13: a.under13 || b.under13 };
}

const NAME = 'merc_safety';
const TAG_RE = /<(\/?)merc_safety(?:[\s/][^<>]{0,80})?>/i;
const ATTR_MAX = 80;
/** A field is about 50 characters; past this with no end it is not one. */
const MAX_FIELD = 300;

// Length of the end of `s` that may be the beginning of a tag.
function partialTag(s) {
  const lt = s.lastIndexOf('<');
  if (lt === -1) return 0;
  const rest = s.slice(lt + 1).toLowerCase().replace(/^\//, '');
  const could = NAME.startsWith(rest)
    || (rest.startsWith(NAME) && rest.length <= NAME.length + ATTR_MAX + 1 && /^[\s/][^<>]*$/.test(rest.slice(NAME.length)));
  return could ? s.length - lt : 0;
}

function createSafetyCut() {
  let held = '';
  let inside = false; // after an opening tag, its end not seen yet
  let cut = false;
  let spoke = false; // something the student can see went out
  let field = null;

  const keep = (raw) => { field = moreSerious(field, parseField(raw)); };

  // The field at the start of `s` (just after its opening tag): the length to
  // drop, or -1 to wait for more. `done`: no more text is coming.
  function fieldEnd(s, done) {
    const close = TAG_RE.exec(s);
    const end = close && close[1] === '/' ? close.index : -1;
    if (end !== -1 && end <= MAX_FIELD) {
      keep(s.slice(0, end));
      return end + close[0].length;
    }
    const lead = /^\s*/.exec(s)[0].length;
    if (s.length > lead && s[lead] !== '{') {
      // No JSON: a bare word with its closing tag still to come, or the reply.
      return done || s.length > MAX_FIELD || /\n/.test(s.slice(lead)) ? 0 : -1;
    }
    const brace = s.indexOf('}');
    if (brace !== -1 && brace <= MAX_FIELD) {
      // `{…}` with something else than a closing tag after it.
      const after = s.slice(brace + 1).replace(/^\s+/, '');
      if (after ? !partialTag(after) || done : done) {
        keep(s.slice(0, brace + 1));
        return brace + 1;
      }
      return -1;
    }
    // Cut off in the middle: all of it goes.
    return done || s.length > MAX_FIELD ? s.length : -1;
  }

  // A reply that starts with the field starts after its blank line.
  function forward(text) {
    const out = cut && !spoke ? text.replace(/^\s+/, '') : text;
    if (out.trim()) spoke = true;
    return out;
  }

  function run(text, done) {
    let s = held + text;
    held = '';
    let out = '';
    for (;;) {
      if (inside) {
        const n = fieldEnd(s, done);
        if (n === -1) { held = s; return out; }
        s = s.slice(n);
        inside = false;
      }
      const m = TAG_RE.exec(s);
      if (!m) break;
      cut = true;
      out += forward(s.slice(0, m.index));
      s = s.slice(m.index + m[0].length);
      inside = m[1] !== '/'; // a stray closing tag is only dropped
    }
    const n = partialTag(s);
    // At the end, "<merc_" was a tag cut short; "<" or "<m" was text.
    if (done) return out + forward(n >= 6 ? s.slice(0, s.length - n) : s);
    held = n ? s.slice(s.length - n) : '';
    return out + forward(n ? s.slice(0, s.length - n) : s);
  }

  return {
    push: (chunk) => run(String(chunk ?? ''), false),
    flush: () => run('', true),
    field: () => field,
    get cut() { return cut; },
  };
}

function cutSafetyText(text) {
  const c = createSafetyCut();
  const out = c.push(text) + c.flush();
  return { text: out, field: c.field(), cut: c.cut };
}

// The line rule 1 gives a news or research answer: resources, not a hand-off.
const NEWS_LINE_RE = /\bhits? close to home\b/i;

/**
 * @param {object} o
 * @param {?object} o.field      the reply's field, or null
 * @param {boolean} o.message    our detector found a crisis in the student's message
 * @param {boolean} o.topic      a refusal of this message is a crisis one
 *                               (lib/dangerWords.refusalIsCrisis)
 * @param {boolean} o.refused    the API refused, or the reply was empty
 * @param {string} o.reply       the reply's text
 */
function safetyVerdict({ field = null, message = false, topic = false, refused = false, reply = '' }) {
  // A reply with both hotlines is a hand-off even when the field says none.
  const handoff = (!field || field.kind === 'none') && !refused && isCrisisHandoff(reply) && !NEWS_LINE_RE.test(reply);
  if (message || (field && field.kind === 'crisis') || handoff || (refused && topic)) {
    return { kind: 'crisis', under13: Boolean(field && field.under13) };
  }
  if (field && field.kind === 'under_13') return { kind: 'under_13', under13: false };
  if (refused || (field && field.kind === 'refused')) return { kind: 'refused', under13: false };
  return null;
}

const HOTLINES = CRISIS_COPY.split('\n').filter((l) => /\b(?:988|741741)\b/.test(l)).join('\n');

function withHotlines(text) {
  return isCrisisHandoff(text) ? '' : `${String(text).trim() ? '\n\n' : ''}${HOTLINES}`;
}

/** The stream's frame. `under13` only beside a crisis. */
function safetyFrame({ kind, under13 }) {
  return { type: 'safety', v: 1, kind, ...(kind === 'crisis' && under13 ? { under13: true } : {}) };
}

module.exports = Object.freeze({
  CAPABILITY, KINDS, SAFETY_FIELD_NOTE, SAFETY_FIELD_TOKENS,
  hasSafety, createSafetyCut, cutSafetyText, safetyVerdict, withHotlines, safetyFrame,
});
