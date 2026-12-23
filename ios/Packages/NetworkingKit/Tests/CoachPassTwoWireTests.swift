import Testing
import Foundation
@testable import NetworkingKit

// R2 fixes pass 2 (docs/r2-fixes/CONTRACT-PASS2-3.md): the card's new fields,
// help inside a card, "checked", and the practice job's checking events. The
// events are written by hand from the contract.

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
}

private func state(_ json: String) throws -> CoachStateEvent? {
    guard case .coachState(let event)? = try parseChatEvent(from: json) else { return nil }
    return event
}

private let stepTwo = #"{"type":"coach_state","v":1,"requestId":"r","messageId":"m17","cardId":"c17","turn":1,"#
    + #""status":"open","step":2,"prompt":"How many moles of water does 1 mol of O₂ make?","kind":"single_choice","#
    + #""choices":[{"id":"a","label":"1 mol"},{"id":"b","label":"2 mol"}],"itemType":"numeric","#
    + #""pick":{"choiceId":"c","result":"incorrect"},"practiceOffer":null,"token":"t1"}"#

private func over(_ resolution: String, extra: String = "") -> String {
    #"{"type":"coach_state","v":1,"cardId":"c17","turn":2,"status":"explained","resolution":\#(resolution)\#(extra),"token":null}"#
}

private let resolution = #"{"by":"student","outcome":"explained","correctChoiceId":"b","correctLabel":"2 mol","#
    + #""why":"The equation makes 2 mol of water for each mole of O₂.","checked":false,"firstTry":false,"#
    + #""first":{"correctChoiceId":"b","correctLabel":"4 mol","why":"Oxygen runs out first."}}"#

@Suite("Coach frames: pass 2 fields")
struct CoachPassTwoFrameTests {
    private func itemType(_ field: String) throws -> CoachItemType?? {
        let json = #"{"type":"coach","v":1,"messageId":"m","status":"open","token":"t","card":{"cardId":"c","turn":0,"#
            + #""kind":"single_choice","prompt":"Q?","choices":[{"id":"a","label":"1"},{"id":"b","label":"2"}]\#(field)}}"#
        guard case .coach(let event)? = try parseChatEvent(from: json), case .open(let card) = event.status else {
            return nil
        }
        return .some(card.itemType)
    }

    @Test("A card's type decodes; a missing, new or wrong one is none, and the card still opens")
    func cardItemType() throws {
        #expect(try itemType(#","itemType":"numeric""#) == .some(.numeric))
        #expect(try itemType(#","itemType":"ai_literacy""#) == .some(.aiLiteracy))
        for field in ["", #","itemType":"essay""#, #","itemType":7"#, #","itemType":null"#] {
            #expect(try itemType(field) == .some(nil), "\(field)")
        }
    }

    @Test("Only numeric and procedural questions have steps to show")
    func offersSteps() {
        #expect(CoachItemType.numeric.offersSteps && CoachItemType.procedural.offersSteps)
        #expect(!CoachItemType.concept.offersSteps && !CoachItemType.aiLiteracy.offersSteps)
    }

    @Test("Step two: the pick, the step, the type and the next question; no resolution while it is open")
    func stepTwoOpens() throws {
        let event = try #require(try state(stepTwo))
        #expect(event.status == .open && event.step == 2 && event.itemType == .numeric)
        #expect(event.pick == CoachPick(choiceId: "c", result: .incorrect))
        #expect(event.resolution == nil)
        let leaky = stepTwo.replacingOccurrences(of: #""step":2"#, with: #""step":2,"resolution":\#(resolution)"#)
        #expect(try state(leaky)?.resolution == nil, "an open question never says its answer")
    }

    @Test("The end: who ended it, the right option and why, for both questions")
    func resolved() throws {
        let event = try #require(try state(over(resolution, extra: #","pick":{"choiceId":"unsure","result":"unsure"}"#)))
        #expect(event.pick?.result == .unsure)
        let end = try #require(event.resolution)
        #expect(end.by == .student && end.outcome == .explained && !end.checked && !end.firstTry)
        #expect(end.answer.correctLabel == "2 mol")
        #expect(end.first == CoachResolution.Answer(correctChoiceId: "b", correctLabel: "4 mol", why: "Oxygen runs out first."))
        let merc = resolution.replacingOccurrences(of: #""by":"student""#, with: #""by":"merc""#)
        #expect(try state(over(merc))?.resolution?.by == .merc)
    }

    @Test("An older server's state, or one bad field, still moves the card")
    func lenient() throws {
        let old = try #require(try state(#"{"type":"coach_state","v":1,"cardId":"c17","turn":1,"status":"finished"}"#))
        #expect(old.step == nil && old.pick == nil && old.resolution == nil && old.itemType == nil)
        for bad in [#""yes""#, "{}", #"{"by":"nobody","outcome":"correct","correctChoiceId":"b","correctLabel":"x"}"#,
                    #"{"by":"merc","outcome":"correct","correctLabel":"x"}"#] {
            let event = try state(over(bad, extra: #","pick":{"choiceId":3},"step":"two""#))
            #expect(event?.status == .explained && event?.resolution == nil && event?.pick == nil, "\(bad)")
        }
        let wrong = try state(over(resolution, extra: #","invalidated":true"#))
        #expect(wrong?.invalidated == true && wrong?.resolution == nil, "nothing stands on a wrong answer")
    }

    @Test("A chat turn sent past an open card names it; never beside a reply, never without coach_v1")
    func openCardBody() throws {
        let card = OpenCardPayload(messageId: "m17", cardId: "c17", turn: 1, token: "tok")
        func body(_ options: ChatRequestOptions) throws -> [String: Any] {
            let request = try APIClient.buildChatRequest(
                baseURL: URL(string: "https://example.invalid")!, timeout: 10, messages: [], sessionId: "session-1234567890",
                responseMode: .concise, imageId: nil, options: options)
            let data = try #require(request.httpBody)
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let sent = try body(ChatRequestOptions(coachCapable: true, openCard: card))["openCard"] as? [String: Any]
        #expect(Set((sent ?? [:]).keys) == ["messageId", "cardId", "turn", "token"])
        #expect(try body(ChatRequestOptions(coachCapable: false, openCard: card))["openCard"] == nil)
        let reply = CoachReplyPayload(messageId: "m17", cardId: "c17", turn: 1, submissionId: "s", token: "tok", choiceId: "a")
        #expect(try body(ChatRequestOptions(coachCapable: true, coach: reply, openCard: card))["openCard"] == nil)
    }
}

@Suite("Practice: checked, steps and checking events")
struct PracticeCheckedDecodingTests {
    @Test("Only a server's own true is checked; steps come only with it")
    func results() throws {
        let raw = try decode(PracticeFrames.RawGrade.self, #"""
        {"results":[
          {"submissionId":"s1","itemId":"i","correct":true,"explanation":"e","checked":true,"steps":["n = 18 / 18.02"," ","n = 1.0 mol"]},
          {"submissionId":"s2","itemId":"i","correct":false,"explanation":"e","checked":false,"steps":["not shown"]},
          {"submissionId":"s3","itemId":"i","correct":true,"explanation":"e"},
          {"submissionId":"s4","itemId":"i","correct":true,"explanation":"e","checked":"yes","steps":7},
          {"submissionId":"s5","itemId":"i","status":"unclear","checked":true,"steps":["leak"]}
        ]}
        """#)
        let results = PracticeFrames.results(raw)
        #expect(results.map(\.checked) == [true, false, false, false, false])
        #expect(results.map(\.steps) == [["n = 18 / 18.02", "n = 1.0 mol"], [], [], [], []])
    }

    @Test("Feedback says so for its worked explanation")
    func feedback() throws {
        func read(_ extra: String) throws -> PracticeFeedback? {
            PracticeFrames.feedback(try decode(PracticeFrames.RawFeedback.self,
                                               #"{"status":"explained","workedExplanation":"w","turn":2\#(extra)}"#))
        }
        #expect(try read(#","checked":true,"steps":["one"]"#)?.checked == true)
        #expect(try read(#","checked":true,"steps":["one"]"#)?.steps == ["one"])
        #expect(try read("")?.checked == false)
    }

    @Test("checking and checking_done name a question; one without its place is ignored")
    func events() {
        #expect(PracticeFrames.jobEvent(#"{"type":"checking","index":2}"#) == .checking(2))
        #expect(PracticeFrames.jobEvent(#"{"type":"checking_done","index":2}"#) == .checkingDone(2))
        for bad in [#"{"type":"checking"}"#, #"{"type":"checking","index":-1}"#, #"{"type":"checking","index":"2"}"#] {
            #expect(PracticeFrames.jobEvent(bad) == nil)
        }
    }
}

@Suite("Coach help errors")
struct CoachHelpErrorTests {
    @Test("Each refusal says what the card should do", arguments: [
        (404, #"<html>"#, CoachHelpError.unsupported), (405, "", .unsupported),
        (400, #"{"error":"not_for_this_card","message":"No steps."}"#, .notForThisCard),
        (409, #"{"error":"stale_turn"}"#, .cardOver(.staleTurn, message: nil)),
        (409, #"{"error":"stale_token","message":"Not open any more."}"#, .cardOver(.staleToken, message: "Not open any more.")),
        (409, "", .cardOver(nil, message: nil)),
        (422, #"{"error":"invalid_result","message":"Try again."}"#, .failed(message: "Try again.")),
        (504, #"{"error":"timeout","message":"Too long."}"#, .failed(message: "Too long.")),
    ])
    func map(status: Int, body: String, error: CoachHelpError) {
        #expect(CoachHelpError.map(statusCode: status, data: Data(body.utf8)) == error)
    }

    @Test("Everything else keeps the app's shared errors")
    func shared() {
        for status in [400, 429, 500, 503] {
            #expect(CoachHelpError.map(statusCode: status, data: Data(#"{"error":"x"}"#.utf8)) == nil)
        }
    }
}

extension APIClientEndToEndTests {
    private static func helpClient() -> APIClient {
        APIClient(environment: APIEnvironment(baseURL: URL(string: "https://stub.mercurius.test")!, requestTimeout: 2,
                                              streamingTimeout: 5, practiceJobIdleTimeout: 0.4),
                  sessionIdentity: SessionIdentity(), sessionConfiguration: stubbedSessionConfiguration(),
                  pathSatisfied: { true })
    }

    private static func help(_ body: String, status: Int = 200) async throws -> CoachHelpReply {
        StubURLProtocol.handler = { request in
            guard request.httpMethod == "POST", request.url?.path == "/api/coach/help" else {
                return .response(status: 418, data: Data())
            }
            return .response(status: status, headers: ["Content-Type": "application/json"], data: Data(body.utf8))
        }
        return try await helpClient().coachHelp(
            sessionId: "sess_abcdef1234567890", requestId: "request-0001",
            card: OpenCardPayload(messageId: "m17", cardId: "c17", turn: 0, token: "tok"), kind: .explainSimply)
    }

    @Test("Coach help: the text and the same question with a new token, or the card's end")
    func coachHelp() async throws {
        let open = #"{"v":1,"type":"coach_state","cardId":"c17","turn":0,"status":"open","token":"t-new"}"#
        let still = try await Self.help(#"{"text":" Think of sandwiches. ","checked":false,"resolved":false,"coach_state":\#(open)}"#)
        #expect(still.text == "Think of sandwiches." && !still.resolved && !still.checked)
        #expect(still.state.turn == 0 && still.state.token == "t-new")
        let end = #"{"v":1,"type":"coach_state","cardId":"c17","turn":1,"status":"explained","resolution":{"by":"merc","#
            + #""outcome":"explained","correctChoiceId":"b","correctLabel":"4 mol","why":"Oxygen runs out first."}}"#
        let closed = try await Self.help(#"{"text":"Steps.","checked":false,"resolved":true,"coach_state":\#(end)}"#)
        #expect(closed.resolved && closed.state.resolution?.by == .merc)
    }

    @Test("Coach help: no words or no state is a failure; an older server and crisis are told apart")
    func coachHelpErrors() async {
        await #expect(throws: CoachHelpError.failed(message: nil)) { _ = try await Self.help(#"{"text":"Words."}"#) }
        await #expect(throws: CoachHelpError.unsupported) { _ = try await Self.help("<html>Cannot POST</html>", status: 404) }
        await #expect(throws: APIError.crisisSupport(message: "Support.")) {
            _ = try await Self.help(#"{"error":"crisis","crisis":true,"message":"Support."}"#, status: 503)
        }
    }

    @Test("Practice job run: it says which questions are being checked, and none once the stream drops")
    @MainActor
    func runChecking() async throws {
        let session = "sess_abcdef1234567890"
        func job(_ status: String, _ type: String) -> String {
            #"data: {"type":"\#(type)","jobId":"job-1","status":"\#(status)","requested":2,"items":[]}"# + "\n\n"
        }
        let runningBody = #"{"jobId":"job-1","status":"running","requested":2,"items":[]}"#
        let connections = LockedCount()
        let (snapshot, done) = (job("running", "snapshot"), job("done", "done"))
        StubURLProtocol.handler = { request in
            guard request.url?.path.hasSuffix("/events") == true else {
                return .response(status: 200, headers: ["Content-Type": "application/json"], data: Data(runningBody.utf8))
            }
            let nth = connections.next()
            return .stream { stub in
                stub.yield(snapshot)
                stub.yield("data: {\"type\":\"checking\",\"index\":0}\n\n")
                if nth == 1 { stub.finish(); return }
                stub.yield("data: {\"type\":\"checking\",\"index\":0}\n\ndata: {\"type\":\"checking\",\"index\":1}\n\n")
                stub.yield("data: {\"type\":\"checking_done\",\"index\":0}\n\n")
                stub.yield(done)
                stub.finish()
            }
        }
        let run = PracticeJobRun(service: Self.helpClient(), jobId: "job-1", sessionId: session,
                                 policy: PracticeJobPolicy(pauses: [.milliseconds(5)]))
        var seen: [Set<Int>] = []
        let end = try await run.follow(onItems: { _ in true }, onChecking: { seen.append($0) })
        #expect(end?.status == .done)
        #expect(seen == [[0], [], [0], [0, 1], [1], []])
    }
}

private final class LockedCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}
