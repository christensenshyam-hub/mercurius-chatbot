/* Daily Debate on the web (trymercurius.com/debate).
 *
 * One topic a day, five rounds against Mars, a tile after each round, a share
 * line at the end. The rules live on the server (docs/daily-debate/API.md);
 * this page only shows what the server says: it never computes the puzzle
 * number, the score or the streak.
 *
 * Gates, as the web app's (web/app.html): the same 13+ age screen and consent
 * steps, words and localStorage keys, before any POST. Under 13 stops here.
 * Only the three disclosure lines and the paused line are this page's own,
 * as the founder approved them for /debate (2026-12-20); CONSENT_VERSION
 * stays 1 (localStorage is per site, and no one agreed on this site before).
 *
 * Safety: every string from the server (topics, Mars's replies, reasons,
 * notices) is set with textContent. This file never writes HTML from a string.
 * No cookies (fetch omits credentials), no third-party scripts, no analytics:
 * the only counts are the API's anonymous tallies.
 *
 * The look is a face-off (docs/marketing-site.md, "Daily Debate"): Mars's side,
 * the student's side, the topic and tiles between them, and only the current
 * turn under them. Everything is written in its final state the moment the
 * server answers; the motion is laid over it and stops at the first key or tap.
 *
 * Testing: on a local host only, ?api=http://localhost:PORT points the page at
 * a local server (docs/marketing-site.md, "Daily Debate").
 */
(function () {
  'use strict';

  const PROD_API = 'https://mercurius-chatbot-production.up.railway.app';
  const GET_URL = 'https://trymercurius.com/get';
  const PRIVACY_URL = 'https://trymercurius.com/privacy';
  const ROUNDS = 5;
  const MAX_CHARS = 400;
  const ROUND_TIMEOUT_MS = 35000; // the API's worst case is about 25 s (two 12 s tries)
  const TODAY_TIMEOUT_MS = 15000;
  const SLOW_MS = 8000;           // when to say the connection may be slow
  const LOADING_DELAY_MS = 300;   // no spinner flash on a fast load
  const MAX_AUTO_WAIT_SEC = 10;   // longest automatic wait before a resend

  // The web app's keys and gate constants (web/app.html), so the rules match.
  const K = { session: 'merc_session_id', consent: 'merc_consent_version', ageBlock: 'merc_age_blocked_at', draft: 'merc_dd_draft' };
  const CONSENT_VERSION = 1, MIN_AGE = 13, AGE_CHOICES = [12, 13, 14, 15, 16, 17, 18], AGE_BLOCK_DAYS = 7;
  const CRISIS_LINE = "If you're in crisis, call or text 988, or text HOME to 741741.";

  const TILE_EMOJI = { green: '\u{1F7E9}', yellow: '\u{1F7E8}', gray: '⬜' };
  const TILE_NAME = { green: 'Green', yellow: 'Yellow', gray: 'Gray' };
  // Fixed tile colours (API.md §10.6): the same on every surface and in the image.
  const TILE_HEX = { green: '#22C55E', yellow: '#F2B53C', gray: '#8A8FA8' };
  const SIDE_NAME = { for: 'For', against: 'Against' };

  // ── Pure helpers (also loaded by tests/marketingDebate.test.js) ──────────

  // The same two hosts scripts/serve-debate-local.mjs adds to the page's CSP for testing.
  const LOCAL_HOST = /^(?:localhost|127\.0\.0\.1)$/;
  const LOCAL_API = /^http:\/\/(?:localhost|127\.0\.0\.1)(?::\d{1,5})?$/;

  /** The API origin: production, or a local server named by ?api= when the page itself is local. */
  function apiBase(loc) {
    if (loc && LOCAL_HOST.test(loc.hostname || '')) {
      let want = null;
      try { want = new URLSearchParams(loc.search || '').get('api'); } catch (e) { want = null; }
      if (want && LOCAL_API.test(want)) return want;
    }
    return PROD_API;
  }

  function cleanTiles(tiles) {
    return (Array.isArray(tiles) ? tiles : []).filter((t) => t === 'green' || t === 'yellow' || t === 'gray').slice(0, ROUNDS);
  }

  /**
   * The share line (API.md §10.9). Only the number, the tiles, the score and
   * the streak: never the topic, the side or anything the student typed.
   */
  function shareText(r) {
    const n = Number.isInteger(r.number) && r.number > 0 ? r.number : 0;
    const score = Number.isInteger(r.score) ? Math.max(0, Math.min(100, r.score)) : 0;
    const streak = Number.isInteger(r.streak) && r.streak > 0 ? r.streak : 0;
    const lines = [`Mercurius Daily Debate #${n}`, `${cleanTiles(r.tiles).map((t) => TILE_EMOJI[t]).join('')}  ${score}/100`];
    if (streak > 0) lines.push(`\u{1F525} ${streak} day streak`);
    lines.push(GET_URL);
    return lines.join('\n');
  }

  /** 51751 → "14:22:31". */
  function formatCountdown(sec) {
    const s = Math.max(0, Math.floor(Number(sec) || 0));
    const two = (x) => String(x).padStart(2, '0');
    return `${two(Math.floor(s / 3600))}:${two(Math.floor((s % 3600) / 60))}:${two(s % 60)}`;
  }

  /** "PT14H22M31S", for <time datetime>. */
  function isoDuration(sec) {
    const s = Math.max(0, Math.floor(Number(sec) || 0));
    return `PT${Math.floor(s / 3600)}H${Math.floor((s % 3600) / 60)}M${s % 60}S`;
  }

  /** "You picked For. Mars argues Against." (the side buttons' words). */
  function sideLine(side, mercSide) {
    const name = (x) => SIDE_NAME[x] || '';
    return `You picked ${name(side)}. Mars argues ${name(mercSide)}.`;
  }

  function streakLine(n) {
    return n > 0 ? `${n} day debate streak` : 'Your debate streak starts with your next one.';
  }

  const helpers = { apiBase, shareText, formatCountdown, isoDuration, streakLine, sideLine, cleanTiles, PROD_API, GET_URL, TILE_HEX };
  if (typeof document === 'undefined' || typeof window === 'undefined') {
    if (typeof module === 'object' && module.exports) module.exports = helpers;
    return;
  }

  // ── Page ─────────────────────────────────────────────────────────────────

  const API = apiBase(window.location);
  const $ = (id) => document.getElementById(id);
  const reduceMotion = () => window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  const ls = {
    get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (e) { /* private mode */ } },
    del(k) { try { localStorage.removeItem(k); } catch (e) { /* private mode */ } },
  };
  function ageBlocked() { const raw = ls.get(K.ageBlock); if (!raw || !/^\d+$/.test(raw)) return false; return Date.now() - +raw < AGE_BLOCK_DAYS * 864e5; }
  const consented = () => (parseInt(ls.get(K.consent), 10) || 0) >= CONSENT_VERSION && !ageBlocked();
  function existingSession() { const id = ls.get(K.session); return id && /^[A-Za-z0-9_-]{16,64}$/.test(id) ? id : null; }
  // The web app's id: "merc_" + 48 hex characters, kept in this browser only.
  function sessionId() {
    const have = existingSession();
    if (have) return have;
    const b = new Uint8Array(24); crypto.getRandomValues(b);
    const id = 'merc_' + Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
    ls.set(K.session, id); return id;
  }
  function zone() { try { return Intl.DateTimeFormat().resolvedOptions().timeZone || ''; } catch (e) { return ''; } }

  /** Small element builder: text only, never HTML. */
  function h(tag, attrs, ...kids) {
    const el = document.createElement(tag);
    if (attrs) {
      for (const [k, v] of Object.entries(attrs)) {
        if (v === null || v === undefined || v === false) continue;
        if (k === 'class') el.className = v;
        else if (k === 'text') el.textContent = v;
        else if (k.startsWith('data-')) el.setAttribute(k, v);
        else if (k in el && typeof v !== 'string') el[k] = v;
        else el.setAttribute(k, v === true ? '' : v);
      }
    }
    for (const kid of kids.flat()) if (kid !== null && kid !== undefined && kid !== false) el.append(kid);
    return el;
  }
  const SVG_NS = 'http://www.w3.org/2000/svg';
  // A shape on every tile, so colour is never the only cue (WCAG 1.4.1).
  function tileGlyph(tile) {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24'); svg.setAttribute('aria-hidden', 'true'); svg.setAttribute('focusable', 'false');
    const p = document.createElementNS(SVG_NS, 'path');
    p.setAttribute('d', tile === 'green' ? 'm5 12.5 4.5 4.5L19 7.5' : tile === 'yellow' ? 'M6 12h12' : 'M8 8l8 8M16 8l-8 8');
    svg.append(p);
    return svg;
  }
  function tileItem(tile, round, extraClass) {
    if (!tile) return h('li', { class: `dd-tile dd-tile--empty${extraClass ? ' ' + extraClass : ''}` }, h('span', { class: 'dd-tile-n', 'aria-hidden': 'true', text: String(round) }), h('span', { class: 'sr-only', text: `Round ${round}: not played yet` }));
    return h('li', { class: `dd-tile dd-tile--${tile}${extraClass ? ' ' + extraClass : ''}` }, tileGlyph(tile), h('span', { class: 'sr-only', text: `Round ${round}: ${TILE_NAME[tile]}` }));
  }
  function renderTiles(list, tiles, { now = 0, popLast = false } = {}) {
    const t = cleanTiles(tiles);
    const items = [];
    for (let i = 0; i < ROUNDS; i++) {
      items.push(tileItem(t[i], i + 1, popLast && i === t.length - 1 ? 'dd-tile--new' : !t[i] && now === i + 1 ? 'dd-tile--now' : ''));
    }
    list.replaceChildren(...items);
  }

  // ── State ────────────────────────────────────────────────────────────────
  const S = {
    today: null,        // last /today body
    puzzle: null,       // the puzzle being played (today's, or an earlier one being finished)
    attempt: null,      // { puzzleNumber, side, mercSide, status, tiles, nextRound, rounds, score, wellDone, tryTomorrow }
    side: null,         // picked, not yet started
    pending: null,      // { round, text } while a round is out
    starting: null,     // a token while /start is out: the side can't change, and Delete my data drops it
    calm: false,        // a crisis answer is showing: Mars neutral, nothing moves
    result: null,       // the finished attempt's summary { number, tiles, score, streak, ... }
    afterGate: null,    // what to do once the gate passes
    viewedSent: false,
    countdown: null,
    loadingTimer: null,
    slowTimer: null,
  };

  const VIEWS = ['dd-loading', 'dd-note', 'dd-gate', 'dd-pick', 'dd-play', 'dd-done'];
  function show(id) {
    for (const v of VIEWS) $(v).hidden = v !== id;
    // Delete my data stays reachable whenever this browser holds an id (an age block included).
    $('dd-erase-row').hidden = !existingSession() || id === 'dd-loading';
    // debate.css lets the site header scroll away on a small screen while playing.
    document.body.classList.toggle('is-playing', id === 'dd-play');
    // The board and the result carry the name themselves; the page's h1 stays for screen readers.
    document.querySelector('.dd-head').classList.toggle('sr-only', id === 'dd-play' || id === 'dd-done');
    fitRows();
  }

  // ── Mars and motion ──────────────────────────────────────────────────────
  // One Mars on the page, a still that cast.js moves: he goes into the slot of the view on
  // screen. Play has two, and debate.css shows one: the floor's, beside his
  // bubble, or the board's small one where there is no room (a short phone, an
  // open keyboard, very large text, a crisis answer).
  const WIDE = window.matchMedia('(min-width: 56.25em)'); // debate.css's one breakpoint
  const PHONE = window.matchMedia('(max-width: 599px)');
  const TOUCH = window.matchMedia('(hover: none) and (pointer: coarse)');
  // The debate never waits for him or depends on him: cast.js comes after this file,
  // and if it is late, missing or broken, he is the still (and nobody, beside a
  // crisis answer: the still grins. debate.css).
  let mars = null;
  function marsOut() {
    mars = null;
    const him = $('dd-mars'), canvas = him.parentNode.querySelector('canvas');
    if (canvas) canvas.remove();
    him.style.visibility = '';
  }
  function tellMars(what, ...how) {
    if (!mars) return;
    try { mars[what](...how); } catch (e) { marsOut(); console.error(e); }
  }
  function marsIn() {
    if (mars || !window.Cast) return;
    try { mars = window.Cast.figure($('dd-mars'), 'mars', { holds: true, air: 40 }); } catch (e) { marsOut(); console.error(e); return; }
    // He joins in where the page is now.
    const now = $('dd-mars').dataset.pose;
    placeMars();
    if (now === 'calm') tellMars('hold', now); else if (now) tellMars('cue', now, { done: now !== 'working' });
  }
  function placeMars() {
    const him = $('dd-mars').parentNode;
    const slots = [...document.querySelectorAll('.dd-view:not([hidden]) [data-mars-slot]')];
    const slot = slots.find((x) => x.getClientRects().length) || slots[0];
    if (slot && him.parentNode !== slot) slot.append(him);
    tellMars('fit', { head: Boolean(slot && slot.classList.contains('dd-slot--bar')) });
  }
  /** While a phone's keyboard is up, his point and the box need the room he stands in. */
  function setTyping(on) { $('dd-play').classList.toggle('is-typing', on && PHONE.matches); placeMars(); }
  // Words that outgrow their half stack the row (200% text on a phone).
  // Measured, because a phone can enlarge the words without any media query
  // changing. The board's height goes to the stylesheet, so a row that takes
  // focus is never scrolled to a place under the board.
  function fitRows() {
    const row = document.querySelector('.dd-side-row'), play = $('dd-play'), board = document.querySelector('.dd-board');
    row.classList.remove('is-stacked'); play.classList.remove('is-stacked');
    row.classList.toggle('is-stacked', [...row.querySelectorAll('.dd-side-name')].some((w) => w.offsetWidth + 24 > w.parentNode.offsetWidth));
    play.classList.toggle('is-stacked', [...board.querySelectorAll('.dd-corner > span')].some((w) => w.offsetWidth > w.parentNode.offsetWidth + 6));
    placeMars();
    play.style.setProperty('--dd-board', `${getComputedStyle(board).position === 'sticky' ? board.offsetHeight : 0}px`);
  }
  window.addEventListener('resize', fitRows);
  if (typeof ResizeObserver === 'function') {
    const words = new ResizeObserver(fitRows);
    for (const w of document.querySelectorAll('.dd-side-name, .dd-corner-side, .dd-board')) words.observe(w);
  }
  /**
   * What he is doing (cast.js): ready, cross, speaking, listening, working,
   * green, yellow, gray, finish or calm. `again` plays the same one once more,
   * `done` goes straight to how it ends, `goesOn` is the end of the moment before it.
   * Calm is one picture: nothing moves.
   */
  function pose(name, { again = false, ...how } = {}) {
    const at = $('dd-mars').dataset;
    if (at.pose === name && !again) return;
    at.pose = name;
    if (name === 'calm') tellMars('hold', name);
    else { tellMars('cue', name, how); tellMars('lookAt', 0, 0, how); }
  }

  // The three short sequences. `stop` puts back anything a sequence holds, so
  // ending one early (a key, a tap, the next view) always lands on the final state.
  const MOTION = ['is-entering', 'is-landing', 'is-reveal'];
  let motion = null;
  function endMotion() {
    if (!motion) return;
    const m = motion; motion = null;
    clearTimeout(m.timer);
    $('dd-app').classList.remove(...MOTION);
    if (m.stop) m.stop();
  }
  function startMotion(name, ms, stop) {
    endMotion();
    if (reduceMotion() || document.hidden) return false;
    $('dd-app').classList.add(name);
    motion = { stop, timer: setTimeout(endMotion, ms) };
    return true;
  }
  for (const e of ['keydown', 'pointerdown']) document.addEventListener(e, endMotion, { capture: true, passive: true });

  /** Your argument becomes its tile: the sent bubble's shape flies from `from` to round `n`'s slot. */
  function flyToTile(from, n) {
    const tile = $('dd-play-tiles').children[n - 1];
    if (!from || !tile || !tile.animate) return null;
    const to = tile.getBoundingClientRect();
    const box = (r, radius) => ({ transform: `translate(${r.left}px, ${r.top}px)`, width: `${r.width}px`, height: `${r.height}px`, borderRadius: radius });
    const ghost = h('div', { class: 'dd-ghost', 'aria-hidden': 'true' });
    $('dd-play').append(ghost);
    ghost.animate([box(from, '20px'), box(to, '10px')], { duration: 320, easing: 'cubic-bezier(0.5, 0, 0.2, 1)', fill: 'forwards' }).onfinish = () => ghost.remove();
    return ghost;
  }
  // A new step or view starts at its top. Focusing its heading isn't enough:
  // iOS Safari leaves the page where the last step was scrolled to.
  function toTop() { window.scrollTo({ top: 0, behavior: 'instant' }); }
  // The board to the top of the page (under the site header while that is pinned).
  function toBoard() {
    const header = document.querySelector('.site-header');
    const pinned = header && getComputedStyle(header).position === 'sticky' ? header.offsetHeight : 0;
    window.scrollTo({ top: $('dd-play').getBoundingClientRect().top + window.scrollY - pinned, behavior: 'instant' });
  }
  function setMeta(text) { $('dd-meta').textContent = text; }
  function metaFor(p) {
    if (!p) return 'One topic a day. Five rounds against Mars.';
    return p.rematch && p.rematchOf ? `#${p.number} · Rematch of #${p.rematchOf}` : `#${p.number} · Five rounds against Mars`;
  }
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  // Focus a control and keep it on screen: scroll its block (the form, or the
  // See-your-result row) into view first, as little as needed, so the newest
  // verdict or alert just above it stays in view too. Focusing with
  // preventScroll alone left the focused box below the fold after each round.
  // On a touch screen the box's label takes focus instead of the box, so the
  // keyboard doesn't open over Mars's answer: tap the box to type.
  // There the label is also all that must be on screen: restTurn() has already
  // shown as much of the box as fits under Mars's answer. Beside a crisis
  // answer nothing scrolls: the support copy comes first.
  function focusInView(el, block) {
    if (el === $('dd-input') && TOUCH.matches) el = $('dd-round-label');
    const b = TOUCH.matches && el === $('dd-round-label') ? el : block || el;
    if (b.scrollIntoView && !S.calm) b.scrollIntoView({ block: 'nearest', behavior: reduceMotion() ? 'auto' : 'smooth' });
    el.focus({ preventScroll: true });
  }

  // ── Network ──────────────────────────────────────────────────────────────
  async function api(path, { method = 'GET', body = null, timeout = TODAY_TIMEOUT_MS, session = false } = {}) {
    const headers = { 'X-Client': 'web' };
    const z = zone(); if (z) headers['X-Time-Zone'] = z;
    if (session) { const id = existingSession(); if (id) headers['X-Session-Id'] = id; }
    if (body) headers['Content-Type'] = 'application/json';
    const ctl = typeof AbortController === 'function' ? new AbortController() : null;
    const timer = ctl ? setTimeout(() => ctl.abort(), timeout) : null;
    try {
      const res = await fetch(API + path, {
        method, headers, body: body ? JSON.stringify(body) : undefined,
        credentials: 'omit', cache: 'no-store', mode: 'cors', signal: ctl ? ctl.signal : undefined,
      });
      let data = null;
      try { data = await res.json(); } catch (e) { data = null; }
      return { ok: res.ok, status: res.status, data, network: false, timeout: false };
    } catch (e) {
      return { ok: false, status: 0, data: null, network: true, timeout: Boolean(e && e.name === 'AbortError') };
    } finally {
      if (timer) clearTimeout(timer);
    }
  }
  // Fire and forget (API.md §6): anonymous, no session id, never retried.
  function tally(event) {
    try {
      fetch(`${API}/api/daily-debate/tally`, {
        method: 'POST', credentials: 'omit', mode: 'cors',
        headers: { 'Content-Type': 'application/json', 'X-Client': 'web' },
        body: JSON.stringify({ event, client: 'web' }),
      }).catch(() => {});
    } catch (e) { /* never block on a tally */ }
  }
  const offline = () => typeof navigator.onLine === 'boolean' && !navigator.onLine;

  // ── Notes: off, resting, not started, couldn't load ─────────────────────
  // `next`: the countdown line's words ("Opens in" / "Next debate in"), for the
  // notes that wait for a midnight; the caller starts the countdown into #dd-note-countdown.
  function note(title, text, { retry = false, app = true, finish = null, next = null } = {}) {
    stopCountdown(); pose('ready');
    $('dd-note-title').textContent = title;
    $('dd-note-text').textContent = text;
    $('dd-note-next').hidden = !next;
    $('dd-note-next-label').textContent = next || '';
    $('dd-note-status').textContent = '';
    // An earlier unfinished debate can still be finished while today's can't start (plan §5).
    $('dd-note-finish').hidden = !finish;
    if (finish) $('dd-note-finish').textContent = `Finish #${finish.puzzleNumber}`;
    $('dd-note-retry').hidden = !retry;
    $('dd-note-app').hidden = !app;
    $('dd-note-app').className = retry || finish ? 'btn btn-secondary' : 'btn btn-primary';
    show('dd-note');
  }
  function noteOff() {
    setMeta('One topic a day. Five rounds against Mars.');
    note('Daily Debate is coming soon', 'Until it opens here, try Mercurius in the app.');
  }
  function noteLoadFailed() {
    if (offline()) note("You're offline", 'Connect to the internet, then try again.', { retry: true });
    else note("Couldn't load today's debate", 'Daily Debate might be taking a break. Try again, or play Mercurius in the app.', { retry: true });
  }

  // ── Load ─────────────────────────────────────────────────────────────────
  async function load({ focus = false } = {}) {
    stopCountdown(); endMotion();
    S.calm = false;
    clearTimeout(S.loadingTimer); clearTimeout(S.slowTimer);
    $('dd-loading-text').textContent = "Loading today's debate…";
    S.loadingTimer = setTimeout(() => show('dd-loading'), LOADING_DELAY_MS);
    S.slowTimer = setTimeout(() => { $('dd-loading-text').textContent = 'Still loading. Your connection might be slow.'; }, SLOW_MS);
    const send = consented() && Boolean(existingSession());
    const r = await api('/api/daily-debate/today', { session: send });
    clearTimeout(S.loadingTimer); clearTimeout(S.slowTimer);

    if (r.network) { noteLoadFailed(); if (focus) { toTop(); $('dd-note-title').focus(); } return; }
    // An API without Daily Debate yet (404), or one that says it is off: coming soon.
    if (r.status === 404 || (r.ok && r.data && r.data.enabled === false)) { noteOff(); return; }
    if (r.status === 400 && r.data && r.data.error === 'invalid_session') { ls.del(K.session); return load({ focus }); }
    if (!r.ok || !r.data) { noteLoadFailed(); if (focus) { toTop(); $('dd-note-title').focus(); } return; }

    const t = r.data;
    S.today = t;

    if (t.reason === 'not_started') {
      setMeta('One topic a day. Five rounds against Mars.');
      note('Daily Debate starts soon', 'The first debate isn\'t open yet. Until then, try Mercurius in the app.', { next: 'Opens in' });
      startCountdown(t.nextInSec, $('dd-note-countdown'));
      return;
    }
    if (ageBlocked()) { showUnderThirteen({ focus }); return; }

    // Today's attempt first (resume or result), whatever the availability.
    // (An attempt only comes back when the session id was sent, so after consent.)
    if (t.attempt && t.puzzle) {
      S.puzzle = t.puzzle; S.attempt = t.attempt; setMeta(metaFor(t.puzzle));
      if (t.attempt.status === 'complete') { showDone(); return; }
      if (t.attempt.status === 'in_progress') { showPlay({ focus }); return; }
    }
    if (t.available === false) {
      setMeta(metaFor(t.puzzle));
      if (t.reason === 'restarting') {
        note('Mercurius is restarting', 'This takes a few seconds. Trying again for you…', { retry: true, app: false });
        setTimeout(() => { if (!$('dd-note').hidden) load(); }, 5000);
        return;
      }
      // The server's own copy: it only says the streak is safe when it is.
      note(t.streakSafe ? 'Daily Debate is resting' : 'Full for today', t.message || 'Daily Debate is resting. Come back soon.', { finish: t.openAttempt, app: Boolean(t.streakSafe) });
      return;
    }
    if (!t.puzzle) { noteOff(); return; }
    S.puzzle = t.puzzle; setMeta(metaFor(t.puzzle));
    if (!t.canStart) {
      note('Come back tomorrow', 'There\'s nothing to play here today. A new debate starts at midnight.', { finish: t.openAttempt, next: 'Next debate in' });
      startCountdown(t.nextInSec, $('dd-note-countdown'));
      return;
    }
    // Without consent the session id wasn't sent, so ask again once the gate
    // passes: today's attempt, an unfinished earlier one and the stats.
    if (!consented()) { openGate(() => load({ focus: true }), { focus }); return; }
    showPick({ focus });
  }

  // ── Gate: web/app.html's steps and words ────────────────────────────────
  let gateStep = 'meet';
  function gateNodes(step) {
    const title = (text) => h('h2', { class: 'dd-h2', id: 'dd-gate-title', tabindex: '-1', text });
    const one = (label, act, opts = {}) => h('div', { class: 'cta-row' }, h('button', { type: 'button', class: 'btn btn-primary', 'data-gate': act, id: opts.id, disabled: opts.disabled ? true : null, text: label }));
    if (step === 'meet') return [title('Welcome to Mercurius'),
      h('p', { text: 'Your AI literacy tutor. Mercurius asks questions back instead of handing you answers, so you learn how AI works, and when not to trust it.' }),
      one('Continue', 'continue')];
    if (step === 'age') {
      const sel = h('select', { id: 'dd-age', class: 'dd-select' },
        h('option', { value: '', selected: true, disabled: true, text: 'Select your age' }),
        AGE_CHOICES.map((a) => h('option', { value: String(a), text: a <= 12 ? '12 or younger' : a >= 18 ? '18 or older' : String(a) })));
      return [title('How old are you?'), h('p', { text: "Checked in this browser only. Your age isn't saved or sent anywhere." }),
        h('label', { class: 'sr-only', for: 'dd-age', text: 'Your age' }), sel,
        one('Continue', 'age', { id: 'dd-age-go', disabled: true })];
    }
    if (step === 'underThirteen') return [title('Mercurius is for ages 13 and up'),
      h('p', { text: `Come back when you're 13. This browser stays blocked for ${AGE_BLOCK_DAYS} days. Your age itself isn't saved. If it's a mistake, ask a teacher or parent.` })];
    if (step === 'disclosure') return [title('Before you start'), h('p', { text: "Here's exactly what happens with what you type." }),
      h('ul', { class: 'dd-glist' },
        h('li', { text: "Your arguments are sent through our server to Anthropic's Claude to score them and write Merc's replies. Our server keeps your debate messages for 90 days, and your side, tiles and score for 400 days." }),
        h('li', { text: "There's no account. Mercurius uses an anonymous ID stored in this browser to keep your debates together. Your device's time zone is sent so a new debate starts at your midnight; it isn't stored." }),
        h('li', { text: "On a shared computer, choose Delete my data at the bottom of this page when you're done." })),
      h('p', null, h('a', { href: PRIVACY_URL, target: '_blank', rel: 'noopener noreferrer', text: 'Read the privacy policy' })),
      // Labelled by its <label for> as well as by wrapping, so every screen reader names it by the sentence.
      h('label', { class: 'dd-check', for: 'dd-consent' }, h('input', { type: 'checkbox', id: 'dd-consent' }), h('span', { text: "I understand my messages are sent to Anthropic's Claude to generate replies" })),
      h('div', { class: 'cta-row' },
        h('button', { type: 'button', class: 'btn btn-secondary', 'data-gate': 'notNow', text: 'Not now' }),
        h('button', { type: 'button', class: 'btn btn-primary', 'data-gate': 'agree', id: 'dd-agree', disabled: true, text: 'Agree and continue' }))];
    if (step === 'paused') return [title('Mercurius is paused'), h('p', { text: 'You can agree any time. Nothing you type is sent until you do.' }), one('Review the agreement', 'review')];
    if (step === 'limits') return [title("What Mercurius can't do"), h('p', { text: 'Three things to keep in mind every time you chat.' }),
      h('ul', { class: 'dd-glist' },
        h('li', { text: "It can be wrong. Check important claims against a real source." }),
        h('li', { text: "It isn't a counselor, doctor or lawyer." }),
        h('li', { text: CRISIS_LINE })),
      one('Got it', 'ack')];
    return [];
  }
  // Focus moves to the step's heading after a tap or key, never on the first
  // page load (the skip link and header stay first for keyboard and screen readers).
  function showGate(step, { focus = true } = {}) {
    gateStep = step;
    $('dd-gate-card').replaceChildren(...gateNodes(step));
    // Today's topic beside the steps: what the steps lead to. Never for under 13 or when paused.
    const topic = step !== 'underThirteen' && step !== 'paused' && S.today && S.puzzle ? S.puzzle.title : '';
    $('dd-gate-topic').hidden = !topic;
    $('dd-gate-topic-text').textContent = topic || '';
    pose(topic ? 'ready' : 'calm');
    show('dd-gate');
    if (focus) toTop();
    const t = $('dd-gate-title'); if (t && focus) t.focus();
  }
  function openGate(then, { focus = true } = {}) {
    stopCountdown();
    S.afterGate = then || null;
    showGate(ageBlocked() ? 'underThirteen' : (existingSession() ? 'age' : 'meet'), { focus });
  }
  function showUnderThirteen({ focus = true } = {}) { stopCountdown(); setMeta('One topic a day. Five rounds against Mars.'); showGate('underThirteen', { focus }); }
  // Under 13, from the age step or a mid-debate `under13` answer: forget
  // consent, block this browser for 7 days, and keep nothing of a debate here:
  // the unsent draft, the box, the threads and the last announcement on the
  // page, and the rounds held in memory. The server deletes that debate's
  // messages itself (founder decision D9, API.md §5.3) and answers any later
  // round of that debate with under13 again, which lands back here.
  function blockUnderThirteen() {
    ls.del(K.consent); ls.set(K.ageBlock, String(Date.now())); ls.del(K.draft);
    const input = $('dd-input'); input.value = ''; input.dataset.k = '';
    $('dd-thread').replaceChildren(); $('dd-done-thread').replaceChildren();
    $('dd-live').textContent = ''; alertBox('');
    clearTurn();
    S.attempt = null; S.result = null; S.today = null; S.pending = null;
    showUnderThirteen();
  }
  $('dd-gate-card').addEventListener('change', (e) => {
    if (e.target.id === 'dd-age') $('dd-age-go').disabled = !e.target.value;
    if (e.target.id === 'dd-consent') $('dd-agree').disabled = !e.target.checked;
  });
  $('dd-gate-card').addEventListener('click', (e) => {
    const b = e.target.closest('[data-gate]'); if (!b) return;
    const a = b.dataset.gate;
    if (a === 'continue') showGate('age');
    else if (a === 'age') {
      const age = +$('dd-age').value;
      if (age >= MIN_AGE) showGate('disclosure');
      else blockUnderThirteen();
    } else if (a === 'agree' && $('dd-consent').checked) showGate('limits');
    else if (a === 'notNow') { ls.del(K.consent); showGate('paused'); }
    else if (a === 'review') showGate('disclosure');
    else if (a === 'ack') {
      ls.set(K.consent, String(CONSENT_VERSION));
      const then = S.afterGate; S.afterGate = null;
      if (then) then(); else load({ focus: true });
    }
  });

  // One anonymous `viewed` tally a page load, once the debate itself is shown
  // (after the gate, so nothing but the /today read goes out before consent).
  function markViewed() {
    if (S.viewedSent || !consented()) return;
    S.viewedSent = true; tally('viewed');
  }

  // ── Pick a side ──────────────────────────────────────────────────────────
  function showPick({ focus = false } = {}) {
    stopCountdown();
    const p = S.puzzle;
    $('dd-pick-eyebrow').textContent = p.rematch && p.rematchOf ? `Rematch of Daily Debate #${p.rematchOf}` : "Today's topic";
    $('dd-topic').textContent = p.title;
    $('dd-teaser').textContent = p.teaser || '';
    $('dd-teaser').hidden = !p.teaser;
    setSide(null);
    pose('ready');
    const open = S.today && S.today.openAttempt;
    $('dd-open').hidden = !open;
    if (open) {
      $('dd-open-text').textContent = `You didn't finish Daily Debate #${open.puzzleNumber}${open.title ? `: “${open.title}”` : ''}.`;
      $('dd-open-finish').textContent = `Finish #${open.puzzleNumber}`;
    }
    show('dd-pick');
    markViewed();
    if (focus) { toTop(); $('dd-topic').focus(); }
  }
  // Picking fills your half, turns its word italic and sends Mars to the other
  // half (debate.css). Start appears with the first pick; its place is kept for it.
  function setSide(side) {
    const moves = Boolean(side) && side !== S.side;
    S.side = side;
    for (const x of document.querySelectorAll('.dd-side')) x.setAttribute('aria-pressed', String(x.dataset.side === side));
    document.querySelector('.dd-side-row').dataset.picked = side || '';
    $('dd-start').disabled = !side;
    $('dd-start-row').classList.toggle('is-waiting', !side);
    $('dd-pick-status').textContent = side ? sideLine(side, side === 'for' ? 'against' : 'for') : '';
    if (moves) pose('cross', { again: true });
  }
  // He looks at the half you are thinking about.
  for (const x of document.querySelectorAll('.dd-side')) {
    for (const e of ['pointerenter', 'focus']) x.addEventListener(e, () => tellMars('lookAt', x.dataset.side === 'for' ? -0.9 : 0.9, -0.5));
    for (const e of ['pointerleave', 'blur']) x.addEventListener(e, () => tellMars('lookAt', 0, 0));
  }
  document.querySelector('.dd-side-row').addEventListener('click', (e) => {
    const b = e.target.closest('.dd-side'); if (!b || S.starting) return; // the side being started is the one that locks
    setSide(b.dataset.side);
    // Start and "One try a day" come up from below the fold, as little as needed; focus stays on the half.
    document.querySelector('.dd-go').scrollIntoView({ block: 'nearest', behavior: reduceMotion() ? 'auto' : 'smooth' });
  });
  $('dd-start').addEventListener('click', () => { if (S.side && S.puzzle) start(S.puzzle.number, S.side); });
  const finishOpen = () => { const o = S.today && S.today.openAttempt; if (o) start(o.puzzleNumber, o.side); };
  $('dd-open-finish').addEventListener('click', finishOpen);
  $('dd-note-finish').addEventListener('click', finishOpen);

  const startBtns = [$('dd-start'), $('dd-open-finish'), $('dd-note-finish')];
  function endStart() {
    S.starting = null;
    startBtns.forEach((b) => { b.disabled = false; });
    $('dd-start').disabled = !S.side;
  }
  async function start(number, side) {
    if (!consented()) { openGate(() => start(number, side)); return; }
    if (S.starting) return;
    // As in sendRound(): one id for every try, and nothing after Delete my data.
    const id = sessionId(), mine = S.starting = {};
    // The status line of the card the button is on (the pick card, or a note offering Finish #N).
    const status = $('dd-note').hidden ? $('dd-pick-status') : $('dd-note-status');
    startBtns.forEach((b) => { b.disabled = true; });
    status.textContent = 'Starting…';
    let r;
    for (let tries = 0; ; tries++) {
      r = await api('/api/daily-debate/start', {
        method: 'POST', timeout: TODAY_TIMEOUT_MS,
        body: { sessionId: id, puzzleNumber: number, side, client: 'web', consentVersion: CONSENT_VERSION },
      });
      const wait = r.data && r.data.error === 'restarting' ? 5 : r.timeout ? 1 : 0;
      if (S.starting !== mine || r.ok || !wait || tries >= 2) break;
      await sleep(wait * 1000);
      if (S.starting !== mine) break;
    }
    if (S.starting !== mine) return;
    endStart();
    status.textContent = '';
    if (r.ok && r.data && r.data.attempt) {
      S.attempt = r.data.attempt; S.puzzle = r.data.puzzle || S.puzzle; setMeta(metaFor(S.puzzle));
      if (S.today && S.today.openAttempt && S.today.openAttempt.puzzleNumber !== number) S.today.openAttempt = null;
      if (S.attempt.status === 'complete') showDone();
      else if (S.attempt.status === 'in_progress') {
        showPlay({ focus: true }); startMotion('is-entering', 900);
        if (!(S.attempt.rounds || []).length) pose('speaking', { again: true }); // his opening
      }
      else load({ focus: true });
      return;
    }
    const d = r.data || {};
    if (r.network) { status.textContent = offline() ? "You're offline. Connect, then press Start again." : "Couldn't reach Mars. Check your connection and try again."; return; }
    if (d.error === 'disabled') { noteOff(); return; }
    if (d.error === 'consent_required') { ls.del(K.consent); openGate(() => start(number, side)); return; }
    if (d.error === 'not_live') { load({ focus: true }); return; }
    if (d.error === 'resting' || d.error === 'daily_limit') {
      const outage = d.error === 'resting' && d.streakSafe;
      // Full: no "Get the app" button. The App Store version doesn't have Daily Debate yet.
      note(outage ? 'Daily Debate is resting' : 'Full for today', d.message || 'Daily Debate is full for today. Come back tomorrow.', { app: Boolean(outage) });
      toTop(); $('dd-note-title').focus();
      return;
    }
    status.textContent = d.message || 'Something went wrong. Try again.';
  }

  // ── Play ─────────────────────────────────────────────────────────────────
  function mercSideOf(a) { return a.mercSide || (a.side === 'for' ? 'against' : 'for'); }
  function bubble(who, text, { tag = 'li' } = {}) {
    return h(tag, { class: `bubble bubble--${who === 'mars' ? 'merc' : 'student'} dd-bubble` },
      h('span', { class: 'sr-only', text: who === 'mars' ? 'Mars: ' : 'You: ' }), h('span', { class: 'dd-bubble-text', text }));
  }
  function verdict(r, { tag = 'li' } = {}) {
    const tile = cleanTiles([r.tile])[0] || 'yellow';
    return h(tag, { class: 'dd-verdict' },
      h('span', { class: `dd-tile dd-tile--${tile} dd-tile--sm`, 'aria-hidden': 'true' }, tileGlyph(tile)),
      h('div', { class: 'dd-verdict-text' },
        h('p', null, h('strong', { text: `Round ${r.round}: ${TILE_NAME[tile]}. ` }), document.createTextNode(r.reason || '')),
        r.noticeMessage ? h('p', { class: 'dd-notice', text: r.noticeMessage }) : null));
  }
  function openingOf(attempt, puzzle) { return (puzzle && puzzle.opening ? puzzle.opening[mercSideOf(attempt)] : null) || ''; }
  /** The whole debate in order, for "Read your debate". */
  function threadNodes(attempt, puzzle) {
    const nodes = [];
    const opening = openingOf(attempt, puzzle);
    if (opening) nodes.push(bubble('mars', opening));
    for (const r of attempt.rounds || []) {
      if (r.argument) nodes.push(bubble('student', r.argument));
      if (r.rebuttal) nodes.push(bubble('mars', r.rebuttal));
      nodes.push(verdict(r));
    }
    return nodes;
  }
  /** Mars's side of this turn: the last verdict, then the point to answer (round 1: his opening). */
  function turnNodes(attempt, puzzle) {
    const last = (attempt.rounds || []).at(-1);
    const point = last ? last.rebuttal : openingOf(attempt, puzzle);
    return [last ? verdict(last, { tag: 'div' }) : null, point ? bubble('mars', point, { tag: 'div' }) : null].filter(Boolean);
  }
  function typingNode() {
    // Plain text here: #dd-live announces "Mars is thinking." once (sendRound).
    return h('div', { class: 'bubble bubble--merc dd-bubble dd-typing' },
      h('span', { class: 'dd-dots', 'aria-hidden': 'true' }, h('i'), h('i'), h('i')),
      h('span', { class: 'sr-only', text: 'Mars is thinking.' }),
      h('span', { class: 'dd-slow', hidden: true, text: 'Still thinking. Your connection might be slow.' }));
  }
  /**
   * Earlier rounds, newest first, one closed row each: the point you were
   * answering, your argument, and the verdict. Mars's newest reply is on his
   * side already, except after a crisis answer, which has the page to itself:
   * then that point waits here in a row of its own.
   */
  function rowNodes(attempt, puzzle, { withPoint = false } = {}) {
    const rows = [];
    let point = openingOf(attempt, puzzle);
    const row = (tile, label, said, body) => h('li', null, h('details', { class: 'dd-row' },
      h('summary', null, tile, h('strong', { text: label }), said ? h('span', { class: 'dd-row-said', text: said }) : null),
      h('div', { class: 'dd-row-body' }, body)));
    for (const r of attempt.rounds || []) {
      const tile = cleanTiles([r.tile])[0] || 'yellow';
      rows.unshift(row(h('span', { class: `dd-tile dd-tile--${tile} dd-tile--sm` }, tileGlyph(tile), h('span', { class: 'sr-only', text: TILE_NAME[tile] })), `Round ${r.round}`, r.argument, [
        point ? bubble('mars', point, { tag: 'div' }) : null,
        r.argument ? bubble('student', r.argument, { tag: 'div' }) : null,
        verdict(r, { tag: 'div' })]));
      point = r.rebuttal || '';
    }
    // After round 5 the last argument and its verdict are still on the planes.
    if (attempt.status === 'complete') rows.shift();
    if (withPoint && point && attempt.status === 'in_progress') rows.unshift(row(null, 'The point to answer', null, [bubble('mars', point, { tag: 'div' })]));
    return rows;
  }
  /** Your sent argument, in the box's place while Mars answers (and after round 5). */
  function setSent(text) {
    $('dd-sent').replaceChildren(...(text ? [h('span', { class: 'sr-only', text: 'You: ' }), document.createTextNode(text)] : []));
    $('dd-sent').hidden = !text;
  }
  /** Forget everything of a debate the play view shows. */
  function clearTurn() {
    endMotion();
    $('dd-live').textContent = ''; alertBox('');
    $('dd-app').classList.remove('is-calm'); $('dd-play').classList.remove('is-crisis');
    $('dd-turn').replaceChildren(); setSent('');
    $('dd-play-tiles').replaceChildren(); $('dd-done-tiles').replaceChildren();
    for (const id of ['dd-play-topic', 'dd-play-side', 'dd-mars-side', 'dd-you-side', 'dd-well', 'dd-try']) $(id).textContent = '';
  }
  function draftKey(a) { return a ? `${a.puzzleNumber}:${a.nextRound}` : ''; }
  function loadDraft(a) {
    try { const d = JSON.parse(ls.get(K.draft) || 'null'); return d && d.k === draftKey(a) && typeof d.t === 'string' ? d.t.slice(0, MAX_CHARS) : ''; } catch (e) { return ''; }
  }
  function saveDraft(a, text) { if (!a) return; if (text) ls.set(K.draft, JSON.stringify({ k: draftKey(a), t: text })); else ls.del(K.draft); }

  function showPlay({ focus = false, popLast = false, alert = [''] } = {}) {
    alertBox(...alert); // first: whatever else goes wrong, a crisis answer is on the page
    stopCountdown(); setTyping(false);
    const a = S.attempt, p = S.puzzle;
    $('dd-play-topic').textContent = p ? p.title : '';
    $('dd-play-side').textContent = sideLine(a.side, mercSideOf(a));
    $('dd-mars-side').textContent = SIDE_NAME[mercSideOf(a)] || '';
    $('dd-you-side').textContent = SIDE_NAME[a.side] || '';
    const finished = a.status === 'complete';
    const calm = S.calm, last = (a.rounds || []).at(-1);
    $('dd-app').classList.toggle('is-calm', calm);
    // His reaction depends on the last tile and nothing else (none beside a crisis
    // answer). He plays it once, as the tile lands; after that he is just in its pose.
    pose(calm ? 'calm' : last ? cleanTiles([last.tile])[0] || 'yellow' : 'speaking', popLast ? { again: true, wait: 0.42 } : { done: true });
    renderTiles($('dd-play-tiles'), a.tiles, { popLast, now: finished || calm ? 0 : a.nextRound });
    $('dd-play').style.setProperty('--dd-hold', '0px');
    $('dd-turn').replaceChildren(...(calm ? [] : turnNodes(a, p)));
    $('dd-play').classList.toggle('is-crisis', calm);
    $('dd-thread').replaceChildren(...rowNodes(a, p, { withPoint: calm }));
    $('dd-earlier').hidden = !$('dd-thread').children.length;
    setSent(finished && last ? last.argument : '');
    $('dd-form').hidden = finished || a.status !== 'in_progress';
    $('dd-finish').hidden = !finished;
    if (!finished && a.status === 'in_progress') {
      $('dd-round-label').textContent = `Round ${a.nextRound} of ${ROUNDS}: your argument`;
      const input = $('dd-input');
      input.disabled = false;
      input.rows = calm ? 1 : 2; // a lower box leaves more of the support copy above a phone's keyboard
      if (!input.value || input.dataset.k !== draftKey(a)) input.value = loadDraft(a);
      input.dataset.k = draftKey(a);
      updateCount();
    }
    show('dd-play');
    growBox();
    markViewed();
    if (focus) restTurn();
    if (focus) { if (finished) focusInView($('dd-see-result'), $('dd-finish')); else focusInView($('dd-input'), $('dd-form')); }
  }
  let lastAnnounced = null;
  function updateCount() {
    const input = $('dd-input');
    const n = input.value.length;
    $('dd-count').textContent = `${n}/${MAX_CHARS}`;
    $('dd-count').classList.toggle('is-near', n >= MAX_CHARS - 40);
    $('dd-send').disabled = !input.value.trim() || Boolean(S.pending) || input.disabled;
    const left = MAX_CHARS - n;
    const mark = left <= 0 ? 0 : left <= 20 ? 20 : left <= 50 ? 50 : null;
    if (mark !== null && mark !== lastAnnounced) { lastAnnounced = mark; $('dd-live').textContent = mark === 0 ? 'Character limit reached.' : `${left} characters left.`; }
    if (mark === null) lastAnnounced = null;
  }
  // The box grows with its text (debate.css, field-sizing); where a browser
  // can't do that yet, its height follows its content here.
  const GROWS = Boolean(window.CSS && CSS.supports && CSS.supports('field-sizing', 'content'));
  function growBox() {
    if (GROWS) return;
    const input = $('dd-input');
    input.style.height = 'auto';
    if (input.value) input.style.height = `${input.scrollHeight}px`;
  }
  // Typing on a phone. iOS moves the visible part of the page, not the page,
  // when its keyboard opens (--dd-vv keeps the board at the top of what is
  // visible), and it scrolls a tapped box toward the middle, which would push
  // Mars's point away. So once the keyboard has settled, put the turn back:
  // the board on top, the point under it, the whole box above the keyboard.
  // Only while the box has focus and the page isn't zoomed.
  const VV = window.visualViewport;
  const typing = () => document.activeElement === $('dd-input') && !WIDE.matches && (!VV || Math.abs(VV.scale - 1) < 0.01);
  function pinBoard() { $('dd-play').style.setProperty('--dd-vv', `${VV && typing() ? Math.max(0, Math.round(VV.offsetTop)) : 0}px`); }
  // The whole box, with its Send button, above the bottom of what is visible.
  // In page coordinates on purpose: with its keyboard up, iOS measures rects
  // from the visible part, so adding offsetTop would count the scroll twice.
  function showBox(el = $('dd-box'), most = Infinity) {
    const bottom = VV ? VV.pageTop + VV.height : window.scrollY + window.innerHeight;
    const over = Math.min(most, el.getBoundingClientRect().bottom + window.scrollY - (bottom - 10)); // room for its focus ring
    if (over > 0) window.scrollBy({ top: over, behavior: 'instant' });
  }
  // Where a turn comes to rest, reached in one move: the board on top, then down
  // only as far as the next control needs. See your result always ends up on
  // screen. On a touch screen the box doesn't push his answer under the board:
  // the first line stays, and a tap brings the box up.
  function restTurn() {
    toBoard();
    if (S.calm) return;
    if (!$('dd-finish').hidden) { showBox($('dd-finish')); return; }
    if (!TOUCH.matches) { showBox($('dd-form')); return; }
    const board = document.querySelector('.dd-board'), first = $('dd-turn').firstElementChild;
    const under = getComputedStyle(board).position === 'sticky' ? board.getBoundingClientRect().bottom : 0;
    showBox($('dd-box'), first ? first.getBoundingClientRect().top - under : Infinity);
  }
  let settling = null, later = [], landedAt = 0;
  function settleTurn() {
    clearTimeout(settling); later.forEach(clearTimeout);
    settling = setTimeout(() => {
      if (typing() && TOUCH.matches) setTyping(true); // not on focus itself: the page would move under the finger
      if (typing()) { toBoard(); showBox(); }
      else if (Date.now() - landedAt < 1500 && !$('dd-play').hidden) restTurn();
      pinBoard();
    }, 120);
    // Safari's small address strip slides in above the keyboard a little later.
    later = [500, 1000].map((ms) => setTimeout(() => { if (typing()) { showBox(); pinBoard(); } }, ms));
  }
  // An answer can land while the keyboard is still closing, so the first scroll
  // measured a shorter screen: go once more when it is gone, unless the reader
  // has touched the page since.
  function landTurn() { if (TOUCH.matches) { landedAt = Date.now(); settleTurn(); } }
  for (const e of ['touchstart', 'pointerdown', 'wheel']) document.addEventListener(e, () => { landedAt = 0; later.forEach(clearTimeout); }, { capture: true, passive: true });
  if (VV) { VV.addEventListener('resize', settleTurn); VV.addEventListener('scroll', pinBoard); }
  $('dd-input').addEventListener('focus', () => { if (TOUCH.matches) settleTurn(); });
  $('dd-input').addEventListener('blur', pinBoard);
  // From the first letter he listens, and his eyes go along the line with yours.
  // Beside a crisis answer he stays as he is.
  function hear() {
    if (S.calm) return;
    pose('listening');
    tellMars('lookAt', ($('dd-input').value.length % 36) / 30 - 0.6, 0);
  }
  $('dd-input').addEventListener('input', () => { hear(); growBox(); showBox(); updateCount(); saveDraft(S.attempt, $('dd-input').value); });
  $('dd-input').addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); $('dd-form').requestSubmit ? $('dd-form').requestSubmit() : sendRound(); }
  });
  $('dd-form').addEventListener('submit', (e) => { e.preventDefault(); sendRound(); });
  $('dd-see-result').addEventListener('click', () => showDone({ focus: true, refresh: true }));

  function alertBox(text, kind) {
    const box = $('dd-alert');
    box.className = `dd-alert${kind ? ' dd-alert--' + kind : ''}`;
    box.textContent = text;
    box.hidden = !text;
  }

  async function sendRound() {
    const a = S.attempt; if (!a || a.status !== 'in_progress' || S.pending) return;
    const input = $('dd-input');
    const text = input.value.trim();
    if (!text) return;
    if (text.length > MAX_CHARS) { alertBox(`Keep it under ${MAX_CHARS} characters.`); return; }
    const round = a.nextRound;
    S.pending = { round, text };
    // The box becomes the sent bubble in the same place, and Mars's side keeps
    // its height while he thinks, so nothing jumps. Plain on purpose: this may
    // be the moment before a crisis answer.
    const hold = $('dd-exchange').offsetHeight;
    input.disabled = true; $('dd-send').disabled = true; alertBox('');
    $('dd-form').hidden = true;
    S.calm = false; $('dd-app').classList.remove('is-calm'); $('dd-play').classList.remove('is-crisis');
    setSent(text);
    $('dd-play').style.setProperty('--dd-hold', `${hold}px`);
    $('dd-turn').replaceChildren(typingNode());
    setTyping(false); pose('working');
    $('dd-live').textContent = 'Mars is thinking.';
    toBoard(); showBox($('dd-sent'));
    focusInView($('dd-sent'));
    const slow = setTimeout(() => {
      const s = $('dd-turn').querySelector('.dd-slow');
      if (s) { s.hidden = false; $('dd-live').textContent = s.textContent; }
    }, SLOW_MS);

    // Delete my data can come while a round is out: every try uses the id it
    // began with (asking again would make a new one), and nothing is sent after it.
    const id = sessionId(), mine = S.pending;
    let r;
    for (let tries = 0; ; tries++) {
      r = await api('/api/daily-debate/round', {
        method: 'POST', timeout: ROUND_TIMEOUT_MS,
        body: { sessionId: id, puzzleNumber: a.puzzleNumber, round, argument: text, client: 'web' },
      });
      const d = r.data || {};
      // A resend is always safe (the server returns a done round as stored).
      const retryable = r.timeout || d.error === 'in_flight' || d.error === 'restarting' || d.error === 'busy';
      const wait = Math.min(MAX_AUTO_WAIT_SEC, Number(d.retryAfterSec) > 0 ? Number(d.retryAfterSec) : 2);
      if (S.pending !== mine || r.ok || !retryable || tries >= 3) break;
      await sleep(wait * 1000);
      if (S.pending !== mine) break;
    }
    clearTimeout(slow);
    if (S.pending !== mine) return; // deleted: don't draw it, or touch the next debate
    S.pending = null;
    input.disabled = false;
    if (S.attempt !== a) return;
    handleRound(r, round, text);
  }

  function handleRound(r, round, text) {
    const a = S.attempt, input = $('dd-input');
    const d = r.data || {};
    const restore = (msg, kind, keep = text) => { $('dd-live').textContent = ''; showPlay({ alert: [msg, kind] }); input.value = keep; updateCount(); focusInView(input, $('dd-form')); };
    const fail = (msg) => { restore(msg); landTurn(); };

    if (r.ok && d.outcome === 'scored') {
      const rr = { round: d.round, argument: d.argument, rebuttal: d.rebuttal, tile: d.tile, reason: d.reason, fallback: d.fallback, notice: d.notice, noticeMessage: d.noticeMessage };
      a.rounds = (a.rounds || []).filter((x) => x.round !== rr.round).concat(rr).sort((x, y) => x.round - y.round);
      const s = d.attempt || {};
      a.tiles = cleanTiles(s.tiles || a.rounds.map((x) => x.tile));
      a.status = s.status || a.status;
      a.nextRound = s.nextRound === undefined ? a.nextRound + 1 : s.nextRound;
      if (a.status === 'complete') { a.score = s.score; a.wellDone = s.wellDone; a.tryTomorrow = s.tryTomorrow; a.currentStreak = s.currentStreak; a.bestStreak = s.bestStreak; }
      input.value = ''; saveDraft(a, ''); input.dataset.k = '';
      const from = $('dd-sent').getBoundingClientRect();
      let ghost = null;
      const moving = startMotion('is-landing', 1500, () => { if (ghost) ghost.remove(); });
      showPlay({ popLast: true });
      restTurn();
      if (moving) ghost = flyToTile(from, rr.round);
      const tile = TILE_NAME[rr.tile] || 'Yellow';
      $('dd-live').textContent = `Round ${rr.round}: ${tile}. ${rr.reason || ''} Mars says: ${rr.rebuttal || ''}${rr.noticeMessage ? ' ' + rr.noticeMessage : ''}`;
      // restTurn() has put the control on screen already, so this only moves focus.
      if (a.status === 'complete') focusInView($('dd-see-result'), $('dd-finish'));
      else focusInView(input, $('dd-form'));
      landTurn();
      return;
    }
    if (r.ok && d.outcome === 'crisis') {
      // Keep the support copy, not the message: no draft and an empty box, so a
      // reload (or the next person on a shared computer) never gets it back.
      saveDraft(a, ''); input.value = '';
      endMotion(); S.calm = true;
      restore(d.message || CRISIS_LINE, 'crisis', '');
      toBoard(); // the support copy first, right under the board
      landTurn();
      return;
    }
    if (r.ok && d.outcome === 'under13') {
      // Under 13 found mid-debate (D9, API.md §5.3): the server has deleted this
      // debate's messages; this browser gets the 7-day block and drops the draft
      // and the thread too. The under-13 screen already says what the server's
      // message says, plus the block.
      blockUnderThirteen();
      return;
    }
    if (r.network) {
      fail(offline() ? "You're offline. Your argument is still here: send it again when you're back online."
        : r.timeout ? "Mars didn't answer in time. Your argument is still here: send it again."
          : "Couldn't reach Mars. Your argument is still here: check your connection and send it again.");
      return;
    }
    if (d.error === 'disabled') { noteOff(); return; }
    if (d.error === 'no_attempt' || d.error === 'out_of_order' || d.error === 'closed') { load({ focus: true }); return; }
    if (d.error === 'round_limit') {
      showPlay({ alert: [d.message || "This debate can't take any more arguments today. A new one starts tomorrow."] });
      input.value = ''; input.disabled = true; $('dd-send').disabled = true;
      focusInView($('dd-round-label'), $('dd-form')); return;
    }
    if (d.error === 'invalid_request') { fail(`Arguments need 1 to ${MAX_CHARS} characters.`); return; }
    fail(d.message || "Mars couldn't answer that one. Your argument is still here: try sending it again.");
  }

  // ── Done ─────────────────────────────────────────────────────────────────
  async function showDone({ focus = false, refresh = false } = {}) {
    if (refresh) {
      const go = $('dd-see-result'), label = go.textContent, before = S.attempt;
      if (go.getAttribute('aria-disabled') === 'true') return;
      go.setAttribute('aria-disabled', 'true'); go.textContent = 'Getting your result…';
      // Fresh stats, streak and countdown from the server.
      const r = await api('/api/daily-debate/today', { session: true });
      go.removeAttribute('aria-disabled'); go.textContent = label;
      if (S.attempt !== before) return; // deleted meanwhile
      if (r.ok && r.data && r.data.enabled !== false) {
        S.today = r.data;
        if (r.data.attempt && r.data.attempt.puzzleNumber === S.attempt.puzzleNumber) S.attempt = r.data.attempt;
      }
    }
    const a = S.attempt, t = S.today || {};
    const stats = t.stats || null;
    const streak = Number.isInteger(a.currentStreak) ? a.currentStreak : (stats ? stats.currentStreak : 0);
    S.result = { number: a.puzzleNumber, tiles: cleanTiles(a.tiles), score: a.score, streak };
    $('dd-done-eyebrow').textContent = `Daily Debate #${a.puzzleNumber}`;
    const score = $('dd-score'), finalScore = String(a.score);
    score.textContent = finalScore; score.classList.remove('is-counted');
    // The real score is the heading's name from the start; the number that counts up is decoration.
    $('dd-score-heading').setAttribute('aria-label', `Score: ${a.score} out of 100`);
    renderTiles($('dd-done-tiles'), a.tiles);
    $('dd-well').textContent = a.wellDone || '';
    $('dd-try').textContent = a.tryTomorrow || '';
    $('dd-streak').textContent = streakLine(streak);
    $('dd-streak').classList.toggle('is-on', streak > 0);
    renderStats(stats);
    $('dd-done-thread').replaceChildren(...threadNodes(a, S.puzzle));
    $('dd-share-status').textContent = '';
    $('dd-image').textContent = canShareFiles() ? 'Share image' : 'Save image';
    setMeta(metaFor(S.puzzle));
    // Finishing an earlier puzzle: today's may still be open.
    const isToday = Boolean(t.puzzle && t.puzzle.number === a.puzzleNumber);
    $('dd-next').hidden = !isToday;
    $('dd-play-today').hidden = isToday || !t.canStart;
    if (isToday) startCountdown(t.nextInSec, $('dd-countdown')); else stopCountdown();
    pose('finish', { done: true }); // the same for every score
    show('dd-done');
    markViewed();
    if (refresh) { toTop(); reveal(a.score, score); }
    if (focus) $('dd-score-heading').focus();
  }
  // Once, after "See your result": the tiles turn over one by one, the score
  // counts up, Mars cheers. A reload or a second visit shows it finished.
  function reveal(target, el) {
    let frame = 0;
    const settle = () => { cancelAnimationFrame(frame); el.style.removeProperty('min-width'); el.textContent = String(target); el.classList.add('is-counted'); pose('finish', { goesOn: true }); };
    if (!startMotion('is-reveal', 2600, settle)) return;
    // Room for the final number while it counts, so "/100" and Mars stay where they will end up.
    el.style.setProperty('min-width', `${el.offsetWidth}px`);
    pose('ready'); tellMars('lookAt', -0.8, -1); el.textContent = '0'; // he watches the tiles turn
    const t0 = performance.now(), wait = 1150, length = 800;
    const tick = (now) => {
      const t = Math.min(1, Math.max(0, (now - t0 - wait) / length));
      if (t >= 1) { settle(); return; }
      el.textContent = String(Math.round(target * (1 - (1 - t) ** 3)));
      frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
  }
  function renderStats(stats) {
    const dl = $('dd-stats');
    if (!stats) { dl.replaceChildren(); return; }
    const d = stats.distribution || {};
    const row = (k, v) => h('div', null, h('dt', { text: k }), h('dd', { text: v }));
    dl.replaceChildren(
      row('Played', String(stats.played || 0)),
      row('Average score', stats.averageScore === null || stats.averageScore === undefined ? '–' : String(stats.averageScore)),
      row('Current streak', String(stats.currentStreak || 0)),
      row('Best streak', String(stats.bestStreak || 0)),
      row('Tiles', `${d.green || 0} green, ${d.yellow || 0} yellow, ${d.gray || 0} gray`));
  }

  // Count down with a monotonic clock, then ask the server again (API.md §3.3).
  function startCountdown(sec, el) {
    stopCountdown();
    const total = Number(sec);
    if (!(total > 0)) { if (el) { el.textContent = 'a moment'; } return; }
    const t0 = performance.now();
    const tick = () => {
      const left = Math.max(0, Math.ceil(total - (performance.now() - t0) / 1000));
      if (el) { el.textContent = formatCountdown(left); el.setAttribute('datetime', isoDuration(left)); }
      if (left <= 0) { stopCountdown(); load(); }
    };
    tick();
    S.countdown = setInterval(tick, 1000);
  }
  function stopCountdown() { if (S.countdown) clearInterval(S.countdown); S.countdown = null; }

  // ── Share ────────────────────────────────────────────────────────────────
  function shareStatus(text) { $('dd-share-status').textContent = text; }
  async function copyText(text) {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) { await navigator.clipboard.writeText(text); return true; }
    } catch (e) { /* fall through */ }
    try {
      const ta = h('textarea', { class: 'dd-copybuf', readonly: true, 'aria-hidden': 'true', tabindex: '-1' });
      ta.value = text; document.body.append(ta); ta.select();
      const ok = document.execCommand('copy'); ta.remove(); return ok;
    } catch (e) { return false; }
  }
  $('dd-share').addEventListener('click', async () => {
    if (!S.result) return;
    const text = shareText(S.result);
    tally('shared');
    if (navigator.share) {
      try { await navigator.share({ text }); shareStatus('Shared.'); return; } catch (e) { if (e && e.name === 'AbortError') return; }
    }
    shareStatus(await copyText(text) ? 'Copied. Paste it anywhere.' : "Couldn't copy. Select the text and copy it yourself.");
  });
  $('dd-copy').addEventListener('click', async () => {
    if (!S.result) return;
    tally('shared');
    shareStatus(await copyText(shareText(S.result)) ? 'Copied. Paste it anywhere.' : "Couldn't copy. Try Share instead.");
  });

  function canShareFiles() {
    try { return Boolean(navigator.canShare && typeof File === 'function' && navigator.canShare({ files: [new File([''], 'x.png', { type: 'image/png' })] })); } catch (e) { return false; }
  }
  function loadImage(src) {
    return new Promise((resolve) => { const img = new Image(); img.onload = () => resolve(img); img.onerror = () => resolve(null); img.src = src; });
  }
  function roundRect(ctx, x, y, w, hgt, r) {
    ctx.beginPath(); ctx.moveTo(x + r, y); ctx.arcTo(x + w, y, x + w, y + hgt, r); ctx.arcTo(x + w, y + hgt, x, y + hgt, r);
    ctx.arcTo(x, y + hgt, x, y, r); ctx.arcTo(x, y, x + w, y, r); ctx.closePath();
  }
  /** The share image: 1080×1350, the brand's night, Mars, the tiles, the score. No topic, side or typed text. */
  async function drawImage(res) {
    const W = 1080, H = 1350;
    const c = document.createElement('canvas'); c.width = W; c.height = H;
    const ctx = c.getContext('2d');
    try { await Promise.all([document.fonts.load('700 64px Fraunces'), document.fonts.load('italic 600 64px Fraunces'), document.fonts.load('600 40px Inter')]); } catch (e) { /* system fonts */ }
    const display = '"Fraunces", Georgia, serif', body = '"Inter", system-ui, -apple-system, Arial, sans-serif';
    ctx.fillStyle = '#0A1130'; ctx.fillRect(0, 0, W, H);
    const glow = ctx.createRadialGradient(W / 2, 300, 0, W / 2, 300, 420);
    glow.addColorStop(0, 'rgba(255, 106, 61, 0.45)'); glow.addColorStop(0.6, 'rgba(206, 29, 85, 0.12)'); glow.addColorStop(1, 'rgba(206, 29, 85, 0)');
    ctx.fillStyle = glow; ctx.fillRect(0, 0, W, H);
    ctx.strokeStyle = '#1C2A66'; ctx.lineWidth = 3; ctx.beginPath(); ctx.arc(W + 60, -60, 380, 0, Math.PI * 2); ctx.stroke();
    // Cheering, as on the result: the same for every score.
    ctx.save(); ctx.translate(W / 2 - 146, 40); ctx.scale(1.27, 1.27);
    if (window.Cast) window.Cast.picture(ctx, 'mars', 'finish');
    else { const him = await loadImage('/assets/brand/cast/mars.svg'); if (him) ctx.drawImage(him, 0, 0, 230, 320); }
    ctx.restore();
    ctx.textAlign = 'center'; ctx.textBaseline = 'alphabetic';
    ctx.fillStyle = '#F5F7FF'; ctx.font = `700 64px ${display}`;
    ctx.fillText('Mercurius Daily Debate', W / 2, 500);
    ctx.fillStyle = '#9DB2FF'; ctx.font = `italic 600 64px ${display}`;
    ctx.fillText(`#${res.number}`, W / 2, 580);
    const tiles = cleanTiles(res.tiles), size = 150, gap = 24;
    const x0 = (W - (ROUNDS * size + (ROUNDS - 1) * gap)) / 2, y0 = 650;
    for (let i = 0; i < ROUNDS; i++) {
      const t = tiles[i]; const x = x0 + i * (size + gap);
      roundRect(ctx, x, y0, size, size, 26);
      ctx.fillStyle = t ? TILE_HEX[t] : '#121A42'; ctx.fill();
      if (!t) continue;
      ctx.save(); ctx.translate(x + size / 2, y0 + size / 2); ctx.lineWidth = 12; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
      ctx.strokeStyle = '#0A1130'; ctx.beginPath(); // the night ink on every fill, as the app's tiles
      if (t === 'green') { ctx.moveTo(-36, 3); ctx.lineTo(-11, 28); ctx.lineTo(40, -26); }
      else if (t === 'yellow') { ctx.moveTo(-34, 0); ctx.lineTo(34, 0); }
      else { ctx.moveTo(-24, -24); ctx.lineTo(24, 24); ctx.moveTo(24, -24); ctx.lineTo(-24, 24); }
      ctx.stroke(); ctx.restore();
    }
    ctx.fillStyle = '#F5F7FF'; ctx.font = `700 150px ${display}`;
    const scoreText = String(res.score); const sw = ctx.measureText(scoreText).width;
    ctx.font = `600 64px ${display}`; const ow = ctx.measureText('/100').width;
    const sx = W / 2 - (sw + ow) / 2;
    ctx.textAlign = 'left'; ctx.font = `700 150px ${display}`; ctx.fillText(scoreText, sx, 1010);
    ctx.fillStyle = '#AEB8E0'; ctx.font = `600 64px ${display}`; ctx.fillText('/100', sx + sw, 1010);
    ctx.textAlign = 'center';
    if (res.streak > 0) { ctx.fillStyle = '#FFD27A'; ctx.font = `600 44px ${body}`; ctx.fillText(`${res.streak} day debate streak`, W / 2, 1100); }
    ctx.fillStyle = '#AEB8E0'; ctx.font = `600 40px ${body}`; ctx.fillText('trymercurius.com/get', W / 2, 1250);
    return new Promise((resolve) => c.toBlob((b) => resolve(b), 'image/png'));
  }
  $('dd-image').addEventListener('click', async () => {
    if (!S.result) return;
    tally('shared');
    shareStatus('Making your image…');
    let blob = null;
    try { blob = await drawImage(S.result); } catch (e) { blob = null; }
    if (!blob) { shareStatus("Couldn't make the image. Copy the result instead."); return; }
    const name = `mercurius-daily-debate-${S.result.number}.png`;
    if (canShareFiles()) {
      try { await navigator.share({ files: [new File([blob], name, { type: 'image/png' })] }); shareStatus('Shared.'); return; } catch (e) { if (e && e.name === 'AbortError') { shareStatus(''); return; } }
    }
    const url = URL.createObjectURL(blob);
    const link = h('a', { href: url, download: name, class: 'dd-copybuf', tabindex: '-1', 'aria-hidden': 'true' });
    document.body.append(link); link.click(); link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 10000);
    shareStatus('Image saved.');
  });

  // ── Delete my data (as web/app.html: two taps, then the server, then this browser) ──
  $('dd-erase').addEventListener('click', async () => {
    const btn = $('dd-erase');
    if (btn.dataset.confirm !== '1') {
      btn.dataset.confirm = '1'; btn.textContent = 'Tap again to delete everything';
      setTimeout(() => { btn.dataset.confirm = ''; btn.textContent = 'Delete my data'; }, 4000);
      return;
    }
    btn.dataset.confirm = ''; btn.textContent = 'Delete my data';
    const id = existingSession();
    let ok = true;
    if (id) {
      try {
        const r = await fetch(`${API}/api/session`, { method: 'DELETE', credentials: 'omit', mode: 'cors', headers: { 'X-Session-Id': id } });
        ok = r.ok;
      } catch (e) { ok = false; }
    }
    if (!ok) { $('dd-erase-status').textContent = "Couldn't reach the server, so nothing was deleted. Try again."; return; }
    [K.session, K.consent, K.draft].forEach(ls.del);
    S.attempt = null; S.result = null; S.today = null; S.pending = null; endStart();
    $('dd-input').value = ''; $('dd-input').dataset.k = '';
    $('dd-thread').replaceChildren(); $('dd-done-thread').replaceChildren(); clearTurn();
    $('dd-erase-status').textContent = 'Deleted from this browser and the server.';
    load({ focus: true });
  });

  // ── Boot ─────────────────────────────────────────────────────────────────
  // The page is drawn from the server's answer, so a scroll position from before
  // a reload means nothing here (it could open on the footer): start at the top.
  marsIn();
  const cast = document.querySelector('script[src^="/cast.js"]');
  if (cast) cast.addEventListener('load', marsIn);
  try { history.scrollRestoration = 'manual'; } catch (e) { /* older browsers */ }
  $('dd-note-retry').addEventListener('click', () => load({ focus: true }));
  $('dd-play-today-btn').addEventListener('click', () => load({ focus: true }));
  window.addEventListener('online', () => { if (!$('dd-note').hidden && !$('dd-note-retry').hidden) load(); });
  // Back in the tab: ask again (a new day may have started), unless a round is being typed or sent.
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState !== 'visible' || S.pending) return;
    if (!$('dd-done').hidden || !$('dd-note').hidden) load();
  });
  load();
})();
