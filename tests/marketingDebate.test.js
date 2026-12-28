'use strict';

// trymercurius.com/debate: Daily Debate on the web (marketing/debate.html,
// debate.js, debate.css; the wire contract is docs/daily-debate/API.md).
// It is a normal public page (canonical, sitemap, in every page's nav and
// footer, and a homepage section), runs no third-party code, writes no
// server text as HTML, shares only the spoiler-free line, and passes the web
// app's own age + consent gate (web/app.html) before any POST.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const ROOT = path.join(__dirname, '..');
const SITE = path.join(ROOT, 'marketing');
const read = (f) => fs.readFileSync(path.join(SITE, f), 'utf8');
const page = read('debate.html');
const js = read('debate.js');
const webApp = fs.readFileSync(path.join(ROOT, 'web', 'app.html'), 'utf8');
const helpers = require(path.join(SITE, 'debate.js'));

test('the page has its canonical, no noindex, and is in the sitemap and every page\'s nav, menu and footer', () => {
  assert.deepEqual(page.match(/<link rel="canonical"[^>]*>/g), ['<link rel="canonical" href="https://trymercurius.com/debate" />']);
  assert.doesNotMatch(page, /noindex|name="robots"/i);
  assert.equal(read('sitemap.xml').split('<loc>https://trymercurius.com/debate</loc>').length - 1, 1);
  assert.doesNotMatch(read('robots.txt'), /debate/i);
  const pages = fs.readdirSync(SITE).filter((n) => n.endsWith('.html'));
  assert.ok(pages.length >= 12);
  for (const f of pages) {
    const html = read(f);
    const [header] = html.match(/<header class="site-header">[\s\S]*?<\/header>/) || [''];
    const [footer] = html.match(/<footer class="site-footer">[\s\S]*?<\/footer>/) || [''];
    // aria-current on /debate itself, and only there.
    const link = `<a href="/debate.html"${f === 'debate.html' ? ' aria-current="page"' : ''}>Daily Debate</a>`;
    assert.equal(header.split(link).length - 1, 2, `${f}: in the header nav and the phone menu`);
    assert.equal(footer.split(link).length - 1, 1, `${f}: in the footer`);
  }
});

test('the homepage section: one button to /debate, example tiles labelled as an example, no claim about the app', () => {
  const home = read('index.html');
  const [band] = home.match(/<section id="debate"[\s\S]*?<\/section>/) || [''];
  assert.ok(band, 'section#debate exists');
  // After the numbered chapters (05 is the proof band) and before the reels; #demo stays right under the hero.
  assert.ok(home.indexOf('class="section proof-band"') < home.indexOf(band) && home.indexOf(band) < home.indexOf('id="reels"'));
  assert.doesNotMatch(band, /ch-num/);
  assert.deepEqual([...band.matchAll(/<a\b[^>]*href="([^"]+)"[^>]*>([^<]*)<\/a>/g)].map((m) => [m[1], m[2]]),
    [['/debate.html', 'Play today&rsquo;s debate']]);
  // One picture: Mars's still, which the cast section above has already loaded. It says nothing on its own.
  assert.deepEqual([...band.matchAll(/<img\b[^>]*>/g)].map((m) => m[0]),
    ['<img class="db-mars" src="/assets/brand/cast/mars.svg" alt="" width="230" height="320" loading="lazy" decoding="async" />']);
  assert.ok(home.indexOf('src="/assets/brand/cast/mars.svg"') < home.indexOf(band), 'loaded by #cast first');
  assert.doesNotMatch(band, /<script|<button|<iframe|https?:/, 'nothing to fetch or run');
  const text = band.replace(/<[^>]*>/g, ' ').replace(/&rsquo;/g, '\'').replace(/\s+/g, ' ');
  assert.ok(text.includes('Mars argues the other side'));
  assert.doesNotMatch(text, /\bMerc\b/, 'the opponent is Mars');
  for (const l of ['One topic a day.', 'Pick a side.', 'five rounds', 'A new topic opens at midnight.', 'Free, no account.', 'Ages 13 and up.']) {
    assert.ok(text.includes(l), `says: ${l}`);
  }
  // The App Store version doesn't have Daily Debate.
  assert.doesNotMatch(text, /\bapp\b|iPhone|iPad|App Store|\bMac\b/i);
  // Drawn tiles say they are an example, and none relies on colour alone.
  const [figure] = band.match(/<figure class="db-example">[\s\S]*?<\/figure>/) || [''];
  assert.match(figure, /<figcaption><span class="db-tag">Example<\/span>/);
  assert.equal(band.split('class="db-tile ').length, figure.split('class="db-tile ').length, 'every tile is inside the example');
  const [row] = figure.match(/<ol class="db-tiles"[\s\S]*?<\/ol>/) || [''];
  assert.deepEqual([...row.matchAll(/db-tile--(\w+)"><svg[\s\S]*?<span class="sr-only">Round <\/span>(\d)<span class="sr-only">: (\w+)<\/span>/g)]
    .map((m) => [m[1], m[2], m[3].toLowerCase()]),
  [['gray', '1', 'gray'], ['yellow', '2', 'yellow'], ['green', '3', 'green'], ['yellow', '4', 'yellow'], ['green', '5', 'green']]);
  const css = read('home.css');
  for (const t of ['green', 'yellow', 'gray']) assert.match(css, new RegExp(`--db-${t}: ${helpers.TILE_HEX[t]};`), `${t} is /debate's`);
});

test('a full day says to come back tomorrow, and never sends the student to the app for Daily Debate', () => {
  // The App Store version doesn't have Daily Debate: the page's own words, and the server's that it shows.
  assert.doesNotMatch(js + page, /play (?:it |daily debate |today's debate )?in the (?:mercurius )?app/i);
  assert.ok(js.includes("'Daily Debate is full for today. Come back tomorrow.', { app: Boolean(outage) }"), 'at Start');
  assert.ok(js.includes('{ finish: t.openAttempt, app: Boolean(t.streakSafe) }'), 'on load');
  const { WEB_FULL_COPY } = require(path.join(ROOT, 'lib', 'dailyDebate.js'));
  const startCap = (/web_debate_starts: `([^`]+)`/.exec(fs.readFileSync(path.join(ROOT, 'lib', 'quotas.js'), 'utf8')) || [])[1];
  for (const copy of [WEB_FULL_COPY, startCap]) {
    assert.match(copy, /Come back tomorrow\.$/);
    assert.doesNotMatch(copy, /\bapp\b/i);
  }
});

test('/debate is a clean-URL rewrite to debate.html', () => {
  assert.match(read('_redirects'), /^\/debate\s+\/debate\.html\s+200$/m);
});

test('only first-party scripts, no inline script, and a CSP that names the API', () => {
  const scripts = [...page.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/g)];
  assert.ok(scripts.length >= 2);
  for (const [, attrs, body] of scripts) {
    assert.match(attrs, /\ssrc="\/[a-z]+\.js\?v=\d+"/, `script ${attrs} is first-party`);
    assert.equal(body.trim(), '', 'no inline script');
  }
  assert.match(page, /<script src="\/debate\.js\?v=\d+" defer><\/script>/);
  const csp = (/<meta http-equiv="Content-Security-Policy" content="([^"]+)"/.exec(page) || [])[1] || '';
  assert.match(csp, /script-src 'self'(;|$)/);
  // Production only: no loopback hosts on the live page (scripts/serve-debate-local.mjs adds them locally).
  assert.match(csp, /connect-src 'self' https:\/\/mercurius-chatbot-production\.up\.railway\.app;/);
  assert.doesNotMatch(csp, /localhost|127\.0\.0\.1|\[::1\]/);
  assert.match(csp, /object-src 'none'/);
});

test('the local test server adds exactly the hosts ?api= accepts to the CSP, on its copy only', async () => {
  const { withLoopbackCsp } = await import(path.join(ROOT, 'scripts', 'serve-debate-local.mjs'));
  const csp = (/<meta http-equiv="Content-Security-Policy" content="([^"]+)"/.exec(withLoopbackCsp(page)) || [])[1] || '';
  assert.match(csp, /connect-src 'self' https:\/\/mercurius-chatbot-production\.up\.railway\.app http:\/\/localhost:\* http:\/\/127\.0\.0\.1:\*;/);
  const loc = (href) => { const u = new URL(href); return { hostname: u.hostname, search: u.search }; };
  assert.equal(helpers.apiBase(loc('http://[::1]:8160/debate.html?api=http://[::1]:4100')), helpers.PROD_API, 'no [::1]: the CSP has no entry for it');
});

test('debate.js never writes HTML from a string, sets no cookies and sends no credentials', () => {
  assert.doesNotMatch(js, /\.innerHTML|\.outerHTML|insertAdjacentHTML|document\.write|\beval\(|new Function/);
  assert.doesNotMatch(js, /document\.cookie/);
  const fetches = [...js.matchAll(/\bfetch\(/g)].length;
  const omits = [...js.matchAll(/credentials: 'omit'/g)].length;
  assert.ok(fetches >= 3);
  assert.equal(omits, fetches, 'every fetch omits credentials');
  // Only the web app's keys, plus the unsent draft.
  const keys = (/const K = \{([^}]+)\}/.exec(js) || [])[1];
  assert.deepEqual([...keys.matchAll(/'([a-z_]+)'/g)].map((m) => m[1]).sort(),
    ['merc_age_blocked_at', 'merc_consent_version', 'merc_dd_draft', 'merc_session_id']);
});

test('the gate is the web app\'s: same constants and its wording, but for the approved /debate lines', () => {
  for (const c of ['CONSENT_VERSION = 1', 'MIN_AGE = 13', 'AGE_CHOICES = [12, 13, 14, 15, 16, 17, 18]', 'AGE_BLOCK_DAYS = 7']) {
    assert.ok(webApp.includes(c), `web/app.html has ${c}`);
    assert.ok(js.includes(c), `debate.js has ${c}`);
  }
  const lines = [
    'Welcome to Mercurius',
    'Your AI literacy tutor. Mercurius asks questions back instead of handing you answers, so you learn how AI works, and when not to trust it.',
    'How old are you?',
    "Checked in this browser only. Your age isn't saved or sent anywhere.",
    'Mercurius is for ages 13 and up',
    "Come back when you're 13. This browser stays blocked for ${AGE_BLOCK_DAYS} days. Your age itself isn't saved. If it's a mistake, ask a teacher or parent.",
    'Before you start',
    "Here's exactly what happens with what you type.",
    'Read the privacy policy',
    "I understand my messages are sent to Anthropic's Claude to generate replies",
    'Agree and continue',
    'Mercurius is paused',
    'Review the agreement',
    "What Mercurius can't do",
    'Three things to keep in mind every time you chat.',
    'It can be wrong. Check important claims against a real source.',
    "It isn't a counselor, doctor or lawyer.",
    "If you're in crisis, call or text 988, or text HOME to 741741.",
  ];
  for (const l of lines) {
    assert.ok(webApp.includes(l), `web/app.html still says: ${l}`);
    assert.ok(js.includes(l), `debate.js says: ${l}`);
  }
  // The web app's lines that don't fit /debate (tools, chats saved here, a
  // sidebar) are replaced by the founder-approved /debate wording (2026-12-20).
  const replaced = [
    ["Your messages, and anything you paste into the tools, are sent through our server to Anthropic's Claude to generate replies. Our server keeps your chat messages for 90 days.",
      "Your arguments are sent through our server to Anthropic's Claude to score them and write Merc's replies. Our server keeps your debate messages for 90 days, and your side, tiles and score for 400 days."],
    ["There's no account. Mercurius uses an anonymous ID stored in this browser to keep your chats together.",
      "There's no account. Mercurius uses an anonymous ID stored in this browser to keep your debates together. Your device's time zone is sent so a new debate starts at your midnight; it isn't stored."],
    ["Your chats are saved in this browser. On a shared computer, choose Delete my data in the sidebar when you're done.",
      "On a shared computer, choose Delete my data at the bottom of this page when you're done."],
    ['You can agree any time. Nothing is sent until you do.',
      'You can agree any time. Nothing you type is sent until you do.'],
  ];
  for (const [app, debate] of replaced) {
    assert.ok(webApp.includes(app), `web/app.html still says: ${app}`);
    assert.ok(!js.includes(app), `debate.js no longer says: ${app}`);
    assert.ok(js.includes(debate), `debate.js says the approved: ${debate}`);
  }
  // Nothing is POSTed before the gate: /start sends consentVersion and checks consent first.
  assert.match(js, /async function start\(number, side\) \{\n\s+if \(!consented\(\)\) \{ openGate/);
  assert.match(js, /consentVersion: CONSENT_VERSION/);
});

test('share text: the exact format, and never the topic, the side or anything typed', () => {
  const r = {
    number: 14, tiles: ['green', 'yellow', 'green', 'gray', 'green'], score: 73, streak: 6,
    // Fields a careless caller might pass: none may leak.
    side: 'against', topic: 'Homework should be optional.', argument: 'my secret argument', title: 'Homework should be optional.',
  };
  const text = helpers.shareText(r);
  assert.equal(text, 'Mercurius Daily Debate #14\n🟩🟨🟩⬜🟩  73/100\n🔥 6 day streak\nhttps://trymercurius.com/get');
  for (const leak of ['against', 'Homework', 'secret', 'For', 'optional']) assert.ok(!text.includes(leak), leak);
  assert.equal(helpers.shareText({ ...r, streak: 0 }), 'Mercurius Daily Debate #14\n🟩🟨🟩⬜🟩  73/100\nhttps://trymercurius.com/get');
  assert.match(helpers.shareText({ ...r, streak: 1 }), /\n🔥 1 day streak\n/);
  assert.doesNotMatch(helpers.shareText(r), /\?/, 'the link has no query string');
  // Junk never reaches the line.
  assert.equal(helpers.shareText({ number: '14<b>', tiles: ['green', '<img>', 'blue'], score: '99', streak: 'x' }),
    'Mercurius Daily Debate #0\n🟩  0/100\nhttps://trymercurius.com/get');
});

test('the API is production unless the page itself is local and ?api= names a local server', () => {
  const loc = (href) => { const u = new URL(href); return { hostname: u.hostname, search: u.search }; };
  assert.equal(helpers.apiBase(loc('https://trymercurius.com/debate')), helpers.PROD_API);
  assert.equal(helpers.apiBase(loc('https://trymercurius.com/debate?api=http://localhost:4100')), helpers.PROD_API);
  assert.equal(helpers.apiBase(loc('https://trymercurius.com/debate?api=https://evil.example')), helpers.PROD_API);
  assert.equal(helpers.apiBase(loc('http://localhost:8160/debate.html?api=http://localhost:4100')), 'http://localhost:4100');
  assert.equal(helpers.apiBase(loc('http://127.0.0.1:8160/debate.html?api=http://127.0.0.1:4100')), 'http://127.0.0.1:4100');
  assert.equal(helpers.apiBase(loc('http://localhost:8160/debate.html?api=https://evil.example')), helpers.PROD_API);
  assert.equal(helpers.apiBase(loc('http://localhost:8160/debate.html?api=http://localhost:4100/path')), helpers.PROD_API);
  assert.equal(helpers.apiBase(loc('http://localhost:8160/debate.html')), helpers.PROD_API);
});

test('countdown and tiles', () => {
  assert.equal(helpers.formatCountdown(51751), '14:22:31');
  assert.equal(helpers.formatCountdown(-5), '00:00:00');
  assert.equal(helpers.isoDuration(3661), 'PT1H1M1S');
  assert.deepEqual(helpers.cleanTiles(['green', 'nope', 'gray', 'yellow', 'green', 'green', 'gray']), ['green', 'gray', 'yellow', 'green', 'green']);
  // API.md §10.6: the fixed tile colours.
  assert.equal(helpers.TILE_HEX.green, '#22C55E');
  assert.equal(helpers.TILE_HEX.yellow, '#F2B53C');
  // The app's DebateTilePalette.grayHex (DesignSystem/DebateTileTokens.swift), so web and app images match.
  assert.equal(helpers.TILE_HEX.gray, '#8A8FA8');
  const css = read('debate.css');
  assert.match(css, /--dd-green: #22C55E;/);
  assert.match(css, /--dd-yellow: #F2B53C;/);
  assert.match(css, new RegExp(`--dd-gray: ${helpers.TILE_HEX.gray};`));
});

test('the side line uses the side buttons\' words', () => {
  assert.equal(helpers.sideLine('for', 'against'), 'You picked For. Mars argues Against.');
  assert.equal(helpers.sideLine('against', 'for'), 'You picked Against. Mars argues For.');
});

test('consent first: no viewed tally, no session id and no side picker before the gate passes', () => {
  // The viewed tally goes out only once the debate itself is shown, after consent.
  assert.match(js, /function markViewed\(\) \{\n\s+if \(S\.viewedSent \|\| !consented\(\)\) return;/);
  assert.equal((js.match(/tally\('viewed'\)/g) || []).length, 1);
  // /today goes without the id until consent, so the gate reloads it rather than jumping to the picker.
  assert.match(js, /if \(!consented\(\)\) \{ openGate\(\(\) => load\(\{ focus: true \}\), \{ focus \}\); return; \}\n\s+showPick\(\{ focus \}\);/);
  assert.doesNotMatch(js, /openGate\(\(\) => showPick/);
});

test('an unfinished earlier debate can be finished from the resting / full / come-back notes', () => {
  assert.match(page, /<button type="button" class="btn btn-primary" id="dd-note-finish" hidden><\/button>/);
  assert.equal((js.match(/\{ finish: t\.openAttempt(?: \}|, )/g) || []).length, 2);
});

test('the countdown stops whenever the gate or the picker takes over, and on every load', () => {
  for (const fn of ['async function load', 'function openGate', 'function showPick']) {
    assert.match(js, new RegExp(`${fn}\\([^)]*\\) \\{\\n(?:\\s+[^\\n]*\\n){0,1}\\s+stopCountdown\\(\\);`), fn);
  }
});

test('Mars thinking is one announcement through #dd-live, not a status role on a list item', () => {
  assert.doesNotMatch(js, /dd-typing', role:/);
  assert.match(js, /\$\('dd-live'\)\.textContent = 'Mars is thinking\.';/);
});

test('the off state: coming soon, with the /get link, and no POST while off', () => {
  assert.match(js, /'Daily Debate is coming soon'/);
  assert.match(page, /id="dd-note-app" href="\/get"/);
  // The disabled branch shows the note before anything else runs.
  assert.match(js, /r\.status === 404 \|\| \(r\.ok && r\.data && r\.data\.enabled === false\)\) \{ noteOff\(\); return; \}/);
});

test('the consent checkbox is named by its sentence: <label for> as well as wrapping', () => {
  assert.match(js, /h\('label', \{ class: 'dd-check', for: 'dd-consent' \}, h\('input', \{ type: 'checkbox', id: 'dd-consent' \}\)/);
});

test('the gate takes focus only after an action, not on the first page load', () => {
  assert.match(js, /function showGate\(step, \{ focus = true \} = \{\}\) \{[\s\S]*?if \(t && focus\) t\.focus\(\);/);
  assert.match(js, /if \(ageBlocked\(\)\) \{ showUnderThirteen\(\{ focus \}\); return; \}/);
});

test('a dropped connection mid-round keeps the argument and says what happened', () => {
  assert.match(js, /r\.timeout \? "Mars didn't answer in time\. Your argument is still here: send it again\."/);
  assert.match(js, /"Couldn't reach Mars\. Your argument is still here: check your connection and send it again\."/);
});

test('under 13 found mid-debate (D9): the 7-day block, and nothing of that debate kept in this browser', () => {
  // One helper for both ways in: the age step and the API's mid-debate under13 answer.
  const fn = (/function blockUnderThirteen\(\) \{\n([\s\S]*?)\n  \}\n/.exec(js) || [])[1] || '';
  assert.ok(fn, 'blockUnderThirteen exists');
  // The block and the gate: consent forgotten, merc_age_blocked_at set now (7 days), the under-13 screen.
  assert.match(fn, /ls\.del\(K\.consent\); ls\.set\(K\.ageBlock, String\(Date\.now\(\)\)\);/);
  assert.match(fn, /showUnderThirteen\(\);\s*$/);
  // The unsent argument: the stored draft (every puzzle and round) and the box.
  assert.match(fn, /ls\.del\(K\.draft\)/);
  assert.match(fn, /input\.value = ''; input\.dataset\.k = '';/);
  // What the server has deleted isn't left on the page or in memory either.
  assert.match(fn, /\$\('dd-thread'\)\.replaceChildren\(\); \$\('dd-done-thread'\)\.replaceChildren\(\);/);
  assert.match(fn, /\$\('dd-live'\)\.textContent = '';/);
  assert.match(fn, /S\.attempt = null; S\.result = null; S\.today = null; S\.pending = null;/);
  // Both callers use it, and nothing else sets the block.
  assert.match(js, /if \(r\.ok && d\.outcome === 'under13'\) \{\n(?:\s+\/\/[^\n]*\n)*\s+blockUnderThirteen\(\);\n\s+return;/);
  assert.match(js, /if \(age >= MIN_AGE\) showGate\('disclosure'\);\n\s+else blockUnderThirteen\(\);/);
  assert.equal((js.match(/ls\.set\(K\.ageBlock/g) || []).length, 1);
  // The block outlasts a reload, and the under-13 screen says it lasts 7 days (copy unchanged).
  assert.match(js, /AGE_BLOCK_DAYS = 7/);
  assert.match(js, /This browser stays blocked for \$\{AGE_BLOCK_DAYS\} days\./);
});

test('the privacy page says what Daily Debate keeps, in the founder-approved words (2026-12-20), two sentences corrected to match the code (2026-12-21)', () => {
  const html = read('privacy.html').replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ');
  for (const l of [
    "Daily Debate. Your arguments and Merc's replies are kept for 90 days; your side, tiles and score for 400 days.",
    'We keep anonymous daily totals for Daily Debate (how many times it was opened, how many results were shared and how many reminders were turned on). They are not linked to any person or device.',
    "On the website, Daily Debate makes an anonymous random id and keeps it in this browser to hold your debates together. We don't use extra cookies, third-party scripts or analytics.",
    'To limit abuse, we count how many web debates are started from each network each day. We store a scrambled (hashed) form of the network address, never a session id, and delete it after 2 days.',
    'The website also keeps an unsent argument in this browser until it is sent or deleted.',
    "Daily Debate: your arguments and Merc's replies 90 days",
    'Daily Debate: your side, tiles and score 400 days',
    'Effective: December 21, 2026',
  ]) assert.ok(html.includes(l), `privacy.html says: ${l}`);
});

// ── Fixes from the end-to-end run before launch (2026-12-21) ──────────────

test('a crisis reply keeps the support copy but not the message: no draft, an empty box', () => {
  // The draft was saved while typing; restore() used to put the sentence back in
  // the box and leave it in localStorage, so a reload (or the next person on a
  // shared computer) got it back without the support copy.
  const branch = (/if \(r\.ok && d\.outcome === 'crisis'\) \{\n([\s\S]*?)\n    \}\n/.exec(js) || [])[1] || '';
  assert.ok(branch, 'the crisis branch is a block');
  assert.match(branch, /saveDraft\(a, ''\);/);
  assert.match(branch, /input\.value = '';/);
  assert.match(branch, /restore\(d\.message \|\| CRISIS_LINE, 'crisis', ''\);/);
  assert.ok(branch.indexOf("saveDraft(a, '')") < branch.indexOf('restore('), 'the draft goes before showPlay() could reload it');
  // restore() puts back what it is given (the argument by default, nothing after a crisis).
  assert.match(js, /const restore = \(msg, kind, keep = text\) => \{ \$\('dd-live'\)\.textContent = ''; showPlay\(\{ alert: \[msg, kind\] \}\); input\.value = keep;/);
  // The support copy is written before anything else is drawn, Mars included.
  assert.match(body('showPlay'), /^\s*alertBox\(\.\.\.alert\);/);
});

test('the control that takes focus after a round is scrolled into view, not left below the fold', () => {
  const fn = (/function focusInView\(el, block\) \{\n([\s\S]*?)\n  \}\n/.exec(js) || [])[1] || '';
  assert.ok(fn, 'focusInView exists');
  // Its block (the form or the result row) is brought into view first, then focus without a second jump.
  assert.match(fn, /b\.scrollIntoView\(\{ block: 'nearest', behavior: reduceMotion\(\) \? 'auto' : 'smooth' \}\)/);
  assert.ok(fn.indexOf('scrollIntoView') < fn.indexOf("el.focus({ preventScroll: true })"));
  // focusInView is the only place that focuses with preventScroll.
  assert.equal((js.match(/preventScroll: true/g) || []).length, 1);
  // After a scored round, after restore() (errors, crisis), and on showPlay({ focus }).
  assert.match(js, /if \(a\.status === 'complete'\) focusInView\(\$\('dd-see-result'\), \$\('dd-finish'\)\);\n\s+else focusInView\(input, \$\('dd-form'\)\);/);
  assert.match(js, /input\.value = keep; updateCount\(\); focusInView\(input, \$\('dd-form'\)\); \};/);
  assert.match(js, /if \(focus\) \{ if \(finished\) focusInView\(\$\('dd-see-result'\), \$\('dd-finish'\)\); else focusInView\(\$\('dd-input'\), \$\('dd-form'\)\); \}/);
  // The old pattern (scroll the last thread item, then focus the box below it) is gone.
  assert.doesNotMatch(js, /lastElementChild;\n\s+if \(last && last\.scrollIntoView\)/);
});

test('the "starts soon" and "come back tomorrow" notes show the countdown; other notes don\'t', () => {
  assert.match(page, /<p class="dd-next" id="dd-note-next" hidden><span id="dd-note-next-label"><\/span> <time id="dd-note-countdown"><\/time><\/p>/);
  // note() hides the line unless asked, so offline / couldn't load / resting never show a stale time.
  assert.match(js, /\$\('dd-note-next'\)\.hidden = !next;/);
  assert.match(js, /note\('Daily Debate starts soon', [^\n]*\{ next: 'Opens in' \}\);\n\s+startCountdown\(t\.nextInSec, \$\('dd-note-countdown'\)\);/);
  assert.match(js, /note\('Come back tomorrow', [^\n]*next: 'Next debate in' \}\);\n\s+startCountdown\(t\.nextInSec, \$\('dd-note-countdown'\)\);/);
  // No countdown runs without somewhere to show it.
  assert.doesNotMatch(js, /startCountdown\([^)]*, null\)/);
  // The note's wording is unchanged.
  assert.match(js, /'The first debate isn\\'t open yet\. Until then, try Mercurius in the app\.'/);
  assert.match(js, /'There\\'s nothing to play here today\. A new debate starts at midnight\.'/);
});

// ── The face-off redesign (2026-12-25) ────────────────────────────────────

const css = read('debate.css');
const cast = read('cast.js');
// The acting itself, loaded as scripts/build-cast.mjs loads it.
const box = {};
vm.runInNewContext(cast, box);
const { CastCore } = box;
const main = (/<main id="main"[\s\S]*?<\/main>/.exec(page) || [''])[0];
/** The body of a top-level function of debate.js. */
const body = (name) => (new RegExp(`\\n  (?:async )?function ${name}\\([^\\n]*\\) \\{\\n([\\s\\S]*?)\\n  \\}\\n`).exec(js) || [])[1] || '';

test('no style attributes or <style> blocks, in the page or from the script (the CSP\'s style-src is \'self\')', () => {
  assert.doesNotMatch(page, /\sstyle\s*=/i);
  assert.doesNotMatch(page, /<style\b/i);
  assert.doesNotMatch(js, /setAttribute\(\s*['"`]style|cssText|createElement\(['"`]style|\{[^}\n]*\bstyle:/);
});

test('one Mars on the page: a still that cast.js moves, hidden from screen readers, moved between slots', () => {
  assert.equal(page.split('cast/mars.svg').length - 1, 1);
  assert.match(main, /<span class="dd-mars" aria-hidden="true"><img id="dd-mars" src="\/assets\/brand\/cast\/mars\.svg" alt="" width="230" height="320" \/><\/span>/);
  // One figure, made once; he is put in a slot, never copied into one.
  assert.equal((js.match(/Cast\.figure\(/g) || []).length, 1);
  assert.match(body('placeMars'), /him\.parentNode !== slot\) slot\.append\(him\);/);
  assert.doesNotMatch(js, /cloneNode/);
  assert.doesNotMatch(main + css, /dd-merc|m-wing/, 'the inline Merc is gone');
  const ids = [...page.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]);
  assert.equal(new Set(ids).size, ids.length, 'no id twice');
  // Every view he appears in has a slot; play has one for a phone and one for a wide screen.
  for (const v of ['dd-note', 'dd-gate', 'dd-pick', 'dd-done']) {
    const at = main.indexOf(`id="${v}"`);
    const next = main.indexOf('class="dd-view', at + 1);
    assert.match(main.slice(at, next === -1 ? undefined : next), /data-mars-slot/, v);
  }
  assert.match(main, /data-mars-slot="phone"/);
  assert.match(main, /data-mars-slot="wide"/);
  // The script and the stylesheet switch layout at the same width.
  assert.match(js, /matchMedia\('\(min-width: 56\.25em\)'\)/);
  assert.match(css, /@media \(min-width: 56\.25em\) \{/);
});

test('Mars reacts to the returned tile and nothing else, and cast.js draws every pose the script asks for', () => {
  assert.match(body('showPlay'), /pose\(calm \? 'calm' : last \? cleanTiles\(\[last\.tile\]\)\[0\] \|\| 'yellow' : 'speaking', /);
  // He plays it once, as the tile lands. A reload or an error only puts him back in its pose.
  assert.match(body('showPlay'), /popLast \? \{ again: true, wait: 0\.42 \} : \{ done: true \}\);/);
  assert.equal((js.match(/popLast: true/g) || []).length, 1);
  const POSES = ['cross', 'speaking', 'listening', 'working', 'green', 'yellow', 'gray', 'finish', 'calm'];
  for (const p of POSES) assert.ok(cast.includes(`case '${p}':`), `cast.js acts ${p}`);
  for (const [, p] of js.matchAll(/pose\('([a-z]+)'/g)) assert.ok(p === 'ready' || POSES.includes(p), `a pose cast.js has: ${p}`);
  // The three tiles differ by more than his face: arm out, shield up, leaning in.
  const [green, yellow, gray] = ['green', 'yellow', 'gray'].map((t) => ({ ...CastCore.POSE, ...CastCore.act.mars(t, 60, 0) }));
  assert.ok(green.gesture > 1 && green.open > 0.5 && yellow.gesture === 0 && gray.gesture < 0.6);
  assert.ok(yellow.guard === 1 && green.guard <= 0 && gray.guard <= 0);
  assert.ok(gray.lean > 4 && green.lean === 0 && yellow.lean === 0);
  assert.ok(gray.smile > 0.5, 'gray is never a frown');
  // In the board's small slot only his head shows, so there the face alone differs.
  const [g1, y1, n1] = [['green', green], ['yellow', yellow], ['gray', gray]].map(([t, p]) => CastCore.headOnly(t, p));
  for (const p of [g1, y1, n1]) assert.deepEqual([p.guard, p.gesture, p.lean, p.hop], [0, 0, 0, 0], 'no shield, hand or lean cut off by its edge');
  assert.ok(g1.open > 0.5 && y1.open === 0 && n1.open === 0, 'only green laughs');
  assert.ok(y1.lookX < 0 && n1.lookX > 0 && y1.tilt < 0 && n1.tilt > 0 && n1.lookY === 1, 'yellow looks away, gray looks down');
  assert.ok(n1.smile > 0.5);
  // The same finish for every score.
  assert.match(body('showDone'), /pose\('finish', \{ done: true \}\);/);
  assert.doesNotMatch(js, /pose\([^)]*score/);
  // Nothing invented: no health, no odds, no one "winning".
  assert.doesNotMatch(main + js, /\bwinning\b|\blosing\b|health bar|\bHP\b|you're ahead/i);
});

test('the opponent is Mars, by name only; Merc is left in the approved consent line and nowhere else', () => {
  // Words a student can meet: the page without its comments, and the script's strings.
  const words = page.replace(/<!--[\s\S]*?-->/g, '').replace(/og:image:alt"[^>]*>/, '');
  assert.doesNotMatch(words, /\bMerc\b/);
  const code = js.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');
  assert.deepEqual(code.match(/[^.]*\bMerc\b[^.]*\./g).map((x) => x.replace(/^[\s\S]*"/, '')),
    ["Your arguments are sent through our server to Anthropic's Claude to score them and write Merc's replies."]);
  assert.match(main, /<span class="dd-corner-who">Mars<\/span>/);
  assert.doesNotMatch(words + code, /Mars(?:\s*[·,:|(-]\s*|\s+the\s+)(?:Debate|debater|opponent|sparring)/i, 'no role after the name');
  assert.match(page, /name="description" content="One topic a day, five rounds against Mars\./);
});

test('a crisis answer: no reaction, no motion, nothing to argue with beside the support copy', () => {
  const branch = (/if \(r\.ok && d\.outcome === 'crisis'\) \{\n([\s\S]*?)\n    \}\n/.exec(js) || [])[1] || '';
  // Calm is set before the play view is drawn again, so no pose, flip or fade starts first.
  assert.ok(branch.indexOf('endMotion(); S.calm = true;') !== -1);
  assert.ok(branch.indexOf('S.calm = true') < branch.indexOf('restore('));
  assert.doesNotMatch(branch, /startMotion|flyToTile/);
  const play = body('showPlay');
  assert.match(play, /classList\.toggle\('is-calm', calm\)/);
  assert.match(play, /now: finished \|\| calm \? 0 : a\.nextRound/, 'no highlighted slot');
  assert.match(play, /\$\('dd-turn'\)\.replaceChildren\(\.\.\.\(calm \? \[\] : turnNodes\(a, p\)\)\);/, 'his last point steps aside');
  assert.match(play, /withPoint: calm/, 'and waits, closed, in Earlier rounds');
  assert.match(css, /main\.dd \.is-calm, main\.dd \.is-calm \* \{ animation: none !important; transition: none !important; \}/);
  // The landing motion starts only for a scored round.
  assert.equal((js.match(/startMotion\('is-landing'/g) || []).length, 1);
  assert.match(js, /if \(r\.ok && d\.outcome === 'scored'\) \{[\s\S]*?startMotion\('is-landing'[\s\S]*?return;\n    \}\n    if \(r\.ok && d\.outcome === 'crisis'\)/);
  // Mars: one picture with a quiet face. Not a cue, so nothing plays, and typing doesn't set him off.
  assert.match(body('pose'), /if \(name === 'calm'\) tellMars\('hold', name\);\n\s+else \{/);
  assert.match(body('hear'), /^\s*if \(S\.calm\) return;/);
  assert.match(cast, /step\(dt\) \{\n\s+if \(this\.held\) return false;/, 'a held figure is never stepped');
  assert.deepEqual({ ...CastCore.act.mars('calm', 0, 0) }, { ...CastCore.act.mars('calm', 60, 60) });
  // The tilt levels his mouth, which is drawn at a slant: upright he looks doubtful.
  assert.deepEqual(Object.keys(CastCore.act.mars('calm', 0, 0)), ['smile', 'tilt'], 'no arm, no lean, no look');
  assert.ok(CastCore.act.mars('calm', 0, 0).smile < 0.3, 'and no grin');
  // His still does grin, so without the canvas he isn't there at all.
  assert.match(css, /main\.dd \.dd-mars:has\(> \[data-pose="calm"\]:last-child\) \{ visibility: hidden; \}/);
  // It lasts until the next argument goes out, or a fresh load.
  assert.match(body('sendRound'), /S\.calm = false;/);
  assert.match(body('load'), /S\.calm = false;/);
});

test('reduced motion: every animation and transition is opt-in, and the script starts no sequence', () => {
  // Strip the one no-preference block that holds the page's motion; what is left may only turn motion off.
  const at = css.indexOf('@media (prefers-reduced-motion: no-preference) {');
  assert.ok(at > 0);
  const end = css.indexOf('\n}\n', at);
  const rest = css.slice(0, at) + css.slice(end);
  assert.deepEqual((rest.match(/(?:^|[\s{;])(?:animation|transition)[a-z-]*:[^;}]*/g) || []).map((x) => x.trim().replace(/^[{;]\s*/, '')),
    ['animation: none !important', 'transition: none !important']);
  assert.match(body('startMotion'), /if \(reduceMotion\(\) \|\| document\.hidden\) return false;/);
  // Mars takes a pose as one picture (cast.js, hold), and is never stepped.
  assert.match(js, /Cast\.figure\(\$\('dd-mars'\), 'mars', \{ holds: true, air: 40 \}\)/);
  assert.match(cast, /if \(!still\.matches\) go\(\); else if \(this\.holds\) this\.hold\(name\);/);
  // The ghost flies only inside a sequence that started, and the counting score needs one too.
  assert.match(js, /if \(moving\) ghost = flyToTile\(from, rr\.round\);/);
  assert.match(body('reveal'), /if \(!startMotion\('is-reveal', 2600, settle\)\) return;/);
  // A key or a tap ends any sequence at its final state.
  assert.match(js, /for \(const e of \['keydown', 'pointerdown'\]\) document\.addEventListener\(e, endMotion/);
});

test('the real score is there at once: in the heading\'s name, not in the number that counts up', () => {
  const done = body('showDone');
  assert.ok(done.indexOf('score.textContent = finalScore;') !== -1);
  assert.ok(done.indexOf("setAttribute('aria-label', `Score: ${a.score} out of 100`)") < done.indexOf('reveal(a.score, score)'));
  assert.match(main, /<span class="dd-score-n" id="dd-score" aria-hidden="true"><\/span>/);
  // It plays once, after "See your result": never on a reload or a return to the tab.
  assert.match(done, /if \(refresh\) \{ toTop\(\); reveal\(a\.score, score\); \}/);
});

test('today\'s topic is not shown to someone under 13 or paused', () => {
  assert.match(body('showGate'), /const topic = step !== 'underThirteen' && step !== 'paused' && S\.today && S\.puzzle \? S\.puzzle\.title : '';/);
});

test('nothing of a deleted or blocked debate is left on the page', () => {
  const clear = body('clearTurn');
  // A crisis answer leaves no trace either: not the copy, not its colours, not the last announcement.
  assert.match(clear, /\$\('dd-live'\)\.textContent = ''; alertBox\(''\);/);
  assert.match(clear, /\$\('dd-app'\)\.classList\.remove\('is-calm'\); \$\('dd-play'\)\.classList\.remove\('is-crisis'\);/);
  for (const id of ['dd-turn', 'dd-play-tiles', 'dd-play-topic', 'dd-play-side', 'dd-mars-side', 'dd-you-side', 'dd-well', 'dd-try']) assert.ok(clear.includes(`'${id}'`), id);
  assert.match(clear, /setSent\(''\);/);
  assert.match(body('blockUnderThirteen'), /clearTurn\(\);/);
  assert.match(js, /\$\('dd-done-thread'\)\.replaceChildren\(\); clearTurn\(\);\n\s+\$\('dd-erase-status'\)\.textContent = 'Deleted/);
  // A round that comes back after Delete my data isn't drawn.
  assert.match(body('sendRound'), /if \(S\.attempt !== a\) return;[^\n]*\n\s+handleRound\(/);
});

test('Delete my data stops a resend: one id for every try, and nothing sent after it', () => {
  for (const [fn, token] of [['sendRound', 'S\\.pending'], ['start', 'S\\.starting']]) {
    const f = body(fn);
    assert.ok(f, fn);
    assert.equal((f.match(/sessionId\(\)/g) || []).length, 1, `${fn} reads the id once`);
    assert.ok(f.indexOf('const id = sessionId()') !== -1 && f.indexOf('sessionId()') < f.indexOf('for (let tries'), `${fn} reads it before the loop`);
    assert.match(f, /body: \{ sessionId: id, /);
    // Checked after the answer, after the wait, and before anything is drawn.
    assert.match(f, new RegExp(`if \\(${token} !== mine \\|\\| r\\.ok \\|\\| [^\\n]*\\) break;\\n\\s+await sleep\\(wait \\* 1000\\);\\n\\s+if \\(${token} !== mine\\) break;`), fn);
    assert.match(f, new RegExp(`if \\(${token} !== mine\\) return;`), fn);
  }
  assert.match(js, /\[K\.session, K\.consent, K\.draft\]\.forEach\(ls\.del\);\n\s+S\.attempt = null; S\.result = null; S\.today = null; S\.pending = null; endStart\(\);/);
});

test('the side can\'t change while the debate is starting', () => {
  assert.match(js, /const b = e\.target\.closest\('\.dd-side'\); if \(!b \|\| S\.starting\) return;/);
});

test('a crisis answer is never covered: the board is not pinned over the support copy', () => {
  assert.match(css, /main\.dd \.is-crisis \.dd-board \{ position: static; \}/);
  // No later rule pins it again.
  assert.equal((css.match(/position: sticky/g) || []).length, 1);
  assert.match(body('restTurn'), /toBoard\(\);\n\s+if \(S\.calm\) return;/);
  assert.match(js, /if \(b\.scrollIntoView && !S\.calm\)/);
  // Seen in iPhone Safari with its keyboard up: a two-line box pushed the 988 line off the top.
  assert.match(js, /input\.rows = calm \? 1 : 2;/);
  assert.match(css, /main\.dd \.is-crisis \.dd-input \{ min-height: 2\.75rem; \}/);
});

test('large text: names that outgrow their half stack, and a row that takes focus stops under the board', () => {
  const fit = body('fitRows');
  assert.match(fit, /row\.classList\.toggle\('is-stacked', /);
  assert.match(fit, /play\.classList\.toggle\('is-stacked', /);
  assert.match(fit, /setProperty\('--dd-board', /);
  assert.match(body('show'), /fitRows\(\);/);
  assert.match(css, /main\.dd \.dd-side-row\.is-stacked \{ grid-template-columns: 1fr;/);
  assert.match(css, /main\.dd \.dd-play :is\(summary, [^)]*\) \{ scroll-margin-top: var\(--dd-board, 0px\); \}/);
});

test('an unplayed round is not listed as an earlier one: its row says it holds the point to answer', () => {
  assert.match(body('rowNodes'), /rows\.unshift\(row\(null, 'The point to answer', null, /);
});

test('a turn comes to rest in one move, with See your result on screen', () => {
  const rest = body('restTurn');
  assert.match(rest, /if \(!\$\('dd-finish'\)\.hidden\) \{ showBox\(\$\('dd-finish'\)\); return; \}/);
  // The late landing goes to the same place, not back to the top.
  assert.match(body('settleTurn'), /Date\.now\(\) - landedAt < 1500 && !\$\('dd-play'\)\.hidden\) restTurn\(\);/);
  assert.match(js, /showPlay\(\{ popLast: true \}\);\n\s+restTurn\(\);/);
});

test('the board can stick, and the box never zooms the page on an iPhone', () => {
  // overflow on an ancestor would make the sticky board scroll away.
  const stage = (/main\.dd \.dd-stage \{([^}]*)\}/.exec(css) || [])[1] || '';
  assert.doesNotMatch(stage, /overflow/);
  assert.match(css, /main\.dd \.dd-board \{\n  position: sticky;/);
  for (const [, rem] of css.matchAll(/\.dd-input \{[^}]*font-size: ([\d.]+)rem/g)) assert.ok(Number(rem) >= 1, 'at least 16px');
  // On a touch screen focus goes to the box's label, so the keyboard doesn't cover the answer.
  assert.match(js, /if \(el === \$\('dd-input'\) && TOUCH\.matches\) el = \$\('dd-round-label'\);/);
  assert.match(main, /<label class="dd-label" for="dd-input" id="dd-round-label" tabindex="-1">/);
});

test('a new step or view starts at its top (iOS Safari keeps the old scroll when a heading takes focus)', () => {
  assert.match(body('showGate'), /if \(focus\) toTop\(\);\n\s+const t = \$\('dd-gate-title'\); if \(t && focus\) t\.focus\(\);/);
  assert.match(body('showPick'), /if \(focus\) \{ toTop\(\); \$\('dd-topic'\)\.focus\(\); \}/);
  // Every note that takes focus does the same.
  assert.equal((js.match(/\$\('dd-note-title'\)\.focus\(\)/g) || []).length, (js.match(/toTop\(\); \$\('dd-note-title'\)\.focus\(\)/g) || []).length);
});

test('the turn stays put around an iPhone keyboard', () => {
  // Rects and offsetTop don't add up on iOS with the keyboard open, so the box is measured in page coordinates.
  assert.match(body('showBox'), /VV\.pageTop \+ VV\.height/);
  assert.doesNotMatch(body('showBox'), /offsetTop \+/);
  // Only while the box has focus, on a small screen, and with the page not zoomed by the reader.
  assert.match(js, /const typing = \(\) => document\.activeElement === \$\('dd-input'\) && !WIDE\.matches && \(!VV \|\| Math\.abs\(VV\.scale - 1\) < 0\.01\);/);
  assert.match(body('settleTurn'), /if \(typing\(\)\) \{ toBoard\(\); showBox\(\); \}/);
  // The verdict, the support copy, or an error is brought back under the board once the keyboard is gone.
  assert.match(js, /if \(r\.ok && d\.outcome === 'scored'\) \{[\s\S]*?landTurn\(\);\n      return;/);
  assert.match(js, /if \(r\.ok && d\.outcome === 'crisis'\) \{[\s\S]*?landTurn\(\);\n      return;/);
  assert.match(js, /const fail = \(msg\) => \{ restore\(msg\); landTurn\(\); \};/);
  assert.equal((js.match(/landTurn\(\);/g) || []).length, 3);
  // Touching the page cancels it.
  assert.match(js, /landedAt = 0; later\.forEach\(clearTimeout\);/);
});
