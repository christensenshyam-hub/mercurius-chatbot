'use strict';

// Spec R2 Pass 4 (§10): the launch kit in docs/spec-r2/launch is ready-to-edit
// copy. These checks keep the edits honest: every store field stays inside
// App Store Connect's limit and matches the count written beside it, the
// download tracker still adds up to 886 more (114 → 1,000) over the 43 weeks
// from 2026-12-18 to 2027-10-15, the pilot worksheet holds participant codes
// only, and the copy never makes the claims the spec forbids.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const DIR = path.join(__dirname, '..', 'docs', 'spec-r2', 'launch');
const read = (f) => fs.readFileSync(path.join(DIR, f), 'utf8');
const chars = (t) => [...t].length;

/** The first code fence after the heading line that contains `marker`, with the count stated on that line. */
function field(doc, marker) {
  const at = doc.indexOf(marker);
  assert.ok(at >= 0, `missing ${marker}`);
  const line = doc.slice(at, doc.indexOf('\n', at));
  const open = doc.indexOf('```\n', at);
  const close = doc.indexOf('\n```', open + 4);
  const text = doc.slice(open + 4, close);
  const stated = /— (\d[\d,]*) characters/.exec(line);
  return { text, stated: stated ? Number(stated[1].replace(/,/g, '')) : null };
}

describe('store copy', () => {
  const doc = read('store-copy.md');
  const limits = [
    ['**App Name** (≤ 30)', 30],
    ['Keep-as-is alternative', 30],
    ['**Subtitle** (≤ 30)', 30],
    ['## 2. Promotional text', 170],
    ['## 3. Keywords', 100],
    ['## 4. Description', 4000],
    ['## 5. What\'s New', 4000],
    ['## 7. App Review notes', 4000],
  ];
  for (const [marker, limit] of limits) {
    test(`${marker}: within ${limit} and the stated count is right`, () => {
      const f = field(doc, marker);
      assert.ok(chars(f.text) <= limit, `${chars(f.text)} > ${limit}`);
      assert.equal(f.stated, chars(f.text), 'the count written beside it');
    });
  }

  test('keywords: no spaces after commas, no third-party trademarks, no "AP"', () => {
    const k = field(doc, '## 3. Keywords').text;
    assert.ok(!/,\s/.test(k));
    assert.ok(!/claude|chatgpt|anthropic|openai|\bap\b|college board/i.test(k));
  });

  test('no forbidden promises in any launch copy', () => {
    for (const f of fs.readdirSync(DIR).filter((n) => n.endsWith('.md'))) {
      const text = read(f);
      // Allowed only where a doc lists them as things never to say.
      const body = text.split(/\n## (?:4\. )?Never on the site|\nNot true, never claim|\nWording to avoid/)[0];
      for (const bad of [/guarantee(s|d)? (better )?grades/i, /improves? your grades/i, /\binstant answers?\b/i, /always (right|correct|accurate)/i, /official (AP|College Board) (questions|content)/i, /predicts? your (exam )?score/i]) {
        assert.ok(!bad.test(body), `${f}: ${bad}`);
      }
    }
  });
});

describe('weekly tracker', () => {
  const rows = read('weekly-tracker.csv').trim().split('\n').map((l) => l.split(','));
  const head = rows.shift();
  const col = (name) => head.indexOf(name);

  test('43 contiguous weeks from 2026-12-18; the last ends the day before 2027-10-15', () => {
    assert.equal(rows.length, 43);
    rows.forEach((r, i) => {
      const start = new Date(Date.UTC(2026, 11, 18) + i * 7 * 864e5).toISOString().slice(0, 10);
      assert.equal(r[col('week')], String(i + 1));
      assert.equal(r[col('week_start')], start);
    });
    assert.equal(rows[42][col('week_end')], '2027-10-14');
  });

  test('targets add up to 886 more, 1,000 in total, about 21 a week', () => {
    const weekly = rows.map((r) => Number(r[col('target_new_this_week')]));
    assert.equal(weekly.reduce((a, b) => a + b, 0), 886);
    assert.ok(weekly.every((w) => w === 20 || w === 21));
    assert.equal(rows[42][col('target_total_cumulative')], '1000');
    assert.equal(rows[0][col('target_total_cumulative')], String(114 + weekly[0]));
  });

  test('actual columns are left blank', () => {
    for (const r of rows) assert.equal(r[col('actual_first_time_downloads')], '');
  });
});

describe('pilot worksheet', () => {
  const rows = read('pilot-worksheet.csv').trim().split('\n').map((l) => l.split(','));
  const head = rows.shift();

  test('participant codes only: no identity columns, 50 rows, A/B order by code parity', () => {
    assert.ok(!head.some((h) => /name|email|phone|school|grade_level|teacher|address|birth|age/i.test(h)), head.join(','));
    assert.equal(rows.length, 50);
    rows.forEach((r, i) => {
      assert.match(r[0], /^P\d{2}$/);
      assert.equal(r[1], (i + 1) % 2 ? 'A_then_B' : 'B_then_A');
    });
  });
});
