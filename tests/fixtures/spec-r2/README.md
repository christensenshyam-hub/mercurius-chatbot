# Spec R2 fixtures (synthetic)

Scripted model text for the answer-first tests (fed to the mock through
`MOCK_SAY_B64`, tests/coachChat.test.js) and the expected coaching frame.
They are the human-readable test cases of spec §5.6 and §11. They are never
production responses: nothing in lib/ or server.js reads this folder.

The `<merc_asks>` block at the end of a `model` text does two jobs. The answer still carries it, so
the cut stage is tested, and the mock plays the same block as the reply of the card call that follows
(`lib/anthropicMock.js` cardText), so its card is the one that opens. A broken block stays broken on
both tries. The server puts the options in its own order: tests find a choice by its label.

`prompt-golden.json` is different: hashes and frames of every
non-answer-first request recorded on 398206b (tests/specR2PromptGolden.test.js).

`wire/pass1-transcript.json` is the recorded server <-> iOS transcript (requests in the iOS
client's exact shape, the frames the server sent back, minted ids and tokens as placeholders).
`tests/specR2WireContract.test.js` records and checks it; the Swift suites
`NetworkingKit/Tests/CoachWireTranscriptTests.swift` and `ChatFeature/Tests/CoachWireReplayTests.swift`
replay it. Re-record with `SPEC_R2_WIRE_RECORD=1 node --test tests/specR2WireContract.test.js`.

Pass 2 (spec §5.4, §7):

- `followup-*.json`: a keyed card (`"key"` in its block) and, per student reply, the scripted
  follow-up text (ending with its `<merc_outcome>` block) and the expected `coach_state`
  (`tests/coachFollowup.test.js` walks each one on the real server): chemistry (miss → smaller
  question → correct → practice offer), calculus (3x → "what happens to the exponent?" → "subtract
  one"), correct right away, "I'm not sure" then a second miss (worked explanation), typed misses,
  partial and unclear replies, "Merc was wrong" (`invalidated`), and a follow-up that tries a second
  card (dropped). `stepTwo` is the smaller question the mock writes after a missed tap
  (`MOCK_STEP2_B64`); a tap has no scripted text, because code answers it.
- `practice-chem-6h2-5o2.json` / `practice-calc-cos3x2.json`: the §5.6 transfer items (hidden keys
  6 mol H₂O and −6x sin(3x²)), their skills and source problems, and the expected grading of typical
  answers (`tests/practiceItem.test.js`, `tests/practiceGrade.test.js`). The mock model's unscripted
  practice branch (`lib/anthropicMock.js`) writes the same two items for the matching skills.

`wire/pass2-transcript.json`: the Pass 2 recorded transcript (adapt and practice; see
`tests/specR2Pass2WireContract.test.js`, re-record with
`SPEC_R2_WIRE_RECORD=1 node --test tests/specR2Pass2WireContract.test.js`), replayed by
`NetworkingKit/Tests/PracticeWireTranscriptTests.swift` and `ChatFeature/Tests/PracticeWireReplayTests.swift`.
`wire/pass2-decoding-cases.json`: synthetic client decoding cases (old and new formats, malformed
metadata, unknown fields) for `coach_state`, practice items, grades and feedback
(`NetworkingKit/Tests/PracticeDecodingFixtureTests.swift`).

Pass 3 (spec §6, §7, §8):

`wire/pass3-transcript.json`: the Pass 3 recorded transcript (study and progress: savable skills on
cards, a skill naming a teacher dropped, Quick review / Retry missed / a 10-question test / a typed
topic / a starter as plan requests in the app's exact shape and slot order; see
`tests/specR2Pass3WireContract.test.js`, re-record with
`SPEC_R2_WIRE_RECORD=1 node --test tests/specR2Pass3WireContract.test.js`), replayed by
`NetworkingKit/Tests/PracticePlanWireTranscriptTests.swift` and `StudyFeature/Tests/StudyWireReplayTests.swift`.
`wire/pass3-decoding-cases.json`: synthetic client decoding cases for plan responses and the
`coach` frame's study-bank payload (`NetworkingKit/Tests/PracticePlanDecodingFixtureTests.swift`).
`wire/pass4-transcript.json`: the Pass 4 recorded transcript (launch: the config probe on and off; the
spec §13 demo — photo upload, the photo turn, a wrong tap, the right tap, "Try one on your own", one
grade — and the ignore path; plus `counts` (model calls / counted turns / photo uploads per path) and
`metrics` (the `/metrics` deltas); see `tests/specR2Pass4WireContract.test.js`, re-record with
`SPEC_R2_WIRE_RECORD=1 node --test tests/specR2Pass4WireContract.test.js`), replayed through the real
`APIClient` with the pilot recorder by `ChatFeature/Tests/DemoWireReplayTests.swift`.
`wire/cards-transcript.json`: what happens inside a card (taps, the smaller question, help, a directive
beside an open card); see `tests/specR2CardWireContract.test.js`, re-record with
`SPEC_R2_WIRE_RECORD=1 node --test tests/specR2CardWireContract.test.js`. No Swift suite replays it yet.
`wire/pass4-config-cases.json`: synthetic `GET /api/coach/config` bodies (old and new, unknown fields,
malformed, errors) and what the app caches and where the first run lands
(`AppFeature/Tests/CoachConfigFixtureTests.swift`).
