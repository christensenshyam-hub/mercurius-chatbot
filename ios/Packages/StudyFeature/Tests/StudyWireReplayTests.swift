import Testing
import Foundation
@testable import StudyFeature
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Spec R2 Pass 3, end to end on the client: a ChatViewModel driven by the
// chat frames the real server sent, saving skills into a SwiftData study bank
// on disk; a relaunch (the bank reopened from its file); then StudyLauncher +
// StudySessionModel over the REAL APIClient whose HTTP is answered from the
// same recording (tests/fixtures/spec-r2/wire/pass3-transcript.json, recorded
// by tests/specR2Pass3WireContract.test.js). Every practice request the app
// sends must be the recorded one (same plan entries in the same order, same
// `avoid`, same tokens; {{sub:N}} is bound to the app's own submission ids),
// and the questions it shows must be in the recorded slot order. What it
// proves (spec §3 row 3, §6, §7, §8): skills survive relaunch when saved; a
// skill the server dropped is never saved; a Quick review is ONE request;
// only eligible independent first answers count and reopening results never
// moves a count; "Retry missed skills" asks for new questions; a 10-question
// test is two requests, holds its answers and is graded in one request; a
// question past the server's `avoid` window is never shown again as new;
// "Choose a topic" and starters need no history; "Delete my data" empties
// the bank on disk.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/StudyFeature/Tests
    .deletingLastPathComponent()   // …/Packages/StudyFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum Replay3 {
    static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass3-transcript.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) -> [String: Any]? {
        steps?.first { $0["name"] as? String == name }
    }

    static func request(_ name: String) -> [String: Any]? { step(name)?["request"] as? [String: Any] }
    static func client(_ name: String) -> [String: Any]? { step(name)?["client"] as? [String: Any] }

    static func lastUserText(_ name: String) -> String? {
        (request(name)?["messages"] as? [[String: String]])?.last?["content"]
    }

    /// The questions the app shows after that call, in slot order.
    static func order(_ name: String) -> [String] { client(name)?["order"] as? [String] ?? [] }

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
private final class Replay3ChatClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [String] = []
    private var served = 0
    private var scripted: ChatStreamEvent?

    var count: Int { lock.withLock { served } }
    func next(_ step: String) { lock.withLock { queue.append(step) } }
    /// The next request gets this one event instead (the transcript has no
    /// card replies; pass 2's does).
    func nextScripted(_ event: ChatStreamEvent) { lock.withLock { scripted = event } }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        streamChat(messages: messages, sessionId: sessionId, responseMode: responseMode, imageId: imageId, options: .none)
    }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?, options: ChatRequestOptions) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let event: ChatStreamEvent? = lock.withLock {
            defer { scripted = nil }
            if scripted != nil { served += 1 }
            return scripted
        }
        if let event {
            return AsyncThrowingStream { continuation in
                continuation.yield(event)
                continuation.yield(.complete(ChatResponse(reply: "Right.", mode: "socratic", streak: 1)))
                continuation.finish()
            }
        }
        let name: String? = lock.withLock {
            let name = queue.isEmpty ? nil : queue.removeFirst()
            if name != nil { served += 1 }
            return name
        }
        return AsyncThrowingStream { continuation in
            guard let name else {
                Issue.record("an unexpected chat request")
                continuation.finish(throwing: APIError.server(status: 500))
                return
            }
            do {
                for event in try Replay3.events(name, requestId: options.requestId ?? "") { continuation.yield(event) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

/// HTTP for the real APIClient: each request must be the next expected
/// recorded step's request; it is answered with that step's status and body.
final class Replay3URLProtocol: URLProtocol, @unchecked Sendable {
    static let host = "pass3-replay.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queue: [String] = []
    nonisolated(unsafe) private static var bound: [String: String] = [:]
    nonisolated(unsafe) private static var log: [String] = []
    nonisolated(unsafe) private static var problems: [String] = []

    static func expect(_ step: String) { lock.withLock { queue.append(step) } }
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
        let next: String? = Self.lock.withLock { Self.queue.isEmpty ? nil : Self.queue.removeFirst() }
        guard let next, let step = Replay3.step(next) else {
            Self.fail("an unexpected request to \(url.path): \(String(decoding: body, as: UTF8.self))")
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        Self.lock.withLock { Self.log.append(next) }
        if url.path != step["path"] as? String { Self.fail("\(next): path \(url.path)") }
        if let want = step["request"] as? [String: Any],
           let got = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            let resolved = Self.substitute(want, against: got)
            if !NSDictionary(dictionary: got).isEqual(to: resolved) { Self.fail("\(next): \(got) ≠ \(resolved)") }
        } else {
            Self.fail("\(next): the request body isn't JSON")
        }
        let status = step["status"] as? Int ?? 500
        let reply = Self.lock.withLock { Self.unbind(step["body"] ?? [:]) }
        let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// {{sub:N}} binds to the app's own id the first time it is seen.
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

/// One clock for the whole walk, a second per reading, so "newest first"
/// (the bank's `recentStems`) is exact.
@MainActor
private final class StepClock {
    private var current = Date()
    func next() -> Date {
        current = current.addingTimeInterval(1)
        return current
    }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool, _ what: String) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@Suite("Pass 3 end to end: chat → study bank → relaunch → Study sessions replay the recorded server transcript",
       .serialized, .enabled(if: Replay3.steps != nil))
@MainActor
struct StudyWireReplayTests {

    nonisolated private static let sessionId = "{{sid}}"

    private func makeAPIClient() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Replay3URLProtocol.self]
        return APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(Replay3URLProtocol.host)")!,
                                                     requestTimeout: 5, streamingTimeout: 5),
                         sessionIdentity: SessionIdentity(), sessionConfiguration: config,
                         pathSatisfied: { true })
    }

    private func openBank(_ url: URL, _ defaults: UserDefaults, clock: StepClock) throws -> StudyBankModel {
        let bank = StudyBankModel(store: try SwiftDataStudyBankStore(url: url), preferences: StudyPreferences(defaults: defaults))
        bank.now = { clock.next() }
        return bank
    }

    /// The session the launcher just presented, started over the replay.
    private func run(_ launcher: StudyLauncher, clock: StepClock, expecting steps: [String]) async throws -> StudySessionModel {
        let model = try #require(launcher.activeSession?.model)
        model.now = { clock.next() }
        for step in steps { Replay3URLProtocol.expect(step) }
        await model.start()
        #expect(Replay3URLProtocol.pending == 0, "\(steps): every recorded request was sent")
        #expect(model.states.map(\.item.itemToken) == Replay3.order(try #require(steps.last)),
                "\(steps): the questions in the recorded slot order")
        return model
    }

    private func recordedAnswer(_ step: String, token: String) -> [String: String]? {
        let subs = Replay3.request(step)?["submissions"] as? [[String: Any]] ?? []
        return subs.first { $0["itemToken"] as? String == token }?["response"] as? [String: String]
    }

    @Test("Save topics → relaunch → Quick review, a miss and its question, Retry missed, a 10-question test, a typed topic, a starter, Delete my data")
    func walk() async throws {
        Replay3URLProtocol.reset()
        defer { Replay3URLProtocol.reset() }
        let api = makeAPIClient()
        let clock = StepClock()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("study-wire-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("StudyBank.store")
        let suite = "study-wire-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // 1. Ask: chemistry. Its card is live, so the invitation waits; the
        // student's answer ends the exchange and "Save topics for practice?"
        // may show. (R2 fixes pass 1: this dismissed the card, and accepting
        // saved its topic all the same.)
        do {
            let bank = try openBank(storeURL, defaults, clock: clock)
            let chat = Replay3ChatClient()
            let model = ChatViewModel(chatClient: chat, modeClient: api, sessionIdProvider: { Self.sessionId })
            model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })
            model.configureStudy(bank)
            func ask(_ step: String) async throws -> UUID {
                chat.next(step)
                let before = chat.count
                model.draft = try #require(Replay3.lastUserText(step))
                model.send()
                await waitUntil({ chat.count == before + 1 && model.phase == .idle
                    && model.messages.last?.coach?.status != .pending }, step)
                return try #require(model.messages.last?.id)
            }
            let chem = try await ask("chemistry")
            #expect(model.messages.last?.coach?.status == .open)
            #expect(bank.data.skills.isEmpty, "nothing is saved before the student chooses")
            #expect(!model.showsStudyInvitation, "never over a live card")
            let chemCard = try #require(model.messages.last?.coach?.card)
            chat.nextScripted(.coachState(CoachStateEvent(requestId: nil, messageId: nil, cardId: chemCard.cardId, turn: 1,
                                                          status: .finished, practiceOffer: nil, token: nil)))
            #expect(model.answerCard(messageId: chem, choiceId: "a"))
            await waitUntil({ model.showsStudyInvitation && model.phase == .idle }, "the exchange over")
            #expect(bank.data.skills.isEmpty, "answered, and the student hasn't chosen to save")
            model.acceptStudyInvitation()
            #expect(bank.data.skills.map(\.skill) == ["Limiting reactants"], "the card they answered, once")
            // 2. Calculus: asking saves nothing; answering Merc's question does.
            let calc = try await ask("calculus")
            #expect(bank.data.skills.count == 1, "a card arrived, nobody answered it")
            let card = try #require(model.messages.last?.coach?.card)
            chat.nextScripted(.coachState(CoachStateEvent(requestId: nil, messageId: nil, cardId: card.cardId, turn: 1,
                                                          status: .finished, practiceOffer: nil, token: nil)))
            #expect(model.answerCard(messageId: calc, choiceId: "a"))
            await waitUntil({ bank.data.skills.count == 2 && model.phase == .idle }, "the answered card's topic")
            #expect(bank.data.skills.map(\.skill) == ["Limiting reactants", "Chain rule"])
            // 3. A skill naming a teacher was dropped by the server: the card
            // works, nothing is saved, no Save chip.
            let personal = try await ask("personal-skill")
            #expect(model.messages.last?.coach?.status == .open)
            #expect(model.savableSkill(for: personal) == nil)
            #expect(bank.data.skills.count == 2)
            #expect(bank.data.skills.allSatisfy { $0.encounterCount == 1 })
            #expect(bank.data.sources.count == 2)
            #expect(!String(describing: bank.data).contains("Rivera"))
        }

        // 4. Relaunch: the saved skills come back from the file.
        let bank = try openBank(storeURL, defaults, clock: clock)
        #expect(bank.savesTopics)
        #expect(Set(bank.data.skills.map(\.skill)) == ["Limiting reactants", "Chain rule"])
        let launcher = StudyLauncher(bank: bank, service: api, reporting: api, sessionIdProvider: { Self.sessionId },
                                     isAvailable: { true })

        // 5. Quick review: ONE plan call; Q1 right, Q2 a miss whose targeted
        // question opens on its own.
        #expect(launcher.canQuickReview)
        launcher.startQuickReview()
        let review = try await run(launcher, clock: clock, expecting: ["quick-review"])
        #expect(review.phase == .ready && review.feedback)
        let q1 = try #require(Replay3.client("qr-grade-correct")?["choiceId"] as? String)
        review.select(choiceId: q1)
        Replay3URLProtocol.expect("qr-grade-correct")
        await review.submit()
        #expect(review.current?.result?.outcome == .correct)
        review.advance()
        review.setTypedAnswer("5 mol H2O")
        Replay3URLProtocol.expect("qr-grade-miss")
        Replay3URLProtocol.expect("qr-feedback-open")
        await review.submit()
        #expect(review.current?.isMiss == true)
        #expect(review.current?.feedback?.status == .open, "one targeted question, automatically")
        #expect(Replay3URLProtocol.pending == 0)
        review.showResults()
        let results = review.results
        #expect(results.correct == 1 && results.graded == 2)
        #expect(results.missedSkills.map(\.skill.skill) == ["Limiting reactants"])
        let attemptsAfterReview = bank.data.attempts.count
        #expect(attemptsAfterReview == 2)
        #expect(Eligibility.independentAttempts(in: bank.data).count == 2)
        // Reopening results reads; it never records.
        _ = review.results
        #expect(bank.data.attempts.count == attemptsAfterReview)
        let progress = ProgressSummary(data: bank.data)
        let chemProgress = try #require(progress.groups.flatMap(\.skills).first { $0.skill.skill == "Limiting reactants" })
        #expect(chemProgress.attempted == 1 && chemProgress.correct == 0 && chemProgress.isLimitedEvidence)
        #expect(chemProgress.reviewReason == "You missed 1 of your last 1 question.")

        // 6. "Retry missed skills": a NEW chemistry question, the served stems avoided.
        launcher.startFollowUp(from: review, entries: review.retryPlan, harder: false)
        let retry = try await run(launcher, clock: clock, expecting: ["retry-missed"])
        #expect(retry.states.count == 1)

        // 7. Build a test, 10 questions, test mode: two plan requests; the
        // question the student was coached on (past the five stems `avoid`
        // carries by then) is not in it.
        launcher.startTest(subject: nil, topic: nil, count: 10, feedback: false)
        let exam = try await run(launcher, clock: clock, expecting: ["test-plan-1", "test-plan-2"])
        #expect(!exam.feedback)
        #expect(exam.states.count == Replay3.client("test-submit")?["questions"] as? Int)
        #expect(exam.shortfall == 0)
        let coached = try #require(bank.data.items.first { $0.itemToken == Replay3.order("quick-review")[1] })
        #expect(!exam.states.contains { $0.item.question == coached.question }, "a coached question never returns as new")
        // Answers are held (saved with the session), nothing is graded before "Submit test".
        for i in exam.states.indices {
            guard let answer = recordedAnswer("test-submit", token: exam.states[i].item.itemToken) else { continue }
            exam.goTo(i)
            if let id = answer["choiceId"] { exam.select(choiceId: id) } else { exam.setTypedAnswer(answer["text"] ?? "") }
        }
        #expect(exam.states.allSatisfy { $0.result == nil })
        #expect(Replay3URLProtocol.served.filter { $0 == "test-submit" }.isEmpty)
        Replay3URLProtocol.expect("test-submit")
        await exam.submitTest()
        #expect(exam.phase == .results)
        #expect(exam.results.graded == 9 && exam.results.ungraded == 1, "the blank question is not counted either way")
        let attemptsAfterTest = bank.data.attempts.count
        #expect(attemptsAfterTest == attemptsAfterReview + 9)
        // Review: a missed question opens with its targeted question; results don't move.
        let missIndex = try #require(Replay3.client("test-review-feedback")?["index"] as? Int)
        Replay3URLProtocol.expect("test-review-feedback")
        await exam.openReview(missIndex)
        #expect(exam.current?.feedback?.status == .open)
        exam.backToResults()
        #expect(bank.data.attempts.count == attemptsAfterTest)
        #expect(exam.results.graded == 9)

        // 8. "Choose a topic" with no history: five questions in one call, topic
        // practice. (R2 fixes pass 1: on this device the typed topic is the
        // card's, so it would carry that skill's history; the recorded request
        // is a device without it.)
        let typed = try #require(Replay3.client("topic-typed")?["text"] as? String)
        let skill = try #require(TopicParser.parse(typed))
        #expect(bank.data.skill(matching: skill)?.skill == "Limiting reactants", "the card's row, not a second one")
        let (newBank, _) = makeBank()
        let newDevice = StudyLauncher(bank: newBank, service: api, reporting: nil,
                                      sessionIdProvider: { Self.sessionId }, isAvailable: { true })
        newDevice.startTopic(skill, origin: .topic)
        let topic = try await run(newDevice, clock: clock, expecting: ["topic-typed"])
        #expect(topic.basis == .topic)
        #expect(topic.session.title.hasPrefix(StudyCopy.topicPracticeLabel))
        // 9. A starter topic.
        launcher.startTopic(StarterTopics.all[4].skill, origin: .starter)
        let starter = try await run(launcher, clock: clock, expecting: ["starter-topic"])
        #expect(starter.basis == .starter)

        #expect(Replay3URLProtocol.failures.isEmpty, "\(Replay3URLProtocol.failures)")
        #expect(Replay3URLProtocol.pending == 0)

        // 10. Relaunch again: skills and results are still there. Then "Delete
        // my data" empties the file and the saving choice.
        let again = try openBank(storeURL, defaults, clock: clock)
        #expect(again.data.skills.count == 2, "the starter was never answered")
        #expect(again.unfinishedSessions.contains { $0.0.id == starter.session.id }, "but it can be picked up again")
        #expect(newBank.data.isEmpty && newBank.unfinishedSessions.map(\.0.id) == [topic.session.id], "nor the typed topic")
        #expect(again.data.attempts.count == attemptsAfterTest)
        again.beginErase()
        again.eraseAll()
        let erased = try openBank(storeURL, defaults, clock: clock)
        #expect(erased.data.isEmpty)
        #expect(!erased.savesTopics && erased.offersInvitation)
    }
}
