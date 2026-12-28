import Testing
import Foundation
@testable import NetworkingKit

// Spec R2 Pass 2 wire types: practice items, grading, feedback, the
// practice report context, and the Pass 2 fields of `coach_state`.

private let chemistry = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                                   objective: "Find product yield from the starting amounts of two reactants.")

private func json(_ value: some Encodable) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

@Suite("Practice wire types (Spec R2 Pass 2)")
struct PracticeDTOTests {

    // MARK: - Items request

    @Test("Items request: one skill, version 1, count clamped, no history, optional keys omitted")
    func itemsRequest() throws {
        let minimal = try json(PracticeItemsRequest(sessionId: "s", skill: chemistry))
        #expect(Set(minimal.keys) == ["sessionId", "skill", "mode", "count"])
        #expect(minimal["mode"] as? String == "practice")
        #expect(minimal["count"] as? Int == 1)
        let skill = try #require(minimal["skill"] as? [String: Any])
        #expect(Set(skill.keys) == ["version", "subject", "topic", "skill", "objective"])
        #expect(skill["version"] as? Int == 1)

        let full = try json(PracticeItemsRequest(
            sessionId: "s", skill: chemistry, mode: .practice, count: 99,
            avoid: ["one", " ", "two", "three", "four", "five", "six"],
            sourceQuestion: String(repeating: "q", count: 900), level: .challenge))
        #expect(full["count"] as? Int == PracticeItemsRequest.maxCount)
        #expect((full["avoid"] as? [String])?.count == PracticeItemsRequest.maxAvoid)
        #expect((full["avoid"] as? [String])?.last == "six")
        #expect(((full["source"] as? [String: Any])?["q"] as? String)?.count == PracticeItemsRequest.maxSourceLength)
        #expect(full["level"] as? String == "challenge")
        #expect(PracticeItemsRequest(sessionId: "s", skill: chemistry, count: 0).count == 1)
        #expect(PracticeItemsRequest(sessionId: "s", skill: chemistry, sourceQuestion: "  ").source == nil)
    }

    // MARK: - Items response

    @Test("Review fix: caps count UTF-16 code units, as the server's zod .max() does")
    func capsCountUTF16() throws {
        // 600 characters, 603 UTF-16 units: a thumbs-up with a skin tone is 4.
        let question = "Help pls 👍🏽 " + String(repeating: "a", count: 589)
        #expect(question.count == 600)
        let request = PracticeItemsRequest(sessionId: "s", skill: chemistry, sourceQuestion: question)
        let sent = try #require(request.source?.q)
        #expect(sent.utf16.count <= PracticeItemsRequest.maxSourceLength)
        #expect(sent.hasPrefix("Help pls 👍🏽 "), "never splits the emoji")
        // A cut that would land inside a character drops the whole character.
        #expect("ab👍🏽".cappedUTF16(4) == "ab")
        #expect("ab👍🏽".cappedUTF16(6) == "ab👍🏽")
        #expect("short".cappedUTF16(40) == "short")
        let stems = PracticeItemsRequest(sessionId: "s", skill: chemistry,
                                         avoid: [String(repeating: "é", count: 150) + String(repeating: "👍", count: 100)])
        #expect(try #require(stems.avoid?.first).utf16.count <= PracticeItemsRequest.maxAvoidLength)
    }

    @Test("Items: a valid choice item and a numeric item decode; nothing carries a key")
    func itemsDecode() throws {
        let raw = try decode(PracticeFrames.RawItems.self, #"""
        {"items":[
          {"itemToken":"tok1","itemId":"i1","origin":"practice","responseType":"single_choice",
           "question":"4 mol H2 and 3 mol O2: water?","choices":[{"id":"a","label":"3 mol"},{"id":"b","label":"4 mol"},{"id":"c","label":"6 mol"}],"genVersion":1},
          {"itemToken":"tok2","itemId":"i2","origin":"practice","responseType":"numeric",
           "question":"6 mol H2 and 5 mol O2: mol of water?","unit":"mol","genVersion":1,"extra":"ignored"}
        ],"short":false}
        """#)
        let response = PracticeFrames.items(raw)
        #expect(response.items.count == 2)
        #expect(!response.short)
        #expect(response.items[0].choices.map(\.id) == ["a", "b", "c"])
        #expect(response.items[1].responseType == .numeric)
        #expect(response.items[1].unit == "mol")
        #expect(response.items[1].choices.isEmpty)
    }

    @Test("Items the app can't show are dropped, never repaired")
    func invalidItemsDropped() throws {
        let raw = try decode(PracticeFrames.RawItems.self, #"""
        {"items":[
          {"itemToken":"t","itemId":"a","responseType":"single_choice","question":"Two choices only","choices":[{"id":"a","label":"x"},{"id":"b","label":"y"}]},
          {"itemToken":"t","itemId":"b","responseType":"single_choice","question":"Duplicate ids","choices":[{"id":"a","label":"x"},{"id":"a","label":"y"},{"id":"c","label":"z"}]},
          {"itemToken":"t","itemId":"c","responseType":"single_choice","question":"Same label","choices":[{"id":"a","label":"X"},{"id":"b","label":"x"},{"id":"c","label":"z"}]},
          {"itemToken":"t","itemId":"d","responseType":"single_choice","question":"Unsure id","choices":[{"id":"a","label":"x"},{"id":"unsure","label":"y"},{"id":"c","label":"z"}]},
          {"itemToken":"t","itemId":"e","responseType":"short_text","question":"Unknown type"},
          {"itemId":"f","responseType":"numeric","question":"No token"},
          {"itemToken":"t","itemId":"g","responseType":"numeric","question":"   "},
          {"itemToken":"t","itemId":"h","responseType":"numeric","question":"Future","genVersion":2},
          {"itemToken":"t","itemId":"ok","responseType":"numeric","question":"Fine"},
          {"itemToken":"t","itemId":"ok","responseType":"numeric","question":"Same id again"}
        ],"short":true}
        """#)
        let response = PracticeFrames.items(raw)
        #expect(response.items.map(\.itemId) == ["ok"])
        #expect(response.short)
        #expect(response.items[0].origin == "practice")
    }

    // MARK: - Grade

    @Test("Grade body: the sealed token, a submission id, the answer, and the independence flags")
    func gradeBody() throws {
        let body = APIClient.PracticeGradeBody(sessionId: "s", submissions: [
            PracticeSubmission(itemToken: "tok1", submissionId: "sub-1", response: .choice("b")),
            PracticeSubmission(itemToken: "tok2", submissionId: "sub-2", response: .text("6 mol")),
        ])
        let object = try json(body)
        let subs = try #require(object["submissions"] as? [[String: Any]])
        #expect(Set(subs[0].keys) == ["itemToken", "submissionId", "response", "hintsSeen", "revealed"])
        #expect((subs[0]["response"] as? [String: Any])?["choiceId"] as? String == "b")
        #expect((subs[1]["response"] as? [String: Any])?["text"] as? String == "6 mol")
        #expect(subs[0]["hintsSeen"] as? Bool == false)
        #expect(subs[0]["revealed"] as? Bool == false)
    }

    @Test("Grade results: correct, a miss, and unclear (never graded, nothing about the key kept)")
    func gradeDecode() throws {
        let raw = try decode(PracticeFrames.RawGrade.self, #"""
        {"results":[
          {"submissionId":"s1","itemId":"i1","origin":"practice","correct":true,"solution":"4 mol","explanation":"Hydrogen limits.","eligible":true},
          {"submissionId":"s2","itemId":"i2","origin":"practice","correct":false,"reason":"wrong_unit","solution":{"value":6,"unit":"mol"},"explanation":"x","eligible":true},
          {"submissionId":"s3","itemId":"i3","status":"unclear","reason":"missing_unit","solution":"6 mol","explanation":"leak","eligible":true},
          {"submissionId":"s4","itemId":"i4","correct":true,"solution":{"label":"Oxygen"},"eligible":false},
          {"submissionId":"s5","status":"invalid","error":"item_stale","message":"This problem expired.","eligible":true},
          {"submissionId":"s6","itemId":"i6","origin":"practice","status":"graded","correct":false,"reason":"wrong_choice","solution":{"choiceId":"b","label":"4 mol","text":"4 mol"},"explanation":"e","eligible":true,"firstAttempt":true},
          {"itemId":"no-submission","correct":true}
        ]}
        """#)
        let results = PracticeFrames.results(raw)
        #expect(results.count == 6)
        #expect(results[0].outcome == .correct)
        #expect(results[0].eligible)
        #expect(results[0].solution == "4 mol")
        #expect(results[1].outcome == .incorrect)
        #expect(results[1].reason == "wrong_unit")
        #expect(results[1].solution == "6 mol")
        #expect(results[2].outcome == .unclear(reason: "missing_unit", message: nil))
        #expect(!results[2].isGraded)
        #expect(results[2].solution == nil)
        #expect(results[2].explanation == nil)
        #expect(!results[2].eligible)
        #expect(results[3].solution == "Oxygen")
        #expect(!results[3].eligible)
        #expect(results[4].outcome == .invalid(message: "This problem expired."))
        #expect(!results[4].eligible)
        #expect(results[5].outcome == .incorrect)
        #expect(results[5].solution == "4 mol")
    }

    // MARK: - Feedback

    @Test("Feedback body: the opening turn has no token or reply; a reply carries one of choiceId/text")
    func feedbackBody() throws {
        let opening = try json(APIClient.practiceFeedbackBody(sessionId: "s", itemToken: "tok", response: .choice("c"),
                                                              turn: 0, token: nil, reply: nil))
        #expect(Set(opening.keys) == ["sessionId", "itemToken", "response", "turn"])
        let choice = try json(APIClient.practiceFeedbackBody(sessionId: "s", itemToken: "tok", response: .choice("c"),
                                                             turn: 0, token: "ft", reply: .choice("unsure")))
        #expect(Set(choice.keys) == ["sessionId", "itemToken", "response", "turn", "token", "choiceId"])
        #expect(choice["choiceId"] as? String == "unsure")
        let long = String(repeating: "w", count: 900)
        let typed = try json(APIClient.practiceFeedbackBody(sessionId: "s", itemToken: "tok", response: .text("5"),
                                                            turn: 1, token: "ft", reply: .text(long)))
        #expect((typed["text"] as? String)?.count == CoachReplyPayload.textLimit)
        #expect(typed["choiceId"] == nil)
    }

    @Test("Feedback: an open question needs words and a token; closed states drop the question")
    func feedbackDecode() throws {
        let open = PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self, #"""
        {"verdict":"You used the oxygen amount.","question":"Which reactant runs out first?","choices":[{"id":"a","label":"Hydrogen"},{"id":"b","label":"Oxygen"}],"workedExplanation":"Step 1…","token":"ft","status":"open","turn":0}
        """#))
        #expect(open?.status == .open)
        #expect(open?.choices.count == 2)
        #expect(open?.workedExplanation == "Step 1…")

        #expect(PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self,
                                                   #"{"question":"Why?","status":"open"}"#)) == nil)
        #expect(PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self,
                                                   #"{"token":"t","status":"open"}"#)) == nil)
        #expect(PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self,
                                                   #"{"question":"Q","token":"t","status":"open","choices":[{"id":"a","label":"x"},{"id":"a","label":"y"}]}"#)) == nil)
        #expect(PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self,
                                                   #"{"question":"Q","token":"t","status":"mystery"}"#)) == nil)

        let explained = PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self, #"""
        {"verdict":"Here's the step.","question":"ignored","workedExplanation":"Worked.","status":"explained","turn":2}
        """#))
        #expect(explained?.status == .explained)
        #expect(explained?.question == nil)
        #expect(explained?.turn == 2)
        let wrongKey = PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self, #"""
        {"status":"finished","verdict":"You're right.","question":null,"choices":[],"workedExplanation":null,"token":"leftover","turn":1,"invalidated":true}
        """#))
        #expect(wrongKey?.invalidated == true)
        #expect(wrongKey?.token == nil)
        #expect(wrongKey?.verdict == "You're right.")
    }

    // MARK: - Report and coach_state

    @Test("A practice report names its surface and item; other reports are unchanged")
    func practiceReportContext() throws {
        let context = try json(ReportContext(surface: ReportContext.practiceSurface, appVersion: "2.4.0", itemId: "i1"))
        #expect(Set(context.keys) == ["surface", "appVersion", "itemId"])
        #expect(context["surface"] as? String == "practice")
        #expect(Set(try json(ReportContext(surface: "chat")).keys) == ["surface"])
    }

    @Test("coach_state: a practice offer nested or flat; an open turn never carries one; kinds")
    func coachStatePass2() throws {
        let flat = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"finished","practiceOffer":{"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"o"},"token":"t"}"#)
        guard case .coachState(let finished)? = flat else { Issue.record("expected coach_state"); return }
        #expect(finished.practiceOffer?.skill == "Limiting reactants")

        let explained = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":2,"status":"explained","practiceOffer":{"skill":{"subject":"Chemistry","topic":"Stoichiometry","skill":"Limiting reactants","objective":"o"}}}"#)
        guard case .coachState(let done)? = explained else { Issue.record("expected coach_state"); return }
        #expect(done.status == .explained)
        #expect(done.practiceOffer?.subject == "Chemistry")

        let wrong = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"finished","invalidated":true,"practiceOffer":{"subject":"S","topic":"T","skill":"K","objective":"O"},"token":"t"}"#)
        guard case .coachState(let invalid)? = wrong else { Issue.record("expected coach_state"); return }
        #expect(invalid.invalidated)
        #expect(invalid.practiceOffer == nil)

        let bad = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"finished","practiceOffer":{"skill":42}}"#)
        guard case .coachState(let noOffer)? = bad else { Issue.record("expected coach_state"); return }
        #expect(noOffer.practiceOffer == nil)

        let open = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"open","kind":"two_interpretations","prompt":"Which reading?","choices":[{"id":"a","label":"Ambition"},{"id":"b","label":"Loneliness"}],"practiceOffer":{"subject":"S","topic":"T","skill":"K","objective":"O"},"token":"t"}"#)
        guard case .coachState(let next)? = open else { Issue.record("expected coach_state"); return }
        #expect(next.kind == .twoInterpretations)
        #expect(next.practiceOffer == nil)

        let mismatched = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"open","kind":"two_interpretations","prompt":"Which?","choices":[{"id":"a","label":"x"},{"id":"b","label":"y"},{"id":"c","label":"z"}],"token":"t"}"#)
        guard case .coachState(let three)? = mismatched else { Issue.record("expected coach_state"); return }
        #expect(three.kind == nil)

        let unknownKind = try parseChatEvent(from: #"{"type":"coach_state","v":1,"cardId":"c","turn":1,"status":"open","kind":"drawing","prompt":"Draw it?","token":"t"}"#)
        guard case .coachState(let typed)? = unknownKind else { Issue.record("expected coach_state"); return }
        #expect(typed.kind == nil)
    }
}
