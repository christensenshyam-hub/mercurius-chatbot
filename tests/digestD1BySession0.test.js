'use strict';

// The digest's "D1 by day 0" line (lib/scheduler.js): db.getAdminStats'
// retention.d1BySession0 through digestStatsFromAdminStats and formatDigest.
// Pure — no DB, no clock, no network. The line built from real
// getAdminStats output is covered in tests/adminRetention.test.js.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { digestStatsFromAdminStats, formatDigest, MAX_CHARS } = require('../lib/scheduler');

const bucket = (cohortSize, retained) => ({ cohortSize, retained, rate: cohortSize > 0 ? retained / cohortSize : null });
const SPLIT = { completed: bucket(13, 5), started: bucket(10, 2), chatOnly: bucket(25, 3) };
const ADMIN_STATS = {
  perDay: [
    { day: '2026-12-15', dau: 9, userMessages: 80, lessonsStarted: 4, lessonsCompleted: 2, costUsd: 1.1, errors: 0 },
    { day: '2026-12-16', dau: 3, userMessages: 10, lessonsStarted: 1, lessonsCompleted: 0, costUsd: 0.2, errors: 0 },
  ],
  wau: 20,
  costUsdWindow: 1.3,
  costPerWau: 0.065,
  lessonsAbandoned: 1,
  reportsOpen: 0,
  topErrors: [],
  timeZone: 'America/New_York',
  retention: {
    d1: bucket(48, 10),
    d7: bucket(20, 3),
    d30: bucket(0, 0),
    d1BySession0: SPLIT,
  },
};
const LINE = /^D1 by day 0: /m;

describe('digest: D1 by day 0', () => {
  test('one line under the WAU / D1 line, in completed → started → chat only order', () => {
    const d = digestStatsFromAdminStats(ADMIN_STATS);
    assert.deepEqual(d.d1BySession0, SPLIT, 'passed through as is');
    assert.deepEqual(d.retention, { d1: 10 / 48, d7: 3 / 20, d30: null }, 'd1 / d7 / d30 unchanged');
    const lines = formatDigest(d, { day: d.day }).split('\n');
    const at = lines.findIndex((l) => LINE.test(l));
    assert.equal(lines[at], 'D1 by day 0: finished a lesson 38% (n=13) · started a lesson 20% (n=10) · chat only 12% (n=25)');
    assert.match(lines[at - 1], /^WAU 20 · .* D1 21% · D7 15% · D30 —$/);
    assert.match(lines[at + 1], /^Open reports: 0$/);
  });

  test('buckets with n = 0 are skipped; with none left the line is left out', () => {
    const one = { ...SPLIT, started: bucket(0, 0), chatOnly: bucket(0, 0) };
    assert.match(formatDigest({ retention: { d1BySession0: one } }), /^D1 by day 0: finished a lesson 38% \(n=13\)$/m);
    const none = { completed: bucket(0, 0), started: bucket(0, 0), chatOnly: bucket(0, 0) };
    assert.doesNotMatch(formatDigest({ retention: { d1BySession0: none } }), LINE);
    assert.doesNotMatch(formatDigest(digestStatsFromAdminStats({ ...ADMIN_STATS, retention: { ...ADMIN_STATS.retention, d1BySession0: none } })), LINE);
  });

  test('a missing or partial field never throws and leaves the rest of the digest as before', () => {
    const { d1BySession0, ...older } = ADMIN_STATS.retention;
    const oldStats = { ...ADMIN_STATS, retention: older };
    const d = digestStatsFromAdminStats(oldStats);
    assert.ok(!('d1BySession0' in d), 'an older stats object maps to the same digest stats');
    const without = formatDigest(d, { day: d.day });
    assert.doesNotMatch(without, LINE);
    const withLine = formatDigest(digestStatsFromAdminStats(ADMIN_STATS), { day: d.day });
    assert.equal(withLine.split('\n').filter((l) => !LINE.test(l)).join('\n'), without, 'only the one line differs');

    for (const junk of [null, 'junk', 42, [], {}, { completed: null }, { started: 'x' }, { chatOnly: { cohortSize: 'n/a' } }, { completed: { rate: 0.5 } }]) {
      const text = formatDigest({ retention: { d1BySession0: junk } });
      assert.doesNotMatch(text, LINE, JSON.stringify(junk));
      assert.doesNotMatch(formatDigest(digestStatsFromAdminStats({ retention: { d1BySession0: junk } })), LINE);
    }
    for (const bad of [undefined, null, {}, 'junk', 42, []]) assert.doesNotMatch(formatDigest(bad), LINE);
  });

  test('a flat d1BySession0, a missing rate, a string count; still ≤ 1,900 chars', () => {
    assert.match(formatDigest({ d1BySession0: { chatOnly: { cohortSize: '4', retained: 1 } } }), /^D1 by day 0: chat only 25% \(n=4\)$/m);
    assert.match(formatDigest({ d1BySession0: { started: { cohortSize: 3, retained: 0, rate: 0 } } }), /^D1 by day 0: started a lesson 0% \(n=3\)$/m);
    assert.match(formatDigest({ d1BySession0: { started: { cohortSize: 3, rate: null } } }), /^D1 by day 0: started a lesson n\/a \(n=3\)$/m);
    const big = { completed: bucket(1e9, 1), started: bucket(1e9, 1), chatOnly: bucket(1e9, 1) };
    assert.ok(formatDigest({ ...ADMIN_STATS, d1BySession0: big, topErrors: Array.from({ length: 500 }, (_, i) => ({ kind: 'k'.repeat(500) + i, count: i })) }, { day: 'x'.repeat(5000) }).length <= MAX_CHARS);
  });
});
