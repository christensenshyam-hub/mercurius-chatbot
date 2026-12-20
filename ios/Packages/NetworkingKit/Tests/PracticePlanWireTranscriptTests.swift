import Testing
import Foundation
@testable import NetworkingKit

// Spec R2 Pass 3: the iOS side of the recorded "study and progress"
// transcript (tests/fixtures/spec-r2/wire/pass3-transcript.json, recorded
// from the real server with the mock model by
// tests/specR2Pass3WireContract.test.js). The server suite proves the server
// still answers exactly this for requests of exactly these shapes; this suite
// proves this build decodes every frame and body in it and encodes every plan,
// grade and feedback request in it with its own encoders. The study walk
// itself (which questions the app asks for and shows) is replayed in
// StudyFeature/Tests/StudyWireReplayTests.swift.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/NetworkingKit/Tests
    .deletingLastPathComponent()   // …/Packages/NetworkingKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

enum Pass3Transcript {
    static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass3-transcript.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) throws -> [String: Any] {
        try #require(steps?.first { $0["name"] as? String == name }, "no step \(name)")
    }

    static func request(_ name: String) throws -> [String: Any] {
        try #require(try step(name)["request"] as? [String: Any], "no request in \(name)")
    }

    static func bodyData(_ name: String) throws -> Data {
        let body = try #require(try step(name)["body"], "no body in \(name)")
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    static func names(path: String) -> [String] {
        (steps ?? []).filter { $0["path"] as? String == path }.compactMap { $0["name"] as? String }
    }
}

private let hasPass3Transcript = Pass3Transcript.steps != nil

@Suite("Spec R2 Pass 3 transcript: decoding what the server sent", .enabled(if: hasPass3Transcript))
struct PracticePlanWireTranscriptDecodingTests {

    private static let requestId = "6F1C0B7E-0000-4000-8000-000000000003"

    private func card(_ name: String) throws -> CoachEvent {
        let frames = try #require(try Pass3Transcript.step(name)["frames"] as? [Any])
        var found: CoachEvent?
        for frame in frames {
            guard let object = frame as? [String: Any] else { continue }
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            let text = try #require(String(data: data, encoding: .utf8))
                .replacingOccurrences(of: "{{rid}}", with: Self.requestId)
            if case .coach(let event)? = try parseChatEvent(from: text) { found = event }
        }
        return try #require(found, "\(name): a coach frame")
    }

    @Test("Spec §6: the card's skill is what the device may save; a skill naming a teacher arrives as none")
    func skills() throws {
        let chem = try card("chemistry")
        guard case .open = chem.status else { Issue.record("chemistry: open"); return }
        #expect(chem.bankEligible)
        #expect(chem.skill == CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                         objective: "Determine product yield when two reactant amounts are known."))
        let calc = try card("calculus")
        #expect(calc.bankEligible && calc.skill?.skill == "Chain rule")
        let personal = try card("personal-skill")
        guard case .open(let payload) = personal.status else { Issue.record("the card itself still opens"); return }
        #expect(payload.prompt == "Which reactant is left over when the reaction stops?")
        #expect(personal.skill == nil)
        #expect(!personal.bankEligible)
    }

    @Test("Every plan body decodes: every item kept, filed by its planIndex, the app's slot order recorded")
    func planBodies() throws {
        let names = Pass3Transcript.names(path: "/api/practice/items")
        #expect(names.count == 6)
        for name in names {
            let request = try Pass3Transcript.request(name)
            let entries = try #require(request["plan"] as? [[String: Any]]).count
            let body = try #require(try Pass3Transcript.step(name)["body"] as? [String: Any])
            let rawItems = try #require(body["items"] as? [[String: Any]])
            let raw = try JSONDecoder().decode(PracticeFrames.RawItems.self, from: try Pass3Transcript.bodyData(name))
            let decoded = PracticeFrames.planItems(raw, entries: entries)
            #expect(decoded.items.count == rawItems.count, "\(name): every item is one the app can show")
            #expect(decoded.items.map(\.planIndex) == rawItems.compactMap { $0["planIndex"] as? Int }, "\(name)")
            #expect(decoded.items.map(\.item.itemToken) == rawItems.compactMap { $0["itemToken"] as? String })
            #expect(!decoded.short, "\(name)")
            let mode = request["mode"] as? String
            #expect(decoded.items.allSatisfy { $0.item.origin == mode }, "\(name): origin follows the mode")
        }
    }

    @Test("Grades and feedback in the study walk decode (one request for a whole test)")
    func gradesAndFeedback() throws {
        for name in Pass3Transcript.names(path: "/api/practice/grade") {
            let raw = try JSONDecoder().decode(PracticeFrames.RawGrade.self, from: try Pass3Transcript.bodyData(name))
            let results = PracticeFrames.results(raw)
            let sent = try #require(try Pass3Transcript.request(name)["submissions"] as? [[String: Any]])
            #expect(results.count == sent.count, "\(name)")
            #expect(results.allSatisfy { $0.eligible }, "\(name): first answers on fresh items")
        }
        let first = try JSONDecoder().decode(PracticeFrames.RawGrade.self, from: Pass3Transcript.bodyData("qr-grade-correct"))
        #expect(PracticeFrames.results(first).first?.outcome == .correct)
        for name in Pass3Transcript.names(path: "/api/practice/feedback") {
            let feedback = try #require(PracticeFrames.feedback(try JSONDecoder().decode(
                PracticeFrames.RawFeedback.self, from: try Pass3Transcript.bodyData(name))), "\(name)")
            #expect(feedback.status == .open && feedback.token != nil && feedback.workedExplanation == nil, "\(name)")
        }
    }
}

@Suite("Spec R2 Pass 3 transcript: the requests this build sends", .enabled(if: hasPass3Transcript))
struct PracticePlanWireTranscriptRequestTests {

    private func skill(_ object: [String: Any]?) throws -> CoachSkill {
        let object = try #require(object)
        return CoachSkill(subject: try #require(object["subject"] as? String),
                          topic: try #require(object["topic"] as? String),
                          skill: try #require(object["skill"] as? String),
                          objective: try #require(object["objective"] as? String))
    }

    private func json(_ value: some Encodable) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    @Test("Every recorded plan body is exactly what PracticePlanRequest encodes")
    func planBodies() throws {
        let names = Pass3Transcript.names(path: "/api/practice/items")
        #expect(names.count == 6)
        for name in names {
            let want = try Pass3Transcript.request(name)
            let plan = try #require(want["plan"] as? [[String: Any]])
            let request = PracticePlanRequest(
                sessionId: try #require(want["sessionId"] as? String),
                entries: try plan.map { entry in
                    (skill: try skill(entry["skill"] as? [String: Any]), count: try #require(entry["count"] as? Int),
                     avoid: entry["avoid"] as? [String] ?? [])
                },
                mode: try #require((want["mode"] as? String).flatMap(PracticeMode.init(rawValue:))),
                basis: (want["basis"] as? String).flatMap(PracticePlanRequest.Basis.init(rawValue:)))
            let got = try json(request)
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
    }

    @Test("Every recorded grade and feedback body is exactly what the client encodes")
    func gradeAndFeedbackBodies() throws {
        func answer(_ response: [String: String]) throws -> PracticeAnswer {
            if let id = response["choiceId"] { return .choice(id) }
            return .text(try #require(response["text"]))
        }
        for name in Pass3Transcript.names(path: "/api/practice/grade") {
            let want = try Pass3Transcript.request(name)
            let subs = try #require(want["submissions"] as? [[String: Any]])
            let submissions = try subs.map { sub in
                PracticeSubmission(itemToken: try #require(sub["itemToken"] as? String),
                                   submissionId: try #require(sub["submissionId"] as? String),
                                   response: try answer(try #require(sub["response"] as? [String: String])),
                                   hintsSeen: try #require(sub["hintsSeen"] as? Bool),
                                   revealed: try #require(sub["revealed"] as? Bool))
            }
            let got = try json(APIClient.PracticeGradeBody(sessionId: try #require(want["sessionId"] as? String),
                                                           submissions: submissions))
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
        for name in Pass3Transcript.names(path: "/api/practice/feedback") {
            let want = try Pass3Transcript.request(name)
            let body = APIClient.practiceFeedbackBody(
                sessionId: try #require(want["sessionId"] as? String),
                itemToken: try #require(want["itemToken"] as? String),
                response: try answer(try #require(want["response"] as? [String: String])),
                turn: try #require(want["turn"] as? Int), token: want["token"] as? String, reply: nil)
            let got = try json(body)
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
    }
}
