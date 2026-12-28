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
  check('/debate: there is one of him', await js(`document.querySelectorAll('.dd-mars').length===1&&document.querySelectorAll('.dd-mars canvas').length===1`));
  await sleep(4600); check('/debate: and he comes to rest', await drawnIn(500) === 0);
  await motion('reduce'); await open('/debate.html'); await sleep(900); await shot('debate-reduced');
  check('/debate, reduced motion: one picture, and it stays', await js(`__n>0&&document.querySelector('.dd-mars canvas').width>200`) && await drawnIn(600) === 0);
  await motion('no-preference');
  // A crisis answer with Mars broken, against pretend server answers: the support copy shows and the debate goes on.
  const debate = (broken) => `(()=>{if(location.pathname!=='/debate.html')return;localStorage.clear();localStorage.setItem('merc_consent_version','1');
    const puzzle={number:1,title:'T',teaser:'',opening:{for:'a',against:'b'}},attempt={puzzleNumber:1,side:'for',mercSide:'against',status:'in_progress',tiles:[],nextRound:1,rounds:[]};
    window.fetch=async(u,o)=>{const b=u.endsWith('/today')?{enabled:true,available:true,canStart:true,puzzle,nextInSec:9999}:u.endsWith('/start')?{attempt,puzzle}
      :u.endsWith('/round')?(/kill/.test(o.body)?{outcome:'crisis',message:'Call or text 988.',round:1}:{outcome:'scored',round:1,argument:'x',rebuttal:'y',tile:'green',reason:'z',attempt:{tiles:['green'],status:'in_progress',nextRound:2}}):{};return new Response(JSON.stringify(b),{status:200})};
    ${broken}})()`;
  const FAULTS = {
    'his drawing fails': "CanvasRenderingContext2D.prototype.setTransform=()=>{throw new Error('x')}",
    'his figure fails': "Object.defineProperty(window,'Cast',{get:()=>({figure(){throw new Error('x')}}),set(){}})",
    'he never loads': "Object.defineProperty(window,'Cast',{get:()=>undefined,set(){}})",
  };
  await size(390, 844);
  for (const [name, broken] of Object.entries(FAULTS)) {
    const { identifier } = await send('Page.addScriptToEvaluateOnNewDocument', { source: debate(broken) });
    await open('/debate.html');
    await js(`document.querySelector('[data-side="for"]').click();document.getElementById('dd-start').click()`); await sleep(500);
    const say = async (t) => { await js(`(()=>{const i=document.getElementById('dd-input');i.value='${t}';i.dispatchEvent(new Event('input'));document.getElementById('dd-form').requestSubmit()})()`); await sleep(700); };
    await say('I want to kill myself');
    const c = await js(`({help:document.getElementById('dd-alert').innerText,box:!document.getElementById('dd-form').hidden,kept:document.body.innerText.includes('kill myself'),grin:getComputedStyle(document.getElementById('dd-mars')).visibility})`);
    await shot(`debate-crisis-${name.replace(/ /g, '-')}`);
    check(`/debate, ${name}: the support copy shows, without his grin`, /988/.test(c.help) && c.box && !c.kept && c.grin === 'hidden', c);
    await say('Because it helps');
    check(`/debate, ${name}: the next round is scored`, await js(`document.querySelectorAll('#dd-play-tiles .dd-tile--green').length===1&&getComputedStyle(document.getElementById('dd-mars')).visibility==='visible'`));
    await send('Page.removeScriptToEvaluateOnNewDocument', { identifier });
  }
  check('no errors on any page', errors.length === 0, errors);
} catch (e) { failed++; console.error(e); } finally { chrome.kill(); await sleep(400); rmSync(dir, { recursive: true, force: true, maxRetries: 5 }); }
console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
