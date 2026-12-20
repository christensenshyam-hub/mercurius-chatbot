# Spec R2 fixtures (synthetic)

Scripted model text for the answer-first tests (fed to the mock through
`MOCK_SAY_B64`, tests/coachChat.test.js) and the expected coaching frame.
They are the human-readable test cases of spec §5.6 and §11. They are never
production responses: nothing in lib/ or server.js reads this folder.

`prompt-golden.json` is different: hashes and frames of every
non-answer-first request recorded on 398206b (tests/specR2PromptGolden.test.js).

`wire/pass1-transcript.json` is the recorded server <-> iOS transcript (requests in the iOS
client's exact shape, the frames the server sent back, minted ids and tokens as placeholders).
`tests/specR2WireContract.test.js` records and checks it; the Swift suites
`NetworkingKit/Tests/CoachWireTranscriptTests.swift` and `ChatFeature/Tests/CoachWireReplayTests.swift`
replay it. Re-record with `SPEC_R2_WIRE_RECORD=1 node --test tests/specR2WireContract.test.js`.
