#!/usr/bin/env node
/**
 * call-stats.mjs: how each kind of model call is doing, from the usage
 * ledger (docs/r2-fixes/CALL_LOG.md). Read-only: it opens the SQLite file
 * read-only, or runs one READ ONLY transaction on Postgres, and prints
 * counts, times, tokens and dollars. Never an id, a hash or any text.
 *
 *   npm run calls:stats                          SQLITE_PATH, else mercurius.db
 *   npm run calls:stats -- --since 24h --json
 *   DATABASE_URL=… npm run calls:stats -- --postgres
 *
 *   --since <when>  30m, 24h, 7d, a date (2026-12-22, UTC) or time, or "all".
 *                   Default 7d.
 *   --json          the same numbers as JSON.
 *   --postgres      read DATABASE_URL. Without this flag DATABASE_URL is
 *                   ignored, so a stray variable never points it at a server.
 *
 * Rows: model calls only. Refused turns, photo uploads, network counts and
 * the cost of erased sessions are not calls. Calls are grouped by call_type; a lesson turn's answer is
 * "answer (lesson)", and a row from before the column is "(unlabelled)".
 *
 * A FAILURE is any of:
 *   - status is not ok (an error, or a deadline of ours: error_kind timeout);
 *   - stop_reason is max_tokens or refusal (not on prewarm, which asks for
 *     one token on purpose);
 *   - a failing validation: any code but ok, none, short, crisis,
 *     no_misconception, reply_* and unaudited_* (lib/callLog validationPassed).
 * A client_abort (the student pressed Stop or left) is not a failure, and
 * such calls are left out of the rate's total and of the total-time
 * percentiles. Percentiles are nearest-rank, over the calls that have the
 * number. "ttft" is from sending the request to the API's first text, on
 * streamed calls. "Retried" counts calls with retry_count above 0 (our own
 * retries). "SDK retried" counts calls the SDK sent again by itself
 * (sdk_retries above 0): their times include the failed tries and the waits.
 *
 * Cost per session sums a session's calls in the window. A session is its
 * session id, else its device hash; a call with neither (a prewarm, or one
 * whose session was erased) counts only in the totals.
 */

import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const callLog = require('../lib/callLog');
const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');

const NOT_CALLS = new Set(['image', 'session', 'report', 'erased', 'debate_web_start']);
const DEFAULT_SINCE = '7d';

/** A finite number, or null (Postgres returns BIGINT as a string). */
function num(v) {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

/** Nearest-rank percentile (p in 0..1) of the numbers in `values`; null when there are none. */
export function percentile(values, p) {
  const sorted = values.map(num).filter((v) => v !== null).sort((a, b) => a - b);
  if (!sorted.length) return null;
  return sorted[Math.min(sorted.length, Math.max(1, Math.ceil(p * sorted.length))) - 1];
}

const spread = (values) => ({
  n: values.map(num).filter((v) => v !== null).length,
  p50: percentile(values, 0.5),
  p95: percentile(values, 0.95),
});

export function isModelCall(row) {
  return row.status !== 'refused' && !NOT_CALLS.has(row.kind);
}

export function isClientAbort(row) {
  return row.status === 'aborted' && row.error_kind === 'client_abort';
}

/** See "A FAILURE" above. */
export function isFailure(row) {
  if (isClientAbort(row)) return false;
  if (row.status !== 'ok') return true;
  if (row.stop_reason === 'refusal') return true;
  if (row.stop_reason === 'max_tokens' && row.call_type !== 'prewarm') return true;
  return !callLog.validationPassed(row.validation);
}

export function groupOf(row) {
  if (!row.call_type) return '(unlabelled)';
  return row.kind === 'lesson' ? `${row.call_type} (lesson)` : row.call_type;
}

function tally(rows, valueOf) {
  const out = {};
  for (const row of rows) {
    const v = valueOf(row);
    if (v) out[v] = (out[v] || 0) + 1;
  }
  return Object.fromEntries(Object.entries(out).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])));
}

function statsOf(type, rows) {
  const kept = rows.filter((r) => !isClientAbort(r));
  const failures = rows.filter(isFailure).length;
  return {
    type,
    calls: rows.length,
    clientAborts: rows.length - kept.length,
    failures,
    failureRate: kept.length ? failures / kept.length : null,
    totalMs: spread(kept.map((r) => r.duration_ms)),
    ttftMs: spread(rows.map((r) => r.ttft_ms)),
    outputTokens: spread(rows.map((r) => r.output_tokens)),
    thinkingTokens: spread(rows.map((r) => r.thinking_tokens)),
    retried: rows.filter((r) => (num(r.retry_count) || 0) > 0).length,
    sdkRetried: rows.filter((r) => (num(r.sdk_retries) || 0) > 0).length,
    stopReasons: tally(rows, (r) => r.stop_reason || '(none)'),
    validation: tally(rows, (r) => r.validation),
    errors: tally(rows, (r) => r.error_kind),
    models: tally(rows, (r) => r.model),
    usd: rows.reduce((sum, r) => sum + (num(r.cost_usd) || 0), 0),
  };
}

/** Every number the script prints, from ledger rows. */
export function summarize(allRows) {
  const rows = allRows.filter(isModelCall);
  const groups = new Map();
  const sessions = new Map();
  for (const row of rows) {
    const type = groupOf(row);
    if (!groups.has(type)) groups.set(type, []);
    groups.get(type).push(row);
    const who = row.session_id ? `s:${row.session_id}` : row.device_hash ? `d:${row.device_hash}` : null;
    if (who) sessions.set(who, (sessions.get(who) || 0) + (num(row.cost_usd) || 0));
  }
  const usd = rows.reduce((sum, r) => sum + (num(r.cost_usd) || 0), 0);
  const { n, p50, p95 } = spread([...sessions.values()]);
  return {
    calls: rows.length,
    usd,
    sessions: { n, usdP50: p50, usdP95: p95 },
    types: [...groups].map(([type, list]) => statsOf(type, list)).sort((a, b) => b.calls - a.calls || a.type.localeCompare(b.type)),
  };
}

/** `--since` → epoch ms (0 for "all"). Throws on anything it can't read. */
export function parseSince(value, now = Date.now()) {
  if (value === 'all') return 0;
  const span = /^(\d+)(m|h|d)$/.exec(value);
  if (span) return now - Number(span[1]) * { m: 60_000, h: 3_600_000, d: 86_400_000 }[span[2]];
  const at = /^\d{4}-\d{2}-\d{2}/.test(value) ? Date.parse(value) : NaN;
  if (!Number.isFinite(at)) throw new Error(`--since ${value}: use 24h, 7d, a date such as 2026-12-22, or all`);
  return at;
}

export function parseArgs(argv) {
  const opts = { since: DEFAULT_SINCE, json: false, postgres: false, help: false };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    if (a === '--json') opts.json = true;
    else if (a === '--postgres') opts.postgres = true;
    else if (a === '--help' || a === '-h') opts.help = true;
    else if (a.startsWith('--since=')) opts.since = a.slice('--since='.length);
    else if (a === '--since' && argv[i + 1]) { i += 1; opts.since = argv[i]; }
    else throw new Error(`unknown option ${a}`);
  }
  return opts;
}

const ms = (v) => (v === null ? '-' : v >= 1000 ? `${(v / 1000).toFixed(1)}s` : `${Math.round(v)}ms`);
const count = (v) => (v === null ? '-' : String(Math.round(v)));
const pair = (s, f) => (s.n ? `${f(s.p50)} / ${f(s.p95)}` : '-');
const usd = (v) => (v === null ? '-' : `$${v.toFixed(4)}`);
const mix = (o) => Object.entries(o).map(([k, v]) => `${k} ${v}`).join(', ');

export function format(summary, { since }) {
  const head = ['call type', 'calls', 'failed', 'total p50 / p95', 'ttft p50 / p95', 'output tok', 'thinking tok', 'retried', 'SDK retried', 'cost'];
  const table = [head, ...summary.types.map((t) => [
    t.type,
    String(t.calls),
    t.failureRate === null ? '-' : `${t.failures} (${(100 * t.failureRate).toFixed(1)}%)`,
    pair(t.totalMs, ms),
    pair(t.ttftMs, ms),
    pair(t.outputTokens, count),
    pair(t.thinkingTokens, count),
    String(t.retried),
    String(t.sdkRetried),
    usd(t.usd),
  ])];
  const widths = head.map((_, i) => Math.max(...table.map((r) => r[i].length)));
  const lines = [`Model calls since ${since ? new Date(since).toISOString() : 'the start'}`, ''];
  for (const row of table) lines.push(row.map((c, i) => c.padEnd(widths[i])).join('  ').trimEnd());
  lines.push('');
  for (const t of summary.types) {
    const parts = [`stop: ${mix(t.stopReasons)}`];
    if (Object.keys(t.validation).length) parts.push(`checks: ${mix(t.validation)}`);
    if (Object.keys(t.errors).length) parts.push(`errors: ${mix(t.errors)}`);
    lines.push(`${t.type}: ${parts.join('; ')}`);
  }
  lines.push('');
  lines.push(`Cost per session (${summary.sessions.n} sessions): p50 ${usd(summary.sessions.usdP50)}, p95 ${usd(summary.sessions.usdP95)}`);
  lines.push(`Total: ${summary.calls} calls, ${usd(summary.usd)}`);
  return lines.join('\n');
}

const COLUMNS = ['ts', 'session_id', 'device_hash', 'kind', 'model', 'status', 'error_kind', 'call_type', 'duration_ms', 'ttft_ms', 'output_tokens', 'thinking_tokens', 'stop_reason', 'validation', 'retry_count', 'sdk_retries', 'cost_usd'];

/** The window's rows from a SQLite ledger, opened read-only. Columns an older file lacks read as null. */
export function readSqlite(file, since) {
  const Database = require('better-sqlite3');
  const db = new Database(file, { readonly: true, fileMustExist: true });
  try {
    const has = new Set(db.prepare('PRAGMA table_info(usage)').all().map((c) => c.name));
    if (!has.size) throw new Error(`${file} has no usage table`);
    return db.prepare(`SELECT ${COLUMNS.map((c) => (has.has(c) ? c : `NULL AS ${c}`)).join(', ')} FROM usage WHERE ts >= ?`).all(since);
  } finally {
    db.close();
  }
}

async function readPostgres(url, since) {
  const { Client } = require('pg');
  // The same TLS rule as db.js.
  const client = new Client({ connectionString: url, ssl: url.includes('localhost') ? false : { rejectUnauthorized: false }, statement_timeout: 60_000 });
  await client.connect();
  try {
    await client.query('BEGIN READ ONLY');
    const cols = await client.query("SELECT column_name FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'usage'");
    const has = new Set(cols.rows.map((r) => r.column_name));
    if (!has.size) throw new Error('that database has no usage table');
    const { rows } = await client.query(`SELECT ${COLUMNS.map((c) => (has.has(c) ? c : `NULL AS ${c}`)).join(', ')} FROM usage WHERE ts >= $1`, [Math.round(since)]);
    await client.query('ROLLBACK');
    return rows;
  } finally {
    await client.end();
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) {
    console.log('Usage: npm run calls:stats -- [--since 24h|7d|2026-12-22|all] [--json] [--postgres]');
    return;
  }
  const since = parseSince(opts.since);
  let rows;
  if (opts.postgres) {
    const url = (process.env.DATABASE_URL || '').trim();
    if (!url) throw new Error('--postgres needs DATABASE_URL');
    rows = await readPostgres(url, since);
  } else {
    rows = readSqlite(process.env.SQLITE_PATH || path.join(ROOT, 'mercurius.db'), since);
  }
  const summary = summarize(rows);
  console.log(opts.json ? JSON.stringify({ since: new Date(since).toISOString(), ...summary }, null, 2) : format(summary, { since }));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((err) => {
    console.error(`call-stats: ${err.message}`);
    process.exit(1);
  });
}
