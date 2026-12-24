import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Spec R2 Pass 2, end to end on the client: a ChatViewModel driven by the
// chat frames the real server sent, then a PracticeSessionModel over the
// REAL APIClient whose HTTP is answered from the same recording
// (tests/fixtures/spec-r2/wire/pass2-transcript.json, recorded by
// tests/specR2Pass2WireContract.test.js). Every practice/report request the
// client sends must be the recorded one (same keys, same server-minted
// tokens and ids; a {{sub:N}} is bound to the client's own submission id the
// first time and must repeat exactly on a network retry). What it proves
// (spec §3 row 2, §5.4, §7, §8): a misconception and a correct answer get
// different next steps on the same card; one exchange is enough to start
// practice; an unreadable answer is not a miss; a correct first submission is
// one independent result and its retry isn't a second; "Try another" avoids
// the served item; a miss gets one targeted question and the worked
// explanation at the limit; a report excludes the item; "Practice this" on a
// live card; "Merc was wrong" drops the card and its practice; cannot_generate
// is final and invalid_result retryable.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/ChatFeature/Tests
    .deletingLastPathComponent()   // …/Packages/ChatFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum Replay2 {
    static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass2-transcript.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) -> [String: Any]? {
        steps?.first { $0["name"] as? String == name }
    }

    static func request(_ name: String) -> [String: Any]? {
        step(name)?["request"] as? [String: Any]
    }

    static func lastUserText(_ name: String) -> String? {
        (request(name)?["messages"] as? [[String: String]])?.last?["content"]
    }

    static func events(_ name: String, requestId: String) throws -> [ChatStreamEvent] {
        let frames = try #require(step(name)?["frames"] as? [Any], "no frames for \(name)")
        var out: [ChatStreamEvent] = []
        for frame in frames {
            guard let object = frame as? [String: Any] else { continue }
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            let text = try #require(String(data: data, encoding: .utf8)).replacingOccurrences(of: "{{rid}}", with: requestId)
            if let event = try parseChatEvent(from: text) { out.append(event) }
        }
        return out
    }
}

/// Chat: each request is answered with the next recorded step's frames.
private final class Replay2ChatClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [String] = []
    private(set) var served: [(step: String, options: ChatRequestOptions, messages: [ChatMessageDTO])] = []

    var count: Int { lock.withLock { served.count } }
    func next(_ step: String) { lock.withLock { queue.append(step) } }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        streamChat(messages: messages, sessionId: sessionId, responseMode: responseMode, imageId: imageId, options: .none)
    }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?, options: ChatRequestOptions) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let name: String? = lock.withLock {
            let name = queue.isEmpty ? nil : queue.removeFirst()
            if let name { served.append((name, options, messages)) }
            return name
        }
        return AsyncThrowingStream { continuation in
            guard let name else {
                Issue.record("an unexpected chat request")
                continuation.finish(throwing: APIError.server(status: 500))
                return
            }
            do {
                for event in try Replay2.events(name, requestId: options.requestId ?? "") { continuation.yield(event) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

/// HTTP for the real APIClient: each request must be the next expected
/// recorded step's request; it is answered with that step's status and body
/// (or a dropped connection, when the step says so).
final class Replay2URLProtocol: URLProtocol, @unchecked Sendable {
    static let host = "pass2-replay.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queue: [(step: String, dropConnection: Bool)] = []
    nonisolated(unsafe) private static var bound: [String: String] = [:]
    nonisolated(unsafe) private static var log: [String] = []
    /// Mismatches, collected here (URLProtocol runs off the test's task) and
    /// asserted by the test.
    nonisolated(unsafe) private static var problems: [String] = []

    static func expect(_ step: String, dropConnection: Bool = false) {
        lock.withLock { queue.append((step, dropConnection)) }
    }

    static var served: [String] { lock.withLock { log } }
    static var pending: Int { lock.withLock { queue.count } }
    static var failures: [String] { lock.withLock { problems } }

    private static func fail(_ text: String) { lock.withLock { problems.append(text) } }

    static func reset() {
        lock.withLock { queue = []; bound = [:]; log = []; problems = [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        // This walk is the older route's, as the app takes it on a server
        // without practice jobs (404). Jobs: PracticeJobWireReplayTests.
        if url.path == "/api/practice/jobs" {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let body = request.httpBody ?? Self.read(request.httpBodyStream)
        let next: (step: String, dropConnection: Bool)? = Self.lock.withLock {
            Self.queue.isEmpty ? nil : Self.queue.removeFirst()
        }
        guard let next, let step = Replay2.step(next.step) else {
            Self.fail("an unexpected request to \(url.path)")
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        Self.lock.withLock { Self.log.append(next.step) }
        if url.path != step["path"] as? String { Self.fail("\(next.step): path \(url.path)") }
        if request.httpMethod != "POST" { Self.fail("\(next.step): method") }
        if let want = step["request"] as? [String: Any],
           let got = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            Self.check(got, matches: want, step: next.step)
        } else {
            Self.fail("\(next.step): the request body isn't JSON")
        }
        if next.dropConnection {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let status = step["status"] as? Int ?? 500
        // The server echoes the client's own submission ids: put them back.
        let reply = Self.lock.withLock { Self.unbind(step["body"] ?? [:]) }
        let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// The recorded request with {{sub:N}} bound to the client's own ids (the
    /// first sighting binds; later ones must repeat it). `appVersion` is the
    /// test runner's own and not part of the contract.
    private static func check(_ got: [String: Any], matches want: [String: Any], step: String) {
        var got = got
        if var context = got["context"] as? [String: Any] {
            context.removeValue(forKey: "appVersion")
            got["context"] = context
        }
        let resolved = substitute(want, against: got)
        if !NSDictionary(dictionary: got).isEqual(to: resolved) { fail("\(step): \(got) ≠ \(resolved)") }
    }

    private static func substitute(_ want: Any, against got: Any?) -> Any {
        if let dict = want as? [String: Any] {
            let other = got as? [String: Any]
            return dict.reduce(into: [String: Any]()) { $0[$1.key] = substitute($1.value, against: other?[$1.key]) }
        }
        if let array = want as? [Any] {
            let other = got as? [Any]
            return array.enumerated().map { index, value in
                substitute(value, against: (other?.indices.contains(index) == true) ? other?[index] : nil)
            }
        }
        if let text = want as? String, text.range(of: #"^\{\{sub:\d+\}\}$"#, options: .regularExpression) != nil {
            return lock.withLock { () -> String in
                if let value = bound[text] { return value }
                let value = got as? String ?? text
                bound[text] = value
                return value
            }
        }
        return want
    }

    /// A recorded response with every bound placeholder replaced by the
    /// client's value (call with the lock held).
    private static func unbind(_ value: Any) -> Any {
        if let dict = value as? [String: Any] { return dict.mapValues(unbind) }
        if let array = value as? [Any] { return array.map(unbind) }
        if let text = value as? String, let bound = bound[text] { return bound }
        return value
    }

    private static func read(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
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

@Suite("Pass 2 end to end: ChatViewModel + PracticeSessionModel replay the recorded server transcript",
       .serialized, .enabled(if: Replay2.steps != nil))
@MainActor
struct PracticeWireReplayTests {

    /// The session placeholder the recording uses (opaque to the client).
    nonisolated private static let sessionId = "{{sid}}"

    private func makeAPIClient() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Replay2URLProtocol.self]
        return APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(Replay2URLProtocol.host)")!,
                                                     requestTimeout: 5, streamingTimeout: 5),
                         sessionIdentity: SessionIdentity(), sessionConfiguration: config,
                         pathSatisfied: { true })
    }

    private func practice(_ launch: PracticeLaunch, api: APIClient,
                          results: TransientPracticeResults) -> PracticeSessionModel {
        PracticeSessionModel(launch: launch, service: api, reporting: api,
                             sessionIdProvider: { Self.sessionId }, results: results)
    }

    private func expectCardReply(_ client: Replay2ChatClient, index: Int, matches name: String) throws {
        let served = client.served[index]
        let want = try #require(Replay2.request(name)?["coach"] as? [String: Any])
        let got = try #require(served.options.coach, "\(name): a card reply")
        #expect(served.step == name)
        #expect(got.messageId == want["messageId"] as? String, "\(name) messageId")
        #expect(got.cardId == want["cardId"] as? String, "\(name) cardId")
        #expect(got.turn == want["turn"] as? Int, "\(name) turn")
        #expect(got.token == want["token"] as? String, "\(name) token")
        #expect(got.choiceId == want["choiceId"] as? String, "\(name) choiceId")
        #expect(got.text == want["text"] as? String, "\(name) text")
        #expect(served.messages.last?.content == Replay2.lastUserText(name), "\(name): the visible turn")
    }

    @Test("Chemistry → a miss → the right answer → 'Try one on your own' → grading, a targeted question, a report; calculus 'Practice this'; Merc was wrong; refusals")
    func walk() async throws {
        Replay2URLProtocol.reset()
        defer { Replay2URLProtocol.reset() }
        let api = makeAPIClient()
        let chat = Replay2ChatClient()
        let model = ChatViewModel(chatClient: chat, modeClient: FakeModeClient(),
                                  sessionIdProvider: { Self.sessionId })
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })

        func ask(_ step: String) async throws -> UUID {
            chat.next(step)
            let before = chat.count
            model.draft = try #require(Replay2.lastUserText(step))
            model.send()
            await until({ chat.count == before + 1 && model.phase == .idle
                && model.messages.last?.coach?.status != .pending }, step)
            return try #require(model.messages.last?.id)
        }

        // 1. The chemistry answer and its card.
        let chem = try await ask("chemistry")
        #expect(model.messages.last?.coach?.status == .open)

        // 2. A misconception: the SAME card asks a smaller question.
        chat.next("chemistry-reply-incorrect")
        #expect(model.answerCard(messageId: chem, choiceId: "a"))
        await until({ model.phase == .idle && model.messages.first { $0.id == chem }?.coach?.card?.turn == 1 }, "miss")
        try expectCardReply(chat, index: 1, matches: "chemistry-reply-incorrect")
        let smaller = try #require(model.messages.first { $0.id == chem }?.coach)
        #expect(smaller.status == .open)
        #expect(smaller.card?.choices.map(\.label) == ["Oxygen", "Hydrogen", "Neither one"])
        #expect(smaller.card?.prompt == "After the reaction, which reactant is all used up?")
        #expect(model.messages.filter { $0.coach?.card != nil }.count == 1, "never a second card")
        // "Practice this" is already there on a live card: one exchange is enough.
        #expect(model.practiceLaunch(for: chem)?.source == .practiceThis)

        // 3. The right answer: finished, "Try one on your own" on the card's skill.
        chat.next("chemistry-reply-correct")
        #expect(model.answerCard(messageId: chem, choiceId: "a"))
        await until({ model.phase == .idle && model.messages.first { $0.id == chem }?.coach?.status == .finished }, "correct")
        try expectCardReply(chat, index: 2, matches: "chemistry-reply-correct")
        let launch = try #require(model.practiceLaunch(for: chem))
        #expect(launch.source == .tryOnYourOwn)
        #expect(launch.skill.skill == "Limiting reactants")
        #expect(launch.sourceQuestion == Replay2.lastUserText("chemistry"))

        // 4. The fresh item: the request is the recorded one (skill, source ≤ 600, no history).
        let results = TransientPracticeResults()
        let session = practice(launch, api: api, results: results)
        Replay2URLProtocol.expect("try-one-on-your-own")
        await session.start()
        #expect(session.phase == .ready)
        let first = try #require(session.current)
        #expect(first.item.itemToken == "{{itok:1}}")
        #expect(first.item.unit == "mol H₂O")

        // 5. An unreadable answer: asked again, not a miss, nothing recorded.
        session.setTypedAnswer("2*3")
        Replay2URLProtocol.expect("grade-unclear")
        await session.submit()
        #expect(session.current?.stage == .unclear("Work it out to one number first, then type that number."))
        #expect(results.attempts.isEmpty)

        // 6. A correct first submission whose connection drops after the server
        // took it; the retry reuses the submission id and gets the same result.
        session.setTypedAnswer("6 mol H2O")
        Replay2URLProtocol.expect("grade-correct", dropConnection: true)
        await session.submit()
        #expect(session.current?.stage == .answering)
        #expect(results.attempts.isEmpty)
        Replay2URLProtocol.expect("grade-correct-network-retry")
        await session.submit()
        #expect(session.current?.result?.outcome == .correct)
        #expect(session.current?.result?.checked == true && session.current?.result?.steps.count == 5)
        #expect(results.attempts.count == 1)
        #expect(results.independent.map(\.correct) == [true], "one independent result, 1 of 1")
        #expect(session.current?.feedback == nil, "no question after a correct answer")

        // 7. "Try another": the served stem goes as `avoid`; a new item.
        Replay2URLProtocol.expect("try-another")
        await session.next()
        let second = try #require(session.current)
        #expect(second.item.itemToken == "{{itok:2}}")

        // 8. A power-of-ten miss: recorded once, named as a slip, then ONE
        // targeted question automatically.
        session.setTypedAnswer("40 mol H2O")
        Replay2URLProtocol.expect("grade-miss")
        Replay2URLProtocol.expect("feedback-open")
        await session.submit()
        #expect(session.current?.isMiss == true)
        #expect(PracticeItemState.slipNote(reason: session.current?.result?.reason) == "Close: check the power of ten.")
        #expect(session.current?.feedback?.status == .open)
        #expect(session.current?.feedback?.token == "{{tok:4}}")
        #expect(results.attempts.count == 2)

        // 9. A reply moves the question on; "I'm not sure" at the miss limit
        // gets the worked explanation and closes it.
        Replay2URLProtocol.expect("feedback-reply-incorrect")
        await session.answerFeedback(.choice("b"))
        #expect(session.current?.feedback?.turn == 1)
        #expect(session.current?.feedback?.token == "{{tok:5}}")
        Replay2URLProtocol.expect("feedback-reply-unsure-limit")
        await session.answerFeedback(.choice(CoachChoice.unsureId))
        #expect(session.current?.feedback?.status == .explained)
        #expect(session.current?.explanationShown == true)
        #expect(session.current?.workedExplanation?.contains("4 mol H₂O") == true)

        // 10. "Report a problem": the recorded body (surface practice + item
        // id; the key only because it was already graded); the item is out of
        // the results.
        Replay2URLProtocol.expect("report-item")
        #expect(await session.report(reason: .wrong) == .sent)
        #expect(results.independent.count == 1, "the reported miss no longer counts")

        // 11. Calculus: "Practice this" on its live card; the keyed choice is
        // marked only after grading.
        let calc = try await ask("calculus")
        let calcLaunch = try #require(model.practiceLaunch(for: calc))
        #expect(calcLaunch.source == .practiceThis)
        let calcResults = TransientPracticeResults()
        let calcSession = practice(calcLaunch, api: api, results: calcResults)
        Replay2URLProtocol.expect("practice-this")
        await calcSession.start()
        #expect(calcSession.current?.item.choices.count == 4)
        calcSession.select(choiceId: "b")
        Replay2URLProtocol.expect("grade-calculus-correct")
        await calcSession.submit()
        #expect(calcSession.current?.result?.outcome == .correct)
        #expect(calcSession.current?.result?.checked == false, "AI-written, not checked")
        #expect(calcResults.independent.count == 1)

        // 12. Merc was wrong: the card is dropped with its practice.
        let wrong = try await ask("merc-wrong")
        chat.next("merc-wrong-reply")
        let typed = try #require(Replay2.lastUserText("merc-wrong-reply"))
        #expect(model.answerCard(messageId: wrong, text: typed))
        await until({ model.phase == .idle && model.messages.first { $0.id == wrong }?.coach?.invalidated == true }, "invalidated")
        try expectCardReply(chat, index: 5, matches: "merc-wrong-reply")
        #expect(model.practiceLaunch(for: wrong) == nil)

        // 13. Refusals: cannot_generate is final (the server's copy, no Retry);
        // invalid_result offers Retry.
        for (name, retryable) in [("items-cannot-generate", false), ("items-invalid-result", true)] {
            let want = try #require(Replay2.request(name))
            let skill = try #require(want["skill"] as? [String: Any])
            let synthetic = PracticeLaunch(
                skill: CoachSkill(subject: skill["subject"] as? String ?? "", topic: skill["topic"] as? String ?? "",
                                  skill: skill["skill"] as? String ?? "", objective: skill["objective"] as? String ?? ""),
                sourceQuestion: (want["source"] as? [String: Any])?["q"] as? String, source: .practiceThis)
            let failing = practice(synthetic, api: api, results: TransientPracticeResults())
            Replay2URLProtocol.expect(name)
            await failing.start()
            guard case .failed(let reason, let canRetry) = failing.phase else {
                Issue.record("\(name): \(failing.phase)"); continue
            }
            #expect(canRetry == retryable, "\(name)")
            if name == "items-cannot-generate" {
                #expect(reason == "Merc can't make a practice question on that. Try another topic.")
            }
        }

        #expect(Replay2URLProtocol.failures.isEmpty, "\(Replay2URLProtocol.failures)")
        #expect(Replay2URLProtocol.pending == 0, "every expected request was sent")
        #expect(Replay2URLProtocol.served == [
            "try-one-on-your-own", "grade-unclear", "grade-correct", "grade-correct-network-retry", "try-another",
            "grade-miss", "feedback-open", "feedback-reply-incorrect", "feedback-reply-unsure-limit", "report-item",
            "practice-this", "grade-calculus-correct", "items-cannot-generate", "items-invalid-result",
        ])
    }
}
