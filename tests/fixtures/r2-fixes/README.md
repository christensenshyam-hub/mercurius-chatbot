# R2 fixes fixtures (synthetic; never production data)

`subject-cases.json`: the subject list and what a model's or an old save's subject becomes, replayed by
`tests/subjects.test.js` and `PersistenceKit/Tests/StudySubjectTests.swift`.

`wire/practice-job-transcript.json`: the practice job routes as a real relay on the mock model answered them
(create, events, read, cancel, grade; a short set; one question; a set left early; a relay process killed
mid-set and the next one finishing it; another session's 404). Recorded and checked by
`tests/r2PracticeJobWireContract.test.js` (re-record with
`SPEC_R2_WIRE_RECORD=1 node --test tests/r2PracticeJobWireContract.test.js`), replayed through the app's
real job client and models by `StudyFeature/Tests/PracticeJobWireReplayTests.swift`.

`live-cards-2026-12-22.json`: seven cards of a live run over the golden set's invented questions. Six passed
every check and were wrong or broken, one was right but unchecked. Used by `tests/cardTruth.test.js`.
