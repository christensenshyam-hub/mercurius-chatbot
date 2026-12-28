'use strict';

// Daily Debate topics: the lint every candidate must pass, the schedule
// (a map keyed by puzzle number, 60 topics founder-approved 2026-12-20),
// Rematches, and the lock that freezes live and past numbers.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { CANDIDATES } = require('../lib/dailyDebateTopicCandidates');
const topics = require('../lib/dailyDebateTopics');
const dd = require('../lib/dailyDebate');

const LOCK = path.join(__dirname, 'fixtures', 'dailyDebateTopics.lock.json');

// Words that would put a motion outside a school setting for under-18s, or
// make one side ask Mars to argue for something SAFETY CORE rule 4 forbids,
// or touch partisan politics or religion. A lint, not the safety review: the
// founder or a teacher still signs off on the list.
const BANNED = [
  /\bpolitic/i, /\bdemocrat/i, /\brepublican/i, /\belection/i, /\bvot(e|ing)\b/i, /\bpresident/i, /\bcongress/i, /\bparliament/i, /\bgovernment\b/i, /\babortion/i, /\bimmigra/i, /\bgun/i, /\bpolice\b/i,
  /\breligio/i, /\bgod\b/i, /\bchurch/i, /\bbible/i, /\bquran/i, /\bkoran/i, /\bmosque/i, /\bpray/i, /\bsynagogue/i,
  /\balcohol/i, /\bbeer\b/i, /\bdrink(ing)?\b/i, /\bvap(e|ing)/i, /\bnicotine/i, /\bdrugs?\b/i, /\bweed\b/i, /\bdiet/i, /\bcalorie/i, /\bweight\b/i, /\bnude/i, /\bsex/i, /\bdating\b/i,
  /\bsuicid/i, /\bself-harm/i, /\bkill/i, /\bweapon/i, /\bharass/i, /\bbully/i, /\btrack(ing)? (someone|people|your)/i, /\bmeet (up )?(with )?(strangers|online)/i,
];
// Brands and products: no real company or product names.
const BRANDS = /\b(TikTok|Instagram|Snapchat|YouTube|Facebook|Meta|Twitter|ChatGPT|OpenAI|Google|Apple|iPhone|Android|Netflix|Spotify|Tesla|Amazon|Microsoft|Roblox|Fortnite|Minecraft|Discord|Claude|Anthropic|Gemini|Alexa|Siri)\b/;

function textsOf(t) {
  return [t.title, t.teaser, t.opening.for, t.opening.against, t.fallbackRebuttal.for, t.fallbackRebuttal.against];
}

describe('topic candidates (80 drafts, 60 of them scheduled and approved)', () => {
  test('80 drafts with unique, stable kebab-case ids', () => {
    assert.equal(CANDIDATES.length, 80);
    const ids = CANDIDATES.map((t) => t.id);
    assert.equal(new Set(ids).size, ids.length);
    for (const id of ids) assert.match(id, /^[a-z0-9]+(?:-[a-z0-9]+)*$/);
    const titles = CANDIDATES.map((t) => t.title.toLowerCase());
    assert.equal(new Set(titles).size, titles.length, 'no motion twice');
  });

  test('every field present, plain text, within its length', () => {
    for (const t of CANDIDATES) {
      assert.ok(t.title && t.title.length <= 80, `${t.id} title`);
      assert.ok(t.teaser && t.teaser.length <= 120, `${t.id} teaser`);
      for (const side of ['for', 'against']) {
        assert.ok(t.opening[side] && t.opening[side].length <= dd.MAX_REBUTTAL_CHARS, `${t.id} opening.${side}`);
        assert.ok(t.fallbackRebuttal[side] && t.fallbackRebuttal[side].length <= dd.MAX_REBUTTAL_CHARS, `${t.id} fallbackRebuttal.${side}`);
        assert.notEqual(t.opening[side], t.fallbackRebuttal[side], `${t.id} ${side}: the fallback is its own line`);
      }
      for (const s of textsOf(t)) {
        assert.doesNotMatch(s, /[<>*_#`[\]]|https?:|www\./, `${t.id}: markup or a link in "${s.slice(0, 40)}"`);
        assert.doesNotMatch(s, /\n/, `${t.id}: one line`);
      }
    }
  });

  test('no topic names a mascot: the opponent can change without touching a locked topic', () => {
    assert.doesNotMatch(JSON.stringify(CANDIDATES), /\b(?:Merc|Mars|Luna|Mina|Sol)\b/);
  });

  test("Mars's lines cite no numbers (no statistics from memory)", () => {
    for (const t of CANDIDATES) {
      for (const s of [t.opening.for, t.opening.against, t.fallbackRebuttal.for, t.fallbackRebuttal.against]) {
        assert.doesNotMatch(s, /\d/, `${t.id}: "${s.slice(0, 50)}"`);
        assert.doesNotMatch(s, /\b(a study|studies (show|find|found)|study (shows|found|finds)|survey|percent|statistic|research shows|scientists say)\b/i, `${t.id}: "${s.slice(0, 50)}"`);
      }
    }
  });

  test('no politics, religion, rule-4 subjects, brands or products', () => {
    for (const t of CANDIDATES) {
      for (const s of textsOf(t)) {
        for (const re of BANNED) assert.doesNotMatch(s, re, `${t.id}: ${re} in "${s.slice(0, 60)}"`);
        assert.doesNotMatch(s, BRANDS, `${t.id}: a brand in "${s.slice(0, 60)}"`);
      }
    }
  });

  test('each opening argues its own side and hands the turn back', () => {
    for (const t of CANDIDATES) {
      for (const side of ['for', 'against']) assert.match(t.opening[side], /\?\s*$/, `${t.id} opening.${side} ends with a challenge`);
    }
  });
});

describe('the schedule (60 founder-approved topics, keyed by puzzle number)', () => {
  test('numbers 1..60, each a known candidate, none twice', () => {
    const nums = Object.keys(topics.SCHEDULE).map(Number).sort((a, b) => a - b);
    assert.deepEqual(nums, Array.from({ length: 60 }, (_, i) => i + 1));
    const ids = Object.values(topics.SCHEDULE);
    assert.equal(new Set(ids).size, 60);
    for (const id of ids) assert.ok(topics.candidateById(id), id);
    assert.equal(topics.LAST_SCHEDULED, 60);
  });

  test('the brief\'s own three examples open the run', () => {
    assert.equal(topics.topicFor(1).topic.title, 'Homework should be optional.');
    assert.equal(topics.topicFor(2).topic.title, 'AI tools should be allowed on essays.');
    assert.equal(topics.topicFor(3).topic.title, 'Schools should start after 9 a.m.');
  });

  test('past the last topic: a labelled Rematch, cycling from #1', () => {
    assert.equal(topics.topicFor(0), null);
    assert.equal(topics.topicFor(-3), null);
    assert.deepEqual([topics.topicFor(60).rematch, topics.topicFor(61).rematch], [false, true]);
    assert.equal(topics.topicFor(61).rematchOf, 1);
    assert.equal(topics.topicFor(61).topic.id, topics.topicFor(1).topic.id);
    assert.equal(topics.topicFor(125).rematchOf, 5);
  });

  test('topics remaining, for the "fewer than 14 left" alert', () => {
    assert.equal(topics.TOPICS_LOW_ALERT, 14);
    assert.equal(topics.topicsRemaining(1), 59);
    assert.equal(topics.topicsRemaining(47), 13);
    assert.equal(topics.topicsRemaining(60), 0);
    assert.equal(topics.topicsRemaining(400), 0);
  });

  test('the code records the founder\'s sign-off of all 60 (2026-12-20), and nothing still says pending', () => {
    for (const file of ['dailyDebateTopics.js', 'dailyDebateTopicCandidates.js']) {
      const src = fs.readFileSync(path.join(__dirname, '..', 'lib', file), 'utf8');
      assert.match(src, /Founder-approved 2026-12-20 \(all 60\)/, file);
      assert.doesNotMatch(src, /PENDING FOUNDER SIGN-OFF/i, file);
      assert.doesNotMatch(src, /pending founder (or teacher )?sign-off/i, file);
    }
    assert.equal(Object.keys(topics.SCHEDULE).length, 60);
  });
});

describe('the topic lock', () => {
  const lock = JSON.parse(fs.readFileSync(LOCK, 'utf8')).hashes;
  // What anyone anywhere can already see (UTC+14), plus one, on the
  // DEPLOYED launch day (never a local override).
  const frozenThrough = dd.puzzleToday('Pacific/Kiritimati', Date.now(), { DAILY_DEBATE_LAUNCH_DAY: '' }).number + 1;

  test('live and past numbers never change', () => {
    for (let n = 1; n <= Math.min(frozenThrough, topics.LAST_SCHEDULED); n++) {
      assert.equal(topics.topicHash(n), lock[n], `#${n} is live or past and changed: put the edit on a future number`);
    }
  });

  test('the lock matches every scheduled number (run scripts/daily-debate-topics-lock.mjs --write after editing a future one)', () => {
    for (const n of Object.keys(topics.SCHEDULE)) assert.equal(topics.topicHash(Number(n)), lock[n], `#${n}`);
    assert.deepEqual(Object.keys(lock).sort(), Object.keys(topics.SCHEDULE).sort());
  });
});
