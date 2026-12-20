'use strict';

/**
 * The coach cut stage (docs/spec-r2/DESIGN.md §3): the FIRST stage of a free
 * chat reply's pipeline (lib/replyPipeline, `cutCoach: true`).
 *
 * The model writes the visible answer, then (answer-first turns only) one
 * structured block:   <merc_asks>{…json…}</merc_asks>
 * (and, from Pass 2, a coach follow-up ends with <merc_outcome>{…}</merc_outcome>).
 *
 * This stage passes text through until a block's opening tag begins. It holds
 * back a trailing partial prefix of a tag ("<", "<me", "<merc_as") across
 * chunk boundaries and releases it as soon as it can't be one, so a "<" in
 * "x < 5" reaches the student a chunk later at most. On the opening tag it
 * stops forwarding: everything from the tag on is captured, never streamed,
 * never part of the reply. So no tag, no JSON and no partial tag can reach a
 * delta or the saved reply, wherever the chunks split.
 *
 *   push(text) → text safe to forward
 *   flush()    → the held partial prefix (it was never a tag), or ''
 *   opened     → true once an opening tag was seen
 *   block()    → { tag, raw } | null: the captured block's tag name and the
 *                text between the opening and closing tags (closing tag
 *                missing → everything captured after the opening tag; the
 *                parser then fails it as malformed). Text after the closing
 *                tag is dropped.
 *
 * Old clients: the block's instructions are never sent to them, and this
 * stage still strips a stray block (a scrub, like scrubBlockMarkers).
 */

const TAGS = Object.freeze(['merc_asks', 'merc_outcome']);

// A model slip must not leak a block either: the tag name matches in any case
// and may carry attributes (`<merc_asks v="1">`); a stray closing tag with no
// block open is dropped; a code fence the model opened right before the block
// ("```json\n<merc_asks>…") goes with it, so no dangling fence is left.
const ATTR_MAX = 80;
const escape = (t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
// A fence opener ending the text so far ("```json", then any blank lines);
// HOLD_FENCE_RE also holds one still arriving ("`", "``").
const FENCE_TAIL_RE = /(?:^|\n)([ \t]*```[A-Za-z0-9_+-]*[ \t]*(?:\r?\n[ \t]*)*)$/;
const HOLD_FENCE_RE = /(?:^|\n)([ \t]*`{1,3}[A-Za-z0-9_+-]*[ \t]*(?:\r?\n[ \t]*)*)$/;

function createCoachCut({ tags = TAGS } = {}) {
  const names = tags.map((t) => t.toLowerCase());
  const tokenRe = new RegExp(`<(/?)(${names.map(escape).join('|')})(?:[\\s/][^<>]{0,${ATTR_MAX}})?>`, 'i');
  const maxName = Math.max(...names.map((n) => n.length));
  let held = '';
  let opened = null; // tag name once opened
  let captured = '';
  let fences = 0; // ``` fences forwarded so far (odd: inside a code block)

  // Whether `tail` (from its last "<") could still become a tag.
  function couldStart(tail) {
    let rest = tail.slice(1).toLowerCase();
    if (rest.startsWith('/')) rest = rest.slice(1);
    if (rest === '') return true;
    return names.some((n) => {
      if (n.startsWith(rest)) return true;
      if (!rest.startsWith(n)) return false;
      const after = rest.slice(n.length);
      return after.length <= ATTR_MAX + 1 && /^[\s/][^<>]*$/.test(after);
    });
  }

  // Length of the suffix of `s` that is a possible tag's beginning.
  function partialTail(s) {
    const lt = s.lastIndexOf('<');
    if (lt === -1 || s.length - lt > maxName + ATTR_MAX + 3) return 0;
    return couldStart(s.slice(lt)) ? s.length - lt : 0;
  }

  // A trailing code-fence OPENER (not the end of a code block) at the end of `s`.
  function fenceTail(s, re = FENCE_TAIL_RE) {
    const m = re.exec(s);
    if (!m) return 0;
    const before = s.slice(0, s.length - m[1].length);
    return (fences + countFences(before)) % 2 === 0 ? m[1].length : 0;
  }

  function forward(text) {
    fences += countFences(text);
    return text;
  }

  function push(chunk) {
    const text = String(chunk ?? '');
    if (opened) {
      captured += text;
      return '';
    }
    let s = held + text;
    held = '';
    let out = '';
    for (;;) {
      const m = tokenRe.exec(s);
      if (!m) break;
      const before = s.slice(0, m.index);
      if (m[1] === '/') {
        // A closing tag with no block open: drop it.
        out += before;
        s = s.slice(m.index + m[0].length);
        continue;
      }
      opened = m[2].toLowerCase();
      captured = s.slice(m.index + m[0].length);
      const pre = out + before;
      const f = fenceTail(pre);
      return forward(f ? pre.slice(0, pre.length - f) : pre);
    }
    s = out + s;
    let n = partialTail(s);
    n += fenceTail(s.slice(0, s.length - n), HOLD_FENCE_RE);
    held = n ? s.slice(s.length - n) : '';
    return forward(n ? s.slice(0, s.length - n) : s);
  }

  function flush() {
    if (opened) return '';
    const out = held;
    held = '';
    return forward(out);
  }

  function block() {
    if (!opened) return null;
    const end = captured.toLowerCase().indexOf(`</${opened}`);
    return { tag: opened, raw: end === -1 ? captured : captured.slice(0, end), closed: end !== -1 };
  }

  return {
    push,
    flush,
    block,
    get opened() { return Boolean(opened); },
  };
}

function countFences(text) {
  const m = String(text).match(/(?:^|\n)[ \t]*```/g);
  return m ? m.length : 0;
}

/** One-shot form: { text, block } for a whole reply. */
function cutCoachText(text, opts) {
  const c = createCoachCut(opts);
  const out = c.push(text) + c.flush();
  return { text: out, block: c.block() };
}

/**
 * The after-the-fact scrub of a finished reply (server.js, when no live cut
 * stage ran). A coach_v1 request (`eligible`) is cut as always. For any
 * other client (2.3.x, the widget, /app) the deltas already carried the full
 * text, so the reply is cut only when it really holds a stray block: a
 * closed tag around a JSON object. A reply that merely mentions the tag
 * ("what does <merc_asks> do in HTML?") is left exactly as streamed (final
 * review F4).
 */
function scrubCoachText(text, { eligible = false } = {}) {
  const cut = cutCoachText(text);
  if (eligible) return cut;
  if (!cut.block) return { text, block: null };
  let parsed = null;
  try { parsed = JSON.parse(String(cut.block.raw || '').trim()); } catch { parsed = null; }
  const strayBlock = cut.block.closed && parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed);
  return strayBlock ? cut : { text, block: null };
}

module.exports = Object.freeze({ createCoachCut, cutCoachText, scrubCoachText, TAGS });
