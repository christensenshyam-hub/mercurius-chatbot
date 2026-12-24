import Testing
import Foundation
@testable import NetworkingKit

// Spec R2 Pass 1: the iOS side of the recorded server transcript
// (tests/fixtures/spec-r2/wire/pass1-transcript.json, recorded from the real
// server with the mock model by tests/specR2WireContract.test.js). The server
// suite proves the server still sends exactly these frames for requests of
// exactly these shapes; this suite proves this build decodes every one of
// those frames and builds every one of those requests byte-for-byte in shape.
// Placeholders ({{mid:1}}, {{tok:2}}…) stand in for server-minted values; to
// the client they are opaque strings, so they are used as they are, except
// {{rid}}, which is the request's own id.

/// The repo root, when the package is built inside the repo (CI and local).
private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/NetworkingKit/Tests
    .deletingLastPathComponent()   // …/Packages/NetworkingKit
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

enum WireTranscript {
    static let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass1-transcript.json")

    static let steps: [[String: Any]]? = {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) -> [String: Any]? {
        steps?.first { $0["name"] as? String == name }
    }

    /// The step's frames as SSE payload strings, with `requestId` filled in.
    static func payloads(_ step: [String: Any], requestId: String) throws -> [String] {
        try (step["frames"] as? [Any] ?? []).map { frame in
            if let marker = frame as? String { return marker }
            let data = try JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys])
            let text = try #require(String(data: data, encoding: .utf8))
            return text.replacingOccurrences(of: "{{rid}}", with: requestId)
        }
    }

    static func frameTypes(_ step: [String: Any]) -> [String] {
        (step["frames"] as? [Any] ?? []).map { ($0 as? [String: Any])?["type"] as? String ?? ($0 as? String ?? "?") }
    }
}

private let hasTranscript = WireTranscript.steps != nil

@Suite("Spec R2 wire transcript: decoding what the server sent", .enabled(if: hasTranscript))
struct CoachWireTranscriptDecodingTests {

    private static let requestId = "6F1C0B7E-0000-4000-8000-000000000001"

    /// Every frame of a step through the real SSE parser.
    private func events(_ name: String) throws -> [ChatStreamEvent] {
        let step = try #require(WireTranscript.step(name), "no step \(name)")
        var out: [ChatStreamEvent] = []
        for payload in try WireTranscript.payloads(step, requestId: Self.requestId) where payload != "[DONE]" {
            if let event = try parseChatEvent(from: payload) { out.append(event) }
        }
        return out
    }

    @Test("Every recorded frame decodes, and every coaching frame becomes its own event")
    func everyFrameDecodes() throws {
        let steps = try #require(WireTranscript.steps)
        #expect(steps.count >= 20)
        for step in steps where step["frames"] != nil {
            let name = step["name"] as? String ?? "?"
            let types = WireTranscript.frameTypes(step).filter { $0 != "[DONE]" }
            let decoded = try events(name)
            #expect(decoded.count == types.count, "\(name): every frame is an event")
            for (type, event) in zip(types, decoded) {
                switch (type, event) {
                case ("delta", .delta), ("answer_done", .answerDone), ("coach", .coach),
                     ("coach_state", .coachState), ("complete", .complete), ("error", .coachRejected),
                     ("status", .status):
                    continue
                default:
                    Issue.record("\(name): \(type) decoded as \(event)")
                }
            }
        }
    }

    @Test("Chemistry: the answer, its server id, then one open card with the spec's choices and a token")
    func chemistry() throws {
        let events = try events("chemistry")
        guard case .delta(let answer) = events[0] else { Issue.record("answer first"); return }
        #expect(answer.contains("4 mol H₂O"))
        #expect(events[1] == .answerDone(AnswerDoneEvent(requestId: Self.requestId, messageId: "{{mid:1}}")))
        guard case .coach(let coach) = events[2], case .open(let card) = coach.status else {
            Issue.record("an open card"); return
        }
        #expect(coach.requestId == Self.requestId)
        #expect(coach.messageId == "{{mid:1}}")
        #expect(card.cardId == "{{cid:1}}")
        #expect(card.turn == 0)
        #expect(card.kind == .singleChoice)
        // R2 fixes: the server mixes the options, so the right one isn't always in the same place.
        #expect(card.choices == [CoachChoice(id: "a", label: "Increase"), CoachChoice(id: "b", label: "Decrease"),
                                 CoachChoice(id: "c", label: "Stay the same")])
        #expect(card.itemType == .concept)
        #expect(coach.token == "{{tok:1}}")
        #expect(coach.bankEligible)
        #expect(coach.skill == CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                          objective: "Determine product yield when two reactant amounts are known."))
        guard case .complete(let complete) = events[3] else { Issue.record("complete last"); return }
        #expect(complete.reply.hasPrefix("**4 mol H₂O**"))
        #expect(!complete.reply.contains("merc_asks"))
    }

    @Test("A wrong tap: the SAME card moves on (coach_state) to a smaller question, with the next token")
    func replyMovesTheSameCard() throws {
        let events = try events("chemistry-reply-choice")
        let states = events.compactMap { event -> CoachStateEvent? in
            if case .coachState(let state) = event { return state }
            return nil
        }
        // R2 fixes: the server knows which option is right, so a wrong one gets a
        // smaller question to answer (it was the same question once more), and
        // the state says what the tap was.
        let smaller = [CoachChoice(id: "a", label: "Read the answer again"),
                       CoachChoice(id: "b", label: "Compare the size with an estimate"),
                       CoachChoice(id: "c", label: "Round every number up")]
        let expected = CoachStateEvent(
            requestId: Self.requestId, messageId: "{{mid:1}}", cardId: "{{cid:1}}", turn: 1, status: .open,
            prompt: "Which step should you do first when you check a result like this one?",
            choices: smaller, kind: .singleChoice, token: "{{tok:2}}", step: 2, itemType: .concept,
            pick: CoachPick(choiceId: "a", result: .incorrect))
        #expect(states == [expected])
        #expect(!events.contains { if case .coach = $0 { return true } else { return false } })
    }

    // R2 fixes pass 2: two questions, never three, so the second reply ends
    // the card (it was the third).
    @Test("Two replies close the card (finished); a typed 'show me the steps' reply closes it too (explained, by Merc)")
    func limits() throws {
        let states = try ["calculus-reply-unsure", "calculus-reply-typed",
                          "chemistry-reply-typed-direct"].map { name -> CoachStateEvent in
            try #require(try events(name).compactMap { event -> CoachStateEvent? in
                if case .coachState(let state) = event { return state }
                return nil
            }.first, "\(name)")
        }
        #expect(states.map(\.status) == [.open, .finished, .explained])
        #expect(states.map(\.turn) == [1, 2, 2])
        #expect(states[0].step == 2 && states[0].pick == CoachPick(choiceId: "unsure", result: .unsure))
        #expect(states[0].resolution == nil, "an open card says nothing about its answer")
        #expect(states.dropFirst().map(\.resolution?.by) == [.student, .merc])
        let first = CoachResolution.Answer(correctChoiceId: "c", correctLabel: "3x²",
                                           why: "It follows from the step that decided the result.")
        #expect(states[1].resolution?.first == first)
        #expect(states[1].resolution?.answer.correctLabel == "Compare the size with an estimate")
        #expect(states.allSatisfy { $0.resolution?.checked != true && $0.resolution?.firstTry != true })
    }

    @Test("Refused replies are their own event with the server's copy, never a refusal the student could retry")
    func refusals() throws {
        for (name, code) in [("chemistry-reply-duplicate", "duplicate_submission"),
                             ("chemistry-reply-stale-turn", "stale_turn"),
                             ("calculus-reply-after-close", "coach_closed")] {
            let events = try events(name)
            guard case .coachRejected(let got, let message)? = events.first else {
                Issue.record("\(name): a coach rejection"); continue
            }
            #expect(got == code)
            #expect(CoachRejectionCode(rawValue: got) != nil)
            #expect(!message.isEmpty)
        }
    }

    @Test("No card on purpose (typed steps, a chip, a clarification): status none")
    func noCard() throws {
        for name in ["steps-typed-new-question", "show-steps-chip", "clarification-no-card"] {
            let coach = try events(name).compactMap { event -> CoachEvent? in
                if case .coach(let coach) = event { return coach }
                return nil
            }
            #expect(coach.map(\.status) == [.none], "\(name)")
        }
    }

    // R2 fixes: the student gets the answer and no word about a card that
    // couldn't be written (it was "couldn't load the question" and a Retry
    // button). An older server's `unavailable`: SSEParserCoachTests.
    @Test("A card that fails twice: no card, no reason to show and nothing to retry; the answer is untouched")
    func dropped() throws {
        for name in ["malformed-card", "unknown-fields-card"] {
            let events = try events(name)
            guard case .coach(let coach)? = events.first(where: { if case .coach = $0 { true } else { false } }) else {
                Issue.record("\(name): a coach frame"); continue
            }
            #expect(coach.status == .none)
            #expect(coach.retryToken == nil && coach.token == nil && coach.skill == nil)
            guard case .complete(let complete)? = events.last else { Issue.record("\(name): complete"); continue }
            #expect(!complete.reply.isEmpty)
            #expect(!complete.reply.contains("merc_asks"))
        }
    }

    // Only an older preview build still asks: no frame carries a retry token now.
    @Test("'Retry question' bodies decode as an open card for the same answer; the cap is a 429")
    func retryBodies() throws {
        for name in ["retry-question-1", "retry-question-2"] {
            let step = try #require(WireTranscript.step(name))
            #expect(step["status"] as? Int == 200)
            let data = try JSONSerialization.data(withJSONObject: try #require(step["body"]))
            let raw = try JSONDecoder().decode(CoachFrames.Raw.self, from: data)
            let event = try #require(CoachFrames.coachEvent(from: raw))
            guard case .open(let card) = event.status else { Issue.record("\(name): open"); continue }
            #expect(event.messageId == "{{mid:8}}")
            #expect(card.choices.count >= 2)
            #expect(event.token?.isEmpty == false)
        }
        let cap = try #require(WireTranscript.step("retry-question-cap"))
        #expect(cap["status"] as? Int == 429)
        #expect((cap["body"] as? [String: Any])?["error"] as? String == "retry_limit")
    }

    @Test("A 'Guide me first' thread and an old client get today's frames: nothing new")
    func legacyFrames() throws {
        for name in ["guide-me-first-thread", "old-client"] {
            for event in try events(name) {
                switch event {
                case .answerDone, .coach, .coachState, .coachRejected: Issue.record("\(name): \(event)")
                default: break
                }
            }
        }
    }
}

@Suite("Spec R2 wire transcript: the requests this build sends", .enabled(if: hasTranscript))
struct CoachWireTranscriptRequestTests {

    /// The recorded request, with the capability token for THIS platform
    /// (the transcript was recorded as an iPhone), and `safety_v1`, which
    /// this build declares and the recording predates.
    private func expected(_ step: [String: Any]) throws -> [String: Any] {
        var body = try #require(step["request"] as? [String: Any])
        if let caps = body["capabilities"] as? [String] {
            var tokens = caps.map { $0 == "platform_ios" ? ClientCapabilities.platform : $0 }
            if !tokens.contains(ClientCapabilities.safetyV1), let platform = tokens.firstIndex(of: ClientCapabilities.platform) {
                tokens.insert(ClientCapabilities.safetyV1, at: platform + 1)
            }
            body["capabilities"] = tokens
        }
        return body
    }

    /// What `buildChatRequest` encodes for the same turn.
    private func built(_ recorded: [String: Any]) throws -> [String: Any] {
        let messages = try #require(recorded["messages"] as? [[String: String]]).map {
            ChatMessageDTO(role: $0["role"] ?? "", content: $0["content"] ?? "")
        }
        let caps = recorded["capabilities"] as? [String] ?? []
        var reply: CoachReplyPayload?
        if let c = recorded["coach"] as? [String: Any] {
            reply = CoachReplyPayload(messageId: try #require(c["messageId"] as? String),
                                      cardId: try #require(c["cardId"] as? String),
                                      turn: try #require(c["turn"] as? Int),
                                      submissionId: try #require(c["submissionId"] as? String),
                                      token: try #require(c["token"] as? String),
                                      choiceId: c["choiceId"] as? String, text: c["text"] as? String)
        }
        let options = ChatRequestOptions(
            requestId: recorded["requestId"] as? String,
            coachCapable: caps.contains(ClientCapabilities.coachV1),
            tutoring: (recorded["tutoring"] as? String).flatMap(TutoringStyle.init(rawValue:)),
            directive: (recorded["directive"] as? String).flatMap(CoachDirective.init(rawValue:)),
            coach: reply)
        let request = try APIClient.buildChatRequest(
            baseURL: URL(string: "https://example.invalid")!, timeout: 10, messages: messages,
            sessionId: try #require(recorded["sessionId"] as? String),
            responseMode: try #require((recorded["responseMode"] as? String).flatMap(ResponseMode.init(rawValue:))),
            imageId: recorded["imageId"] as? String, options: options)
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("Every recorded /api/chat request is exactly what buildChatRequest encodes for that turn")
    func chatBodies() throws {
        let steps = try #require(WireTranscript.steps).filter { $0["path"] as? String == "/api/chat" }
        // One fewer than before R2 fixes pass 2: a card has no third reply.
        #expect(steps.count == 16)
        for step in steps {
            let name = step["name"] as? String ?? "?"
            let want = try expected(step)
            let got = try built(want)
            #expect(NSDictionary(dictionary: got).isEqual(to: want), "\(name): \(got) ≠ \(want)")
        }
    }

    @Test("The recorded retry body is exactly what coachRetryBody encodes")
    func retryBody() throws {
        let step = try #require(WireTranscript.step("retry-question-1"))
        let want = try #require(step["request"] as? [String: Any])
        let body = APIClient.coachRetryBody(sessionId: try #require(want["sessionId"] as? String),
                                            messageId: try #require(want["messageId"] as? String),
                                            retryToken: want["retryToken"] as? String,
                                            question: "unused", answer: "unused")
        let got = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        #expect(NSDictionary(dictionary: got).isEqual(to: want))
    }

    @Test("Every refusal code the server sent is one this build knows")
    func refusalCodes() throws {
        let codes = try #require(WireTranscript.steps).flatMap { step in
            (step["frames"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["code"] as? String }
        }
        #expect(Set(codes) == ["duplicate_submission", "stale_turn", "coach_closed"])
        for code in codes { #expect(CoachRejectionCode(rawValue: code) != nil) }
    }
}

// MARK: - Contract with the server's source

private func source(_ path: String) -> String? {
    try? String(contentsOf: repoRoot.appendingPathComponent(path), encoding: .utf8)
}

private let schemasSource = source("lib/schemas.js")
private let serverSource = source("server.js")
private let callConfigSource = source("lib/callConfig.js")

@Suite("Spec R2 contract with lib/schemas.js and server.js", .enabled(if: schemasSource != nil && serverSource != nil))
struct CoachServerSourceContractTests {

    private func block(_ start: String, in text: String) throws -> String {
        let from = try #require(text.range(of: start))
        let end = try #require(text.range(of: "})", range: from.upperBound..<text.endIndex))
        return String(text[from.upperBound..<end.lowerBound])
    }

    private func enumValues(_ field: String, in text: String) throws -> Set<String> {
        let regex = try NSRegularExpression(pattern: field + #":\s*z\.enum\(\[([^\]]*)\]"#)
        let match = try #require(regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)))
        let list = try #require(Range(match.range(at: 1), in: text).map { String(text[$0]) })
        return Set(list.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) })
    }

    @Test("ChatRequest.tutoring and .directive take exactly this build's values")
    func requestEnums() throws {
        let chat = try block("const ChatRequest = z.object({", in: try #require(schemasSource))
        #expect(try enumValues("tutoring", in: chat) == Set(TutoringStyle.allCases.map(\.rawValue)))
        #expect(try enumValues("directive", in: chat)
                == Set([CoachDirective.showSteps, .explainSimply, .justAnswer, .explainMore].map(\.rawValue)))
    }

    @Test("The card's item types are the ones the model may choose from")
    func itemTypes() throws {
        let list = CoachItemType.allCases.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        #expect(try #require(callConfigSource).contains("item_type: choiceOf(\(list)),"))
    }

    @Test("CoachReply's keys are the ones CoachReplyPayload encodes; the text cap matches")
    func coachReplyShape() throws {
        let schemas = try #require(schemasSource)
        // Which card it is (shared with help and `openCard`), then the answer.
        let card = try block("const CARD_FIELDS = {", in: schemas.replacingOccurrences(of: "\n};", with: "\n})"))
        let reply = try block("const CoachReply = z.object({", in: schemas)
        #expect(reply.contains("...CARD_FIELDS,"))
        let keys = Set((card + "\n" + reply).split(separator: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), let colon = trimmed.firstIndex(of: ":") else { return nil }
            return String(trimmed[..<colon])
        })
        let payload = CoachReplyPayload(messageId: "m", cardId: "c", turn: 0, submissionId: "s", token: "t",
                                        choiceId: "a", text: "x")
        let encoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        #expect(Set(encoded.keys) == keys)
        #expect(reply.contains("text: z.string().min(1).max(\(CoachReplyPayload.textLimit))"))
        #expect(reply.contains("'unsure'") && CoachChoice.unsureId == "unsure")
        // Help and `openCard` name the card without an answer to it: this app
        // sends no submission id there.
        #expect(schemas.contains("submissionId: CARD_FIELDS.submissionId.optional() }).strict();"))
        let named = OpenCardPayload(messageId: "m", cardId: "c", turn: 0, token: "t")
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(named)) as? [String: Any])
        #expect(Set(sent.keys).union(["submissionId", "choiceId", "text"]) == keys)
    }

    @Test("Every card-reply refusal the server can send is a CoachRejectionCode")
    func refusalCopy() throws {
        let copy = try block("const COACH_REFUSAL_COPY = {", in: try #require(serverSource).replacingOccurrences(of: "};", with: "})"))
        let keys = Set(copy.split(separator: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { return nil }
            return String(trimmed[..<colon])
        })
        #expect(keys == Set(CoachRejectionCode.allCases.map(\.rawValue)))
    }
}
