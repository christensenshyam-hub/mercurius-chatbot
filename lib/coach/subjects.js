'use strict';

/**
 * lib/coach/subjects.js — the one list of subjects (docs/r2-fixes/
 * CONTRACT-PASS1.md section 5). Everything saved, on the server or on the
 * device, files under one of these names, so one topic can't land under two
 * ("AI literacy" and "Digital literacy"). The app holds the same list in
 * ios/Packages/PersistenceKit/Sources/StudyBank/StudySubject.swift;
 * tests/fixtures/r2-fixes/subject-cases.json is replayed by both sides.
 *
 * canonicalSubject(name): a name on the list → itself; an alias → its
 * subject; anything else → 'Other'. In order:
 *   1. normalize: lower case, no accents, "&" is "and", periods and
 *      apostrophes dropped, other punctuation is a space
 *   2. look the whole text up (names and aliases)
 *   3. drop ONE level word from the front ("AP", "Honors", "Intro to"), else
 *      from the end ("BC", "II", "101", "class"), and look again, until
 *      there is nothing left to drop
 * Never a partial match: "Math history" is Other, not a guess.
 */

const SUBJECTS = Object.freeze([
  'Math', 'Biology', 'Chemistry', 'Physics', 'Earth and environmental science',
  'Computer science', 'AI literacy', 'English', 'History', 'Geography',
  'Economics', 'Government and civics', 'Psychology', 'World languages',
  'Art and music', 'Health', 'Other',
]);

// Already normalized. Every name on the list is found without an entry here.
const ALIASES = Object.freeze({
  Math: ['maths', 'mathematics', 'arithmetic', 'algebra', 'prealgebra', 'pre algebra', 'linear algebra', 'geometry',
    'trigonometry', 'trig', 'precalculus', 'pre calculus', 'precalc', 'calculus', 'calc', 'multivariable calculus',
    'statistics', 'stats', 'probability', 'probability and statistics', 'statistics and probability', 'discrete math'],
  Biology: ['bio', 'life science', 'life sciences', 'cell biology', 'molecular biology', 'genetics', 'botany', 'zoology',
    'microbiology', 'marine biology'],
  Chemistry: ['chem', 'organic chemistry', 'inorganic chemistry', 'biochemistry'],
  Physics: ['mechanics', 'electricity and magnetism', 'physics c mechanics', 'physics c electricity and magnetism'],
  'Earth and environmental science': ['earth science', 'earth and space science', 'environmental science',
    'environmental studies', 'geology', 'astronomy', 'meteorology', 'oceanography', 'ecology', 'climate science'],
  'Computer science': ['cs', 'comp sci', 'computer science a', 'computer science principles', 'computing', 'programming',
    'computer programming', 'coding', 'software engineering', 'information technology', 'robotics', 'data science',
    'cybersecurity'],
  'AI literacy': ['ai', 'artificial intelligence', 'machine learning', 'generative ai', 'ai basics', 'ai ethics',
    'ai and media literacy', 'digital literacy', 'digital citizenship', 'media literacy', 'information literacy',
    'technology literacy'],
  English: ['ela', 'language arts', 'english language arts', 'english language', 'english literature', 'english lit',
    'english language and composition', 'english literature and composition', 'literature', 'american literature',
    'british literature', 'world literature', 'reading', 'writing', 'composition', 'grammar', 'poetry', 'creative writing'],
  History: ['us history', 'united states history', 'american history', 'apush', 'world history', 'world history modern',
    'european history', 'ancient history', 'modern history', 'art history', 'social studies'],
  Geography: ['human geography', 'physical geography', 'world geography'],
  Economics: ['econ', 'microeconomics', 'macroeconomics', 'finance', 'personal finance', 'business'],
  'Government and civics': ['government', 'civics', 'us government', 'american government', 'politics', 'political science',
    'government and politics', 'us government and politics', 'united states government and politics',
    'comparative government and politics', 'law'],
  Psychology: ['psych'],
  'World languages': ['foreign language', 'foreign languages', 'world language', 'languages', 'spanish', 'french', 'german',
    'latin', 'italian', 'portuguese', 'russian', 'chinese', 'mandarin', 'japanese', 'korean', 'arabic', 'hebrew', 'hindi',
    'american sign language', 'asl', 'spanish language', 'spanish language and culture', 'spanish literature and culture',
    'french language and culture', 'german language and culture', 'italian language and culture',
    'chinese language and culture', 'japanese language and culture'],
  'Art and music': ['art', 'arts', 'fine arts', 'visual art', 'visual arts', 'studio art', 'drawing', 'painting',
    'photography', 'music', 'music theory', 'theater', 'theatre', 'drama', 'dance', 'film'],
  Health: ['health science', 'health education', 'physical education', 'pe', 'nutrition', 'anatomy',
    'anatomy and physiology', 'medicine'],
});

// Level words, not subjects: dropped from the front or the end one at a time.
const LEADING = Object.freeze(['ap', 'pre ap', 'ib', 'honors', 'honours', 'accelerated', 'advanced', 'intermediate',
  'introductory', 'intro to', 'introduction to', 'fundamentals of', 'general', 'basic', 'college', 'high school', 'gcse',
  'igcse', 'a level', 'regents']);
const TRAILING_RE = /^(.+) (?:ab|bc|hl|sl|i{1,3}|iv|\d{1,3}|honors|honours|class|course|basics)$/;

function normalize(name) {
  return String(name == null ? '' : name)
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/&/g, ' and ')
    .replace(/[.'’]/g, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

const byName = new Map();
for (const subject of SUBJECTS) {
  byName.set(normalize(subject), subject);
  for (const alias of ALIASES[subject] || []) byName.set(alias, subject);
}

function canonicalSubject(name) {
  let text = normalize(name);
  while (text) {
    const hit = byName.get(text);
    if (hit) return hit;
    const lead = LEADING.find((w) => text.startsWith(`${w} `));
    const tail = lead ? null : TRAILING_RE.exec(text);
    if (lead) text = text.slice(lead.length + 1);
    else if (tail) text = tail[1];
    else break;
  }
  return 'Other';
}

module.exports = Object.freeze({ SUBJECTS, ALIASES, canonicalSubject });
