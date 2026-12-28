'use strict';

// Mercurius on the web (web/app.html at /app): off unless WEB_APP_ENABLED is
// set, and its first-run gate says exactly what the club widget's approved
// gate says.

const { describe, test, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { spawnServer } = require('./support/spawnServer');
const { webAppEnabled, WEB_APP_FILE } = require('../lib/webApp');

const Core = require('../public/widget.js');

const PAGE = fs.readFileSync(WEB_APP_FILE, 'utf8');
const WIDGET = fs.readFileSync(path.join(__dirname, '..', 'public', 'widget.js'), 'utf8');

describe('webAppEnabled', () => {
  test('off unless set to 1 or true', () => {
    assert.equal(webAppEnabled({}), false);
    assert.equal(webAppEnabled({ WEB_APP_ENABLED: '0' }), false);
    assert.equal(webAppEnabled({ WEB_APP_ENABLED: 'yes' }), false);
    assert.equal(webAppEnabled({ WEB_APP_ENABLED: '1' }), true);
    assert.equal(webAppEnabled({ WEB_APP_ENABLED: ' TRUE ' }), true);
  });
});

describe('GET /app', () => {
  const procs = [];
  after(() => { for (const p of procs) p.kill(); });

  async function boot(env) {
    const dbPath = path.join(os.tmpdir(), `merc-webapp-${crypto.randomBytes(4).toString('hex')}.db`);
    const { proc, ready } = spawnServer({ SQLITE_PATH: dbPath, ...env });
    procs.push(proc);
    return (await ready).base;
  }

  test('is not found while the switch is off, and the page has no other path', async () => {
    const base = await boot({});
    assert.equal((await fetch(`${base}/app`)).status, 404);
    assert.equal((await fetch(`${base}/web/app.html`)).status, 404);
    assert.equal((await fetch(`${base}/app.html`)).status, 404);
  });

  test('serves the page when WEB_APP_ENABLED is set', async () => {
    const base = await boot({ WEB_APP_ENABLED: '1' });
    const res = await fetch(`${base}/app`);
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /text\/html/);
    assert.equal(res.headers.get('cache-control'), 'no-cache');
    assert.match(await res.text(), /<title>Mercurius<\/title>/);
  });
});

describe('web/app.html', () => {
  test('uses the widget\'s storage keys, so consent and the anonymous id are shared', () => {
    for (const key of ['merc_session_id', 'merc_consent_version', 'merc_age_blocked_at']) {
      assert.ok(PAGE.includes(`"${key}"`), key);
      assert.ok(WIDGET.includes(`'${key}'`), key);
    }
  });

  test('the consent gate repeats the widget\'s approved wording', () => {
    const plain = (s) => s.replace(/\\u2014/g, '—').replace(/\\'/g, "'").replace(/&amp;/g, '&');
    const widget = plain(WIDGET);
    for (const line of [
      "I understand my messages are sent to Anthropic's Claude to generate replies",
      'Our server keeps your chat messages for 30 days. A reply you report, with your message before it, is kept for 180 days.',
      "Anthropic keeps what we send it for up to 30 days, or longer if it is flagged for breaking Anthropic's rules or the law requires it.",
      "There's no account. Mercurius uses an anonymous ID stored in this browser to keep your chats together.",
      "It can be wrong. Check important claims against a real source.",
      "It isn't a counselor, doctor or lawyer.",
      "If you're in crisis, call or text 988, or text HOME to 741741.",
    ]) {
      assert.ok(widget.includes(line), `widget: ${line}`);
      assert.ok(PAGE.includes(line), `page: ${line}`);
    }
    // Both say it is an AI for as long as the chat is open.
    assert.ok(PAGE.includes('Merc is an AI and can make mistakes.') && WIDGET.includes('An AI to help you think, not think for you'));
    assert.ok(PAGE.includes('MIN_AGE = 13') && PAGE.includes('AGE_BLOCK_DAYS = 7'));
  });

  test('the age screen is an empty field like the widget\'s: no choices, no hint of a cutoff, the same error', () => {
    const screen = PAGE.slice(PAGE.indexOf('if (step === "age")'), PAGE.indexOf('if (step === "underThirteen")'));
    assert.ok(screen.includes('How old are you?') && screen.includes('id="ageIn"') && screen.includes('autocomplete="off"'));
    assert.doesNotMatch(screen, /<select|<option|type="number"|placeholder|\bvalue=|\bmin=|older|younger|under|at least|13|18/i);
    assert.doesNotMatch(PAGE, /or younger|or older/);
    assert.ok(PAGE.includes(`const AGE_ERROR = "${Core.AGE_ERROR}";`));
  });

  test('both pages read a typed age the same way', () => {
    const own = PAGE.match(/^function parseAge\(typed\) \{\n[\s\S]*?\n\}$/m);
    assert.ok(own, 'web/app.html has parseAge');
    const pageParse = new Function(`${own[0]}; return parseAge;`)();
    const cases = [['1', 1], ['12', 12], ['13', 13], ['120', 120], [' 15 \n', 15], ['015', 15], ['\u0661\u0665', 15],
      ['\u06F1\u06F2', 12], ['\u0967\u096C', 16], ['\uFF12\uFF10', 20], ['\u200F15\u200E', 15],
      ['', null], [' ', null], ['0', null], ['121', null], ['300', null], ['-5', null], ['12.5', null], ['12,5', null],
      ['twelve', null], ['1 5', null], ['9'.repeat(40), null], [null, null], [undefined, null]];
    for (const [typed, age] of cases) {
      assert.equal(Core.parseAge(typed), age, `widget: ${JSON.stringify(typed)}`);
      assert.equal(pageParse(typed), age, `page: ${JSON.stringify(typed)}`);
    }
  });

  test('talks only to this server\'s own API', () => {
    const calls = [...PAGE.matchAll(/fetch\(`\$\{API\}(\/api\/[a-z/-]+)/g)].map((m) => m[1]);
    assert.deepEqual([...new Set(calls)].sort(), ['/api/chat', '/api/mode', '/api/report', '/api/session']);
    // The id rides in a header, never the URL (retention audit finding 16).
    assert.ok(!/\/api\/session\/\$\{/.test(PAGE), 'no session id in a URL');
    assert.ok(PAGE.includes('"X-Session-Id": id'));
    assert.ok(PAGE.includes('const API = location.origin;'));
  });

  test('a held-back reply\'s status frame shows the widget\'s line until text comes', () => {
    assert.ok(PAGE.includes('f.type === "status" && f.state === "checking" && !text'));
    assert.ok(PAGE.includes('Merc is checking his work\\u2026'));
    assert.ok(WIDGET.includes("checking: 'Merc is checking his work\\u2026'"));
  });

  test('lists every lesson the widget offers, with the same openers', () => {
    const ids = [...WIDGET.matchAll(/\{ id: '(u\d_l\d)'/g)].map((m) => m[1]);
    assert.ok(ids.length >= 30);
    for (const id of ids) assert.ok(PAGE.includes(`"id":"${id}"`), id);
  });
});
