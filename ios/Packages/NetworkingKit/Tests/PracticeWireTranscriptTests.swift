import Testing
import Foundation
@testable import NetworkingKit

// Spec R2 Pass 2: the iOS side of the recorded "adapt and practice"
// transcript (tests/fixtures/spec-r2/wire/pass2-transcript.json, recorded
// from the real server with the mock model by
// tests/specR2Pass2WireContract.test.js). The server suite proves the server
// still answers exactly this for requests of exactly these shapes; this suite
// proves this build decodes every frame and body in it, maps every refusal in
// it, and encodes every request in it with its own encoders. Placeholders
// ({{itok:1}}, {{tok:4}}, {{sub:3}}…) are opaque strings to the client.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/NetworkingKit/Tests
    .deletingLastPathComponent()   // …/Packages/NetworkingKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

enum Pass2Transcript {
    static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass2-transcript.json")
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

    static func status(_ name: String) throws -> Int {
        try #require(try step(name)["status"] as? Int)
    }

    static func events(_ name: String, requestId: String) throws -> [ChatStreamEvent] {
        let frames = try #require(try step(name)["frames"] as? [Any], "no frames for \(name)")
        var out: [ChatStreamEvent] = []
        for frame in frames {
            guard let object = frame as? [String: Any] else { continue } // "[DONE]"
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            let text = try #require(String(data: data, encoding: .utf8)).replacingOccurrences(of: "{{rid}}", with: requestId)
            if let event = try parseChatEvent(from: text) { out.append(event) }
        }
        return out
    }

    static func skill(_ object: [String: Any]?) throws -> CoachSkill {
        let object = try #require(object)
        return CoachSkill(subject: try #require(object["subject"] as? String),
                          topic: try #require(object["topic"] as? String),
                          skill: try #require(object["skill"] as? String),
                          objective: try #require(object["objective"] as? String))
    }

    static func json(_ value: some Encodable) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }
}

private let hasPass2Transcript = Pass2Transcript.steps != nil

private let chemistry = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                   objective: "Determine product yield when two reactant amounts are known.")

@Suite("Spec R2 Pass 2 transcript: decoding what the server sent", .enabled(if: hasPass2Transcript))
struct PracticeWireTranscriptDecodingTests {

    private static let requestId = "6F1C0B7E-0000-4000-8000-000000000002"

    private func states(_ name: String) throws -> [CoachStateEvent] {
        try Pass2Transcript.events(name, requestId: Self.requestId).compactMap {
            if case .coachState(let state) = $0 { return state }
            return nil
        }
    }

    @Test("Every recorded chat frame decodes into its own event")
    func everyFrameDecodes() throws {
        let steps = try #require(Pass2Transcript.steps).filter { $0["frames"] != nil }
        #expect(steps.count == 6)
        for step in steps {
            let name = step["name"] as? String ?? "?"
            let types = (step["frames"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["type"] as? String }
            #expect(try Pass2Transcript.events(name, requestId: Self.requestId).count == types.count, "\(name)")
        }
    }

    @Test("A wrong tap: the SAME card asks a smaller question with its own choices and kind, no offer")
    func misconception() throws {
        let state = try #require(try states("chemistry-reply-incorrect").first)
        #expect(state.cardId == "{{cid:1}}")
        #expect(state.messageId == "{{mid:1}}")
        #expect(state.turn == 1)
        #expect(state.status == .open)
        #expect(state.kind == .singleChoice)
        #expect(state.step == 2)
        #expect(state.prompt == "After the reaction, which reactant is all used up?")
        #expect(state.choices?.map(\.id) == ["a", "b", "c"])
        #expect(state.choices?.map(\.label) == ["Oxygen", "Hydrogen", "Neither one"])
        #expect(state.pick == CoachPick(choiceId: "a", result: .incorrect))
        #expect(state.resolution == nil)
        #expect(state.practiceOffer == nil)
        #expect(!state.invalidated)
        #expect(state.token == "{{tok:2}}")
        let events = try Pass2Transcript.events("chemistry-reply-incorrect", requestId: Self.requestId)
        #expect(!events.contains { if case .coach = $0 { return true } else { return false } }, "never a second card")
    }

    @Test("The right tap finishes the card with 'Try one on your own' on the card's skill")
    func correctOffersPractice() throws {
        let state = try #require(try states("chemistry-reply-correct").first)
        #expect(state.status == .finished)
        #expect(state.turn == 2)
        #expect(state.practiceOffer == chemistry)
        #expect(state.prompt == nil && state.choices == nil)
        #expect(state.pick == CoachPick(choiceId: "a", result: .correct))
        #expect(state.resolution?.answer.correctLabel == "Oxygen")
        #expect(state.resolution?.first?.correctLabel == "Stay the same")
        #expect(state.resolution?.firstTry == false, "the first tap was wrong")
    }

    @Test("Merc was wrong: finished, invalidated, no offer")
    func mercWrong() throws {
        let state = try #require(try states("merc-wrong-reply").first)
        #expect(state.status == .finished)
        #expect(state.invalidated)
        #expect(state.practiceOffer == nil)
    }

    @Test("Items decode with no key anywhere; the numeric unit and the shuffled choices come through")
    func items() throws {
        let first = PracticeFrames.items(try JSONDecoder().decode(PracticeFrames.RawItems.self,
                                                                   from: try Pass2Transcript.bodyData("try-one-on-your-own")))
        let item = try #require(first.items.first)
        #expect(first.items.count == 1 && !first.short)
        #expect(item.itemToken == "{{itok:1}}")
        #expect(item.itemId == "{{iid:1}}")
        #expect(item.origin == "practice")
        #expect(item.responseType == .numeric)
        #expect(item.unit == "mol H₂O")
        #expect(item.question == "If 6 mol H₂ react with 5 mol O₂ to form water, how many moles of water form?")
        let calc = PracticeFrames.items(try JSONDecoder().decode(PracticeFrames.RawItems.self,
                                                                  from: try Pass2Transcript.bodyData("practice-this")))
        let mc = try #require(calc.items.first)
        #expect(mc.responseType == .singleChoice)
        #expect(mc.choices.map(\.id) == ["a", "b", "c", "d"])
        #expect(mc.choices.first { $0.id == "b" }?.label == "−6x sin(3x²)")
    }

    private func result(_ name: String) throws -> PracticeGradeResult {
        let raw = try JSONDecoder().decode(PracticeFrames.RawGrade.self, from: try Pass2Transcript.bodyData(name))
        return try #require(PracticeFrames.results(raw).first)
    }

    @Test("Grades: unclear is no grade and keeps nothing of the key; correct, its duplicate and a slip decode")
    func grades() throws {
        let unclear = try result("grade-unclear")
        #expect(unclear.outcome == .unclear(reason: "expression",
                                            message: "Work it out to one number first, then type that number."))
        #expect(unclear.solution == nil && unclear.explanation == nil && !unclear.eligible)
        let correct = try result("grade-correct")
        #expect(correct.outcome == .correct)
        #expect(correct.eligible)
        #expect(correct.solution == "6 mol H₂O")
        #expect(correct.submissionId == "{{sub:4}}")
        #expect(correct.checked && correct.steps.count == 5, "code worked this one out")
        let duplicate = try result("grade-correct-network-retry")
        #expect(duplicate == correct, "the network retry is the same first result")
        let miss = try result("grade-miss")
        #expect(miss.outcome == .incorrect)
        #expect(miss.reason == "power_of_ten")
        #expect(miss.eligible)
        let calc = try result("grade-calculus-correct")
        #expect(calc.outcome == .correct)
        #expect(calc.solution == "−6x sin(3x²)")
        #expect(!calc.checked && calc.steps.isEmpty, "nothing checked this one")
    }

    private func feedback(_ name: String) throws -> PracticeFeedback? {
        PracticeFrames.feedback(try JSONDecoder().decode(PracticeFrames.RawFeedback.self,
                                                         from: try Pass2Transcript.bodyData(name)))
    }

    @Test("Feedback: the targeted question, its next turn, and the worked explanation at the miss limit")
    func feedbackBodies() throws {
        let open = try #require(try feedback("feedback-open"))
        #expect(open.status == .open)
        #expect(open.token == "{{tok:4}}")
        #expect(open.turn == 0)
        #expect(open.choices.count == 2)
        #expect(open.workedExplanation == nil)
        let next = try #require(try feedback("feedback-reply-incorrect"))
        #expect(next.status == .open)
        #expect(next.turn == 1)
        #expect(next.token == "{{tok:5}}")
        let done = try #require(try feedback("feedback-reply-unsure-limit"))
        #expect(done.status == .explained)
        #expect(done.token == nil && done.question == nil && done.choices.isEmpty)
        #expect(done.workedExplanation?.contains("4 mol H₂O") == true)
    }

    @Test("Refusals: a stale feedback reply is a plain failure; cannot_generate and invalid_result keep their codes")
    func refusals() throws {
        #expect(try Pass2Transcript.status("feedback-reply-stale") == 409)
        #expect(throws: APIError.unknown(underlying: "HTTP 409")) {
            try APIClient.validate(statusCode: 409, data: try Pass2Transcript.bodyData("feedback-reply-stale"))
        }
        #expect(PracticeError.map(statusCode: 422, data: try Pass2Transcript.bodyData("items-cannot-generate"))
            == .cannotGenerate(message: "Merc can't make a practice question on that. Try another topic."))
        #expect(PracticeError.map(statusCode: 422, data: try Pass2Transcript.bodyData("items-invalid-result"))
            == .invalidResult(message: "Merc couldn't write a good question for that. Try again, or pick another topic."))
        // Only the items route's 422 is read this way.
        #expect(PracticeError.map(statusCode: 409, data: try Pass2Transcript.bodyData("feedback-reply-stale")) == nil)
        #expect(PracticeError.map(statusCode: 422, data: Data(#"{"error":"no_question"}"#.utf8)) == nil)
        // The items route's 504: its own "took too long" copy (lib/practice/routes COPY.timeout),
        // never the shared "The server hit an error".
        let timeout = Data(#"{"error":"timeout","message":"That took too long. Try again."}"#.utf8)
        #expect(PracticeError.map(statusCode: 504, data: timeout) == .timedOut(message: "That took too long. Try again."))
        #expect(PracticeError.map(statusCode: 504, data: Data(#"{"error":"timeout"}"#.utf8)) == .timedOut(message: nil))
        #expect(PracticeError.map(statusCode: 504, data: Data("<html>Gateway Timeout</html>".utf8)) == nil, "a proxy's 504")
        #expect(PracticeError.map(statusCode: 422, data: timeout) == nil)
        #expect(PracticeError.map(statusCode: 504, data: Data(#"{"error":"invalid_result"}"#.utf8)) == nil)
        #expect(try Pass2Transcript.status("report-item") == 200)
    }
}

@Suite("Spec R2 Pass 2 transcript: the requests this build sends", .enabled(if: hasPass2Transcript))
struct PracticeWireTranscriptRequestTests {

    private func answer(_ response: [String: String]) throws -> PracticeAnswer {
        if let id = response["choiceId"] { return .choice(id) }
        return .text(try #require(response["text"]))
    }

    private func names(path: String) -> [String] {
        (Pass2Transcript.steps ?? []).filter { $0["path"] as? String == path }.compactMap { $0["name"] as? String }
    }

    @Test("Every recorded /api/practice/items body is exactly what PracticeItemsRequest encodes")
    func itemBodies() throws {
        let steps = names(path: "/api/practice/items")
        #expect(steps.count == 5)
        for name in steps {
            let want = try Pass2Transcript.request(name)
            let source = (want["source"] as? [String: Any])?["q"] as? String
            let request = PracticeItemsRequest(
                sessionId: try #require(want["sessionId"] as? String),
                skill: try Pass2Transcript.skill(want["skill"] as? [String: Any]),
                mode: try #require((want["mode"] as? String).flatMap(PracticeMode.init(rawValue:))),
                count: try #require(want["count"] as? Int),
                avoid: want["avoid"] as? [String] ?? [],
                sourceQuestion: source,
                level: (want["level"] as? String).flatMap(PracticeLevel.init(rawValue:)))
            let got = try Pass2Transcript.json(request)
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
    }

    @Test("Every recorded /api/practice/grade body is exactly what PracticeGradeBody encodes")
    func gradeBodies() throws {
        let steps = names(path: "/api/practice/grade")
        #expect(steps.count == 5)
        for name in steps {
            let want = try Pass2Transcript.request(name)
            let subs = try #require(want["submissions"] as? [[String: Any]])
            let submissions = try subs.map { sub in
                let response = try #require(sub["response"] as? [String: String])
                return PracticeSubmission(
                    itemToken: try #require(sub["itemToken"] as? String),
                    submissionId: try #require(sub["submissionId"] as? String),
                    response: try answer(response),
                    hintsSeen: try #require(sub["hintsSeen"] as? Bool),
                    revealed: try #require(sub["revealed"] as? Bool))
            }
            let got = try Pass2Transcript.json(APIClient.PracticeGradeBody(
                sessionId: try #require(want["sessionId"] as? String), submissions: submissions))
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
    }

    @Test("Every recorded /api/practice/feedback body is exactly what practiceFeedbackBody encodes")
    func feedbackBodies() throws {
        let steps = names(path: "/api/practice/feedback")
        #expect(steps.count == 4)
        for name in steps {
            let want = try Pass2Transcript.request(name)
            let response = try #require(want["response"] as? [String: String])
            var reply: PracticeAnswer?
            if let id = want["choiceId"] as? String { reply = .choice(id) }
            if let text = want["text"] as? String { reply = .text(text) }
            let body = APIClient.practiceFeedbackBody(
                sessionId: try #require(want["sessionId"] as? String),
                itemToken: try #require(want["itemToken"] as? String),
                response: try answer(response),
                turn: try #require(want["turn"] as? Int),
                token: want["token"] as? String, reply: reply)
            let got = try Pass2Transcript.json(body)
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
    }

    @Test("The recorded report context is exactly what ReportContext encodes for a practice item")
    func reportContext() throws {
        let want = try #require(try Pass2Transcript.request("report-item")["context"] as? [String: Any])
        let got = try Pass2Transcript.json(ReportContext(surface: ReportContext.practiceSurface,
                                                         itemId: try #require(want["itemId"] as? String)))
        #expect(NSDictionary(dictionary: got).isEqual(to: want))
    }
}
