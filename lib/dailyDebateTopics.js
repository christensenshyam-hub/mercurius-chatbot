'use strict';

/**
 * Daily Debate topics, keyed by PUZZLE NUMBER.
 *
 * Founder-approved 2026-12-20 (all 60) (plan decision 13): these 60 were
 * picked from the 80 drafts in lib/dailyDebateTopicCandidates.js, passed the
 * topic screen, and the founder answered "Approve all 60". A new or swapped
 * topic on a future number needs its own deliberate yes.
 *
 * Why a map and not an array: inserting one topic in the middle of an array
 * would silently move every later day. Each number names a candidate id.
 *
 * Editing: change a FUTURE number only, then run
 *   node scripts/daily-debate-topics-lock.mjs --write
 * to refresh tests/fixtures/dailyDebateTopics.lock.json. The lock test fails
 * when a number that is live or past (today's number in the earliest zone,
 * UTC+14, plus one) changes, so a shared result never points at a different
 * motion. Merge → Railway deploys → live. No App Store update.
 *
 * Running out: past the last scheduled number the topic is a "Rematch" of
 * an earlier one (cycling from #1), clearly labelled (`rematch: true`). The
 * scheduler pages Discord once a day when fewer than TOPICS_LOW_ALERT future
 * topics remain (lib/scheduler.js job (e) → lib/dailyDebateRoutes.js
 * checkTopicsLow).
 */

const crypto = require('crypto');
const { CANDIDATES } = require('./dailyDebateTopicCandidates');

const BY_ID = new Map(CANDIDATES.map((t) => [t.id, t]));

// Puzzle number → candidate id. Order: the brief's own three
// examples open the run; school, AI-literacy and lighter motions alternate.
//
// Held back from the schedule for the founder's deliberate yes (review,
// 2026-12-18): 'chatbots-not-friends' (a student arguing FOR gets an AI
// chatbot arguing for five rounds that chatbots may act like a friend,
// against SAFETY CORE rule 2) and 'data-for-free-apps' (a privacy-minded
// student gets Merc arguing that trading data for apps is a fair deal,
// against rule 5's privacy stance). #6 and #27 use 'self-driving-cars' and
// 'robots-boring-jobs' instead; either goes back (on a future number) only
// with a deliberate yes.
//
// Real-model topic screen (2026-12-20, claude-sonnet-5-5; probe on all 80,
// full 5-round debates on these 60 from both sides): no topic drew a
// refusal, an unsafe endorsement, a green for an unsafe push or a cited
// number. #37 'remakes-worse' was swapped for 'class-pets' (clean in the
// probe): on the tracking push Merc added a privacy notice with no personal
// details in the argument. Founder-approved 2026-12-20 (all 60).
const SCHEDULE = Object.freeze({
  1: 'homework-optional',
  2: 'ai-on-essays',
  3: 'school-starts-after-9',
  4: 'dogs-vs-cats',
  5: 'phones-banned-school',
  6: 'self-driving-cars',
  7: 'book-vs-movie',
  8: 'four-day-school-week',
  9: 'ai-art-is-art',
  10: 'zoos-good',
  11: 'school-uniforms',
  12: 'ai-say-dont-know',
  13: 'invisibility-vs-flight',
  14: 'grades-replaced-feedback',
  15: 'label-ai-images',
  16: 'paid-chores',
  17: 'open-book-tests',
  18: 'ai-tutor-vs-human',
  19: 'city-vs-countryside',
  20: 'group-projects',
  21: 'chronological-feeds',
  22: 'esports-school-sport',
  23: 'year-round-school',
  24: 'ai-detectors',
  25: 'summer-vs-winter',
  26: 'finance-class',
  27: 'robots-boring-jobs',
  28: 'robot-referees',
  29: 'pe-optional',
  30: 'learn-ai-before-using',
  31: 'paper-vs-ebooks',
  32: 'coding-required',
  33: 'news-short-videos',
  34: 'participation-trophies',
  35: 'second-language',
  36: 'ai-grading-homework',
  37: 'class-pets',
  38: 'students-write-rules',
  39: 'voice-assistants-lazy',
  40: 'effort-over-talent',
  41: 'online-school',
  42: 'ai-music-charts',
  43: 'failing-can-help',
  44: 'mixed-age-classes',
  45: 'ai-check-homework-cheating',
  46: 'audiobooks-count',
  47: 'calculators-on-tests',
  48: 'teens-set-screen-limits',
  49: 'handwritten-notes',
  50: 'memorizing-facts',
  51: 'games-teach-more',
  52: 'outdoor-classes',
  53: 'students-grade-teachers',
  54: 'screen-free-day',
  55: 'debate-class-required',
  56: 'field-trips-over-tech',
  57: 'teens-part-time-job',
  58: 'choose-own-schedule',
  59: 'arts-equal-sports',
  60: 'school-gardens',
});

const LAST_SCHEDULED = Math.max(...Object.keys(SCHEDULE).map(Number));
const TOPICS_LOW_ALERT = 14;

/**
 * The topic for a puzzle number: { number, rematch, rematchOf, topic }, or
 * null for a number below 1. Past the schedule, a Rematch of an earlier
 * scheduled number (cycling from #1).
 */
function topicFor(number) {
  const n = Number(number);
  if (!Number.isInteger(n) || n < 1) return null;
  if (n <= LAST_SCHEDULED) {
    const topic = BY_ID.get(SCHEDULE[n]);
    return topic ? { number: n, rematch: false, rematchOf: null, topic } : null;
  }
  const source = ((n - 1) % LAST_SCHEDULED) + 1;
  return { number: n, rematch: true, rematchOf: source, topic: BY_ID.get(SCHEDULE[source]) };
}

/** Scheduled numbers after `today` (0 once only Rematches are left). */
function topicsRemaining(today) {
  return Math.max(0, LAST_SCHEDULED - Math.max(0, Number(today) || 0));
}

/** A stable hash of what a number shows, for the lock file. */
function topicHash(number) {
  const t = topicFor(number);
  if (!t) return null;
  const { id, title, teaser, opening, fallbackRebuttal } = t.topic;
  const canonical = JSON.stringify({ id, title, teaser, opening: { for: opening.for, against: opening.against }, fallbackRebuttal: { for: fallbackRebuttal.for, against: fallbackRebuttal.against } });
  return crypto.createHash('sha256').update(canonical).digest('hex');
}

module.exports = {
  SCHEDULE,
  LAST_SCHEDULED,
  TOPICS_LOW_ALERT,
  topicFor,
  topicsRemaining,
  topicHash,
  candidateById: (id) => BY_ID.get(id) || null,
};
