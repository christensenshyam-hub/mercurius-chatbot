'use strict';

// How long things are kept, as the iPhone and Mac app says it, against the
// server's defaults (lib/scheduler.js). tests/safetyCore.test.js does the
// same for the server's own words.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.join(__dirname, '..');
const SOURCES = path.join(ROOT, 'ios', 'Packages');
const scheduler = fs.readFileSync(path.join(ROOT, 'lib', 'scheduler.js'), 'utf8');

/** The default window of one purge, in its own unit. */
function kept(env) {
  const m = scheduler.match(new RegExp(`env: '${env}', def: (\\d+)`));
  assert.ok(m, `lib/scheduler.js no longer declares ${env} the way this test reads it`);
  return Number(m[1]);
}

/** A Swift string constant, its "a" + "b" pieces joined. */
function copy(file, name) {
  const swift = fs.readFileSync(path.join(SOURCES, file), 'utf8');
  const m = swift.match(new RegExp(`static let ${name}\\s*=\\s*((?:"[^"]*"\\s*\\+?\\s*)+)`));
  assert.ok(m, `${file}: no ${name}`);
  return [...m[1].matchAll(/"([^"]*)"/g)].map((piece) => piece[1]).join('');
}

const GATE = 'AppFeature/Sources/GateDraftCopy.swift';
const PRIVACY = 'SettingsFeature/Sources/PrivacyDraftCopy.swift';
// [file, constant, how it gives the days for chats, and for a reported one]
const CLAIMS = [
  [GATE, 'welcomeRetention', /^Our server deletes messages after (\d+) days \((\d+) if you report one\)/],
  [GATE, 'disclosureRetention', /^Our server keeps your messages for (\d+) days, then deletes them \((\d+) days for one you report\)/],
  [PRIVACY, 'howLong', /^Our server keeps your chats and Daily Debate messages under your anonymous ID for (\d+) days, .* are kept for (\d+) days\./],
];

describe('what the app says about how long things are kept', () => {
  for (const [file, name, pattern] of CLAIMS) {
    const said = () => {
      const m = copy(file, name).match(pattern);
      assert.ok(m, `${name} no longer reads the way this test expects`);
      return m;
    };
    test(`${name}: chats, as long as the server's default`, () => {
      assert.equal(Number(said()[1]), kept('MESSAGE_RETENTION_DAYS'));
    });
    test(`${name}: a reported message, as long as the server's default`, () => {
      assert.equal(Number(said()[2]), kept('REPORT_RETENTION_DAYS'));
    });
  }

  test('howLong: a photo with no reply, an hour like the server\'s default', () => {
    assert.match(copy(PRIVACY, 'howLong'), /or after an hour if there is no reply/);
    assert.equal(kept('IMAGE_RETENTION_HOURS'), 1);
  });

  test('Daily Debate: the record and its daily totals, as long as the server\'s default', () => {
    assert.equal(Number(copy(PRIVACY, 'howLong').match(/side, tiles and score in each debate for (\d+) days/)[1]), kept('DAILY_DEBATE_RETENTION_DAYS'));
    assert.equal(Number(copy(PRIVACY, 'usage').match(/\((\d+) for Daily Debate\)/)[1]), kept('DAILY_DEBATE_RETENTION_DAYS'));
  });

  test('usage counts, as long as the server\'s default', () => {
    const m = copy(PRIVACY, 'usage').match(/kept for (\d+) days/);
    assert.ok(m);
    assert.equal(Number(m[1]), kept('USAGE_EVENTS_RETENTION_DAYS'));
  });

  // Railway's values are typed from this file, and one that is set there wins.
  test('.env.example has the same windows as the server\'s defaults', () => {
    const env = fs.readFileSync(path.join(ROOT, '.env.example'), 'utf8');
    const windows = [...scheduler.matchAll(/env: '([A-Z_]+)', def: (\d+)/g)];
    assert.ok(windows.length >= 9);
    for (const [, name, days] of windows) {
      const m = env.match(new RegExp(`^${name}=(.*)$`, 'm'));
      assert.ok(m, `.env.example has no ${name}`);
      assert.equal(m[1].trim(), days, name);
    }
  });
});
