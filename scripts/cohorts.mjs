#!/usr/bin/env node
/**
 * cohorts.mjs: the weekly cohort table from the usage events
 * (docs/r2-fixes/EVENTS.md). Read-only, and there is nothing in the table to
 * trace back to a student: it holds counts per day.
 *
 *   npm run events:cohorts                      SQLITE_PATH, else mercurius.db
 *   npm run events:cohorts -- --json
 *   DATABASE_URL=… npm run events:cohorts -- --postgres
 *
 *   --postgres  read DATABASE_URL. Without this flag it is ignored, so a
 *               stray variable never points this at a server.
 *
 * A row is the installs that first opened the app in one week (Monday, UTC).
 * w0 is that week, w1 the one after: how many asked a question, finished
 * practice or did a review in it. "?" is a week whose first opens are past
 * the retention window. One batch lost on the way is an install not counted,
 * so read these as "at least".
 */

import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { cohortTable } = require('../lib/usageEvents');
const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const SQL = "SELECT day, event, detail, n FROM usage_event_counts WHERE event IN ('first_open', 'active_week')";

export function parseArgs(argv) {
  const opts = { json: false, postgres: false, help: false };
  for (const a of argv) {
    if (a === '--json') opts.json = true;
    else if (a === '--postgres') opts.postgres = true;
    else if (a === '--help' || a === '-h') opts.help = true;
    else throw new Error(`unknown option ${a}`);
  }
  return opts;
}

export function format({ cohorts, older }) {
  if (!cohorts.length && !older.length) return 'No first opens or active weeks on record.';
  const lines = [];
  if (cohorts.length) {
    const weeks = Math.max(1, ...cohorts.map((c) => c.active.length));
    const head = ['first opened', 'installs', ...Array.from({ length: weeks }, (_, i) => `w${i}`)];
    const cell = (n, installs) => {
      if (n === undefined) return '';
      return installs ? `${n} (${Math.round((100 * n) / installs)}%)` : String(n);
    };
    const table = [head, ...cohorts.map((c) => [
      c.week, c.installs === null ? '?' : String(c.installs),
      ...Array.from({ length: weeks }, (_, i) => cell(c.active[i], c.installs)),
    ])];
    const widths = head.map((_, i) => Math.max(...table.map((r) => r[i].length)));
    for (const row of table) lines.push(row.map((c, i) => c.padEnd(widths[i])).join('  ').trimEnd());
  }
  if (older.length) {
    lines.push('', 'Active installs that are in no row above');
    for (const o of older) lines.push(`${o.week}  first opened over 12 weeks before: ${o.over12}  installed before events: ${o.beforeEvents}`);
  }
  return lines.join('\n').trimStart();
}

export function readSqlite(file) {
  const Database = require('better-sqlite3');
  const db = new Database(file, { readonly: true, fileMustExist: true });
  try {
    if (!db.prepare("SELECT 1 FROM sqlite_master WHERE name = 'usage_event_counts'").get()) throw new Error(`${file} has no usage events table`);
    return db.prepare(SQL).all();
  } finally {
    db.close();
  }
}

async function readPostgres(url) {
  const { Client } = require('pg');
  // The same TLS rule as db.js.
  const client = new Client({ connectionString: url, ssl: url.includes('localhost') ? false : { rejectUnauthorized: false }, statement_timeout: 60_000 });
  await client.connect();
  try {
    await client.query('BEGIN READ ONLY');
    const { rows } = await client.query(SQL);
    await client.query('ROLLBACK');
    return rows;
  } finally {
    await client.end();
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) {
    console.log('Usage: npm run events:cohorts -- [--json] [--postgres]');
    return;
  }
  let rows;
  if (opts.postgres) {
    const url = (process.env.DATABASE_URL || '').trim();
    if (!url) throw new Error('--postgres needs DATABASE_URL');
    rows = await readPostgres(url);
  } else {
    rows = readSqlite(process.env.SQLITE_PATH || path.join(ROOT, 'mercurius.db'));
  }
  // The nightly purge (lib/scheduler.js) counts back whole days from now.
  const kept = Number(process.env.USAGE_EVENTS_RETENTION_DAYS) || 90;
  const table = cohortTable(rows, { keptFrom: new Date(Date.now() - kept * 86_400_000).toISOString().slice(0, 10) });
  console.log(opts.json ? JSON.stringify(table, null, 2) : format(table));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((err) => {
    console.error(`cohorts: ${err.message}`);
    process.exit(1);
  });
}
