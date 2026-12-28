'use strict';

// POST /api/events (docs/r2-fixes/EVENTS.md): the vocabulary, what is stored
// and what never is, the switch, the limit, retention and the weekly table.
// Invented data only.

const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const Database = require('better-sqlite3');

const { spawnServer } = require('./support/spawnServer');
const { VOCABULARY, usageEventsOn, countEvents, weekOf, cohortTable } = require('../lib/usageEvents');

const ROOT = path.join(__dirname, '..');
const SCRIPT = path.join(ROOT, 'scripts', 'cohorts.mjs');
const today = () => new Date().toISOString().slice(0, 10);

const files = [];
function newDb(name) {
  const file = path.join(os.tmpdir(), `merc-events-${name}-${crypto.randomBytes(4).toString('hex')}.db`);
  files.push(file);
  return file;
}
after(() => { for (const f of files) for (const s of ['', '-wal', '-shm']) fs.rmSync(f + s, { force: true }); });

function read(file, sql, ...args) {
  const db = new Database(file, { readonly: true });
  try { return db.prepare(sql).all(...args); } finally { db.close(); }
}
const stored = (file) => read(file, 'SELECT day, event, detail, n FROM usage_event_counts ORDER BY event, detail');

describe('the vocabulary', () => {
  test('is the one in EVENTS.md', () => {
    const doc = fs.readFileSync(path.join(ROOT, 'docs', 'r2-fixes', 'EVENTS.md'), 'utf8');
    assert.deepEqual(VOCABULARY, JSON.parse(doc.split('```json\n')[1].split('```')[0]));
  });

  test('a listed event is counted under its event and values', () => {
    const typed = { e: 'question_sent', input: 'typed', mode: 'ask' };
    assert.deepEqual(countEvents({ v: 1, events: [typed, { e: 'card_shown' }, typed] }), [
      { event: 'question_sent', detail: 'input=typed mode=ask', n: 2 },
      { event: 'card_shown', detail: '', n: 1 },
    ]);
  });

  test('anything else in an event drops that event and keeps the others', () => {
    const odd = [
      { e: 'made_up' }, { e: 'constructor' }, { e: '__proto__' }, { e: 'card_shown', text: 'solve x' }, { e: 'question_sent', input: 'typed' },
      { e: 'question_sent', input: 'typed', mode: 'algebra homework' }, { e: 'question_sent', input: ['typed'], mode: 'ask' },
      { e: 'reminder', choice: null }, { e: 'active_week', since: 3 }, { e: 1 }, {}, null, 'card_shown', ['card_shown'],
    ];
    assert.deepEqual(countEvents({ v: 1, events: [...odd, { e: 'review_done' }] }), [{ event: 'review_done', detail: '', n: 1 }]);
    assert.deepEqual(countEvents({ v: 1, events: odd }), []);
  });

  test('a body of another shape is refused whole', () => {
    const ok = { e: 'card_shown' };
    for (const body of [undefined, null, [], 'x', {}, { v: 1 }, { events: [ok] }, { v: 2, events: [ok] }, { v: 1, events: [] },
      { v: 1, events: { 0: ok } }, { v: 1, events: [ok], sessionId: 'abc' }, { v: 1, events: Array(51).fill(ok) }]) {
      assert.equal(countEvents(body), null, JSON.stringify(body));
    }
    assert.equal(countEvents({ v: 1, events: Array(50).fill(ok) })[0].n, 50);
  });

  test('the server switch is off unless it is set', () => {
    for (const v of [undefined, '', '0', 'off', 'false', 'no', 'maybe']) assert.equal(usageEventsOn({ USAGE_EVENTS_ENABLED: v }), false, String(v));
    for (const v of ['1', 'true', 'ON', ' yes ']) assert.equal(usageEventsOn({ USAGE_EVENTS_ENABLED: v }), true, v);
  });
});

describe('the route', () => {
  const file = newDb('on');
  let server;
  before(async () => {
    const s = spawnServer({ SQLITE_PATH: file, USAGE_EVENTS_ENABLED: '1', EVENTS_IP_PER_MIN: '12', API_IP_PER_MIN: '3', LOG_LEVEL: 'debug' });
    let log = '';
    s.proc.stdout.on('data', (d) => { log += d; });
    s.proc.stderr.on('data', (d) => { log += d; });
    server = { proc: s.proc, base: (await s.ready).base, log: () => log };
  });
  after(() => server.proc.kill());

  const SECRET = 'invented_words_from_a_student';
  const SID = `ev_${crypto.randomBytes(12).toString('hex')}`;
  const post = async (body, headers = {}) => {
    const res = await fetch(`${server.base}/api/events`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: typeof body === 'string' ? body : JSON.stringify(body),
    });
    return { status: res.status, text: await res.text() };
  };

  test('adds to the day\'s counts, drops what is not listed, and answers 204', async () => {
    assert.deepEqual(await post({ v: 1, events: [{ e: 'first_open' }, { e: 'question_sent', input: 'photo', mode: 'guide' }] }), { status: 204, text: '' });
    const second = await post({ v: 1, events: [{ e: 'first_open' }, { e: 'card_shown', note: SECRET }, { e: SECRET }] }, { 'X-Session-Id': SID });
    assert.equal(second.status, 204);
    const day = today();
    assert.deepEqual(stored(file), [
      { day, event: 'first_open', detail: '', n: 2 },
      { day, event: 'question_sent', detail: 'input=photo mode=guide', n: 1 },
    ]);
  });

  test('a bad body gets a 400 that does not repeat it', async () => {
    for (const body of [{ v: 1, events: SECRET }, `{"v":1,"events":["${SECRET}"`, SECRET, { v: 1, events: [{ e: 'card_shown', x: SECRET.repeat(400) }] }]) {
      const res = await post(body);
      assert.equal(res.status, 400);
      assert.ok(!res.text.includes(SECRET));
    }
  });

  test('neither the session nor any of the text is in the database or the log', () => {
    assert.deepEqual(read(file, 'PRAGMA table_info(usage_event_counts)').map((c) => c.name), ['day', 'event', 'detail', 'n']);
    assert.equal(read(file, 'SELECT COUNT(*) AS n FROM sessions')[0].n, 0, 'no session row is made');
    const bytes = ['', '-wal'].map((s) => (fs.existsSync(file + s) ? fs.readFileSync(file + s, 'latin1') : '')).join('');
    for (const word of [SECRET, SID]) {
      assert.ok(!bytes.includes(word), 'database');
      assert.ok(!server.log().includes(word), 'log');
    }
  });

  test('has its own limit: past the shared one it still works, and past its own it says 429 and stores nothing', async () => {
    // Seven requests so far, over API_IP_PER_MIN=3, and none was refused.
    let last;
    for (let i = 0; i < 12 && (!last || last.status === 204); i += 1) last = await post({ v: 1, events: [{ e: 'review_done' }] });
    assert.equal(last.status, 429);
    assert.equal(JSON.parse(last.text).error, 'rate_limited');
    assert.equal(stored(file).find((r) => r.event === 'review_done').n, 12 - 6);
    // And events did not use up the shared one.
    assert.equal((await fetch(`${server.base}/api/coach/config`)).status, 200);
  });
});

test('with the switch off the app gets 204, whatever the body, and nothing is kept', async () => {
  const file = newDb('off');
  const s = spawnServer({ SQLITE_PATH: file });
  try {
    const { base } = await s.ready;
    // Not JSON, and over the 8 KB limit: a body that was parsed would get a 400.
    for (const body of [JSON.stringify({ v: 1, events: [{ e: 'first_open' }] }), '{bad', JSON.stringify({ v: 1, events: ['x'.repeat(9 * 1024)] })]) {
      const res = await fetch(`${base}/api/events`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body });
      assert.equal(res.status, 204, body.slice(0, 20));
    }
    assert.deepEqual(stored(file), []);
  } finally { s.proc.kill(); }
});

test('batches write their rows in one order, so two at once can\'t wait for each other in Postgres', () => {
  const file = newDb('order');
  const add = `
    const db = require('./db');
    const c = (event, detail) => ({ event, detail, n: 1 });
    (async () => {
      await db.initSchema();
      const batch = [c('question_sent', 'input=typed mode=ask'), c('card_shown', ''), c('question_sent', 'input=photo mode=ask'), c('answer_shown', 'latency=2_5s')];
      await db.addUsageEventCounts('2026-12-21', batch);
      await db.addUsageEventCounts('2026-12-22', [...batch].reverse());
    })();`;
  const run = spawnSync(process.execPath, ['-e', add], { cwd: ROOT, env: { ...process.env, SQLITE_PATH: file, DATABASE_URL: '', NODE_ENV: 'test' }, encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  // rowid is the order SQLite wrote the statement's rows in.
  const written = (day) => read(file, 'SELECT event, detail FROM usage_event_counts WHERE day = ? ORDER BY rowid', day).map((r) => `${r.event} ${r.detail}`.trim());
  const order = ['answer_shown latency=2_5s', 'card_shown', 'question_sent input=photo mode=ask', 'question_sent input=typed mode=ask'];
  assert.deepEqual(written('2026-12-21'), order);
  assert.deepEqual(written('2026-12-22'), order);
});

describe('the weekly table', () => {
  test('weeks start on Monday, UTC', () => {
    assert.deepEqual(['2026-12-21', '2026-12-27', '2026-12-28', '2027-01-03'].map(weekOf), ['2026-12-21', '2026-12-21', '2026-12-28', '2026-12-28']);
  });

  const ROWS = [
    { day: '2026-11-30', event: 'first_open', detail: '', n: 10 },
    { day: '2026-12-06', event: 'first_open', detail: '', n: 2 },
    { day: '2026-12-08', event: 'first_open', detail: '', n: 5 },
    { day: '2026-12-03', event: 'active_week', detail: 'since=0', n: 9 },
    { day: '2026-12-09', event: 'active_week', detail: 'since=1', n: 6 },
    { day: '2026-12-09', event: 'active_week', detail: 'since=0', n: 5 },
    { day: '2026-12-22', event: 'active_week', detail: 'since=3', n: '3' }, // Postgres may give text
    { day: '2026-12-22', event: 'active_week', detail: 'since=10', n: 1 },
    { day: '2026-12-22', event: 'active_week', detail: 'since=over_12', n: 2 },
    { day: '2026-12-23', event: 'active_week', detail: 'since=before_events', n: 7 },
  ];

  test('puts each active week with the installs it belongs to', () => {
    assert.deepEqual(cohortTable(ROWS), {
      cohorts: [
        { week: '2026-10-12', installs: null, active: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1] },
        { week: '2026-11-30', installs: 12, active: [9, 6, 0, 3] },
        { week: '2026-12-07', installs: 5, active: [5] },
      ],
      older: [{ week: '2026-12-21', over12: 2, beforeEvents: 7 }],
    });
  });

  test('a week the purge has cut into has no install count', () => {
    const rows = [
      { day: '2026-09-23', event: 'first_open', detail: '', n: 10 },
      { day: '2026-09-28', event: 'active_week', detail: 'since=1', n: 40 },
      { day: '2026-09-28', event: 'first_open', detail: '', n: 7 },
    ];
    assert.deepEqual(cohortTable(rows, { keptFrom: '2026-09-23' }).cohorts, [
      { week: '2026-09-21', installs: null, active: [0, 40] },
      { week: '2026-09-28', installs: 7, active: [] },
    ]);
  });

  test('the store, the sweep and the script agree, and the script writes nothing', async () => {
    const file = newDb('table');
    const seed = spawnSync(process.execPath, ['-e', `
      const db = require('./db');
      (async () => {
        await db.initSchema();
        for (const r of ${JSON.stringify(ROWS)}) await db.addUsageEventCounts(r.day, [{ event: r.event, detail: r.detail, n: Number(r.n) }]);
        await db.addUsageEventCounts('2026-09-01', [{ event: 'first_open', detail: '', n: 99 }, { event: 'card_shown', detail: '', n: 1 }]);
        console.log('PURGED', await db.purgeUsageEventsBefore(Date.parse('2026-09-02T05:00:00Z')));
      })();`], { cwd: ROOT, env: { ...process.env, SQLITE_PATH: file, DATABASE_URL: '', NODE_ENV: 'test' }, encoding: 'utf8' });
    assert.match(seed.stdout, /PURGED 2/, seed.stderr);
    const before = fs.readFileSync(file);
    const run = (...args) => spawnSync(process.execPath, [SCRIPT, ...args], { cwd: ROOT, env: { ...process.env, SQLITE_PATH: file, DATABASE_URL: 'postgres://nowhere.invalid/x', USAGE_EVENTS_RETENTION_DAYS: '36500' }, encoding: 'utf8' });
    assert.deepEqual(JSON.parse(run('--json').stdout), cohortTable(ROWS));
    const text = run().stdout;
    assert.match(text, /first opened +installs +w0 +w1/);
    assert.match(text, /2026-11-30 +12 +9 \(75%\) +6 \(50%\) +0 \(0%\) +3 \(25%\)/);
    assert.match(text, /2026-10-12 +\? /);
    assert.match(text, /2026-12-21 .*over 12 weeks before: 2 .*before events: 7/);
    assert.deepEqual(fs.readFileSync(file), before);
    assert.equal(run('--nope').status, 1);
  });
});
