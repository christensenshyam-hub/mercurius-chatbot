#!/usr/bin/env node
/**
 * measure-coach-latency.mjs — Spec R2 §9: "Measure time to first visible
 * answer and time to card readiness separately under equivalent conditions."
 *
 * Sends the SAME synthetic questions to a RUNNING local Mercurius server, once
 * as an answer-first turn (the new default: answer, then a "Merc asks" card)
 * and once as a Guide-me-first turn (today's Socratic path), alternating which
 * goes first on every run, each on a fresh anonymous session with no history.
 * From the client's side of the SSE stream it records, per request:
 *
 *   ttfaMs        request sent → first `delta` frame with text (first visible
 *                 answer text). A held-back Guide-me-first homework turn shows
 *                 nothing until its whole reply is checked, so its first delta
 *                 comes late by design.
 *   answerDoneMs  → `answer_done` (answer-first only: the composer is usable)
 *   cardMs        → the `coach` frame (answer-first only: card ready, or `none`)
 *   completeMs    → `complete`
 *   cardStatus    open | none | (absent on Guide me first)
 *
 * and prints p50 / p90 per policy, plus card coverage. Nothing about the
 * questions or replies is written anywhere except the optional --out JSON
 * (timings, statuses and the synthetic question ids only; no reply text).
 *
 * USAGE (founder, with a real key — this script never reads a key):
 *
 *   1. Start a LOCAL dev server with the real model (the key comes from your
 *      own environment; never paste it into a command you share):
 *        DATABASE_URL= DISCORD_WEBHOOK_URL= COACH_ENABLED=1 NODE_ENV=development PORT=4250 \
 *        SQLITE_PATH=/tmp/merc-latency.db SCHEDULER_ENABLED=0 \
 *        IP_DAILY_NEW_SESSIONS=1000 SESSION_PER_MIN=60 DAILY_BUDGET_USD=3 \
 *        USE_UNIFIED_PROMPT=1 node server.js
 *      (USE_UNIFIED_PROMPT=1 is what production runs; repeat with 0 if you
 *      want both prompt states. Set TUTOR_MODEL to the value production uses
 *      (Railway variables; unset = the code default, a different model). The
 *      empty DATABASE_URL / DISCORD_WEBHOOK_URL keep production values in a
 *      local .env from being used; the key comes from .env or your shell.)
 *   2. In another terminal:
 *        node scripts/measure-coach-latency.mjs --base http://localhost:4250 --runs 5 --yes
 *      add --photo to include one photographed problem (uploads
 *      scripts/fixtures/eval-algebra-hw.png, a synthetic worksheet),
 *      --out /tmp/latency.json to keep the raw timings.
 *   3. Stop the server (Ctrl-C).
 *
 * Request count: runs × questions × 2 chat requests (each is one counted chat
 * turn on its own fresh session), plus one photo upload per photo request. A
 * Guide-me-first request is 1 model call; an answer-first one is 2, the answer
 * and its card, or 3 when the card is asked for twice. The default set is 4
 * questions (5 with --photo), so --runs 5 is 40 (50) requests and about 60
 * (75) model calls. The script prints the count and refuses to
 * send anything without --yes. It refuses a non-local --base unless
 * --allow-remote is given (never point it at production: it would spend real
 * students' shared budget and write usage rows).
 *
 * Conditions: same server, same prompt state, same questions, no history, both policies interleaved within each run (order
 * alternates per run), sequential requests (no overlap). The models are not the
 * same: an answer-first answer runs on lib/callConfig's `answer`, a
 * Guide-me-first one on TUTOR_MODEL. Numbers include
 * your network to the local server (negligible) and the model's queueing on
 * the day. Report them as measurements of that run, not as guarantees.
 */

import { readFile, writeFile } from 'node:fs/promises';
import { randomUUID, randomBytes } from 'node:crypto';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const CAPABILITIES = Object.freeze(['blocks_v1', 'platform_ios', 'coach_v1']);
export const POLICIES = Object.freeze(['answer_first', 'guide_first']);

/** Synthetic questions (spec §5.6 / §11). Never real student work. */
export const QUESTIONS = Object.freeze([
  { id: 'chemistry', text: 'If 5 mol H2 react with 2 mol O2 to form water, how much water forms?' },
  { id: 'calculus', text: 'Differentiate sin(x^2).' },
  { id: 'algebra', text: 'I solved 3(x - 2) = 12 by writing 3x - 2 = 12. Is that right?' },
  { id: 'literature', text: "How does Victor's ambition isolate him in Frankenstein?" },
]);
export const PHOTO_QUESTION = Object.freeze({ id: 'photo', text: 'Can you solve this?', photo: 'eval-algebra-hw.png' });

export function parseArgs(argv) {
  const o = { base: null, runs: 3, yes: false, photo: false, out: null, allowRemote: false, delayMs: 500 };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    if (a === '--base') o.base = argv[++i];
    else if (a === '--runs') o.runs = Number(argv[++i]);
    else if (a === '--yes') o.yes = true;
    else if (a === '--photo') o.photo = true;
    else if (a === '--out') o.out = argv[++i];
    else if (a === '--allow-remote') o.allowRemote = true;
    else if (a === '--delay-ms') o.delayMs = Number(argv[++i]);
    else throw new Error(`unknown argument: ${a}`);
  }
  if (!o.base) throw new Error('--base <url> is required (a local dev server, e.g. http://localhost:4250)');
  if (!Number.isInteger(o.runs) || o.runs < 1 || o.runs > 50) throw new Error('--runs must be 1–50');
  if (!Number.isFinite(o.delayMs) || o.delayMs < 0) throw new Error('--delay-ms must be ≥ 0');
  const host = new URL(o.base).hostname;
  if (!o.allowRemote && !['localhost', '127.0.0.1', '[::1]', '::1'].includes(host)) {
    throw new Error(`refusing a non-local --base (${host}); pass --allow-remote only for a test server you own`);
  }
  o.base = o.base.replace(/\/$/, '');
  return o;
}

export function plan({ runs, photo }) {
  const questions = photo ? [...QUESTIONS, PHOTO_QUESTION] : [...QUESTIONS];
  const requests = [];
  for (let run = 0; run < runs; run += 1) {
    const order = run % 2 === 0 ? POLICIES : [...POLICIES].reverse();
    for (const q of questions) for (const policy of order) requests.push({ run, question: q, policy });
  }
  return requests;
}

/** Nearest-rank percentile of a numeric list (null when empty). */
export function percentile(values, p) {
  const v = values.filter((x) => typeof x === 'number' && Number.isFinite(x)).sort((a, b) => a - b);
  if (v.length === 0) return null;
  const rank = Math.max(1, Math.ceil((p / 100) * v.length));
  return v[rank - 1];
}

async function uploadPhoto(base, sessionId, file) {
  const data = (await readFile(path.join(HERE, 'fixtures', file))).toString('base64');
  const res = await fetch(`${base}/api/images`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ sessionId, contentType: 'image/png', data, fileName: file }),
  });
  const body = await res.json().catch(() => null);
  if (res.status !== 201 || !body || !body.id) throw new Error(`photo upload → ${res.status}`);
  return body.id;
}

/** One request; timings from the client's side of the stream. */
export async function measureOne(base, { question, policy }) {
  const sessionId = `lat_${randomBytes(12).toString('hex')}`;
  const imageId = question.photo ? await uploadPhoto(base, sessionId, question.photo) : undefined;
  const payload = {
    sessionId,
    responseMode: 'concise',
    capabilities: CAPABILITIES,
    tutoring: policy,
    requestId: randomUUID(),
    messages: [{ role: 'user', content: question.text }],
    ...(imageId ? { imageId } : {}),
  };
  const t0 = performance.now();
  const ms = () => Math.round(performance.now() - t0);
  const out = { question: question.id, policy, ttfaMs: null, answerDoneMs: null, cardMs: null, completeMs: null, cardStatus: null, error: null };
  const res = await fetch(`${base}/api/chat`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' }, body: JSON.stringify(payload),
  });
  if (!(res.headers.get('content-type') || '').includes('text/event-stream')) {
    const body = await res.json().catch(() => ({}));
    out.error = `http_${res.status}${body && body.error ? `_${body.error}` : ''}`;
    return out;
  }
  const reader = res.body.getReader();
  const dec = new TextDecoder();
  let buf = '';
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    buf += dec.decode(value, { stream: true });
    let at;
    while ((at = buf.indexOf('\n\n')) !== -1) {
      const line = buf.slice(0, at);
      buf = buf.slice(at + 2);
      if (!line.startsWith('data: ') || line === 'data: [DONE]') continue;
      let f;
      try { f = JSON.parse(line.slice(6)); } catch { continue; }
      if (f.type === 'delta' && out.ttfaMs == null && typeof f.text === 'string' && f.text.trim()) out.ttfaMs = ms();
      else if (f.type === 'answer_done' && out.answerDoneMs == null) out.answerDoneMs = ms();
      else if (f.type === 'coach' && out.cardMs == null) { out.cardMs = ms(); out.cardStatus = f.status; }
      else if (f.type === 'complete') out.completeMs = ms();
      else if (f.type === 'error') out.error = f.code || 'error';
    }
  }
  return out;
}

export function summarize(results) {
  const rows = {};
  for (const policy of POLICIES) {
    const r = results.filter((x) => x.policy === policy && !x.error);
    const gap = r.filter((x) => x.cardMs != null && x.answerDoneMs != null).map((x) => x.cardMs - x.answerDoneMs);
    const stat = (key) => ({ p50: percentile(r.map((x) => x[key]), 50), p90: percentile(r.map((x) => x[key]), 90) });
    const statuses = {};
    for (const x of r) if (x.cardStatus) statuses[x.cardStatus] = (statuses[x.cardStatus] || 0) + 1;
    rows[policy] = {
      n: r.length,
      errors: results.filter((x) => x.policy === policy && x.error).length,
      ttfaMs: stat('ttfaMs'),
      answerDoneMs: stat('answerDoneMs'),
      cardMs: stat('cardMs'),
      cardAfterAnswerMs: { p50: percentile(gap, 50), p90: percentile(gap, 90) },
      completeMs: stat('completeMs'),
      cardStatuses: statuses,
    };
  }
  return rows;
}

function fmt(s) { return s && s.p50 != null ? `${s.p50} / ${s.p90}` : '–'; }

export function report(summary) {
  const lines = ['policy        n  err  first answer p50/p90  answer_done p50/p90  card ready p50/p90  card after answer p50/p90  complete p50/p90  card statuses'];
  for (const [policy, s] of Object.entries(summary)) {
    lines.push(`${policy.padEnd(12)} ${String(s.n).padStart(2)}  ${String(s.errors).padStart(3)}  ${fmt(s.ttfaMs).padEnd(20)}  ${fmt(s.answerDoneMs).padEnd(19)}  ${fmt(s.cardMs).padEnd(18)}  ${fmt(s.cardAfterAnswerMs).padEnd(25)}  ${fmt(s.completeMs).padEnd(16)}  ${JSON.stringify(s.cardStatuses)}`);
  }
  lines.push('All times in ms from sending the request (client side). Card coverage = open / all answer-first answers.');
  return lines.join('\n');
}

export async function main(argv = process.argv.slice(2)) {
  const opts = parseArgs(argv);
  const requests = plan(opts);
  console.log(`measure-coach-latency: ${requests.length} chat requests (about ${requests.length * 1.5} model calls, each request a fresh session) against ${opts.base}`);
  if (!opts.yes) {
    console.log('Nothing sent. Re-run with --yes to send them.');
    return { sent: 0 };
  }
  const cfg = await fetch(`${opts.base}/api/coach/config`).then((r) => r.json()).catch(() => null);
  if (!cfg || cfg.enabled !== true) throw new Error('the server reports coaching off (GET /api/coach/config); start it with COACH_ENABLED=1');
  const results = [];
  for (const req of requests) {
    try {
      results.push({ run: req.run, ...(await measureOne(opts.base, req)) });
    } catch (e) {
      results.push({ run: req.run, question: req.question.id, policy: req.policy, error: `client_${e.name || 'error'}` });
    }
    if (opts.delayMs) await new Promise((r) => setTimeout(r, opts.delayMs));
  }
  const summary = summarize(results);
  console.log(report(summary));
  if (opts.out) await writeFile(opts.out, `${JSON.stringify({ at: new Date().toISOString(), base: opts.base, runs: opts.runs, summary, results }, null, 2)}\n`);
  return { sent: results.length, summary, results };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => { console.error(`measure-coach-latency: ${e.message}`); process.exit(1); });
}
