import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// R2 fixes pass 2, end to end on the client: everything that happens inside a
// card (docs/r2-fixes/CONTRACT-PASS2-3.md section 1), replayed from what the
// real server sent (tests/fixtures/spec-r2/wire/cards-transcript.json,
// recorded by tests/specR2CardWireContract.test.js). Every request goes
// through the REAL APIClient (the SSE chat stream and its parser, and
// /api/coach/help) and must be the recorded one; every step is served.
//
// Two windows on one chat stand in for "a phone that never heard": the second
// was opened before the first one's last tap or help, so what it sends is
// what the server refuses.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/ChatFeature/Tests
    .deletingLastPathComponent()   // …/Packages/ChatFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum Cards {
    static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/cards-transcript.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) -> [String: Any]? { steps?.first { $0["name"] as? String == name } }

    static func question(_ name: String) -> String? {
        let request = step(name)?["request"] as? [String: Any]
        return (request?["messages"] as? [[String: String]])?.last?["content"]
    }
}

/// HTTP for the real APIClient: each request must be the next expected step's.
private final class CardsReplay: URLProtocol, @unchecked Sendable {
    /// What the server's answer to a step looks like from here.
    enum Delivery {
        case whole
        /// The stream ends after `answer_done`: no word on where the card is.
        case cutAfterAnswer
        /// The server did the work; nothing came back.
        case lost
        /// Whole, to a window whose thread is behind the recorded one: the
        /// history is not compared, everything else is.
        case otherHistory
    }

    static let host = "cards-replay.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queue: [(step: String, delivery: Delivery)] = []
    nonisolated(unsafe) private static var bound: [String: String] = [:]
    nonisolated(unsafe) private static var requestIds: [String: [String]] = [:]
    nonisolated(unsafe) private static var log: [String] = []
    nonisolated(unsafe) private static var problems: [String] = []

    static func reset() { lock.withLock { queue = []; bound = [:]; requestIds = [:]; log = []; problems = [] } }
    static func expect(_ step: String, _ delivery: Delivery = .whole) { lock.withLock { queue.append((step, delivery)) } }
    static var served: [String] { lock.withLock { log } }
    static var failures: [String] { lock.withLock { problems + queue.map { "never asked: \($0.step)" } } }
    static func ids(of step: String) -> [String] { lock.withLock { requestIds[step] ?? [] } }
    private static func fail(_ text: String) { lock.withLock { problems.append(text) } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let next = Self.lock.withLock { Self.queue.isEmpty ? nil : Self.queue.removeFirst() }
        guard let next, let step = Cards.step(next.step) else {
            Self.fail("not expected: \(url.path)")
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let name = next.step
        if url.path != step["path"] as? String { Self.fail("\(name): path \(url.path)") }
        if request.httpMethod != step["method"] as? String { Self.fail("\(name): method") }
        let sent = (try? JSONSerialization.jsonObject(with: Self.read(request))) as? [String: Any] ?? [:]
        let requestId = sent["requestId"] as? String ?? ""
        Self.lock.withLock {
            Self.log.append(name)
            Self.requestIds[name, default: []].append(requestId)
        }
        var ignoresHistory = false
        if case .otherHistory = next.delivery { ignoresHistory = true }
        Self.check(sent, against: step, name: name, ignoresHistory: ignoresHistory)

        if case .lost = next.delivery {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        var text: String
        let frames = step["frames"] as? [Any]
        if var frames {
            if case .cutAfterAnswer = next.delivery,
               let last = frames.firstIndex(where: { ($0 as? [String: Any])?["type"] as? String == "answer_done" }) {
                frames = Array(frames[...last])
            }
            text = frames.map { "data: \($0 as? String ?? Self.json($0))\n\n" }.joined()
        } else {
            text = Self.json(step["body"] ?? [String: Any]())
        }
        text = text.replacingOccurrences(of: "{{rid}}", with: requestId)
        let response = HTTPURLResponse(
            url: url, statusCode: step["status"] as? Int ?? 500, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": frames == nil ? "application/json" : "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// The recorded request, with the client's own ids put in: a submission
    /// id is bound the first time it is seen and must repeat after that.
    private static func check(_ sent: [String: Any], against step: [String: Any], name: String, ignoresHistory: Bool) {
        guard var want = step["request"] as? [String: Any] else { return fail("\(name): no request") }
        var got = sent
        if UUID(uuidString: got["requestId"] as? String ?? "") == nil { fail("\(name): requestId") }
        got["requestId"] = "{{rid}}"
        // The test host is a Mac; the transcript is a phone's.
        if let caps = got["capabilities"] as? [String] {
            // `safety_v1` came after the recording.
            let recorded = (want["capabilities"] as? [String])?.contains(ClientCapabilities.safetyV1) == true
            got["capabilities"] = caps.filter { recorded || $0 != ClientCapabilities.safetyV1 }
                .map { $0 == ClientCapabilities.platform ? "platform_ios" : $0 }
        }
        // A card named without an answer to it needs no submission id
        // (lib/schemas.js OpenCard: optional); this app sends none.
        for key in ["openCard"] + (step["path"] as? String == "/api/coach/help" ? ["coach"] : []) {
            guard var card = want[key] as? [String: Any] else { continue }
            card["submissionId"] = nil
            want[key] = card
        }
        if var reply = want["coach"] as? [String: Any], let label = reply["submissionId"] as? String {
            let mine = (got["coach"] as? [String: Any])?["submissionId"] as? String ?? ""
            reply["submissionId"] = lock.withLock { () -> String in
                if bound[label] == nil { bound[label] = mine }
                return bound[label] ?? ""
            }
            want["coach"] = reply
        }
        if ignoresHistory {
            want["messages"] = [(want["messages"] as? [[String: String]])?.last ?? [:]]
            got["messages"] = [(got["messages"] as? [[String: String]])?.last ?? [:]]
        }
        // The chip's words are the app's; the recorder's script for the mock
        // model comes after them.
        if want["directive"] != nil, var turns = want["messages"] as? [[String: String]], let last = turns.last?["content"] {
            turns[turns.count - 1]["content"] = last.components(separatedBy: " MOCK_")[0]
            want["messages"] = turns
        }
        if !NSDictionary(dictionary: got).isEqual(to: want) { fail("\(name): \(got) ≠ \(want)") }
    }

    private static func json(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func read(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

@MainActor
private func until(_ condition: @MainActor () -> Bool, _ what: String) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@Suite("Inside a card: ChatViewModel over the real APIClient replays the recorded server transcript",
       .serialized, .enabled(if: Cards.steps != nil))
@MainActor
struct CardsWireReplayTests {

    /// One window on one chat.
    private func window(_ store: ChatStore) -> ChatViewModel {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CardsReplay.self]
        let api = APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(CardsReplay.host)")!,
                                                        requestTimeout: 5, streamingTimeout: 5),
                            sessionIdentity: SessionIdentity(), sessionConfiguration: config, pathSatisfied: { true })
        let model = ChatViewModel(chatClient: api, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "{{sid}}" }, store: store)
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst }, retrier: api, helper: api)
        return model
    }

    /// Ask the step's question in a chat of its own; its card opens.
    private func open(_ step: String, in shared: ChatStore? = nil) async throws -> (ChatViewModel, UUID) {
        let model = window(shared ?? InMemoryChatStore())
        CardsReplay.expect(step)
        model.draft = try #require(Cards.question(step))
        model.send()
        await until({ model.phase == .idle && model.messages.last?.coach?.status == .open && model.cardStreamCount == 0 }, step)
        return (model, try #require(model.messages.last?.id))
    }

    private func tap(_ model: ChatViewModel, _ id: UUID, _ choice: String, _ step: String,
                     _ delivery: CardsReplay.Delivery = .whole) async {
        CardsReplay.expect(step, delivery)
        #expect(model.answerCard(messageId: id, choiceId: choice), "\(step)")
        await settled(model, id, step)
    }

    private func settled(_ model: ChatViewModel, _ id: UUID, _ step: String) async {
        await until({ model.phase != .sending && model.phase != .streaming && model.cardStreamCount == 0
            && self.card(model, id)?.status != .awaitingReply && CardsReplay.served.last == step }, step)
    }

    private func help(_ model: ChatViewModel, _ id: UUID, _ kind: CoachHelpKind, _ step: String,
                      _ delivery: CardsReplay.Delivery = .whole) async {
        CardsReplay.expect(step, delivery)
        #expect(model.requestCardHelp(messageId: id, kind: kind), "\(step)")
        await until({ model.cardHelp[id] != .loading(kind) }, step)
    }

    private func card(_ model: ChatViewModel, _ id: UUID) -> CoachCardState? {
        model.messages.first { $0.id == id }?.coach
    }

    private func face(_ model: ChatViewModel, _ id: UUID) throws -> CoachCardFace {
        CoachCardFace(try #require(card(model, id)))
    }

    private let extraHydrogen = "The oxygen is all used up, so the extra hydrogen has nothing to react with."

    @Test("Right first; wrong (its tap sent again) then right; not sure then wrong; help that leaves the card open; help and a chip that close it; taps the server no longer takes")
    func walk() async throws {
        CardsReplay.reset()
        defer { CardsReplay.reset() }

        // 1. Right on the first question.
        do {
            let (model, id) = try await open("right-first")
            #expect(try face(model, id).choices.map(\.label) == ["Increase", "Decrease", "Stay the same"])
            #expect(try face(model, id).choices.filter(\.isCorrect).isEmpty, "an open card marks nothing")
            await tap(model, id, "c", "right-first-tap")
            let done = try #require(card(model, id))
            #expect(done.status == .finished && done.resolution?.by == .student && done.resolution?.firstTry == true)
            let shown = try face(model, id)
            #expect(shown.ending == .done && shown.why == extraHydrogen && shown.first == nil && shown.feedback == nil)
            #expect(shown.choices.filter(\.isCorrect).map(\.id) == ["c"] && shown.choices.filter(\.isPicked).map(\.id) == ["c"])
            #expect(!shown.isChecked, "AI-written, not checked")
            let bubble = try #require(model.messages.last?.content)
            #expect(shown.says(bubble), "the bubble would only repeat the card")
            #expect(model.practiceLaunch(for: id)?.source == .tryOnYourOwn)
            #expect(!model.answerCard(messageId: id, choiceId: "a"), "over")
        }

        // 2. Wrong. The stream ends before the card moves, so the tap is held
        // and goes again as the same submission; then the smaller question,
        // answered right.
        do {
            let (model, id) = try await open("wrong-right")
            let count = model.messages.count
            await tap(model, id, "b", "wrong-right-tap-1", .cutAfterAnswer)
            #expect(card(model, id)?.heldChoiceId == "b" && card(model, id)?.card?.turn == 0)
            #expect(!model.answerCard(messageId: id, choiceId: "c"), "only the held choice can go again")
            CardsReplay.expect("wrong-right-tap-1")
            #expect(model.resendCardReply(messageId: id))
            await until({ self.card(model, id)?.card?.turn == 1 }, "the second question")
            await settled(model, id, "wrong-right-tap-1")
            #expect(model.messages.count == count + 2, "one turn and one line for it, not two")
            let second = try #require(card(model, id))
            #expect(second.status == .open && second.currentStep == 2 && second.token == "{{tok:4}}")
            #expect(second.card?.prompt == "When you differentiate a power, what happens to its exponent?")
            #expect(second.card?.choices.map(\.label) == ["It goes up by one", "It drops by one", "It stays the same"])
            #expect(second.feedback == "Not quite: that option uses only part of what is given.")
            #expect(second.picks == [.init(step: 1, choiceId: "b", result: .incorrect)] && second.resolution == nil)

            await tap(model, id, "b", "wrong-right-tap-2")
            let done = try #require(card(model, id))
            #expect(done.status == .finished && done.resolution?.firstTry == false)
            #expect(done.picks?.map(\.result) == [.incorrect, .correct])
            let shown = try face(model, id)
            #expect(shown.ending == .done && shown.why == "The power rule lowers the exponent by one.")
            #expect(shown.choices.filter(\.isCorrect).map(\.label) == ["It drops by one"])
            let first = CoachCardFace.First(
                prompt: "If the inside changed to x³, what factor would go in front of the cosine?", answer: "3x²",
                why: "The derivative of x³ is 3x², and the chain rule puts it in front of the cosine.",
                pick: "x³")
            #expect(shown.first == first)
        }

        // 3. Not sure, then wrong: Merc explains both questions. A window left
        // on the second question answers it too late.
        do {
            let store = InMemoryChatStore()
            let (model, id) = try await open("unsure-wrong", in: store)
            await tap(model, id, CoachChoice.unsureId, "unsure-wrong-tap-1")
            let second = try #require(card(model, id))
            #expect(second.status == .open && second.picks?.map(\.result) == [.unsure], "never a wrong answer")
            #expect(second.card?.prompt == "After the reaction, which reactant is all used up?")
            #expect(second.feedback == "That's okay: not being sure is a normal place to start.")
            let behind = window(store)
            #expect(card(behind, id)?.card?.turn == 1)

            await tap(model, id, "b", "unsure-wrong-tap-2")
            #expect(card(model, id)?.status == .explained && card(model, id)?.picks?.map(\.result) == [.unsure, .incorrect])
            let shown = try face(model, id)
            #expect(shown.ending == .explained && shown.first?.why == extraHydrogen)
            #expect(shown.why == "The 2 mol of oxygen react with 4 of the 5 mol of hydrogen.")
            #expect(shown.choices.filter(\.isCorrect).map(\.label) == ["Oxygen"])
            #expect(!model.answerCard(messageId: id, choiceId: CoachChoice.unsureId), "two questions, never three")

            await tap(behind, id, CoachChoice.unsureId, "unsure-wrong-tap-3", .otherHistory)
            try expectRefused(behind, id)
        }

        // 4. Help that leaves the question open: no steps for this one, then a
        // simpler explanation in the card; the answer after it isn't a first try.
        do {
            let (model, id) = try await open("help-open")
            #expect(try !face(model, id).offersSteps, "the card doesn't offer them")
            let count = model.messages.count
            await help(model, id, .showSteps, "help-open-steps")
            #expect(model.cardHelp[id] == .failed(.showSteps, message: ChatViewModel.noStepsCopy))
            #expect(model.canAnswerCard(id))
            await help(model, id, .explainSimply, "help-open-simply")
            let helped = try #require(card(model, id))
            #expect(model.cardHelp[id] == nil && helped.status == .open && helped.card?.turn == 0)
            #expect(helped.help?.kind == .explainSimply && helped.help?.checked == false)
            #expect(helped.help?.text.hasPrefix("Think of sandwiches") == true && helped.token == "{{tok:10}}")
            #expect(model.messages.count == count, "no bubble for either")
            await tap(model, id, "c", "help-open-tap")
            #expect(card(model, id)?.status == .finished && card(model, id)?.resolution?.firstTry == false)
        }

        // 5. Help that works the question out closes the card as Merc's. Its
        // first answer is lost; asked again, it is the same request. The other
        // window never heard of the help and taps.
        do {
            let store = InMemoryChatStore()
            let (model, id) = try await open("help-resolves", in: store)
            #expect(try face(model, id).offersSteps)
            let behind = window(store)
            await help(model, id, .showSteps, "help-resolves-steps", .lost)
            guard case .failed(.showSteps, _)? = model.cardHelp[id] else { Issue.record("lost help says so"); return }
            #expect(model.canAnswerCard(id))
            await help(model, id, .showSteps, "help-resolves-steps")
            let ids = CardsReplay.ids(of: "help-resolves-steps")
            #expect(ids.count == 2 && Set(ids).count == 1)
            try expectMercClosed(model, id)
            #expect(try face(model, id).help?.text.hasSuffix("The result is 5 mol.") == true)

            await tap(behind, id, "b", "help-resolves-tap-late")
            try expectRefused(behind, id)
        }

        // 6. "Show steps" as a chat turn beside the open card: its reply gives
        // the answer away, so the card above closes as Merc's.
        do {
            let (model, id) = try await open("directive-reveals")
            CardsReplay.expect("directive-reveals-steps")
            #expect(model.requestDirectHelp(.showSteps))
            await until({ self.card(model, id)?.status == .explained }, "the card closes")
            await settled(model, id, "directive-reveals-steps")
            try expectMercClosed(model, id)
            #expect(model.messages.last?.content.hasPrefix("Hydrogen is the limit here.") == true)
            #expect(model.messages.last?.coach == nil, "no card of its own")
        }

        #expect(CardsReplay.failures.isEmpty, "\(CardsReplay.failures)")
        let recorded = try #require(Cards.steps).compactMap { $0["name"] as? String }
        #expect(recorded.count == 18 && Set(CardsReplay.served) == Set(recorded), "every recorded step was replayed")
    }

    /// `stale_turn`: the server's words, no Retry, and the card is closed
    /// with nobody's answer on it.
    private func expectRefused(_ model: ChatViewModel, _ id: UUID) throws {
        let words = "That answer was for an earlier step. Your latest one is already in."
        #expect(model.phase == .failed(reason: words, isRetryable: false))
        #expect(card(model, id)?.resolution == nil)
        #expect(try face(model, id).ending == .closed)
        #expect(!model.canAnswerCard(id))
    }

    private func expectMercClosed(_ model: ChatViewModel, _ id: UUID) throws {
        let over = try #require(card(model, id))
        #expect(over.status == .explained && over.resolution?.by == .merc)
        #expect(over.replies == 0 && over.picks == nil, "not an answer of the student's")
        let shown = try face(model, id)
        #expect(shown.ending == .byMerc && shown.choices.filter(\.isCorrect).map(\.label) == ["5 mol"])
        #expect(!model.answerCard(messageId: id, choiceId: "b"))
        #expect(model.practiceLaunch(for: id)?.source == .tryOnYourOwn)
    }
}
