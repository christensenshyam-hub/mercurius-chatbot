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
      'Our server keeps your chat messages for 90 days.',
      "There's no account. Mercurius uses an anonymous ID stored in this browser to keep your chats together.",
      "It can be wrong. Check important claims against a real source.",
      "It isn't a counselor, doctor or lawyer.",
      "If you're in crisis, call or text 988, or text HOME to 741741.",
    ]) {
      assert.ok(widget.includes(line), `widget: ${line}`);
      assert.ok(PAGE.includes(line), `page: ${line}`);
    }
    assert.ok(PAGE.includes('MIN_AGE = 13') && PAGE.includes('AGE_BLOCK_DAYS = 7'));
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

  test('paints a streamed reply at most once a frame, not once a delta', () => {
    // Deltas arrive near token size (lib/airyReflow.js); re-rendering the
    // whole reply and forcing a layout on each one made the work quadratic.
    // scripts/check-web-stream.mjs checks the behaviour in headless Chrome.
    const delta = PAGE.split('\n').find((l) => l.includes('f.type === "delta"'));
    assert.ok(delta, 'the delta handler');
    assert.ok(delta.includes('requestAnimationFrame(paint)'), delta);
    assert.ok(!/renderReply|innerHTML|scrollDown/.test(delta), 'no render or scroll per delta');
    const ask = PAGE.slice(PAGE.indexOf('async function ask('), PAGE.indexOf('async function* streamOf'));
    // A frame still queued when the reply finishes (or fails) must not paint
    // the live text over the finished row.
    assert.ok(/\n  stop\(\);\n  const content = \(final\?\.reply \?\? text\)\.trim\(\);/.test(ask), 'stop() before the final render');
    assert.equal((ask.match(/stop\(\); row\.remove\(\)/g) || []).length, 3, 'stop() on every failure path');
    // The reply is filed under the chat it was asked in, and only a finished
    // lesson (or a switched / rebuilt thread) redraws the whole thread.
    assert.ok(ask.includes('asked.messages.push({ role: "assistant", content });'));
    assert.ok(ask.includes('if (finished || chat !== asked || !row.isConnected) { renderThread(); return; }'));
    assert.ok(ask.includes('reply.innerHTML = renderReply(content, { msgIndex: i }) + actionsHTML(i);'));
  });

  test('lists every lesson the widget offers, with the same openers', () => {
    const ids = [...WIDGET.matchAll(/\{ id: '(u\d_l\d)'/g)].map((m) => m[1]);
    assert.ok(ids.length >= 30);
    for (const id of ids) assert.ok(PAGE.includes(`"id":"${id}"`), id);
  });
});
