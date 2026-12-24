#!/usr/bin/env node
/**
 * Practice sets through a LOCAL relay's job route, timed the way a student feels them:
 * from the tap (POST) to the first question on the event stream, and to the end of the set.
 *
 *   node scripts/measure-practice.mjs --sets 20 --count 5 --concurrency 2   # BASE_URL, default http://localhost:3000
 *
 * Real models are billed when the relay runs with a key. A set of N questions is N calls plus retries.
 * Exit 1 when fewer than 95 % of the sets show a first question within 10 s, or a set fails whole.
 */
import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';

const arg = (n, d) => { const i = process.argv.indexOf(`--${n}`); return i > 0 ? process.argv[i + 1] : d; };
const base = process.env.BASE_URL || 'http://localhost:3000';
if (!/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(base)) { console.error('Only a local relay may be measured.'); process.exit(2); }
const sets = Number(arg('sets', 20)); const count = Number(arg('count', 5)); const width = Number(arg('concurrency', 2));

const S = (subject, topic, skill, objective) => ({ version: 1, subject, topic, skill, objective });
const SKILLS = [
  S('Chemistry', 'Stoichiometry', 'Limiting reactants', 'Determine product yield when two reactant amounts are known.'),
  S('Math', 'Derivatives', 'Chain rule', 'Differentiate a composite function with the chain rule.'),
  S('Biology', 'Cell organelles', 'Organelle functions', 'Match each organelle to its function.'),
  S('Math', 'Linear equations', 'Solving two-step equations', 'Solve ax + b = c for x.'),
  S('Physics', 'Kinematics', 'Constant acceleration', 'Find final velocity from acceleration and time.'),
  S('AI literacy', 'Hallucinations', 'Checking AI claims', 'Choose a way to check a claim made by a chatbot.'),
  S('Math', 'Percents', 'Percent change', 'Find a percent increase or decrease.'),
  S('Chemistry', 'Moles', 'Grams to moles', 'Convert a mass to moles with the molar mass.'),
  S('Biology', 'Genetics', 'Punnett squares', 'Predict offspring ratios for one gene.'),
  S('History', 'World War I', 'Causes of the war', 'Explain how alliances widened the war.'),
];

// Grading makes no model call, and its result carries the answer and the explanation: for reading the questions afterwards.
async function reveal(sessionId, items) {
  const submissions = items.map((it) => ({ itemToken: it.itemToken, submissionId: randomUUID(), response: it.responseType === 'single_choice' ? { choiceId: 'a' } : { text: '0' } }));
  const r = await fetch(`${base}/api/practice/grade`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ sessionId, submissions }) });
  const { results = [] } = await r.json();
  return items.map((it, i) => ({ question: it.question, choices: it.choices?.map((c) => `${c.id}: ${c.label}`), unit: it.unit, result: results[i] }));
}

async function oneSet(i) {
  const headers = { 'content-type': 'application/json', 'x-session-id': randomUUID() };
  // Every third set is a Quick review: three saved skills in one set, the shape that failed in the preview.
  const body = i % 3 === 0
    ? { plan: [{ skill: SKILLS[i % 10], count: 2 }, { skill: SKILLS[(i + 1) % 10], count: 2 }, { skill: SKILLS[(i + 2) % 10], count: 1 }].slice(0, 3), mode: 'practice', basis: 'saved' }
    : { skill: SKILLS[i % 10], count, mode: 'practice', basis: 'topic' };
  const t0 = performance.now(); const at = () => Math.round(performance.now() - t0);
  const row = { set: i + 1, kind: body.plan ? 'quick review' : body.skill.skill, firstMs: null, doneMs: null, items: 0, requested: count, status: 'none' };
  const r = await fetch(`${base}/api/practice/jobs`, { method: 'POST', headers, body: JSON.stringify({ requestId: randomUUID(), ...body }) });
  const j = await r.json();
  if (r.status !== 202) return { ...row, status: `http_${r.status}` };
  row.requested = j.requested;
  const es = await fetch(`${base}/api/practice/jobs/${j.jobId}/events`, { headers });
  const reader = es.body.getReader(); const dec = new TextDecoder(); let buf = '';
  for (;;) {
    const { done, value } = await reader.read(); if (done) break;
    buf += dec.decode(value, { stream: true });
    let k; while ((k = buf.indexOf('\n\n')) >= 0) {
      const line = buf.slice(0, k).replace(/^data: /, ''); buf = buf.slice(k + 2);
      if (!line.startsWith('{')) continue;
      const e = JSON.parse(line); const doneAt = at();
      if (row.firstMs === null && (e.type === 'item' || e.items?.length)) row.firstMs = at();
      if (e.type === 'done' && arg('out')) row.texts = await reveal(headers['x-session-id'], e.items);
      if (e.type === 'done') Object.assign(row, { doneMs: doneAt, items: e.items.length, status: e.status, error: e.error?.code });
    }
  }
  return row;
}

const rows = []; let next = 0;
await Promise.all(Array.from({ length: width }, async () => {
  while (next < sets) {
    const i = next++;
    const row = await oneSet(i).catch((e) => ({ set: i + 1, status: `client_${e.message}`, firstMs: null, items: 0, requested: count }));
    rows.push(row);
    console.log(`set ${String(row.set).padStart(2)}  first ${row.firstMs === null ? '   none' : (row.firstMs / 1000).toFixed(1).padStart(6) + 's'}  all ${row.doneMs ? (row.doneMs / 1000).toFixed(1).padStart(5) + 's' : '  none'}  ${row.items}/${row.requested} ${row.status} ${row.error || ''} ${row.kind || ''}`);
  }
}));
const q = (a, p) => { const s = [...a].sort((x, y) => x - y); return s.length ? (s[Math.min(s.length - 1, Math.ceil(p * s.length) - 1)] / 1000).toFixed(1) + 's' : 'none'; };
const firsts = rows.map((r) => r.firstMs).filter((x) => x !== null); const dones = rows.map((r) => r.doneMs).filter(Boolean);
const fast = firsts.filter((ms) => ms <= 10_000).length; const failed = rows.filter((r) => !r.items).length;
console.log(`first question within 10 s: ${fast}/${sets}; p50 ${q(firsts, 0.5)}, p95 ${q(firsts, 0.95)}; whole set p50 ${q(dones, 0.5)}, p95 ${q(dones, 0.95)}`);
console.log(`failed whole: ${failed}; short sets: ${rows.filter((r) => r.items && r.items < r.requested).length}; questions ${rows.reduce((n, r) => n + r.items, 0)}/${rows.reduce((n, r) => n + r.requested, 0)}`);
if (arg('out')) writeFileSync(arg('out'), JSON.stringify(rows, null, 1));
process.exit(fast >= Math.ceil(sets * 0.95) && failed === 0 ? 0 : 1);
