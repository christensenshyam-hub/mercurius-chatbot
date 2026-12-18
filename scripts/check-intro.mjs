#!/usr/bin/env node
// Checks Merc's opening shot on the homepage (docs/merc-intro.md §8.1) in
// headless Chrome over the DevTools protocol (the same kind of harness as
// check-tokenizer.mjs). Every scenario runs in its own new tab, so each
// starts as a first visit in a fresh session.
//
// usage: node scripts/check-intro.mjs [url]
//   url defaults to http://127.0.0.1:8160/index.html (any static server
//   over marketing/ works: `cd marketing && python3 -m http.server 8160`)
// env: CHROME=<path to a Chrome binary>
//      CHECK_INTRO_OUT=<dir>: write the screenshots of every pixel comparison there
//
// Checks:
//   - a first visit plays the shot and ends in the normal page: no overlay,
//     no curtain, exactly one Merc, back in .film-merc; a second visit in the
//     same session doesn't play;
//   - one Merc per frame: stepping seek() every 1/60 s, there is exactly one
//     svg.merc-svg, in the overlay or (once he has landed) in .film-merc;
//     after the shot his markup is the generated markup (the rig at rest);
//   - Skip (keyboard and click), Escape, a wheel, a scroll and a tap end it at
//     once; a tap on the App Store badge mid-shot clicks nothing under it, and
//     a later click works;
//   - the hero Merc replays it ("Replay Merc's hello") and the replay ends
//     identically (same state, same pixels), with focus back on him;
//   - the normal page, with no shot, for deep links (/#demo, /#reels, /#cta,
//     ?tokenizer=), reduced motion (also with ?introdebug), forced colours,
//     a reload, Save-Data, a connection Chrome rates slow (3G, or a round
//     trip over 150 ms), no JS, with intro.js blocked (the curtain gone
//     within 0.5 s of the first paint) and with intro.js late (it arrives
//     after the curtain has dropped: it never covers the page); Chrome's
//     estimates on a fresh profile (100 or 150 ms) still play it; with
//     gsap.js blocked the shot plays and hands off;
//   - the clock: it starts at 0, and a 150 ms main-thread stall in the dark
//     opening moves it on by at most about one frame;
//   - no horizontal overflow at 320, 390, 768, 1024, 1280, 1440 and 1920 px,
//     sampled through the shot and after it;
//   - the shot's last frame equals a page skipped early (pixel diff), and
//     the swap from the overlay to the page at the end is invisible;
//   - no console errors or uncaught exceptions anywhere.
// Exits 1 on any failure.
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const URL_ = process.argv[2] || 'http://127.0.0.1:8160/index.html';
const PAGE = URL_.replace(/[?#].*$/, '');
const ORIGIN = new URL(PAGE).origin;
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const IPHONE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
const END = 5;

// ---------------------------------------------------------------------------
// Reporting
// ---------------------------------------------------------------------------
let failures = 0;
let passes = 0;
let resets = 0;
function check(name, cond, detail = '') {
  if (cond) { passes++; console.log(`ok   ${name}`); }
  else { failures++; console.log(`FAIL ${name}${detail ? ` — ${detail}` : ''}`); }
  return cond;
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---------------------------------------------------------------------------
// Chrome over CDP: one browser, a new tab per scenario (flattened sessions)
// ---------------------------------------------------------------------------
const port = 9300 + Math.floor(Math.random() * 600);
const profile = mkdtempSync(path.join(os.tmpdir(), 'check-intro-'));
const chrome = spawn(CHROME, ['--headless=new', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`,
  '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', '--disable-gpu', '--force-color-profile=srgb',
  'about:blank'], { stdio: 'ignore', detached: true });

let ws;
let nextId = 1;
const pending = new Map();
const handlers = new Set();
function send(method, params = {}, sessionId) {
  const id = nextId++;
  ws.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
  return new Promise((resolve, reject) => pending.set(id, { resolve, reject, method }));
}
async function connect() {
  let url;
  for (let i = 0; i < 100 && !url; i++) {
    try { url = (await (await fetch(`http://127.0.0.1:${port}/json/version`)).json()).webSocketDebuggerUrl; } catch { /* not up yet */ }
    if (!url) await sleep(150);
  }
  if (!url) throw new Error('Chrome did not start');
  ws = new WebSocket(url);
  await new Promise((resolve, reject) => { ws.addEventListener('open', resolve); ws.addEventListener('error', reject); });
  ws.addEventListener('message', (e) => {
    const m = JSON.parse(e.data);
    if (m.id && pending.has(m.id)) {
      const p = pending.get(m.id);
      pending.delete(m.id);
      if (m.error) p.reject(new Error(`${p.method}: ${m.error.message}`)); else p.resolve(m.result);
    } else if (m.method) handlers.forEach((h) => h(m));
  });
  await send('Target.setDiscoverTargets', { discover: true });
}

// The connection a page reports (the gate reads navigator.connection).
const CONNECTION = {
  none: 'undefined',
  fast: "({ effectiveType: '4g', rtt: 50, downlink: 10, saveData: false })",
  // What Chrome reports on a fresh profile, before it has measured anything (any line): its
  // default estimate with noise, rounded to 50 ms, so 100 or 150.
  fresh: "({ effectiveType: '4g', rtt: 100, downlink: 1.45, saveData: false })",
  fresh150: "({ effectiveType: '4g', rtt: 150, downlink: 1.75, saveData: false })",
  slow: "({ effectiveType: '4g', rtt: 200, downlink: 1.6, saveData: false })",
  '3g': "({ effectiveType: '3g', rtt: 300, downlink: 0.7, saveData: false })",
  save: "({ effectiveType: '4g', rtt: 50, downlink: 10, saveData: true })",
};

/** A new tab, set up before its first navigation. */
async function openPage({ width = 1440, height = 900, dpr = 1, mobile = width < 768, touch = mobile, media = [],
  connection = 'none', block = [], scripts = true, delayIntro = 0, init = '' } = {}) {
  const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  const p = { targetId, sessionId, errors: [], blocked: block.length > 0 };
  const waiters = [];
  const h = (m) => {
    if (m.sessionId !== sessionId) return;
    const q = m.params;
    if (m.method === 'Runtime.exceptionThrown') p.errors.push(q.exceptionDetails.exception?.description || q.exceptionDetails.text);
    if (m.method === 'Runtime.consoleAPICalled' && (q.type === 'error' || q.type === 'assert')) p.errors.push(q.args.map((a) => a.value || a.description).join(' '));
    if (m.method === 'Log.entryAdded' && q.entry.level === 'error') {
      const u = q.entry.url || '';
      const elsewhere = q.entry.source === 'network' && u && !u.startsWith(ORIGIN);   // a third party (fonts) offline
      const blocked = p.blocked && /ERR_BLOCKED_BY_CLIENT/.test(q.entry.text);
      // The local static server dropping a connection (python's http.server has a 5-deep accept
      // queue, and the page asks for its reel posters at once): the transport, not the page.
      const dropped = q.entry.source === 'network' && /ERR_CONNECTION_RESET|ERR_SOCKET_NOT_CONNECTED|ERR_EMPTY_RESPONSE|ERR_CONNECTION_REFUSED/.test(q.entry.text);
      if (dropped) resets++;
      else if (!elsewhere && !blocked) p.errors.push(`${q.entry.text} ${u}`);
    }
    if (m.method === 'Fetch.requestPaused') {
      setTimeout(() => send('Fetch.continueRequest', { requestId: q.requestId }, sessionId).catch(() => {}), delayIntro);
    }
    for (const w of [...waiters]) if (w.method === m.method) { waiters.splice(waiters.indexOf(w), 1); w.fn(q); }
  };
  handlers.add(h);
  p.send = (method, params) => send(method, params, sessionId);
  p.once = (method, ms = 20000) => new Promise((resolve) => {
    const w = { method, fn: (q) => { clearTimeout(t); resolve(q); } };
    const t = setTimeout(() => { waiters.splice(waiters.indexOf(w), 1); resolve(null); }, ms);
    waiters.push(w);
  });
  p.js = async (expression) => {
    const { result, exceptionDetails } = await p.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (exceptionDetails) throw new Error(`page error: ${exceptionDetails.exception?.description || exceptionDetails.text}`);
    return result.value;
  };
  p.nav = async (url) => { const l = p.once('Page.loadEventFired'); await p.send('Page.navigate', { url }); await l; };
  p.frames = (n = 2) => p.js(`new Promise((r) => { let k = ${n}; const f = () => (--k ? requestAnimationFrame(f) : r(true)); requestAnimationFrame(f); })`);
  p.state = () => p.js(STATE);
  p.shot = async () => (await p.send('Page.captureScreenshot', { format: 'png' })).data;
  p.close = async () => { handlers.delete(h); try { await send('Target.closeTarget', { targetId }); } catch { /* gone */ } };
  await p.send('Page.bringToFront');
  await p.send('Page.enable');
  await p.send('Runtime.enable');
  await p.send('Log.enable');
  await p.send('Network.enable');
  await p.send('Network.setCacheDisabled', { cacheDisabled: true });
  if (block.length) await p.send('Network.setBlockedURLs', { urls: block });
  await p.send('Emulation.setFocusEmulationEnabled', { enabled: true });
  await p.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: dpr, mobile });
  await p.send('Emulation.setTouchEmulationEnabled', touch ? { enabled: true, maxTouchPoints: 5 } : { enabled: false });
  if (mobile) await p.send('Emulation.setUserAgentOverride', { userAgent: IPHONE });
  await p.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'no-preference' }, ...media] });
  if (!scripts) await p.send('Emulation.setScriptExecutionDisabled', { value: true });
  if (delayIntro) await p.send('Fetch.enable', { patterns: [{ urlPattern: '*/intro.js*', requestStage: 'Request' }] });
  if (init) await p.send('Page.addScriptToEvaluateOnNewDocument', { source: init });
  await p.send('Page.addScriptToEvaluateOnNewDocument', {
    source: `try { Object.defineProperty(Navigator.prototype, 'connection', { configurable: true, get: () => ${CONNECTION[connection]} }); } catch (e) {}`,
  });
  return p;
}

const KEYS = { Escape: ['Escape', 27], Tab: ['Tab', 9], Enter: ['Enter', 13, '\r'], a: ['KeyA', 65, 'a'] };
async function press(p, key) {
  const [code, vk, text] = KEYS[key];
  const base = { key, code, windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk };
  await p.send('Input.dispatchKeyEvent', { type: 'keyDown', ...base, ...(text ? { text, unmodifiedText: text } : {}) });
  await p.send('Input.dispatchKeyEvent', { type: 'keyUp', ...base });
}
async function clickAt(p, x, y) {
  await p.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  for (const type of ['mousePressed', 'mouseReleased']) await p.send('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
}
const centre = async (p, sel) => {
  const r = await p.js(`(() => { const r = document.querySelector(${JSON.stringify(sel)}).getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()`);
  return r;
};

// ---------------------------------------------------------------------------
// In-page probes
// ---------------------------------------------------------------------------
const STATE = `(() => {
  const h = document.documentElement;
  const mercs = document.querySelectorAll('svg.merc-svg');
  const m = mercs[0];
  const after = getComputedStyle(document.body, '::after');
  const a = document.activeElement;
  return {
    cls: h.className,
    overlay: !!document.querySelector('.merc-intro'),
    skip: !!document.querySelector('.mi-skip'),
    mercs: mercs.length,
    home: !!(m && m.closest('.film-merc')),
    away: !!(m && m.closest('.mi-merc')),
    curtain: after.content !== 'none' && after.visibility !== 'hidden' && parseFloat(after.opacity) > 0,
    h1: Number(getComputedStyle(document.getElementById('hero-headline')).opacity),
    active: a ? (a.id || a.className || a.tagName) : null,
    url: location.href,
    overflow: h.scrollWidth - h.clientWidth,
  };
})()`;
const normal = (s) => !s.overlay && !s.skip && s.mercs === 1 && s.home && !s.curtain && !/intro-run/.test(s.cls) && s.h1 === 1;
const playing = (s) => s.overlay && /intro-run/.test(s.cls) && s.mercs === 1 && s.away;
// A replay's first 0.3 s: the night fades in over the page while Merc is still home.
const replaying = (s) => s.overlay && /intro-run/.test(s.cls) && s.mercs === 1;
const show = (s) => JSON.stringify(s);

/** Waits for the shot to end by itself (or the time to run out). */
async function untilEnded(p, ms = 9000) {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) {
    if (!(await p.js("!!document.querySelector('.merc-intro')"))) return true;
    await sleep(100);
  }
  return false;
}

// Before a pixel comparison: the hero lesson paused on its first frame the
// moment the shot ends (an end hook clicks its pause control), and every CSS
// animation (sparkle twinkles, Merc's idle) paused at its start, so two
// pages differ only if the shot left something behind.
const HOLD_LESSON = `(() => { window.mercIntro.onEnd(() => {
  const b = document.querySelector('[data-phone-control]');
  if (b && !b.hidden && b.dataset.state === 'playing') b.click();
}); return true; })()`;
// Both pages wait as long after the end before the freeze: the web fonts
// arrive (from Google Fonts) and the film re-measures after them.
const SETTLE = 2000;
const FREEZE = `(async () => {
  await document.fonts.ready;
  document.getAnimations().forEach((a) => {
    try { if (window.CSSTransition && a instanceof CSSTransition) a.finish(); else { a.pause(); a.currentTime = 0; } } catch (e) {}
  });
  await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
  return true;
})()`;

// "Equal": no pixel off by more than 2 levels, on at most 0.01% of the frame.
// (The hero's pause control is its own composited layer; after the shot has
// faded it in, its raster can differ from a skipped page's by 1-2 levels on
// a few dozen pixels, as it did before this check existed.)
const same = (d) => d.changed === 0 || (d.max <= 2 && d.share <= 0.0001);

/** Pixel difference of two PNGs (base64), measured in a scratch tab. */
let scratch = null;
let shots = 0;
async function pixelDiff(a, b) {
  if (process.env.CHECK_INTRO_OUT) {
    mkdirSync(process.env.CHECK_INTRO_OUT, { recursive: true });
    shots++;
    writeFileSync(path.join(process.env.CHECK_INTRO_OUT, `${shots}-a.png`), Buffer.from(a, 'base64'));
    writeFileSync(path.join(process.env.CHECK_INTRO_OUT, `${shots}-b.png`), Buffer.from(b, 'base64'));
  }
  if (!scratch) scratch = await openPage({ width: 200, height: 200 });
  return scratch.js(`(async () => {
    const load = (s) => new Promise((res, rej) => { const i = new Image(); i.onload = () => res(i); i.onerror = rej; i.src = 'data:image/png;base64,' + s; });
    const [A, B] = await Promise.all([load(${JSON.stringify(a)}), load(${JSON.stringify(b)})]);
    if (A.width !== B.width || A.height !== B.height) return { size: [A.width, A.height, B.width, B.height] };
    const px = (img) => { const c = document.createElement('canvas'); c.width = img.width; c.height = img.height; const x = c.getContext('2d'); x.drawImage(img, 0, 0); return x.getImageData(0, 0, c.width, c.height).data; };
    const da = px(A); const db = px(B);
    let max = 0; let n = 0; let n2 = 0; let box = null;
    for (let i = 0; i < da.length; i += 4) {
      const d = Math.max(Math.abs(da[i] - db[i]), Math.abs(da[i + 1] - db[i + 1]), Math.abs(da[i + 2] - db[i + 2]));
      if (!d) continue;
      n++; if (d > 2) n2++; if (d > max) max = d;
      const x = (i / 4) % A.width; const y = Math.floor(i / 4 / A.width);
      box = box ? [Math.min(box[0], x), Math.min(box[1], y), Math.max(box[2], x), Math.max(box[3], y)] : [x, y, x, y];
    }
    return { max, changed: n, over2: n2, share: n / (A.width * A.height), box };
  })()`);
}

const errors = [];
async function done(p, label) {
  if (p.errors.length) errors.push(`${label}: ${p.errors.join(' | ')}`);
  await p.close();
}

// ---------------------------------------------------------------------------
// The checks
// ---------------------------------------------------------------------------
async function firstVisit() {
  for (const v of [{ label: '1440×900', width: 1440, height: 900 }, { label: '390×844 (touch)', width: 390, height: 844, dpr: 3 }]) {
    const p = await openPage(v);
    await p.nav(PAGE);
    const a = await p.state();
    check(`${v.label} first visit: the shot plays (overlay up, one Merc, flying)`, playing(a), show(a));
    const ended = await untilEnded(p);
    await p.frames();
    const b = await p.state();
    check(`${v.label} first visit: it ends by itself in the normal page (no overlay or curtain, one Merc in .film-merc)`, ended && normal(b) && !/\bintro\b/.test(b.cls), show(b));
    check(`${v.label} first visit: no horizontal overflow after it`, b.overflow <= 0, String(b.overflow));
    await p.nav(PAGE);
    await sleep(300);
    const c = await p.state();
    check(`${v.label} second visit in the same session: no shot, the normal page`, normal(c) && !/intro/.test(c.cls), show(c));
    await done(p, `${v.label} first visit`);
  }
}

async function oneMerc() {
  for (const v of [{ label: '1440×900', width: 1440, height: 900 }, { label: '390×844', width: 390, height: 844 }]) {
    const p = await openPage(v);
    await p.nav(`${PAGE}?introdebug=hold`);
    const bad = await p.js(`(() => {
      const bad = [];
      for (let i = 0; i <= ${END * 60}; i++) {
        const t = i / 60;
        window.__mercIntro.seek(t);
        const all = document.querySelectorAll('svg.merc-svg');
        const away = all.length === 1 && !!all[0].closest('.mi-merc');
        const home = all.length === 1 && !!all[0].closest('.film-merc');
        if (all.length !== 1 || away === home) bad.push(t.toFixed(3));
      }
      return bad;
    })()`);
    check(`${v.label} one Merc per frame (seek every 1/60 s): one svg.merc-svg, in the overlay or (once he has landed) in .film-merc, never both`, bad.length === 0, bad.slice(0, 8).join(', '));
    await p.js('(window.__mercIntro.finish(), true)');
    const s = await p.state();
    check(`${v.label} after finish(): one Merc, back in .film-merc, no overlay`, normal(s), show(s));
    // §3.4: after a whole shot the rig leaves Merc exactly as generated (the
    // page's own markers aside: .is-greeted, and aria-hidden inside his button).
    const rest = await p.js(`fetch(location.pathname).then((r) => r.text()).then((src) => {
      const svgOf = (root) => root.querySelector('[data-hero-merc] svg.merc-svg');
      const want = svgOf(new DOMParser().parseFromString(src, 'text/html')).outerHTML;
      const live = svgOf(document).cloneNode(true);
      live.classList.remove('is-greeted');
      live.removeAttribute('aria-hidden');
      return live.outerHTML === want;
    })`);
    check(`${v.label} after the shot the rig is at rest: Merc's markup is the generated markup`, rest === true);
    await done(p, `${v.label} one Merc`);
  }
}

async function skips() {
  const cases = [
    ['Escape', async (p) => press(p, 'Escape')],
    ['a click on Skip', async (p) => { const [x, y] = await centre(p, '.mi-skip'); await clickAt(p, x, y); }],
    ['Skip by keyboard (Tab, Enter)', async (p) => {
      await press(p, 'Tab');
      const s = await p.state();
      check('Tab: Skip has focus and the shot goes on', s.overlay && s.active === 'mi-skip', show(s));
      await press(p, 'Enter');
    }],
    ['a wheel', async (p) => p.send('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 700, y: 450, deltaX: 0, deltaY: 120 })],
    ['a scroll', async (p) => p.js('(window.scrollTo(0, 240), new Promise((r) => setTimeout(r, 50)))')],
  ];
  for (const [name, act] of cases) {
    const p = await openPage();
    await p.nav(PAGE);
    await sleep(700);
    const before = await p.state();
    await act(p);
    const s = await p.state();   // no frame in between: it ends at once
    check(`skip by ${name}: ends at once in the normal page`, playing(before) && normal(s), show([before.overlay, s]));
    if (/keyboard/.test(name)) check('skip by keyboard: focus moves to the headline', s.active === 'hero-headline', String(s.active));
    await done(p, `skip ${name}`);
  }

  // A tap (390, touch) on the hero's App Store badge mid-shot: the shot ends,
  // and the tap clicks nothing: no navigation, no new tab, no click event.
  const p = await openPage({ width: 390, height: 844, dpr: 3 });
  let tabs = 0;
  const watch = (m) => { if (m.method === 'Target.targetCreated' && m.params.targetInfo.type === 'page' && /apple\.com/.test(m.params.targetInfo.url || '')) tabs++; };
  handlers.add(watch);
  await p.nav(PAGE);
  await p.js("(window.__badgeClicks = 0, document.querySelector('.hero .store-badge').addEventListener('click', (e) => { window.__badgeClicks++; e.preventDefault(); }), true)");
  await sleep(1200);
  const before = await p.state();
  const [x, y] = await centre(p, '.hero .store-badge');
  await p.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
  const mid = await p.state();
  await p.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await sleep(500);
  const s = await p.state();
  const clicks = await p.js('window.__badgeClicks');
  check('a tap mid-shot: ends at once in the normal page', playing(before) && normal(mid), show([before.overlay, mid]));
  check('a tap mid-shot on the badge: swallowed (no click, no navigation, no new tab)', clicks === 0 && s.url === PAGE && tabs === 0, show({ clicks, url: s.url, tabs }));
  await sleep(400);
  await p.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
  await p.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await sleep(300);
  check('a later tap on the badge is not swallowed', (await p.js('window.__badgeClicks')) === 1);
  handlers.delete(watch);
  await done(p, 'tap');

  // Not an end: a scroll event at y = 0, and a toolbar-sized height change on touch.
  const q = await openPage({ width: 390, height: 844, dpr: 3 });
  await q.nav(PAGE);
  await sleep(500);
  await q.js("(window.dispatchEvent(new Event('scroll')), true)");
  await q.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 764, deviceScaleFactor: 3, mobile: true });
  await sleep(150);
  const r = await q.state();
  check('a scroll event at y=0 and a toolbar-height resize: the shot goes on', playing(r), show(r));
  await done(q, 'not an end');
}

async function endFrames() {
  for (const v of [{ label: '1440×900', width: 1440, height: 900 }, { label: '390×844', width: 390, height: 844, dpr: 2 }]) {
    // A: played to the end. B: skipped with Escape early on.
    const a = await openPage(v);
    await a.nav(PAGE);
    await a.js(HOLD_LESSON);
    await untilEnded(a);
    await sleep(SETTLE);
    await a.js(FREEZE);
    const A = await a.shot();
    const sa = await a.state();
    const b = await openPage(v);
    await b.nav(PAGE);
    await b.js(HOLD_LESSON);
    await sleep(600);
    await press(b, 'Escape');
    await sleep(SETTLE);
    await b.js(FREEZE);
    const B = await b.shot();
    const d = await pixelDiff(A, B);
    check(`${v.label} the last frame equals a page skipped early (pixel diff)`, normal(sa) && same(d), show(d));

    // The replay, through the hero Merc, ends identically.
    await b.send('Page.bringToFront');
    // On a phone he is below the fold: scroll to him (the replay jumps back to the top under its night).
    await b.js("(document.querySelector('.merc-replay').scrollIntoView({ block: 'center', behavior: 'instant' }), new Promise((r) => setTimeout(r, 600)))");
    const [x, y] = await centre(b, '.merc-replay');
    if (v.width < 768) {
      await b.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
      await b.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    } else await clickAt(b, x, y);
    await sleep(200);
    const r = await b.state();
    check(`${v.label} ${v.width < 768 ? 'a tap' : 'a click'} on Merc ("Replay Merc’s hello") replays the shot`, replaying(r), show(r));
    await untilEnded(b);
    await b.js("(document.activeElement && document.activeElement.blur && document.activeElement.blur(), true)");
    await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 1, y: 1 });
    await sleep(SETTLE);
    await b.js(FREEZE);
    const C = await b.shot();
    const s = await b.state();
    const d2 = await pixelDiff(B, C);
    check(`${v.label} the replay ends identically (same state, pixel diff)`, normal(s) && same(d2), show({ s: normal(s), d2 }));
    await done(a, `${v.label} end A`);
    await done(b, `${v.label} end B`);
  }

  // The handoff is invisible: the shot at END against the page just after finish().
  const p = await openPage();
  await p.nav(`${PAGE}?introdebug=hold`);
  await p.js('document.fonts.ready.then(() => true)');
  await p.js(`(window.__mercIntro.seek(${END}), true)`);
  await p.frames();
  const S1 = await p.shot();
  await p.js('(window.__mercIntro.finish(), true)');
  await p.frames();
  const S2 = await p.shot();
  const d = await pixelDiff(S1, S2);
  check('1440×900 the swap from the overlay to the page at the end is invisible (max delta ≤ 2 on ≤ 0.05% of pixels)', d.max <= 2 || d.over2 / (1440 * 900) <= 0.0005, show(d));
  await done(p, 'handoff');

  // Replay by keyboard ends with focus back on Merc.
  const k = await openPage();
  await k.nav(PAGE);
  await sleep(500);
  await press(k, 'Escape');
  const lab = await k.js("[document.querySelector('.merc-replay').getAttribute('aria-label'), document.querySelector('.merc-replay svg').getAttribute('aria-hidden')]");
  check('the hero Merc is a button named "Replay Merc’s hello"', JSON.stringify(lab) === JSON.stringify(['Replay Merc’s hello', 'true']), show(lab));
  await k.js("(document.querySelector('.merc-replay').focus(), true)");
  await press(k, 'Enter');
  await sleep(200);
  const r1 = await k.state();
  await untilEnded(k);
  const r2 = await k.state();
  check('Enter on Merc replays; the replay ends with focus back on him', replaying(r1) && normal(r2) && r2.active === 'merc-replay', show([r1.overlay, r2]));
  await done(k, 'replay by keyboard');
}

async function bypasses() {
  const cases = [
    ['/#demo', `${PAGE}#demo`, {}],
    ['/#reels', `${PAGE}#reels`, {}],
    ['/#cta', `${PAGE}#cta`, {}],
    ['?tokenizer=money', `${PAGE}?tokenizer=money`, {}],
    ['forced colours', PAGE, { media: [{ name: 'forced-colors', value: 'active' }] }],
    ['reduced motion', PAGE, { media: [{ name: 'prefers-reduced-motion', value: 'reduce' }] }],
    ['reduced motion with ?introdebug', `${PAGE}?introdebug`, { media: [{ name: 'prefers-reduced-motion', value: 'reduce' }] }],
    ['Save-Data', PAGE, { connection: 'save' }],
    ['a slow connection (4G, 200 ms, 1.6 Mbit/s)', PAGE, { connection: 'slow' }],
    ['a 3G connection', PAGE, { connection: '3g' }],
    ['390 reduced motion', PAGE, { width: 390, height: 844, media: [{ name: 'prefers-reduced-motion', value: 'reduce' }] }],
  ];
  for (const [name, url, opts] of cases) {
    const p = await openPage(opts);
    await p.nav(url);
    await sleep(300);
    const s = await p.state();
    check(`${name}: no shot, the normal page`, normal(s) && !/intro/.test(s.cls), show(s));
    await done(p, name);
  }
  {
    const p = await openPage({ connection: 'fast' });
    await p.nav(PAGE);
    const s = await p.state();
    check('a fast connection (4G, 50 ms, 10 Mbit/s): the shot plays', playing(s), show(s));
    await done(p, 'fast');
  }
  {
    const p = await openPage({ connection: 'fresh' });
    await p.nav(PAGE);
    const s = await p.state();
    check('Chrome’s estimate on a fresh profile (4G, 100 ms, 1.45 Mbit/s): the shot plays', playing(s), show(s));
    await done(p, 'fresh');
  }
  {
    const p = await openPage({ connection: 'fresh150' });
    await p.nav(PAGE);
    const s = await p.state();
    check('Chrome’s estimate on a fresh profile rounded up (4G, 150 ms): the shot plays', playing(s), show(s));
    await done(p, 'fresh 150');
  }
  {
    // A reload never plays it, even with the session flag gone.
    const p = await openPage();
    await p.nav(PAGE);
    await p.js("(sessionStorage.removeItem('mercurius-intro'), true)");
    const l = p.once('Page.loadEventFired');
    await p.send('Page.reload');
    await l;
    await sleep(300);
    const s = await p.state();
    check('a reload (session flag cleared): no shot, the normal page', normal(s) && !/intro/.test(s.cls), show(s));
    await done(p, 'reload');
  }
  {
    const p = await openPage({ scripts: false });
    await p.nav(PAGE);
    await sleep(300);
    const s = await p.state();
    check('JS off: no curtain, Merc home, the headline shown', !s.curtain && !/intro/.test(s.cls) && s.home && s.h1 === 1, show(s));
    await done(p, 'no JS');
  }
  {
    // intro.js blocked: the curtain drops by itself 0.3 s after its first frame.
    const p = await openPage({ block: ['*/intro.js*'] });
    await p.nav(PAGE);
    const t = await p.js(`new Promise((resolve) => {
      const fp = () => (performance.getEntriesByName('first-paint')[0] || {}).startTime;
      const up = () => { const a = getComputedStyle(document.body, '::after'); return a.content !== 'none' && a.visibility !== 'hidden'; };
      const tick = () => (up() && performance.now() < 5000 ? requestAnimationFrame(tick) : resolve({ gone: Math.round(performance.now()), firstPaint: Math.round(fp()) }));
      tick();
    })`);
    await sleep(300);
    const s = await p.state();
    check('intro.js blocked: the curtain is gone within 0.5 s of the first paint, the normal page', t.gone - t.firstPaint <= 500 && normal(s), show({ t, s }));
    await done(p, 'intro.js blocked');
  }
  {
    // intro.js late (0.8 s): by then the curtain has dropped and the page is
    // on screen, so the shot must not start over it.
    const p = await openPage({ delayIntro: 800, init: `(() => {
      const r = window.__late = { covered: false };
      const tick = () => { if (document.querySelector('.merc-intro') || /intro-run/.test(document.documentElement.className)) r.covered = true; if (performance.now() < 4000) requestAnimationFrame(tick); };
      requestAnimationFrame(tick);
    })();` });
    await p.nav(PAGE);
    await sleep(500);
    const s = await p.state();
    const late = await p.js('window.__late');
    check('intro.js late (after the curtain has dropped): no shot ever covers the page, the normal page', !late.covered && normal(s) && /intro-late/.test(s.cls), show({ late, s }));
    await done(p, 'intro.js late');
  }
  {
    // gsap.js blocked: the shot doesn't need it; it plays and hands off.
    const p = await openPage({ block: ['*/gsap.js*'] });
    await p.nav(PAGE);
    const a = await p.state();
    const ended = await untilEnded(p);
    const s = await p.state();
    check('gsap.js blocked: the shot plays and ends in the normal page', playing(a) && ended && normal(s), show([a.overlay, s]));
    await done(p, 'gsap.js blocked');
  }
}

async function clock() {
  // A 150 ms main-thread stall on the shot's fourth frame (in the dark
  // opening): the clock moves on by about one frame, not by the stall.
  const p = await openPage({ init: `(() => {
    let done = false;
    const tick = () => {
      const m = window.__mercIntro;
      if (!done && m && m.clock && m.clock.length === 4) { done = true; const t = performance.now(); while (performance.now() - t < 150) { /* stall */ } }
      if (performance.now() < 6000) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  })();` });
  await p.nav(`${PAGE}?introdebug`);
  await sleep(1200);
  const c = await p.js('window.__mercIntro.clock.slice()');
  const early = [];
  for (let i = 1; i < c.length && c[i] < 0.3; i++) early.push(c[i] - c[i - 1]);
  const step = Math.max(...early);
  check('the clock starts at 0, and a 150 ms stall in the opening moves it on by at most about a frame (≤ 34 ms)', c[0] === 0 && early.length >= 4 && step <= 0.034, show({ first: c.slice(0, 8).map((v) => +v.toFixed(4)), step: +step.toFixed(4) }));
  await p.js('(window.__mercIntro.finish(), true)');
  await done(p, 'clock');
}

async function overflow() {
  const sizes = [[320, 568], [390, 844], [768, 1024], [1024, 768], [1280, 800], [1440, 900], [1920, 1080]];
  for (const [width, height] of sizes) {
    const p = await openPage({ width, height, touch: width < 1024 });
    await p.nav(`${PAGE}?introdebug=hold`);
    const worst = await p.js(`(() => {
      const h = document.documentElement;
      const out = [];
      for (const t of [0, 0.5, 1.02, 1.4, 2.5, 3.8, 4.5, ${END}]) { window.__mercIntro.seek(t); out.push([t, h.scrollWidth - h.clientWidth]); }
      window.__mercIntro.finish();
      out.push(['end', h.scrollWidth - h.clientWidth]);
      return out.filter(([, o]) => o > 0);
    })()`);
    check(`${width}×${height}: no horizontal overflow through the shot and after it`, worst.length === 0, show(worst));
    await done(p, `overflow ${width}`);
  }
}

function cleanup() {
  try { ws && ws.close(); } catch { /* ignore */ }
  try { process.kill(-chrome.pid, 'SIGKILL'); } catch { /* ignore */ }
  rmSync(profile, { recursive: true, force: true });
}
for (const sig of ['SIGINT', 'SIGTERM']) process.on(sig, () => { cleanup(); process.exit(130); });

try {
  const res = await fetch(PAGE).catch(() => null);
  if (!res || !res.ok) throw new Error(`nothing served at ${PAGE} (start a static server over marketing/ first)`);
  await connect();
  scratch = await openPage({ width: 200, height: 200 });
  await firstVisit();
  await oneMerc();
  await skips();
  await endFrames();
  await bypasses();
  await clock();
  await overflow();
  if (scratch) await scratch.close();
  check('no console errors or uncaught exceptions', errors.length === 0, errors.join(' || '));
} catch (err) {
  failures++;
  console.log(`FAIL crashed — ${err.stack || err}`);
} finally {
  cleanup();
}
if (resets) console.log(`note: the local server dropped ${resets} connection(s) (not counted as page errors)`);
console.log(`\n${passes} passed, ${failures} failed`);
process.exit(failures ? 1 : 0);
