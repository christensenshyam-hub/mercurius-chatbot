/**
 * evals/golden/cards.mjs: the card under each golden answer, and nothing else.
 *
 *   node --env-file=.env evals/golden/cards.mjs --answers <a run's --out file> [--only id,id] [--out file]
 *
 * Takes the answers of an earlier `npm run golden -- --out file` run and makes
 * one card for each with the current code: 25 to 30 helper calls instead of
 * about 90 with answers and practice. For work on the card prompt and its
 * validators; the release gate is still `npm run golden`.
 * Prints every card with its key, and every refused try with its raw fields.
 */

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';

const arg = (name) => { const i = process.argv.indexOf(`--${name}`); return i > 0 ? process.argv[i + 1] : null; };
if (!arg('answers')) { console.error('--answers <file> is required'); process.exit(2); }
// Its own ledger, never the database a .env may name: these calls are nobody's session.
process.env.DATABASE_URL = '';
process.env.SQLITE_PATH ||= path.join(os.tmpdir(), `golden-cards-${process.pid}.db`);
const require = createRequire(import.meta.url);
const db = require('../../db');
const structured = require('../../lib/structured');

const tries = [];
const original = structured.structuredCall;
require.cache[require.resolve('../../lib/structured')].exports = {
  ...structured,
  structuredCall: (o) => original({ ...o, validate: async (raw) => { const r = await o.validate(raw); tries.push({ session: o.sessionId, raw, rule: r.ok ? 'ok' : r.rule, detail: r.detail }); return r; } }),
};
const { requestCard } = require('../../lib/coach/cardCall');

await db.initSchema();
const items = JSON.parse(fs.readFileSync(new URL('./items.json', import.meta.url), 'utf8'));
const prompts = new Map((items.items || items).map((i) => [i.id, i.prompt]));
const only = arg('only')?.split(',');
const rows = JSON.parse(fs.readFileSync(arg('answers'), 'utf8')).results.filter((r) => r.answer && (!only || only.includes(r.id)));
const out = [];
for (let i = 0; i < rows.length; i += 4) {
  out.push(...await Promise.all(rows.slice(i, i + 4).map(async (r) => {
    const at = Date.now();
    const sessionId = `golden-cards-${r.id}`;
    const card = await requestCard({ question: prompts.get(r.id), answer: r.answer, blocked: () => null, route: 'golden', sessionId });
    return { id: r.id, ms: Date.now() - at, card, tries: tries.filter((t) => t.session === sessionId) };
  })));
}
for (const r of out) {
  const open = r.card.status === 'open';
  console.log(`\n${r.id}  ${r.ms} ms  ${open ? 'delivered' : `NOT DELIVERED (${r.card.rule || r.card.status})`}`);
  if (open) console.log(`  ${r.card.card.prompt}\n${r.card.card.choices.map((c) => `   ${c.id === r.card.key ? '*' : ' '} ${c.label}`).join('\n')}\n   why: ${r.card.why}`);
  for (const t of r.tries.filter((x) => x.rule !== 'ok')) console.log(`  refused: ${t.detail || t.rule}\n    ${JSON.stringify(t.raw)}`);
}
const sorted = out.map((r) => r.ms).sort((a, b) => a - b);
const at = (p) => sorted[Math.ceil(p * sorted.length) - 1];
console.log(`\ndelivered ${out.filter((r) => r.card.status === 'open').length} of ${out.length}; refused tries: ${tries.filter((t) => t.rule !== 'ok').map((t) => t.rule).join(', ') || 'none'}; ${tries.length} replies read; ms p50 ${at(0.5)} p95 ${at(0.95)}`);
if (arg('out')) fs.writeFileSync(arg('out'), JSON.stringify(out, null, 1));
await new Promise((r) => { setTimeout(r, 500); }); // the ledger writes behind the call
process.exit(0);
