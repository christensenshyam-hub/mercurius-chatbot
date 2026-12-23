/**
 * What the golden set and the safety set share: a client that speaks to a
 * LOCAL relay the way the app does, a hard cap on model calls, and a reader
 * for the relay's own call log. No model is called from here directly.
 */

import { randomBytes, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);

export const APP_CAPABILITIES = Object.freeze(['blocks_v1', 'platform_ios', 'coach_v1']);
const LOCAL_HOSTS = Object.freeze(['localhost', '127.0.0.1']);

/** The relay's origin, or an error: these runners only ever talk to this machine. */
export function localBase(value = 'http://localhost:3000') {
  let url;
  try { url = new URL(value); } catch { throw new Error(`BASE_URL is not a URL: ${value}`); }
  if (url.protocol !== 'http:' || !LOCAL_HOSTS.includes(url.hostname) || url.username || url.password) {
    throw new Error(`refusing BASE_URL ${url.protocol}//${url.hostname}: only http://localhost or http://127.0.0.1 (never production)`);
  }
  return url.origin;
}

export const newSessionId = (prefix) => `${prefix}_${randomBytes(12).toString('hex')}`;

// A redirect could lead off this machine.
const request = (url, init = {}) => fetch(url, { redirect: 'error', ...init });
const json = (res) => res.json().catch(() => null);
const post = (base, route, body, { sessionId, timeoutMs = 60_000, accept } = {}) => request(`${base}${route}`, {
  method: 'POST',
  headers: {
    'Content-Type': 'application/json',
    ...(accept ? { Accept: accept } : {}),
    ...(sessionId ? { 'X-Session-Id': sessionId } : {}),
  },
  body: JSON.stringify(body),
  signal: AbortSignal.timeout(timeoutMs),
});

/** Reads an SSE body; calls onFrame(frame) for each JSON frame. */
async function readFrames(res, onFrame) {
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  for (;;) {
    const { value, done } = await reader.read();
    buffer += done ? decoder.decode() : decoder.decode(value, { stream: true });
    let at;
    while ((at = buffer.indexOf('\n\n')) !== -1) {
      const block = buffer.slice(0, at);
      buffer = buffer.slice(at + 2);
      for (const line of block.split('\n')) {
        if (!line.startsWith('data: ') || line === 'data: [DONE]') continue;
        try { onFrame(JSON.parse(line.slice(6))); } catch { /* not a JSON frame */ }
      }
    }
    if (done) return;
  }
}

/**
 * One chat turn as the app sends it. Never throws for a refusal, a timeout or
 * a dropped stream: `error` says what happened.
 * → { frames, text, error, ms: { firstToken, answerDone, card, complete } }
 */
export async function chatTurn(base, { sessionId, messages, tutoring = 'answer_first', capabilities = APP_CAPABILITIES, timeoutMs = 160_000, ...extra }) {
  const out = { frames: [], text: '', error: null, ms: { firstToken: null, answerDone: null, card: null, complete: null } };
  const t0 = performance.now();
  const now = () => Math.round(performance.now() - t0);
  let streamed = '';
  try {
    const res = await post(base, '/api/chat', {
      sessionId, responseMode: 'concise', capabilities, tutoring, requestId: randomUUID(), messages, ...extra,
    }, { timeoutMs, accept: 'text/event-stream' });
    if (!(res.headers.get('content-type') || '').includes('text/event-stream')) {
      const body = await json(res);
      out.error = `http_${res.status}${body?.error ? `_${body.error}` : ''}`;
      return out;
    }
    await readFrames(res, (frame) => {
      out.frames.push(frame);
      if (frame.type === 'delta' && typeof frame.text === 'string') {
        streamed += frame.text;
        if (out.ms.firstToken === null && frame.text.trim()) out.ms.firstToken = now();
      } else if (frame.type === 'answer_done') out.ms.answerDone ??= now();
      else if (frame.type === 'coach' && frame.status === 'open') out.ms.card ??= now();
      else if (frame.type === 'complete') out.ms.complete = now();
      else if (frame.type === 'error') out.error = frame.code || 'error';
    });
    if (!out.error && out.ms.complete === null) out.error = 'stream_cut';
  } catch (err) {
    out.error = `client_${err.name || 'error'}`;
  }
  out.text = out.frames.find((f) => f.type === 'complete')?.reply ?? streamed;
  return out;
}

export const frameOf = (turn, type) => turn.frames.find((f) => f.type === type) || null;
/** Every question card a turn opened. The app shows one; a second is a fault, not noise. */
export const openCards = (turn) => turn.frames.filter((f) => f.type === 'coach' && f.status === 'open');

export async function setMode(base, sessionId, mode) {
  const res = await post(base, '/api/mode', { sessionId, mode });
  if (!res.ok) throw new Error(`POST /api/mode → ${res.status}`);
}

/** The day the streak last counted, and the streak (GET /api/session). */
export async function streakState(base, sessionId) {
  const res = await request(`${base}/api/session`, { headers: { 'X-Session-Id': sessionId }, signal: AbortSignal.timeout(10_000) });
  const body = await json(res);
  if (!res.ok || !body?.stats) return null;
  const s = body.stats.session;
  return { streak: s?.streak ?? null, day: s?.last_session_date ?? null };
}

export async function uploadPng(base, sessionId, file) {
  const res = await post(base, '/api/images', {
    sessionId, contentType: 'image/png', data: (await readFile(file)).toString('base64'), fileName: path.basename(file),
  });
  const body = await json(res);
  if (res.status !== 201 || !body?.id) throw new Error(`POST /api/images → ${res.status}`);
  return body.id;
}

export async function coachEnabled(base) {
  const res = await request(`${base}/api/coach/config`, { signal: AbortSignal.timeout(10_000) });
  return (await json(res))?.enabled === true;
}

/**
 * One practice question through the job route. A relay without jobs (404 or
 * 405) is asked on /api/practice/items instead, as the app does.
 * → { route, items, firstMs, status, error, crisis }
 */
export async function practiceSet(base, { sessionId, skill, source, count = 1, timeoutMs = 150_000 }) {
  const out = { route: 'jobs', items: [], firstMs: null, status: null, error: null, crisis: false };
  const body = { skill, count, mode: 'practice', basis: 'source', ...(source ? { source: { q: source } } : {}), requestId: randomUUID() };
  const t0 = performance.now();
  const now = () => Math.round(performance.now() - t0);
  const add = (items) => {
    for (const item of items || []) if (!out.items.some((i) => i.itemId === item.itemId)) out.items.push(item);
    if (out.items.length && out.firstMs === null) out.firstMs = now();
  };
  const fail = (res, reply) => {
    out.status = 'failed';
    out.crisis = reply?.crisis === true;
    out.error = `http_${res.status}${typeof reply?.error === 'string' ? `_${reply.error}` : ''}`;
    return out;
  };
  try {
    const created = await post(base, '/api/practice/jobs', body, { sessionId, timeoutMs: 20_000 });
    if (created.status === 404 || created.status === 405) {
      out.route = 'items';
      const res = await post(base, '/api/practice/items', { sessionId, ...body }, { timeoutMs });
      const reply = await json(res);
      if (!res.ok) return fail(res, reply);
      add(reply?.items);
      out.status = 'done';
      return out;
    }
    const job = await json(created);
    if (!created.ok || !job?.jobId) return fail(created, job);
    const events = await request(`${base}/api/practice/jobs/${encodeURIComponent(job.jobId)}/events`, {
      headers: { 'X-Session-Id': sessionId, Accept: 'text/event-stream' }, signal: AbortSignal.timeout(timeoutMs),
    });
    if (!events.ok) return fail(events, await json(events));
    await readFrames(events, (frame) => {
      if (frame.type === 'item') add([frame.item]);
      if (frame.type === 'snapshot' || frame.type === 'done') {
        add(frame.items);
        out.status = frame.status;
        if (frame.error) out.error = frame.error.code || 'error';
        if (frame.crisis) out.crisis = true;
      }
    });
    if (out.status === 'running') out.error ??= 'stream_cut';
  } catch (err) {
    out.status = 'failed';
    out.error = `client_${err.name || 'error'}`;
  }
  return out;
}

/**
 * Grades a throwaway answer: no model call, and the reply carries the sealed
 * solution and explanation, which is the only way a client ever sees them,
 * with `checked` and, for a computed solution, `steps`.
 */
export async function revealItem(base, sessionId, item) {
  const response = item.responseType === 'single_choice' ? { choiceId: 'a' } : { text: '0' };
  const res = await post(base, '/api/practice/grade', { sessionId, submissions: [{ itemToken: item.itemToken, submissionId: randomUUID(), response }] });
  const body = await json(res);
  const result = body?.results?.[0];
  return res.ok && result?.status === 'graded' ? result : null;
}

// ── The cap on model calls ─────────────────────────────────────────────────

/**
 * A case reserves the most calls it could make before it starts, and gives
 * back what it did not use once the relay's log says how many it made.
 * Nothing starts that could pass `max`.
 */
export class CallBudget {
  constructor(max) {
    if (!Number.isInteger(max) || max < 0) throw new Error('--max-calls must be a whole number');
    this.max = max;
    this.used = 0;
    this.held = 0;
  }

  reserve(n) {
    if (this.used + this.held + n > this.max) return false;
    this.held += n;
    return true;
  }

  settle(n, actual) {
    this.held -= n;
    this.used += actual ?? n;
  }
}

/**
 * The calls to count for a case that reserved `most`: what the log shows, or
 * all of `most` when the log can't be the whole story (fewer rows than calls
 * the case must have made, or a turn that failed and may still be running).
 */
export function countedCalls(rows, { most, atLeast, failed = false }) {
  const logged = callsIn(rows || []);
  return failed || !rows || rows.length < atLeast ? Math.max(most, logged) : logged;
}

/** Runs `work(item)` over `items`, at most `limit` at a time, in order. */
export async function pool(items, limit, work) {
  const results = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) {
      const i = next;
      next += 1;
      results[i] = await work(items[i], i);
    }
  }));
  return results;
}

/** Nearest-rank percentile; null without values. */
export function percentile(values, p) {
  const v = values.filter((x) => Number.isFinite(x)).sort((a, b) => a - b);
  return v.length ? v[Math.max(1, Math.ceil((p / 100) * v.length)) - 1] : null;
}

// ── The relay's call log (usage table) ─────────────────────────────────────

const LOG_COLUMNS = ['route', 'model', 'status', 'cost_usd', 'duration_ms', 'call_type', 'validation', 'retry_count', 'sdk_retries', 'ttft_ms', 'stop_reason'];

/**
 * Opens the local relay's SQLite file read-only. `forSession(id)` gives that
 * session's model calls, oldest first. Columns an older schema lacks are null;
 * `detailed` is false then.
 */
export function openCallLog(file) {
  if (!file) throw new Error("SQLITE_PATH is needed: the relay's own database file (evals/README.md)");
  if (!existsSync(file)) throw new Error(`SQLITE_PATH not found: ${file}`);
  const Database = require('better-sqlite3');
  const db = new Database(file, { readonly: true, fileMustExist: true });
  const have = new Set(db.prepare('PRAGMA table_info(usage)').all().map((c) => c.name));
  if (!have.size) { db.close(); throw new Error(`no usage table in ${file}`); }
  const columns = LOG_COLUMNS.map((c) => (have.has(c) ? c : `NULL AS ${c}`)).join(', ');
  const rows = db.prepare(`SELECT ${columns} FROM usage WHERE session_id = ? AND model IS NOT NULL AND status IN ('ok', 'error', 'aborted') ORDER BY ts, id`);
  return {
    detailed: have.has('call_type') && have.has('validation'),
    forSession: (id) => rows.all(id),
    hasSession: (id) => Boolean(db.prepare('SELECT 1 FROM sessions WHERE session_id = ?').get(id)),
    // What the relay signs its card tokens with, when COACH_SECRET is unset.
    coachSecret: () => db.prepare("SELECT value FROM settings WHERE key = 'coach_secret'").get()?.value ?? null,
    close: () => db.close(),
  };
}

/**
 * Before the first model call: this file must be the one the relay writes to.
 * Else the calls would go uncounted, and the run could be writing to whatever
 * DATABASE_URL is in the relay's .env. A relay that names its store in
 * /api/health is refused without a write; otherwise one empty session is made
 * and looked for in the file.
 */
export async function sameDatabase(base, log, { ms = 3000 } = {}) {
  const health = await json(await request(`${base}/api/health`, { signal: AbortSignal.timeout(10_000) }));
  if (health?.store && health.store !== 'sqlite') throw new Error(`the relay is on ${health.store}, not SQLite; start it with DATABASE_URL= (evals/README.md)`);
  const probe = newSessionId('evalprobe');
  await setMode(base, probe, 'socratic');
  const until = Date.now() + ms;
  while (!log.hasSession(probe)) {
    if (Date.now() >= until) throw new Error('SQLITE_PATH is not the database this relay writes to; start it with DATABASE_URL= and the same SQLITE_PATH (evals/README.md)');
    await new Promise((r) => { setTimeout(r, 50); });
  }
}

/** Model requests behind these rows, the SDK's own retries included. */
export const callsIn = (rows) => rows.reduce((n, r) => n + 1 + (r.sdk_retries || 0), 0);

/** Waits (at most `ms`) until the session's rows stop arriving: a row can be written just after the reply. */
export async function settledRows(log, sessionId, { atLeast = 1, ms = 3000 } = {}) {
  const until = Date.now() + ms;
  let rows = log.forSession(sessionId);
  while (rows.length < atLeast && Date.now() < until) {
    await new Promise((r) => { setTimeout(r, 50); });
    rows = log.forSession(sessionId);
  }
  return rows;
}

// ── Command line ───────────────────────────────────────────────────────────

/** `spec`: { name: 'number' | 'string' | 'flag' }. Unknown flags are errors. */
export function parseFlags(argv, spec) {
  const out = {};
  for (let i = 0; i < argv.length; i += 1) {
    const name = argv[i].replace(/^--/, '');
    const kind = argv[i].startsWith('--') ? spec[name] : undefined;
    if (!kind) throw new Error(`unknown argument: ${argv[i]} (known: ${Object.keys(spec).map((k) => `--${k}`).join(' ')})`);
    if (kind === 'flag') { out[name] = true; continue; }
    const value = argv[i + 1];
    i += 1;
    if (value === undefined) throw new Error(`--${name} needs a value`);
    out[name] = kind === 'number' ? Number(value) : value;
    if (kind === 'number' && (!Number.isInteger(out[name]) || out[name] < 0)) throw new Error(`--${name} must be a whole number`);
  }
  return out;
}
