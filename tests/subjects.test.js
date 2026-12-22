'use strict';

// lib/coach/subjects: the one subject list (docs/r2-fixes/CONTRACT-PASS1.md
// section 5). The cases file is shared with the app's tests.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { SUBJECTS, ALIASES, canonicalSubject } = require('../lib/coach/subjects');
const fixture = require('./fixtures/r2-fixes/subject-cases.json');
const starter = require('../docs/spec-r2/starter-topics.json');

describe('canonicalSubject', () => {
  test('the list is the fixture\'s, in the same order', () => {
    assert.deepEqual([...SUBJECTS], fixture.subjects);
  });

  test('every case files where the fixture says', () => {
    for (const [name, subject] of fixture.cases) assert.equal(canonicalSubject(name), subject, JSON.stringify(name));
  });

  test('a name on the list is itself in any case; saving twice changes nothing', () => {
    for (const s of SUBJECTS) {
      assert.equal(canonicalSubject(s), s);
      assert.equal(canonicalSubject(s.toUpperCase()), s);
    }
    for (const [name] of fixture.cases) assert.equal(canonicalSubject(canonicalSubject(name)), canonicalSubject(name));
  });

  test('every alias is reachable, belongs to one subject and is not a name on the list', () => {
    const seen = new Set(SUBJECTS.map((s) => s.toLowerCase()));
    for (const [subject, aliases] of Object.entries(ALIASES)) {
      assert.ok(SUBJECTS.includes(subject), subject);
      for (const alias of aliases) {
        assert.ok(!seen.has(alias), `${alias} appears twice`);
        seen.add(alias);
        assert.equal(canonicalSubject(alias), subject, alias);
      }
    }
  });

  test('no starter topic files under Other', () => {
    for (const course of starter.courses) {
      for (const t of course.topics) assert.notEqual(canonicalSubject(t.skill.subject), 'Other', t.skill.subject);
    }
  });

  test('anything that is not a name is Other', () => {
    for (const v of [null, undefined, 7, {}, [], 'x'.repeat(5000)]) assert.equal(canonicalSubject(v), 'Other');
  });
});
