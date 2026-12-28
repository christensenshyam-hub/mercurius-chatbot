import Testing
import Foundation
@testable import NetworkingKit

// Spec R2 Pass 3 decoding fixtures (spec §9 "Add fixtures for old and new
// formats, malformed metadata and unknown fields"):
// tests/fixtures/spec-r2/wire/pass3-decoding-cases.json. Plan responses (the
// Pass 3 `plan` form of /api/practice/items) from this server and an older
// one, with unknown fields, leaked keys and malformed tags; and the study-bank
// payload on a `coach` frame (`skill`, `bankEligible`). The rule: what can't
// be trusted is dropped on its own (an item, or only the save), never guessed
// onto an entry, and never costs the card.

private let casesURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/NetworkingKit/Tests
    .deletingLastPathComponent()   // …/Packages/NetworkingKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root
    .appendingPathComponent("tests/fixtures/spec-r2/wire/pass3-decoding-cases.json")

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

private func check(_ got: [String: Any], _ expect: [String: Any], _ name: String) {
    for (key, want) in expect {
        let have = got[key] ?? NSNull()
        #expect(NSArray(array: [have]).isEqual(to: [want]), "\(name): \(key) is \(have), expected \(want)")
    }
}

@Suite("Spec R2 Pass 3 decoding fixtures: plan responses and the study-bank payload", .enabled(if: cases != nil))
struct PracticePlanDecodingFixtureTests {

    @Test("Plan responses: new and old formats, malformed tags and items dropped one at a time, unknown fields ignored")
    func planItems() throws {
        let all = try group("plan_items")
        #expect(all.count >= 10)
        for item in all {
            let name = item["name"] as? String ?? "?"
            let expect = try #require(item["expect"] as? [String: Any])
            let entries = try #require(item["entries"] as? Int)
            let raw = try JSONDecoder().decode(PracticeFrames.RawItems.self, from: try data(item["payload"]))
            let decoded = PracticeFrames.planItems(raw, entries: entries)
            let encoded = String(decoding: try JSONEncoder().encode(decoded.items.map(\.item)), as: UTF8.self)
            check([
                "ids": decoded.items.map(\.item.itemId),
                "planIndexes": decoded.items.map(\.planIndex),
                "short": decoded.short,
                "origins": decoded.items.map(\.item.origin),
                "noKey": !encoded.contains("correctId") && !encoded.contains("secret") && !encoded.contains("\"key\""),
            ], expect, name)
        }
    }

    @Test("coach frames: the skill the bank may save; bad bank metadata loses only the save, never the card")
    func coachSkill() throws {
        let all = try group("coach_skill")
        #expect(all.count >= 10)
        for item in all {
            let name = item["name"] as? String ?? "?"
            let expect = try #require(item["expect"] as? [String: Any])
            let text = try #require(String(data: try data(item["payload"]), encoding: .utf8))
            guard case .coach(let event)? = try parseChatEvent(from: text) else {
                #expect(expect["status"] as? String == "ignored", "\(name): ignored, expected \(expect)")
                continue
            }
            let status: String
            switch event.status {
            case .open: status = "open"
            case .none: status = "none"
            case .unavailable: status = "unavailable"
            }
            check([
                "status": status,
                "skill": event.skill.map { $0.skill as Any } ?? NSNull(),
                "bankEligible": event.bankEligible,
                // What ChatViewModel saves: an eligible answer with a usable skill.
                "savable": event.bankEligible && event.skill != nil,
            ], expect, name)
        }
    }
}
