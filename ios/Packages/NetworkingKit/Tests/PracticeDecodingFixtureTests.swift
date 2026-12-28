import Testing
import Foundation
@testable import NetworkingKit

// Spec R2 Pass 2 decoding fixtures (spec §9 "Add fixtures for old and new
// formats, malformed metadata and unknown fields"):
// tests/fixtures/spec-r2/wire/pass2-decoding-cases.json. Each case is a
// synthetic payload and what this build must make of it: Pass 1 (old) and
// Pass 2 (new) `coach_state` frames, practice items, grades and feedback, with
// unknown fields, leaked keys, wrong types and shapes the app can't show. The
// rule throughout: what can't be trusted is dropped on its own, never patched,
// and never turned into a grade or a second card.

private let casesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/NetworkingKit/Tests
    .deletingLastPathComponent()   // …/Packages/NetworkingKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root
    .appendingPathComponent("tests/fixtures/spec-r2/wire/pass2-decoding-cases.json")

private let cases: [String: Any]? = {
    guard let data = try? Data(contentsOf: casesURL) else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
}()

private func group(_ name: String) throws -> [[String: Any]] {
    try #require(cases?[name] as? [[String: Any]], "no \(name) cases")
}

private func data(_ payload: Any?) throws -> Data {
    try JSONSerialization.data(withJSONObject: try #require(payload), options: [.fragmentsAllowed])
}

private func value(_ text: String?) -> Any { text.map { $0 as Any } ?? NSNull() }

/// `got` agrees with every key `expect` names.
private func check(_ got: [String: Any], _ expect: [String: Any], _ name: String) {
    for (key, want) in expect {
        let have = got[key] ?? NSNull()
        #expect(NSArray(array: [have]).isEqual(to: [want]), "\(name): \(key) is \(have), expected \(want)")
    }
}

@Suite("Spec R2 Pass 2 decoding fixtures: old and new formats, malformed metadata, unknown fields",
       .enabled(if: cases != nil))
struct PracticeDecodingFixtureTests {

    @Test("coach_state: Pass 1 and Pass 2 frames, unknown fields, unknown kinds, malformed metadata")
    func coachStates() throws {
        let all = try group("coach_state")
        #expect(all.count >= 15)
        for item in all {
            let name = item["name"] as? String ?? "?"
            let expect = try #require(item["expect"] as? [String: Any])
            let text = try #require(String(data: try data(item["payload"]), encoding: .utf8))
            let event = try parseChatEvent(from: text)
            guard case .coachState(let state)? = event else {
                #expect(expect["event"] is NSNull, "\(name): ignored, expected \(expect)")
                continue
            }
            check([
                "event": "coachState",
                "status": state.status.rawValue,
                "turn": state.turn,
                "prompt": value(state.prompt),
                "kind": value(state.kind?.rawValue),
                "choices": state.choices.map { $0.map(\.id) as Any } ?? NSNull(),
                "offer": value(state.practiceOffer?.skill),
                "invalidated": state.invalidated,
                "token": value(state.token),
            ], expect, name)
        }
    }

    @Test("Practice items: new and old formats, unknown fields and leaked keys, one bad item dropped at a time")
    func items() throws {
        for item in try group("practice_items") {
            let name = item["name"] as? String ?? "?"
            let expect = try #require(item["expect"] as? [String: Any])
            let raw = try JSONDecoder().decode(PracticeFrames.RawItems.self, from: try data(item["payload"]))
            let decoded = PracticeFrames.items(raw)
            var got: [String: Any] = [
                "ids": decoded.items.map(\.itemId),
                "short": decoded.short,
                "units": decoded.items.map { value($0.unit) },
                "origins": decoded.items.map(\.origin),
            ]
            // PracticeItem has no field a key could land in: what is encoded
            // back out is only what the student may see.
            let encoded = try JSONEncoder().encode(decoded.items)
            let text = String(decoding: encoded, as: UTF8.self)
            got["noKey"] = !text.contains("correctId") && !text.contains("secret") && !text.contains("explanation")
            check(got, expect, name)
        }
    }

    @Test("Practice grades: old and new formats, unclear and unknown statuses never graded, malformed results dropped")
    func grades() throws {
        for item in try group("practice_grade") {
            let name = item["name"] as? String ?? "?"
            let expect = try #require(item["expect"] as? [String: Any])
            let raw = try JSONDecoder().decode(PracticeFrames.RawGrade.self, from: try data(item["payload"]))
            let results = PracticeFrames.results(raw)
            let wants = try #require(expect["results"] as? [[String: Any]])
            #expect(results.count == wants.count, "\(name): \(results.count) results")
            for (result, want) in zip(results, wants) {
                var outcome = ""
                var message: String?
                var reason = result.reason
                switch result.outcome {
                case .correct: outcome = "correct"
                case .incorrect: outcome = "incorrect"
                case .unclear(let why, let copy): outcome = "unclear"; message = copy; reason = why
                case .invalid(let copy): outcome = "invalid"; message = copy
                }
                check([
                    "submissionId": result.submissionId,
                    "outcome": outcome,
                    "reason": value(reason),
                    "message": value(message),
                    "solution": value(result.solution),
                    "eligible": result.eligible,
                ], want, name)
            }
        }
    }

    @Test("Practice feedback: open needs words and a token, closed states drop leftovers, unknown fields ignored")
    func feedback() throws {
        for item in try group("practice_feedback") {
            let name = item["name"] as? String ?? "?"
            let raw = try JSONDecoder().decode(PracticeFrames.RawFeedback.self, from: try data(item["payload"]))
            let decoded = PracticeFrames.feedback(raw)
            guard let expect = item["expect"] as? [String: Any] else {
                #expect(decoded == nil, "\(name): nothing to show")
                continue
            }
            let feedback = try #require(decoded, "\(name): decodes")
            check([
                "status": feedback.status.rawValue,
                "question": value(feedback.question),
                "choices": feedback.choices.map(\.id),
                "token": value(feedback.token),
                "turn": feedback.turn,
                "invalidated": feedback.invalidated,
                "workedExplanation": value(feedback.workedExplanation),
            ], expect, name)
        }
    }
}
