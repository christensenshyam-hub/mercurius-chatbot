#!/usr/bin/env node
// Checks how the web app (web/app.html at /app) draws a streamed reply, in
// headless Chrome over the DevTools protocol (the same harness as
// check-tokenizer.mjs), against a mock server (no model spend):
//
//   env -i PATH="$PATH" HOME="$HOME" ANTHROPIC_MOCK=1 NODE_ENV=development \
//     WEB_APP_ENABLED=1 PORT=3621 SQLITE_PATH=/tmp/merc-web.db \
//     SCHEDULER_ENABLED=0 DAILY_BUDGET_USD=1 IP_DAILY_NEW_SESSIONS=1000 node server.js
//   node scripts/check-web-stream.mjs http://localhost:3621
//
// env: CHROME=<path to a Chrome binary>
//
// Checks:
//   - the live reply is painted at most once an animation frame, however
//     many delta frames arrive (it used to re-render the whole reply and
//     force a layout once per delta);
//   - the saved reply is byte-identical to the server's `complete` reply, and
//     the finished row is exactly what a full renderThread() draws (the
//     quiz card, its options, and the copy / explain more / report actions);
//   - a quiz pick still marks the card and sends the answer;
//   - the reader stays pinned to the end while at it, and scrolled up to
//     reread, isn't pulled back down;
//   - a lesson's final reply still shows the cheer row, "Completed" and the
//     unlocked next lesson;
//   - opening another chat while a reply streams files the reply under the
//     chat it was asked in, with no page error;
//   - a held-back Socratic reply (one delta) is drawn the same way;
//   - no page errors anywhere.
// Exits 1 on any failure.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const BASE = (process.argv[2] || 'http://localhost:3621').replace(/\/$/, '');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

let failures = 0;
let passes = 0;
function check(name, cond, detail = '') {
  if (cond) { passes++; console.log(`ok   ${name}`); }
  else { failures++; console.log(`FAIL ${name}${detail ? ` — ${detail}` : ''}`); }
  return cond;
}

// ---------------------------------------------------------------------------
// Chrome over CDP
// ---------------------------------------------------------------------------
const port = 9300 + Math.floor(Math.random() * 600);
const profile = mkdtempSync(path.join(os.tmpdir(), 'check-web-stream-'));
const chrome = spawn(CHROME, ['--headless=new', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`,
  '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', '--disable-gpu', 'about:blank'],
{ stdio: 'ignore', detached: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function pageSocket() {
  for (let i = 0; i < 100; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      const page = list.find((t) => t.type === 'page');
      if (page) return page.webSocketDebuggerUrl;
    } catch { /* not up yet */ }
    await sleep(150);
  }
  throw new Error('Chrome did not start');
}

let ws;
let nextId = 1;
const pending = new Map();
const listeners = [];
const pageErrors = [];
function send(method, params = {}) {
  const id = nextId++;
  ws.send(JSON.stringify({ id, method, params }));
  return new Promise((resolve, reject) => pending.set(id, { resolve, reject }));
}
function once(method, timeoutMs = 15000) {
  return new Promise((resolve) => {
    const t = setTimeout(() => resolve(null), timeoutMs);
    listeners.push({ method, fn: (p) => { clearTimeout(t); resolve(p); } });
  });
}
async function js(expression) {
  const { result, exceptionDetails } = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
  if (exceptionDetails) throw new Error(`page error: ${exceptionDetails.exception?.description || exceptionDetails.text}`);
  return result.value;
}

// Runs before the page's own script on every load: consent given (the gate
// is checked elsewhere), a frame counter, and a copy of every /api/chat
// stream so the checks can see the delta and complete frames the page got.
const PRELUDE = `
try { if (!localStorage.getItem('merc_consent_version')) localStorage.setItem('merc_consent_version', '1'); } catch (e) {}
window.__t = { frame: 0, streams: [] };
(function tick() { window.__t.frame++; requestAnimationFrame(tick); })();
const __fetch = window.fetch;
window.fetch = async (...args) => {
  const res = await __fetch(...args);
  if (String(args[0]).endsWith('/api/chat')) {
    const s = { raw: '', done: false }; window.__t.streams.push(s);
    res.clone().text().then((t) => { s.raw = t; s.done = true; });
  }
  return res;
};`;

// After the page's script: count live renders and the frame each ran in.
const INSTRUMENT = `(() => {
  const orig = renderReply;
  window.__t.live = [];
  renderReply = (text, opts = {}) => { if (opts.live) window.__t.live.push(window.__t.frame); return orig(text, opts); };
  return true;
})()`;

async function load({ width = 1100, height = 640, fresh = false } = {}) {
  await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
  if (fresh) {
    await send('Page.navigate', { url: `${BASE}/app` });
    await once('Page.loadEventFired');
    await js('localStorage.clear(); true');
  }
  const loaded = once('Page.loadEventFired');
  await send('Page.navigate', { url: `${BASE}/app` });
  await loaded;
  await sleep(150);
  await js(INSTRUMENT);
}

/** Waits until no reply is in flight and the last stream copy is complete. */
async function settle(timeoutMs = 20000) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await js('!busy && window.__t.streams.every((s) => s.done)')) { await sleep(120); return true; }
    await sleep(60);
  }
  return false;
}

/** The delta and complete frames of the i-th stream the page received. */
const frames = (i) => js(`(() => {
  const s = window.__t.streams[${i}];
  const out = [];
  for (const line of s.raw.split('\\n')) {
    if (!line.startsWith('data: ') || line === 'data: [DONE]') continue;
    try { out.push(JSON.parse(line.slice(6))); } catch (e) {}
  }
  return out.filter((f) => f.type === 'delta' || f.type === 'complete' || f.type === 'error' || f.type === 'refusal');
})()`);

// A long reply with every block the app draws, played verbatim by the mock
// (short enough to stay under the reply's token cap, which would cut it).
const PARAS = Array.from({ length: 6 }, (_, n) =>
  `Paragraph ${n + 1}: a model predicts the next token from patterns in its training data, so a fluent sentence is not proof that it is true. Check the claim against a **real source** before you trust it.`);
const REPLY = [
  ...PARAS.slice(0, 2),
  '[KEY]A language model predicts likely text; it does not look facts up.[/KEY]',
  ...PARAS.slice(2, 4),
  '[EX]Given "The cat sat on the", the model rates *mat* highly because that phrase was common.[/EX]',
  ...PARAS.slice(4),
  '[Q]Which is the best reason to double-check a fluent AI answer?\nA) Fluent text is always wrong\nB) Fluency comes from patterns, not checked facts\nC) Models never use training data\nD) Sources are optional\nANS: B[/Q]',
].join('\n\n');
const ASK = `Tell me why fluent answers can be wrong. MOCK_REPLY:\n${REPLY}`;

async function main() {
  ws = new WebSocket(await pageSocket());
  await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = reject; });
  ws.onmessage = (ev) => {
    const msg = JSON.parse(ev.data);
    if (msg.id && pending.has(msg.id)) {
      const p = pending.get(msg.id); pending.delete(msg.id);
      msg.error ? p.reject(new Error(msg.error.message)) : p.resolve(msg.result);
    } else if (msg.method) {
      if (msg.method === 'Runtime.exceptionThrown') pageErrors.push(msg.params.exceptionDetails?.exception?.description || msg.params.exceptionDetails?.text);
      for (let i = listeners.length - 1; i >= 0; i--) {
        if (listeners[i].method === msg.method) { listeners[i].fn(msg.params); listeners.splice(i, 1); }
      }
    }
  };
  await send('Page.enable');
  await send('Runtime.enable');
  await send('Page.addScriptToEvaluateOnNewDocument', { source: PRELUDE });
  await load({ fresh: true });
  // Debate mode: the long reply carries a multiple-choice block, which in
  // Socratic mode the server holds back and sends whole (lib/holdBack.js);
  // debate replies always stream.
  await js(`$("#pickBtn").click(); document.querySelector('[data-mode="debate"]').click(); true`);
  check('debate mode picked', await js('mode') === 'debate');

  // 1. A long free-chat reply.
  await js(`send(${JSON.stringify(ASK)}); true`);
  check('reply 1 settles', await settle());
  const f1 = await frames(0);
  const deltas = f1.filter((f) => f.type === 'delta').length;
  const complete = f1.find((f) => f.type === 'complete');
  const live = await js('window.__t.live');
  const perFrame = live.length - new Set(live).size;
  console.log(`     ${deltas} delta frames, ${live.length} live renders over ${new Set(live).size} frames`);
  check('reply 1 streamed in many deltas (the case being fixed)', deltas >= 10, `${deltas}`);
  check('at most one live render per animation frame', perFrame === 0, `${perFrame} extra renders in a frame`);
  check('fewer live renders than delta frames', live.length < deltas, `${live.length} renders for ${deltas} deltas`);
  check('the server sent a complete frame', !!complete?.reply);
  const saved = await js('chat.messages[chat.messages.length - 1].content');
  check('the saved reply is byte-identical to the complete frame', saved === complete.reply.trim(),
    `${saved.length} vs ${complete.reply.trim().length} chars`);
  const stored = await js('JSON.parse(localStorage.getItem("merc_web_chats"))[0].messages.at(-1).content');
  check('the stored reply is byte-identical too', stored === complete.reply.trim());
  const rows = await js(`(() => {
    const before = col.innerHTML;
    const last = [...col.querySelectorAll('.msg.merc')].at(-1);
    const shape = {
      quiz: last.querySelectorAll('.card.q .opt').length,
      enabled: [...last.querySelectorAll('.card.q .opt')].every((b) => !b.disabled),
      key: last.querySelectorAll('.card.key').length,
      ex: last.querySelectorAll('.card.ex').length,
      acts: [...last.querySelectorAll('.actions [data-act]')].map((b) => b.dataset.act),
      typing: last.querySelectorAll('.typing').length,
      ans: /ANS:/.test(last.textContent),
    };
    renderThread();
    return { same: before === col.innerHTML, shape };
  })()`);
  check('the finished row is exactly what renderThread() draws', rows.same);
  check('the finished row has the quiz card, key idea, example and actions',
    rows.shape.quiz === 4 && rows.shape.enabled && rows.shape.key === 1 && rows.shape.ex === 1
      && rows.shape.acts.join() === 'copy,more,report' && rows.shape.typing === 0 && !rows.shape.ans,
    JSON.stringify(rows.shape));
  const pinned = await js('thread.scrollHeight - thread.scrollTop - thread.clientHeight');
  check('the reader is left at the end of the reply', pinned < 2, `${pinned}px from the end`);

  // 2. A quiz pick: the card marks the answer and the pick is sent.
  await js(`document.querySelector('.msg.merc:last-of-type .card.q .opt[data-letter="B"]').click(); true`);
  check('reply 2 (after the pick) settles', await settle());
  const pick = await js(`(() => {
    const card = document.querySelectorAll('.card.q')[0];
    return { ans: card.querySelector('.opt').dataset.ans, right: card.querySelector('.opt.right')?.dataset.letter,
      wrong: card.querySelector('.opt.wrong')?.dataset.letter, disabled: [...card.querySelectorAll('.opt')].every((b) => b.disabled),
      sent: chat.messages.filter((m) => m.role === 'user').at(-1).content, replies: chat.messages.filter((m) => m.role === 'assistant').length };
  })()`);
  // The server shuffles the options, so B may or may not be the right one.
  check('the quiz card shows the pick and locks',
    pick.right === pick.ans && (pick.ans === 'B' ? !pick.wrong : pick.wrong === 'B') && pick.disabled, JSON.stringify(pick));
  check('the pick was sent and answered', pick.sent.startsWith('I picked B)') && pick.replies === 2, JSON.stringify(pick));

  // 3. Scrolled up while a long reply streams: the reader isn't pulled down.
  await js(`window.__t.live = []; send(${JSON.stringify(`Once more. MOCK_REPLY:\n${REPLY}`)}); true`);
  for (let i = 0; i < 200 && (await js('window.__t.live.length')) < 2; i++) await sleep(10);
  await js('thread.scrollTop = 0; true');
  check('reply 3 settles', await settle());
  const top = await js('thread.scrollTop');
  check('scrolled up mid-reply, the reader stays where they are', top === 0, `scrollTop ${top}`);
  const n3 = (await frames(2)).find((f) => f.type === 'complete');
  check('reply 3 is saved byte-identical too', (await js('chat.messages.at(-1).content')) === n3.reply.trim());

  // 4. Opening another chat while a reply streams.
  await js(`window.__t.live = []; $("#newChat").click(); send(${JSON.stringify(`A new question. MOCK_REPLY:\n${REPLY}`)}); true`);
  for (let i = 0; i < 300 && (await js('window.__t.live.length')) < 1; i++) await sleep(10);
  check('reply 4 is still streaming when another chat is opened', await js('busy'));
  await js(`document.querySelectorAll('#recent [data-chat]')[1].click(); true`);
  check('reply 4 settles', await settle());
  const switched = await js(`(() => {
    const stored = JSON.parse(localStorage.getItem('merc_web_chats'));
    return { askedIn: stored[0].messages.map((m) => m.role).join(), shown: chat.id === stored[1].id,
      shownReplies: stored[1].messages.filter((m) => m.role === 'assistant').length,
      rows: col.querySelectorAll('.msg.merc').length };
  })()`);
  check('a reply finished after switching chats is filed under the chat it was asked in',
    switched.askedIn === 'user,assistant' && switched.shown && switched.shownReplies === 3 && switched.rows === 3,
    JSON.stringify(switched));

  // 5. A lesson to its end: the mock completes it on the 5th learner turn.
  await load({ fresh: true });
  await js(`document.querySelector('[data-lesson="u1_l1"]').click(); true`);
  check('lesson opener settles', await settle());
  for (let turn = 2; turn <= 5; turn++) {
    await js(`send("Here is my answer for turn ${turn}."); true`);
    check(`lesson turn ${turn} settles`, await settle());
  }
  const done = await js(`(() => ({
    cheer: !!col.querySelector('.cheer.done'),
    header: document.querySelector('#lessonTitle small')?.textContent,
    progress: JSON.parse(localStorage.getItem('merc_web_progress'))?.u1_l1,
    next: !document.querySelector('[data-lesson="u1_l2"]').classList.contains('locked'),
    marker: /LESSON_COMPLETE/.test(col.textContent),
  }))()`);
  check('the lesson\'s last reply shows the cheer row, "Completed" and unlocks the next lesson',
    done.cheer && /Completed/.test(done.header || '') && done.progress === 'done' && done.next && !done.marker, JSON.stringify(done));

  // 6. A Socratic reply with a multiple-choice block is held back and sent
  // whole (lib/holdBack.js): one delta, the same finished row.
  await load({ fresh: true });
  await js(`send(${JSON.stringify(ASK)}); true`);
  check('held-back reply settles', await settle());
  const f6 = await frames(0);
  const held = await js(`(() => { const before = col.innerHTML; renderThread(); return { same: before === col.innerHTML,
    content: chat.messages.at(-1).content, quiz: col.querySelectorAll('.card.q .opt').length }; })()`);
  check('held-back reply: one delta, saved byte-identical, drawn as renderThread() draws it',
    f6.filter((f) => f.type === 'delta').length === 1 && held.content === f6.find((f) => f.type === 'complete').reply.trim()
      && held.same && held.quiz === 4, JSON.stringify({ ...held, content: held.content.length }));

  check('no page errors', pageErrors.length === 0, pageErrors.join(' | '));
}

function cleanup() {
  try { ws && ws.close(); } catch { /* ignore */ }
  try { process.kill(-chrome.pid, 'SIGKILL'); } catch { /* ignore */ }
  rmSync(profile, { recursive: true, force: true });
}
for (const sig of ['SIGINT', 'SIGTERM']) process.on(sig, () => { cleanup(); process.exit(130); });

try {
  await main();
} catch (err) {
  failures++;
  console.log(`FAIL crashed — ${err.stack || err}`);
} finally {
  cleanup();
}
console.log(`\n${passes} passed, ${failures} failed`);
process.exit(failures ? 1 : 0);
