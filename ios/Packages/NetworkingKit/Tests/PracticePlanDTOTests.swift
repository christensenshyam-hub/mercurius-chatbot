import Testing
import Foundation
@testable import NetworkingKit

private let chemistry = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                   objective: "Find product yield from the starting amounts of two reactants.")
private let calculus = CoachSkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule",
                                  objective: "Differentiate a composite function.")

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/NetworkingKit/Tests
    .deletingLastPathComponent()   // …/Packages/NetworkingKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root
private let schemasURL = repoRoot.appendingPathComponent("lib/schemas.js")

/// Spec R2 Pass 3 wire form: `POST /api/practice/items` with a `plan`
/// (docs/spec-r2/API.md "Pass 3: study").
@Suite("Practice plan wire form (Spec R2 Pass 3)")
struct PracticePlanDTOTests {

    @Test("A plan body: entries carry skill/count/avoid/level; no top-level count, avoid, level or source")
    func body() throws {
        let request = PracticePlanRequest(
            sessionId: "s",
            entries: [(skill: chemistry, count: 3, avoid: ["An earlier stem"]), (skill: calculus, count: 2, avoid: [])],
            mode: .test, level: .challenge, basis: .saved)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(object.keys) == ["sessionId", "plan", "mode", "basis"])
        #expect(object["mode"] as? String == "test")
        #expect(object["basis"] as? String == "saved")
        let plan = try #require(object["plan"] as? [[String: Any]])
        #expect(plan.count == 2)
        #expect(Set(plan[0].keys) == ["skill", "count", "avoid", "level"])
        #expect(Set(plan[1].keys) == ["skill", "count", "level"], "an empty avoid is omitted")
        let skill = try #require(plan[0]["skill"] as? [String: Any])
        #expect(skill["version"] as? Int == 1)
        #expect(skill["subject"] as? String == "Chemistry")
    }

    @Test("The total stays within the server's five, and basis may be absent")
    func caps() throws {
        let request = PracticePlanRequest(sessionId: "s",
                                          entries: [(skill: chemistry, count: 4, avoid: []),
                                                    (skill: calculus, count: 4, avoid: [])],
                                          mode: .practice)
        #expect(request.plan.map(\.count) == [4, 1])
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(object["basis"] == nil)
    }

    @Test("A plan response: items filed by planIndex; untagged or out-of-range items are dropped")
    func decode() throws {
        let body = """
        {"items":[
          {"itemToken":"s1.aaaa","itemId":"i1","origin":"practice","responseType":"numeric","question":"Q1","unit":"mol","planIndex":0},
          {"itemToken":"s1.bbbb","itemId":"i2","origin":"practice","responseType":"single_choice","question":"Q2",
           "choices":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"planIndex":1},
          {"itemToken":"s1.cccc","itemId":"i3","origin":"practice","responseType":"numeric","question":"Q3"},
          {"itemToken":"s1.dddd","itemId":"i4","origin":"practice","responseType":"numeric","question":"Q4","planIndex":7},
          {"itemToken":"s1.eeee","itemId":"i5","origin":"practice","responseType":"numeric"}
        ],"short":true,"requested":5,"repaired":false,"plan":[{"requested":3,"returned":1},{"requested":2,"returned":1}],
         "basis":"saved"}
        """
        let raw = try JSONDecoder().decode(PracticeFrames.RawItems.self, from: Data(body.utf8))
        let response = PracticeFrames.planItems(raw, entries: 2)
        #expect(response.items.map(\.item.itemId) == ["i1", "i2"])
        #expect(response.items.map(\.planIndex) == [0, 1])
        #expect(response.short)
        // One entry: an untagged item is that entry's (as on the server).
        #expect(PracticeFrames.planItems(raw, entries: 1).items.map(\.item.itemId) == ["i1", "i3"])
        // A Pass 2 response still decodes exactly as before.
        #expect(PracticeFrames.items(raw).items.map(\.itemId) == ["i1", "i2", "i3", "i4"])
    }

    @Test("The plan caps (one request, one job) and the basis values match the server's schema",
          .enabled(if: FileManager.default.fileExists(atPath: schemasURL.path)))
    func contract() throws {
        let source = try String(contentsOf: schemasURL, encoding: .utf8)
        #expect(source.contains("basis: z.enum(['saved', 'topic', 'starter', 'source']).optional()"))
        // One set shape for both routes, each with its own size.
        #expect(source.contains("plan: z.array(planEntry(perRequest)).min(1).max(perRequest).optional()"))
        #expect(source.contains("...practiceSet(PRACTICE_PER_REQUEST),") && source.contains("...practiceSet(PRACTICE_PER_JOB),"))
        #expect(source.contains("const PRACTICE_PER_REQUEST = \(PracticePlanRequest.maxTotal);"))
        #expect(source.contains("const PRACTICE_PER_JOB = \(PracticeJobRequest.maxTotal);"))
    }
}
