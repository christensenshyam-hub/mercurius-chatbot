import Testing
import Foundation
@testable import NetworkingKit

/// Spec R2 §5.6 / §9 synthetic fixtures (docs/spec-r2/DESIGN.md §11). They
/// replay the frames the server's cut stage emits for the scripted mock
/// replies in tests/fixtures/spec-r2/; they are test data, never responses.
enum CoachFixtures {
    /// Chemistry: "If 5 mol H₂ react with 2 mol O₂ to form water, how much
    /// water forms?" — answer streams, then its card.
    static let chemistry: [String] = [
        #"{"type":"delta","text":"**Answer**  4 mol H₂O\n\nThe equation 2H₂ + O₂ → 2H₂O shows that the 2 mol of oxygen use 4 mol of hydrogen. "}"#,
        #"{"type":"delta","text":"Oxygen runs out first."}"#,
        #"{"type":"answer_done","requestId":"req-chem-0001","messageId":"m17"}"#,
        #"{"type":"coach","v":1,"requestId":"req-chem-0001","messageId":"m17","status":"open","card":{"cardId":"c17","turn":0,"kind":"single_choice","prompt":"If you added another 3 mol of hydrogen without adding oxygen, what would happen to the amount of water?","choices":[{"id":"a","label":"Increase"},{"id":"b","label":"Stay the same"},{"id":"c","label":"Decrease"}]},"skill":{"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"Find product yield from the starting amounts of two reactants."},"bankEligible":true,"token":"tok.chem"}"#,
        #"{"type":"complete","reply":"**Answer**  4 mol H₂O\n\nThe equation 2H₂ + O₂ → 2H₂O shows that the 2 mol of oxygen use 4 mol of hydrogen. Oxygen runs out first.","sessionId":"s","mode":"socratic","streak":3,"lessonComplete":false,"requestId":"req-chem-0001","messageId":"m17"}"#,
    ]

    /// Calculus: "Differentiate sin(x²)."
    static let calculus: [String] = [
        #"{"type":"delta","text":"**Answer**  2x cos(x²)\n\nThe chain rule multiplies the derivative of the outer sine function by the derivative of x²."}"#,
        #"{"type":"answer_done","requestId":"req-calc-0002","messageId":"m18"}"#,
        #"{"type":"coach","v":1,"requestId":"req-calc-0002","messageId":"m18","status":"open","card":{"cardId":"c18","turn":0,"kind":"single_choice","prompt":"If the inside changed to x³, what factor would go in front of the cosine?","choices":[{"id":"a","label":"3x²"},{"id":"b","label":"3x"},{"id":"c","label":"x³"}]},"skill":null,"bankEligible":true,"token":"tok.calc"}"#,
        #"{"type":"complete","reply":"**Answer**  2x cos(x²)\n\nThe chain rule multiplies the derivative of the outer sine function by the derivative of x².","sessionId":"s","mode":"socratic","streak":3}"#,
    ]

    /// A card the client must not show: five choices, one of them "unsure".
    static let malformedCard =
        #"{"type":"coach","v":1,"requestId":"r","messageId":"m","status":"open","card":{"cardId":"c","turn":0,"kind":"single_choice","prompt":"Q?","choices":[{"id":"a","label":"1"},{"id":"unsure","label":"I'm not sure"}]},"token":"t"}"#

    /// Unknown fields everywhere: ignored, the card still valid.
    static let unknownFields =
        #"{"type":"coach","v":1,"requestId":"r","messageId":"m","status":"open","future":{"x":1},"card":{"cardId":"c","turn":0,"kind":"single_choice","prompt":"Which step matters?","hint":"never shown","choices":[{"id":"a","label":"The first","extra":true},{"id":"b","label":"The second"}]},"token":"t","bankEligible":false}"#

    /// A field of the wrong type: never an error that aborts the stream.
    static let wrongType =
        #"{"type":"coach","v":1,"requestId":"r","messageId":"m","status":"open","card":{"cardId":"c","turn":"zero","kind":"single_choice","prompt":"Q","choices":[]},"token":"t"}"#

    /// A reply from a server without Spec R2: no new frames at all.
    static let oldFormat: [String] = [
        #"{"type":"delta","text":"Before I answer — what do you think happens first?"}"#,
        #"{"type":"complete","reply":"Before I answer — what do you think happens first?","sessionId":"s","mode":"socratic","streak":1}"#,
    ]
}

@Suite("SSE parser: Spec R2 coach frames")
struct SSEParserCoachTests {
    private func parse(_ payload: String) throws -> ChatStreamEvent? {
        try parseChatEvent(from: payload)
    }

    @Test("Chemistry fixture: answer deltas, answer_done, one open card with 3 choices and a token, complete")
    func chemistryFixture() throws {
        let events = try CoachFixtures.chemistry.compactMap(parse)
        #expect(events.count == 5)
        guard case .delta(let first) = events[0] else { Issue.record("first is a delta"); return }
        #expect(first.contains("4 mol H₂O"))
        #expect(events[2] == .answerDone(AnswerDoneEvent(requestId: "req-chem-0001", messageId: "m17")))
        guard case .coach(let coach) = events[3], case .open(let card) = coach.status else {
            Issue.record("expected an open card"); return
        }
        #expect(card.cardId == "c17")
        #expect(card.turn == 0)
        #expect(card.kind == .singleChoice)
        #expect(card.choices.map(\.label) == ["Increase", "Stay the same", "Decrease"])
        #expect(!card.choices.contains { $0.id == CoachChoice.unsureId })
        #expect(coach.token == "tok.chem")
        #expect(coach.bankEligible)
        #expect(coach.skill?.skill == "Limiting reactants")
        guard case .complete(let response) = events[4] else { Issue.record("complete last"); return }
        #expect(!response.reply.contains("merc_asks"))
    }

    @Test("A null skill is fine; the card still opens")
    func nullSkill() throws {
        let events = try CoachFixtures.calculus.compactMap(parse)
        guard case .coach(let coach) = events[2], case .open(let card) = coach.status else {
            Issue.record("expected an open card"); return
        }
        #expect(coach.skill == nil)
        #expect(card.choices.map(\.label) == ["3x²", "3x", "x³"])
    }

    @Test("Old-format replies parse exactly as before: no coach events")
    func oldFormat() throws {
        let events = try CoachFixtures.oldFormat.compactMap(parse)
        #expect(events.count == 2)
        for event in events {
            switch event {
            case .answerDone, .coach, .coachState, .coachRejected: Issue.record("unexpected coach event")
            default: break
            }
        }
    }

    @Test("A malformed card is 'unavailable', never an error")
    func malformed() throws {
        guard case .coach(let event)? = try parse(CoachFixtures.malformedCard) else {
            Issue.record("expected a coach event"); return
        }
        #expect(event.status == .unavailable(reason: "malformed"))
        #expect(event.messageId == "m")
    }

    @Test("Wrong field types become 'unavailable' instead of throwing")
    func wrongType() throws {
        let event = try parse(CoachFixtures.wrongType)
        #expect(event == .coach(CoachEvent(requestId: "r", messageId: "m", status: .unavailable(reason: "malformed"))))
    }

    @Test("Unknown fields are ignored")
    func unknownFields() throws {
        guard case .coach(let coach)? = try parse(CoachFixtures.unknownFields),
              case .open(let card) = coach.status else { Issue.record("expected an open card"); return }
        #expect(card.choices.count == 2)
        #expect(card.prompt == "Which step matters?")
    }

    @Test("An unknown version or kind is ignored (nil), the answer unaffected")
    func unknownVersionOrKind() throws {
        #expect(try parse(#"{"type":"coach","v":2,"status":"open","card":{}}"#) == nil)
        #expect(try parse(#"{"type":"coach","v":1,"status":"open","card":{"cardId":"c","kind":"drawing","prompt":"Q"},"token":"t"}"#) == nil)
        #expect(try parse(#"{"type":"coach","v":1,"status":"sideways"}"#) == nil)
    }

    @Test("Card validation: 2–4 unique choices, distinct labels, a token, a prompt")
    func cardValidation() throws {
        func card(_ choices: String, token: String = #","token":"t""#, kind: String = "single_choice",
                  prompt: String = "Q") throws -> CoachEvent.Status? {
            let json = #"{"type":"coach","v":1,"status":"open","card":{"cardId":"c","turn":0,"kind":""# + kind
                + #"","prompt":""# + prompt + #"","choices":["# + choices + "]}" + token + "}"
            guard case .coach(let event)? = try parse(json) else { return nil }
            return event.status
        }
        let two = #"{"id":"a","label":"x"},{"id":"b","label":"y"}"#
        if case .open = try card(two) {} else { Issue.record("two choices open") }
        #expect(try card(#"{"id":"a","label":"x"}"#) == .unavailable(reason: "malformed"))
        #expect(try card(#"{"id":"a","label":"x"},{"id":"a","label":"y"}"#) == .unavailable(reason: "malformed"))
        #expect(try card(#"{"id":"a","label":"Same"},{"id":"b","label":"same"}"#) == .unavailable(reason: "malformed"))
        #expect(try card(two, token: "") == .unavailable(reason: "malformed"))
        #expect(try card(two, prompt: " ") == .unavailable(reason: "malformed"))
        let five = (0..<5).map { #"{"id":"\#($0)","label":"\#($0)"}"# }.joined(separator: ",")
        #expect(try card(five) == .unavailable(reason: "malformed"))
        if case .open(let payload) = try card("", kind: "short_text") {
            #expect(payload.choices.isEmpty)
        } else { Issue.record("short_text opens without choices") }
    }

    @Test("itemType is read when it is one this app knows, and never costs the card",
          arguments: [(#""numeric""#, CoachItemType.numeric), (#""ai_literacy""#, .aiLiteracy), (#""drawing""#, nil), ("7", nil),
                      ("null", nil)] as [(String, CoachItemType?)])
    func itemType(_ sent: String, _ read: CoachItemType?) throws {
        let json = #"{"type":"coach","v":1,"status":"open","card":{"cardId":"c","turn":0,"kind":"single_choice","itemType":"#
            + sent + #","prompt":"Q","choices":[{"id":"a","label":"x"},{"id":"b","label":"y"}]},"token":"t"}"#
        guard case .coach(let event)? = try parse(json), case .open(let card) = event.status else {
            Issue.record("expected an open card"); return
        }
        #expect(card.itemType == read)
    }

    @Test("status none and unavailable")
    func noneAndUnavailable() throws {
        #expect(try parse(#"{"type":"coach","v":1,"requestId":"r","messageId":"m","status":"none"}"#)
            == .coach(CoachEvent(requestId: "r", messageId: "m", status: .none)))
        // Two tries failed: the same silence (docs/r2-fixes/CONTRACT-PASS1.md section 3).
        #expect(try parse(#"{"type":"coach","v":1,"requestId":"r","messageId":"m","status":"none","reason":"dropped"}"#)
            == .coach(CoachEvent(requestId: "r", messageId: "m", status: .none, reason: "dropped")))
        #expect(try parse(#"{"type":"coach","v":1,"status":"unavailable","reason":"unsafe"}"#)
            == .coach(CoachEvent(requestId: nil, messageId: nil, status: .unavailable(reason: "unsafe"))))
    }

    @Test("coach_state: a same-card next turn, a finish, and invalid states ignored")
    func coachState() throws {
        let open = try parse(#"{"type":"coach_state","v":1,"requestId":"r","messageId":"m","cardId":"c17","turn":1,"status":"open","prompt":"After the original reaction finishes, which reactant is missing?","choices":[{"id":"a","label":"Hydrogen"},{"id":"b","label":"Oxygen"}],"token":"t2"}"#)
        guard case .coachState(let state)? = open else { Issue.record("expected coach_state"); return }
        #expect(state.cardId == "c17")
        #expect(state.turn == 1)
        #expect(state.status == .open)
        #expect(state.choices?.count == 2)
        #expect(state.token == "t2")

        let finished = try parse(#"{"type":"coach_state","v":1,"cardId":"c17","turn":2,"status":"finished","practiceOffer":{"skill":{"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"o"}},"token":"t3"}"#)
        guard case .coachState(let done)? = finished else { Issue.record("expected coach_state"); return }
        #expect(done.status == .finished)
        #expect(done.practiceOffer?.subject == "Chemistry")

        #expect(try parse(#"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"open","prompt":" ","token":"t"}"#) == nil)
        #expect(try parse(#"{"type":"coach_state","v":1,"turn":1,"status":"finished"}"#) == nil)
        #expect(try parse(#"{"type":"coach_state","v":3,"cardId":"c","turn":1,"status":"finished"}"#) == nil)
    }

    @Test("A Pass 1 follow-up keeps the same question: open with no prompt, a new token")
    func samePromptFollowUp() throws {
        let event = try parse(#"{"type":"coach_state","v":1,"requestId":"r2","messageId":"m17","replyMessageId":"m19","cardId":"c17","turn":1,"status":"open","practiceOffer":null,"token":"t2"}"#)
        guard case .coachState(let state)? = event else { Issue.record("expected coach_state"); return }
        #expect(state.status == .open)
        #expect(state.prompt == nil)
        #expect(state.choices == nil)
        #expect(state.token == "t2")
        // Without a token an open next turn can't be answered: ignored.
        #expect(try parse(#"{"type":"coach_state","v":1,"cardId":"c17","turn":1,"status":"open"}"#) == nil)
    }

    @Test("An unavailable card carries its retry token")
    func retryTokenOnUnavailable() throws {
        guard case .coach(let event)? = try parse(#"{"type":"coach","v":1,"requestId":"r","messageId":"m","status":"unavailable","reason":"malformed","retryToken":"rt.signed"}"#) else {
            Issue.record("expected coach"); return
        }
        #expect(event.status == .unavailable(reason: "malformed"))
        #expect(event.retryToken == "rt.signed")
    }

    @Test("answer_done with missing ids still marks the answer done")
    func answerDoneWithoutIds() throws {
        #expect(try parse(#"{"type":"answer_done"}"#) == .answerDone(AnswerDoneEvent(requestId: nil, messageId: nil)))
    }

    @Test("A refused card reply is its own event, not a refusal or a plain error")
    func coachRejection() throws {
        for code in CoachRejectionCode.allCases {
            let event = try parse(#"{"type":"error","error":"That question has moved on.","code":""# + code.rawValue + #""}"#)
            #expect(event == .coachRejected(code: code.rawValue, message: "That question has moved on."))
        }
    }
}

@Suite("Chat request body: Spec R2 fields")
struct ChatRequestCoachBodyTests {
    private func body(_ options: ChatRequestOptions) throws -> [String: Any] {
        let request = try APIClient.buildChatRequest(
            baseURL: URL(string: "https://example.invalid")!, timeout: 10,
            messages: [ChatMessageDTO(role: "user", content: "hi")], sessionId: "session-1234567890",
            responseMode: .concise, imageId: nil, options: options)
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("Without coach_v1 the body is exactly the pre-Spec R2 body")
    func legacyBody() throws {
        let json = try body(ChatRequestOptions(requestId: "req-12345678", coachCapable: false,
                                               tutoring: .answerFirst, directive: .showSteps))
        #expect(Set(json.keys) == ["messages", "sessionId", "responseMode", "capabilities"])
        #expect(json["capabilities"] as? [String] == ClientCapabilities.current)
    }

    @Test("A reply shown as Luna's or Mars's says so with one token and nothing else",
          arguments: [(\ChatRequestOptions.showsLuna, "luna_v1"), (\ChatRequestOptions.showsMars, "mars_v1")])
    func castBody(_ shows: WritableKeyPath<ChatRequestOptions, Bool> & Sendable, _ token: String) throws {
        var options = ChatRequestOptions(requestId: "req-12345678")
        options[keyPath: shows] = true
        let json = try body(options)
        #expect(Set(json.keys) == ["messages", "sessionId", "responseMode", "capabilities"])
        #expect(json["capabilities"] as? [String] == ClientCapabilities.current + [token])
    }

    @Test("With coach_v1: capability, request id, tutoring, directive and a card reply")
    func coachBody() throws {
        let reply = CoachReplyPayload(messageId: "m17", cardId: "c17", turn: 0, submissionId: "sub-1",
                                      token: "tok", choiceId: "b")
        let json = try body(ChatRequestOptions(requestId: "req-12345678", coachCapable: true,
                                               tutoring: .answerFirst, coach: reply))
        #expect((json["capabilities"] as? [String])?.contains("coach_v1") == true)
        #expect(json["requestId"] as? String == "req-12345678")
        #expect(json["tutoring"] as? String == "answer_first")
        #expect(json["directive"] == nil)
        let coach = try #require(json["coach"] as? [String: Any])
        #expect(coach["messageId"] as? String == "m17")
        #expect(coach["cardId"] as? String == "c17")
        #expect(coach["turn"] as? Int == 0)
        #expect(coach["submissionId"] as? String == "sub-1")
        #expect(coach["choiceId"] as? String == "b")
        #expect(coach["text"] == nil)
    }

    @Test("Capability tokens stay within the server's limits")
    func capabilityTokens() {
        let tokens = ClientCapabilities.tokens(coach: true, luna: true, mars: true)
        #expect(tokens.count <= 16)
        for token in tokens {
            #expect(token.count <= 32)
            #expect(token.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" })
        }
    }

    @Test("A fresh request id matches the server's pattern")
    func requestIdShape() {
        let id = ChatRequestOptions.newRequestId()
        #expect((8...64).contains(id.count))
        #expect(id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
    }
}

@Suite("Coach retry body")
struct CoachRetryBodyTests {
    @Test("The signed retry token is preferred; otherwise question and answer, capped")
    func body() {
        let signed = APIClient.coachRetryBody(sessionId: "s", messageId: "m", retryToken: "rt",
                                              question: "q", answer: "a")
        #expect(signed.retryToken == "rt")
        #expect(signed.question == nil)
        #expect(signed.answer == nil)
        let plain = APIClient.coachRetryBody(sessionId: "s", messageId: "m", retryToken: nil,
                                             question: String(repeating: "q", count: 3_000),
                                             answer: String(repeating: "a", count: 5_000))
        #expect(plain.retryToken == nil)
        #expect(plain.question?.count == 2_000)
        #expect(plain.answer?.count == 4_000)
    }
}
