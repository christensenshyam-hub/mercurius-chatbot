'use strict';

/**
 * airyReflow — deterministic paragraph-density enforcement for tutor replies.
 *
 * The presentation contract says a paragraph is 1–2 sentences (3 for
 * curriculum beats and deep explainers). Prompting alone hovers around ~90%
 * compliance at temperature, which reads as intermittent walls of text on a
 * phone — so the server enforces the invariant mechanically: whenever a
 * prose paragraph reaches its sentence limit, the next sentence starts a new
 * paragraph (the inter-sentence whitespace becomes "\n\n").
 *
 * Exempt regions (never reflowed):
 *   - fenced code blocks (``` … ```)
 *   - bullet/numbered list lines (-, *, +, 1., 1)) — "2." at the start of a
 *     line is a list marker, never a sentence end (AUD-17)
 *   - rubric score lines ("**Claim Clarity: 3/5** — …", "**Overall: 11/25**
 *     — …"): kept whole, and the newline that ends one becomes a markdown
 *     hard break so the rubric shows one score per line on iOS (AUD-17)
 *   - [CHECK]…[/CHECK] spans (clients render the span as one callout card)
 *   - with `keepQuotes: true` only (the Basics track, 2026-10): a SHORT
 *     double-quoted span on one line ("…" or “…”, at most
 *     MAX_HELD_QUOTE_CHARS inside) is not split while its paragraph has
 *     fewer than MAX_HELD_SENTENCES sentences, so a practice line such as
 *     Try asking me: "Plan dinner for 6. One is vegetarian." stays one line
 *     the app can turn into a chip. Its sentences still count toward the
 *     paragraph; the break waits for the first boundary after the quote
 *     closes. A newline ends any open quote, so an unbalanced quote can
 *     never hold a whole reply. Also with keepQuotes, a terminal followed
 *     by a lower-case word on the same line is not a sentence end ('you
 *     asked "by when?" to get the date' stays one sentence).
 *   - `numberedLists` (Basics, 2026-10) is still accepted but no longer
 *     changes anything: it made "1." – "999." at the start of a line a list
 *     marker for Basics only, and AUD-17 (above) now does that for every
 *     caller, so "1. It's a program. It can sound kind." stays one item
 *     with or without it.
 *   keepQuotes is off by default: every other caller's output is unchanged
 *   by it.
 *
 * Quoted questions mid-sentence (every caller, 2026-12): a terminal is not a
 * sentence end when (a) a closing quote follows it and the sentence goes on
 * in lower case on the same line ('Ask yourself "Is this source reliable?"
 * before you share it.'), or (b) without keepQuotes, it sits inside an open
 * double-quoted span on the current line ("…" or “…”, at most
 * MAX_HELD_QUOTE_CHARS inside so far) that the terminal's own decoration
 * does not close ('Ask "Is it true? Who says?" first.'). A quoted question
 * that closes before a capitalised word or the end of the text still ends
 * its sentence. keepQuotes keeps its own counted hold for (b).
 *
 * The transformer is CHUNK-BOUNDARY INDEPENDENT: feeding the same text in
 * any chunking (1-char deltas vs one string) yields byte-identical output,
 * so the streamed concatenation always equals the one-shot reflow of the
 * final reply — clients never see the text change shape at finalize.
 *
 * Design: a consume-once state machine. Characters are consumed exactly
 * once, in order; all state (fence/check/list/sentence counters) mutates
 * only at consumption. When the buffered tail is too short to classify the
 * next token (a partial marker, or a sentence terminal whose following
 * whitespace run hasn't ended), consumption stops BEFORE it with no state
 * change and resumes on the next push. Lookahead is bounded (longest marker
 * + one whitespace run), so streaming hold-back is imperceptible.
 */

const ABBREVIATIONS = new Set([
  'dr', 'mr', 'mrs', 'ms', 'st', 'vs', 'etc', 'e.g', 'i.e', 'u.s', 'u.k',
  'a.i', 'jan', 'feb', 'mar', 'apr', 'jun', 'jul', 'aug', 'sep', 'sept',
  'oct', 'nov', 'dec', 'no', 'inc', 'ltd', 'co',
]);

// keepQuotes holds a quoted span together up to this many characters (Basics
// practice lines are at most 12 words, under 70 characters; a short made-up
// text message fits too; a letter or email is longer and reflows as usual),
// and never past this many sentences in one paragraph.
const MAX_HELD_QUOTE_CHARS = 160;
const MAX_HELD_SENTENCES = 4;

const CHECK_OPEN = '[CHECK]';
const CHECK_CLOSE = '[/CHECK]';

/// Marker spans exempt from reflowing: clients render each span as one
/// native element ([CHECK] callout; blocks_v1 [KEY]/[EX] cards and the
/// line-structured [Q] quiz whose interior must not gain paragraph breaks).
const SPAN_TOKENS = [
  { open: CHECK_OPEN, close: CHECK_CLOSE },
  { open: '[KEY]', close: '[/KEY]' },
  { open: '[EX]', close: '[/EX]' },
  { open: '[Q]', close: '[/Q]' },
];
const MAX_SPAN_TOKEN_LEN = Math.max(...SPAN_TOKENS.flatMap((p) => [p.open.length, p.close.length]));
const DECORATION_RE = /["'”’»)*\]`_]/;
const CLOSING_QUOTE_RE = /["'”’»]/;
const DOUBLE_CLOSE_RE = /["”]/;
const LIST_PREFIX_FULL_RE = /^\s{0,3}(?:[-*+]|\d{1,3}[.)])\s$/;
const LIST_PREFIX_PARTIAL_RE = /^\s{0,3}(?:[-*+]|\d{0,3}[.)]?)?$/;
/// A line-leading item number that has not reached its "." yet ("1", "12").
const LIST_NUMBER_RE = /^\s{0,3}\d{1,3}$/;

/// A rubric score line, e.g. Discussion's "**Claim Clarity: 3/5** — …" or
/// "**Overall: 11/25** — …" (also "**Logic:** 3/5 — …"). Matched on the
/// line's PREFIX while it streams in: FULL decides the line is a score line,
/// PARTIAL means the prefix could still become one. Labels are letters,
/// spaces, & ' ’ and -, never a sentence terminal, so a prefix that meets a
/// terminal is prose before any sentence is counted.
const SCORE_LABEL = "[A-Za-z][A-Za-z &'’-]{0,40}";
const SCORE_PREFIX_FULL_RE = new RegExp(
  `^\\s{0,3}\\*\\*${SCORE_LABEL}:(?: ?\\d{1,2} ?\\/ ?\\d{1,3}\\*\\*|\\*\\* ?\\d{1,2} ?\\/ ?\\d)$`,
);
const SCORE_PREFIX_PARTIAL_RE = new RegExp(
  `^\\s{0,3}(?:\\*(?:\\*(?:${SCORE_LABEL}(?::(?:` +
    // "**Label: 3/5**"
    '(?: ?(?:\\d{1,2}(?: ?(?:\\/(?: ?(?:\\d{1,3}\\*?)?)?)?)?)?)' +
    // "**Label:** 3/5"
    '|\\*(?:\\*(?: ?(?:\\d{1,2}(?: ?(?:\\/ ?)?)?)?)?)?' +
  ')?)?)?)?)?$',
);

function endsWithAbbreviation(recent) {
  const m = /([A-Za-z][A-Za-z.]{0,6})\.$/.exec(recent);
  if (!m) return false;
  const word = m[1].toLowerCase().replace(/\.$/, '');
  if (word.length === 1) return true; // initials: "J."
  return ABBREVIATIONS.has(word);
}

/** One-shot reflow of a complete text. `options.keepQuotes` as createReflow. */
function reflowText(text, limit, { keepQuotes = false, numberedLists = false } = {}) {
  const r = createReflow({ limit, keepQuotes, numberedLists });
  return r.push(String(text ?? '')) + r.flush();
}

/** Streaming reflow transformer: `push(chunk) -> string`, `flush() -> string`.
 *  `numberedLists` is accepted for the Basics caller and has no effect: the
 *  line-start list rule it enabled now applies to every caller (AUD-17). */
function createReflow({ limit, keepQuotes = false, numberedLists = false }) {
  let buf = '';
  let inFence = false;
  // Non-null while inside an exempt marker span — holds the close token
  // we're scanning for ([/CHECK], [/KEY], [/EX], [/Q]).
  let spanClose = null;
  let sentencesInPara = 0;
  // Line classification for the CURRENT line: 'unknown' until the prefix
  // decides, then 'list', 'score' or 'prose'. Reset at every newline. List
  // and score lines are never split: their terminals are not sentence ends.
  let lineType = 'unknown';
  let linePrefix = '';
  // Tail of consumed text, for abbreviation and trailing-space lookback.
  let recent = '';
  // Inside a double-quoted prose span on the current line, and how many
  // characters it holds so far. Updated only as text is consumed. A straight
  // quote right after a terminal always closes ('said "Stop." then' never
  // reads as opening a quote).
  let inQuote = false;
  let quoteLen = 0;
  let prevQuoteChar = '';

  function trackQuotes(s) {
    for (const c of s) {
      const prev = prevQuoteChar;
      prevQuoteChar = c;
      if (c === '\n') { inQuote = false; continue; }
      if (inFence || spanClose !== null) continue;
      if (c === '"') { inQuote = /[.!?…]/.test(prev) ? false : !inQuote; quoteLen = 0; }
      else if (c === '\u201C') { inQuote = true; quoteLen = 0; }
      else if (c === '\u201D') inQuote = false;
      else if (inQuote) quoteLen += 1;
    }
  }

  function holdingQuote() {
    return keepQuotes && inQuote && quoteLen <= MAX_HELD_QUOTE_CHARS && sentencesInPara < MAX_HELD_SENTENCES;
  }

  function classify(ch) {
    if (lineType !== 'unknown') return;
    linePrefix += ch;
    if (LIST_PREFIX_FULL_RE.test(linePrefix)) lineType = 'list';
    else if (SCORE_PREFIX_FULL_RE.test(linePrefix)) lineType = 'score';
    else if (!LIST_PREFIX_PARTIAL_RE.test(linePrefix) && !SCORE_PREFIX_PARTIAL_RE.test(linePrefix)) lineType = 'prose';
  }

  // Markdown hard break ("  \n") for the newline that ends a score line, so
  // the rubric reads one score per line on every client. MarkdownUI (iOS)
  // renders a soft break as a space, which ran the lines together; the
  // widget already breaks every line. Counts spaces the line already ends
  // with, so a re-run never stacks them.
  function hardBreakPad() {
    const m = / *$/.exec(recent);
    return ' '.repeat(Math.max(0, 2 - m[0].length));
  }

  function newLine() {
    lineType = 'unknown';
    linePrefix = '';
  }

  function newParagraph() {
    sentencesInPara = 0;
    newLine();
  }

  function push(chunk) {
    buf += String(chunk ?? '');
    let out = '';
    let i = 0;
    const emit = (s) => {
      out += s;
      recent = (recent + s).slice(-48);
      trackQuotes(s);
    };

    scan: while (i < buf.length) {
      const rest = buf.length - i;

      // --- control tokens (fence + check tags) --------------------------
      if (buf[i] === '`') {
        if (rest < 3 && '```'.startsWith(buf.slice(i))) break; // partial fence tail
        if (buf.startsWith('```', i)) {
          inFence = !inFence;
          emit('```'); i += 3;
          continue;
        }
        emit(buf[i]); classify(buf[i]); i += 1;
        continue;
      }
      if (!inFence && buf[i] === '[') {
        const tail = buf.slice(i, i + MAX_SPAN_TOKEN_LEN);
        if (spanClose === null) {
          const pair = SPAN_TOKENS.find((p) => tail.startsWith(p.open));
          if (pair) {
            spanClose = pair.close;
            emit(pair.open); i += pair.open.length;
            continue;
          }
          // Possible partial open tag at the very tail — wait for more data.
          if (rest < MAX_SPAN_TOKEN_LEN &&
              SPAN_TOKENS.some((p) => p.open.length > tail.length && p.open.startsWith(tail))) break;
        } else {
          if (tail.startsWith(spanClose)) {
            emit(spanClose); i += spanClose.length;
            spanClose = null;
            continue;
          }
          // Possible partial close tag at the very tail — wait for more data.
          if (rest < MAX_SPAN_TOKEN_LEN &&
              spanClose.length > tail.length && spanClose.startsWith(tail)) break;
        }
        emit('['); classify('['); i += 1;
        continue;
      }

      // --- exempt regions pass through ----------------------------------
      if (inFence || spanClose !== null) {
        emit(buf[i]); i += 1;
        continue;
      }

      const ch = buf[i];

      // --- newlines ------------------------------------------------------
      if (ch === '\n') {
        if (rest < 2) break; // need to know single vs double
        if (buf[i + 1] === '\n') {
          let j = i;
          while (j < buf.length && buf[j] === '\n') j += 1;
          if (j >= buf.length && buf[j - 1] === '\n') {
            // newline run may continue in the next chunk — but two are
            // already certain; consume all but keep determinism: a longer
            // run just re-enters here with rest<2 handling. Consume run.
          }
          emit(buf.slice(i, j)); i = j;
          newParagraph();
          continue;
        }
        if (lineType === 'score') emit(hardBreakPad());
        emit('\n'); i += 1;
        newLine();
        continue;
      }

      // --- sentence terminals -------------------------------------------
      // "1." at the start of a line is an ordered-list marker, not a
      // sentence end: consume it as a prefix character so the line can
      // classify as a list ("1. ", "12. "). "1.5" still turns prose. This is
      // the rule the Basics `numberedLists` option used to switch on; it
      // now holds for every caller, with or without that option.
      if (ch === '.' && lineType === 'unknown' && LIST_NUMBER_RE.test(linePrefix)) {
        emit(ch); classify(ch); i += 1;
        continue;
      }
      if ((ch === '.' || ch === '!' || ch === '?' || ch === '…') && lineType !== 'list' && lineType !== 'score') {
        // decoration run after the terminal
        let j = i + 1;
        while (j < buf.length && DECORATION_RE.test(buf[j])) j += 1;
        if (j >= buf.length) break; // can't classify yet
        const wsStart = j;
        if (buf[wsStart] !== ' ' && buf[wsStart] !== '\t' && buf[wsStart] !== '\n') {
          // Not a sentence end (e.g. "3.5", "U.S.A"): consume terminal char only.
          emit(ch); classify(ch); i += 1;
          continue;
        }
        // Abbreviation guard for '.' ("Dr. Smith", "e.g. this"). Decimals
        // ("1.8") never reach here — no whitespace follows their dot.
        // `recent` already ends with everything before this dot (each
        // character is emitted as it is consumed). Appending the buffer's
        // own lookback too doubled the word whenever the buffer began inside
        // it ("v" + "v." read as "vv."), so "Mata v. Avianca" split or not
        // depending on where a chunk began.
        if (ch === '.' && endsWithAbbreviation(recent + ch)) {
          emit(ch); classify(ch); i += 1;
          continue;
        }
        // whitespace run; stop if it may continue past the tail
        let k = wsStart;
        let brokeParagraph = false;
        while (k < buf.length && (buf[k] === ' ' || buf[k] === '\t' || buf[k] === '\n')) {
          if (buf[k] === '\n' && buf[k + 1] === '\n') { brokeParagraph = true; break; }
          k += 1;
        }
        if (!brokeParagraph && k >= buf.length) break; // run unresolved — wait

        // keepQuotes (Basics): a terminal whose sentence goes on in lower
        // case ('you asked "by when?" to get the date') is not a sentence
        // end, so it never gets a paragraph break mid-sentence. Its line is
        // still prose if the prefix had not classified yet: the terminal never
        // joins linePrefix, and a prefix that meets a terminal is never a
        // list or score line (same rule as the boundary below).
        //
        // Every caller (2026-12): a quoted question mid-sentence is not a
        // sentence end either: the terminal is followed by a closing quote
        // and a lower-case word ('Ask yourself "Is this source reliable?"
        // before you share it.'), or (without keepQuotes, which has its own
        // counted hold) it sits inside a short open double quote that its
        // decoration does not close ('Ask "Is it true? Who says?" first.').
        // All of it is already in the buffer (decoration, whitespace run and
        // the next character), so chunking cannot change the decision.
        const decoration = buf.slice(i + 1, wsStart);
        const sameLine = !brokeParagraph && !buf.slice(wsStart, k).includes('\n');
        const midSentence = sameLine && (keepQuotes
          ? /[a-z]/.test(buf[k])
          : (CLOSING_QUOTE_RE.test(decoration) && /\p{Ll}/u.test(buf[k])) ||
            (inQuote && quoteLen <= MAX_HELD_QUOTE_CHARS && !DOUBLE_CLOSE_RE.test(decoration)));
        if (midSentence) {
          if (lineType === 'unknown') lineType = 'prose';
          emit(buf.slice(i, k));
          i = k;
          continue;
        }

        // A real sentence boundary: consume terminal + decoration. A line
        // that ends a sentence before its prefix classified is prose (the
        // terminal never joined linePrefix, so it can't turn into a list or
        // score line later).
        emit(buf.slice(i, wsStart));
        i = wsStart;
        sentencesInPara += 1;
        if (lineType === 'unknown') lineType = 'prose';

        if (brokeParagraph) continue; // the \n\n branch will handle reset

        if (sentencesInPara >= limit && !holdingQuote()) {
          // Force a paragraph break in place of the whitespace run.
          emit('\n\n');
          i = k;
          newParagraph();
          continue;
        }
        // Keep the original whitespace; single newlines reset line state.
        const ws = buf.slice(i, k);
        emit(ws);
        if (ws.includes('\n')) newLine();
        i = k;
        continue;
      }

      // --- ordinary characters ------------------------------------------
      emit(ch); classify(ch); i += 1;
    }

    buf = buf.slice(i);
    return out;
  }

  function flush() {
    const rest = buf;
    buf = '';
    return rest;
  }

  return { push, flush };
}

/** Paragraph-sentence limit for a request: 3 for curriculum lessons and
 *  deep ("Explain more") replies, 2 for everything else. Debate is EXEMPT
 *  (Infinity): its contract is a line-structured labeled block
 *  (Claim/Warrant/Impact/Rebuttal, 4–7 lines) — reflowing it inflates the
 *  line count past its own contract. */
function reflowLimit({ isCurriculum, responseMode, mode }) {
  if (mode === 'debate') return Infinity;
  return isCurriculum || responseMode === 'deep' ? 3 : 2;
}

module.exports = { createReflow, reflowText, reflowLimit, MAX_HELD_QUOTE_CHARS, MAX_HELD_SENTENCES };
