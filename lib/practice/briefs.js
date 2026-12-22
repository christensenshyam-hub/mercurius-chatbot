'use strict';

/**
 * lib/practice/briefs.js: the brief each practice question is written to
 * (docs/r2-fixes/CONTRACT-PASS1.md section 4). Questions are written by
 * separate calls that can't see each other, so code gives every call its own
 * facet of the skill, difficulty, number ranges, representation and setting.
 *
 *   briefFor({ seed, index, skill, level }) →
 *     { facet, level, numbers, form, setting }
 *
 * Deterministic: the same seed (a job id) and index give the same brief, so a
 * job picked up after a restart goes on with the set it started. Each list is
 * put in an order of its own by the seed and `index` walks along it, so the
 * first questions of a set differ in every field but the level.
 *
 * All text is fixed: nothing of the student's is in a brief. `numbers` is
 * null for a subject that isn't about numbers.
 */

const crypto = require('crypto');
const { canonicalSubject } = require('../coach/subjects');

// No "find the wrong step" brief: of 98 live questions read on 2026-12-22, the one
// wrong key and one of the three broken questions came from it (the planted
// attempt was right).
const COUNTING = Object.freeze({
  facets: Object.freeze([
    'use the idea once, directly, to find the unknown',
    'work backward: give the result and ask for one of the starting values',
    'decide which method or relationship fits before using it',
    'choose the correct first step for a problem of this kind',
    'compare two cases and say how the result changes',
  ]),
  numbers: Object.freeze([
    'whole numbers from 2 to 12',
    'whole numbers from 15 to 90',
    'values with one decimal place between 0.5 and 9.5',
    'simple fractions, or numbers that divide evenly',
    'multiples of ten from 20 to 400',
  ]),
  forms: Object.freeze([
    'a short word problem',
    'the bare expression or equation, with one line of instructions',
    'a few measured values listed in a sentence',
    'two or three quantities given in a sentence, one of them not needed',
    'a before-and-after comparison',
  ]),
});
const READING = Object.freeze({
  facets: Object.freeze([
    'recognize the idea in a new example',
    'explain a cause or a reason',
    'predict an effect or an outcome',
    'tell the idea apart from one it is often confused with',
    'choose the evidence that best supports a claim',
  ]),
  forms: Object.freeze([
    'a short scenario',
    'one direct question',
    'a claim to judge',
    'two examples to compare',
    'a one-sentence observation to interpret',
  ]),
});
const SETTINGS = Object.freeze({
  counting: Object.freeze([
    'a school lab or workshop', 'cooking for a group', 'a bike or running route', 'a small shop',
    'a community garden', 'building or repairing something', 'a weather or river station',
  ]),
  reading: Object.freeze([
    'a class project', 'a museum visit', 'a local newspaper', 'a family story', 'a town meeting',
    'a student experiment', 'a library exhibit',
  ]),
});
// A set mixes levels unless the request names one.
const LEVEL_MIX = Object.freeze(['standard', 'intro', 'standard', 'challenge', 'standard']);

const COUNTING_SUBJECTS = new Set(['Math', 'Chemistry', 'Physics', 'Economics', 'Earth and environmental science', 'Computer science']);

/** `list` in the order this seed gives it. */
function ordered(seed, name, list) {
  const rank = (v) => crypto.createHash('sha256').update(`${seed}|${name}|${v}`).digest('hex');
  return [...list].map((v) => [rank(v), v]).sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([, v]) => v);
}

function briefFor({ seed, index, skill, level = null }) {
  const counting = COUNTING_SUBJECTS.has(canonicalSubject(skill && skill.subject));
  const lists = counting ? COUNTING : READING;
  const pick = (name, list) => ordered(seed, name, list)[index % list.length];
  return Object.freeze({
    facet: pick('facet', lists.facets),
    level: level || LEVEL_MIX[index % LEVEL_MIX.length],
    numbers: counting ? pick('numbers', lists.numbers) : null,
    form: pick('form', lists.forms),
    setting: pick('setting', SETTINGS[counting ? 'counting' : 'reading']),
  });
}

module.exports = Object.freeze({ briefFor });
