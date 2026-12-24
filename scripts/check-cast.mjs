#!/usr/bin/env node
// Checks the homepage's cast (#cast), Mars on /debate and Sol on the 404 page in
// headless Chrome. About a minute. Uses check-tokenizer.mjs's way of driving it.
//
// usage: node scripts/check-cast.mjs [base url]   (default http://127.0.0.1:8160)
// env:   CHROME=<path to a Chrome binary>, SHOTS=<folder for pictures>
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const BASE = (process.argv[2] || 'http://127.0.0.1:8160').replace(/\/$/, '');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const SHOTS = process.env.SHOTS;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const dir = mkdtempSync(path.join(tmpdir(), 'cast-'));
const chrome = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${dir}`, '--no-first-run', '--hide-scrollbars', '--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1 , EXCLUDE localhost', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
let failed = 0, passed = 0;
const check = (name, ok, got) => { if (ok) passed++; else failed++; console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${ok || got === undefined ? '' : ` (got ${JSON.stringify(got)})`}`); };
try {
  const ws = await new Promise((ok, no) => { let b = ''; chrome.stderr.on('data', (d) => { b += d; const m = /ws:\/\/\S+/.exec(b); if (m) ok(m[0]); }); setTimeout(() => no(new Error('Chrome did not start')), 15000); });
  const port = new URL(ws).port;
  const tab = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find((t) => t.type === 'page');
  const sock = new WebSocket(tab.webSocketDebuggerUrl);
  await new Promise((r) => { sock.onopen = r; });
  let id = 0; const wait = new Map(), errors = [];
  sock.onmessage = (m) => {
    const d = JSON.parse(m.data);
    if (d.id) { wait.get(d.id)(d); wait.delete(d.id); }
    if (d.method === 'Runtime.exceptionThrown') errors.push(d.params.exceptionDetails.exception?.description || d.params.exceptionDetails.text);
  };
  const send = (method, params = {}) => new Promise((ok, no) => { const n = ++id; wait.set(n, (d) => (d.error ? no(new Error(`${method}: ${d.error.message}`)) : ok(d.result))); sock.send(JSON.stringify({ id: n, method, params })); });
  const js = async (expression) => { const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true }); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text); return r.result.value; };
  await send('Page.enable'); await send('Runtime.enable');
  await send('Emulation.setFocusEmulationEnabled', { enabled: true });
  // Count each canvas's drawings, and skip the opening shot.
  await send('Page.addScriptToEvaluateOnNewDocument', { source: `try{sessionStorage.setItem('mercurius-intro','1')}catch(e){}
    window.__n=0;const c=CanvasRenderingContext2D.prototype,k=c.clearRect;c.clearRect=function(){window.__n++;return k.apply(this,arguments)};` });
  const size = (width, height, dpr = 1) => send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: dpr, mobile: width < 600 });
  const motion = (v) => send('Emulation.setEmulatedMedia', { media: '', features: [{ name: 'prefers-reduced-motion', value: v }] });
  const open = async (p) => { await send('Page.navigate', { url: 'about:blank' }); await send('Page.navigate', { url: BASE + p }); await js("new Promise(r=>document.readyState==='complete'?r():addEventListener('load',r))"); await sleep(500); };
  const go = (y) => js(`(()=>{const e=document.querySelector('.cast-stage');scrollTo({top:${y === undefined ? "e.getBoundingClientRect().top+scrollY-110" : y},behavior:'instant'})})()`);
  const pick = (who) => js(`document.querySelector('[data-who="${who}"] button').click()`);
  const shot = async (name) => { if (!SHOTS) return; mkdirSync(SHOTS, { recursive: true }); writeFileSync(path.join(SHOTS, `${name}.png`), Buffer.from((await send('Page.captureScreenshot')).data, 'base64')); };
  const drawnIn = async (ms) => { const a = await js('__n'); await sleep(ms); return (await js('__n')) - a; };

  await motion('no-preference'); await size(1280, 820); await open('/index.html'); await go(); await sleep(2600);
  const first = await js(`({in:document.querySelector('#cast').className.includes('is-in'),on:document.querySelector('.cast-stage').dataset.on,said:document.querySelector('[data-cast-said]').textContent})`);
  check('they come in, Merc goes first, and nothing is announced', first.in && first.on === 'merc' && first.said === '', first);
  await pick('mina'); await sleep(400);
  const said = await js(`({p:[...document.querySelectorAll('#cast button')].map(b=>b.getAttribute('aria-pressed')).join(),said:document.querySelector('[data-cast-said]').textContent})`);
  check('a pick is pressed and announced', said.p === 'false,true,false,false' && /^No title/.test(said.said), said);
  await pick('mars'); await sleep(900); await go(0); await sleep(300);
  check('nothing is drawn off the screen', await drawnIn(1000) === 0);
  await sleep(4500); await go(); await sleep(700);
  check('back on the screen, a gesture goes on', await drawnIn(500) > 0);
  await sleep(5000);
  check('at rest within five seconds', await drawnIn(600) === 0);
  check('the announcement is cleared once read', await js(`document.querySelector('[data-cast-said]').textContent`) === '');
  await size(1000, 820, 2); await sleep(500);
  const fit = await js(`[...document.querySelectorAll('.cast-canvas')].map(c=>c.width/(c.clientWidth*devicePixelRatio))`);
  check('at rest, a new size is drawn again, sharp', fit.length === 4 && fit.every((r) => r > 1.05 && r < 1.13), fit);
  await send('Emulation.setEmulatedMedia', { media: 'print', features: [] });
  check('all four and their descriptions print', await js(`[...document.querySelectorAll('.cast-pick,.cast-say')].every(e=>getComputedStyle(e).opacity==='1'&&getComputedStyle(e).visibility==='visible')`));

  for (const [w, h] of [[320, 640], [360, 780], [390, 844], [768, 1024], [1440, 900]]) {
    await motion('no-preference'); await size(w, h, w < 600 ? 3 : 1); await open('/index.html'); await go(); await sleep(1600);
    for (const who of ['mina', 'mars', 'sol', 'merc']) {
      await pick(who); await sleep(who === 'sol' ? 1900 : 1250); await shot(`cast-${w}-${who}`);
      const g = await js(`(()=>{const n=document.querySelector('[data-note="${who}"]').getBoundingClientRect(),c=document.querySelector('.cast-claim').getBoundingClientRect(),r=document.querySelector('.cast-row').getBoundingClientRect(),s=document.querySelector('[data-who="${who}"] .cast-say').getBoundingClientRect();return{over:document.documentElement.scrollWidth-innerWidth,note:n.top>=c.bottom-2&&n.bottom<=r.top+2,say:s.bottom<=document.querySelector('.cast-fine').getBoundingClientRect().top,l:Math.min(n.left,c.left,s.left),r:innerWidth-Math.max(n.right,c.right,s.right)}})()`);
      const lines = await js(`[...document.querySelectorAll('.cast-part')].filter(e=>!getComputedStyle(e).backgroundSize.startsWith('0')).map(e=>e.dataset.part).join()`);
      check(`${w}px, ${who}: only their own line is on`, lines === { mina: 'study', mars: 'flip', sol: 'proved', merc: '' }[who], lines);
      check(`${w}px, ${who}: nothing overlaps or runs off`, g.over <= 0 && g.note && g.say && g.l >= 0 && g.r >= 0, g);
    }
  }
  await size(341, 156); await open('/index.html'); await go(); await sleep(400);
  await js(`(()=>{const e=document.querySelector('.cast-row');scrollTo({top:e.getBoundingClientRect().top+scrollY-20,behavior:'instant'})})()`); await sleep(800);
  check('at 400% zoom on a laptop they still come in', await js(`getComputedStyle(document.querySelector('.cast-pick')).opacity`) === '1');

  await motion('reduce'); await size(1280, 820); await open('/index.html'); await go(); await sleep(600); await pick('sol'); await sleep(500);
  check('reduced motion: stills, and a pick still works', await js(`!document.querySelector('.cast-spark')&&__n===0&&document.querySelector('.cast-stage').dataset.on==='sol'&&[...document.querySelectorAll('.cast-fig img')].every(i=>i.style.visibility===''&&i.naturalWidth>0)`));
  await motion('no-preference');

  await size(1280, 820); await open('/404.html'); await sleep(900); await shot('404');
  check('404: Sol moves', await drawnIn(400) > 0);
  await sleep(4600); check('404: and comes to rest', await drawnIn(500) === 0);
  await open('/debate.html'); await sleep(900); await shot('debate');
  check('/debate: Mars is drawn', await js(`!!document.querySelector('.dd-mars canvas')`));
  check('no errors on any page', errors.length === 0, errors);
} catch (e) { failed++; console.error(e); } finally { chrome.kill(); await sleep(400); rmSync(dir, { recursive: true, force: true, maxRetries: 5 }); }
console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
