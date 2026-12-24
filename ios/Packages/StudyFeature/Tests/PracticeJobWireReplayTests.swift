import Testing
import Foundation
@testable import StudyFeature
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// R2 fixes pass 1, both halves: the practice job routes as the real server
// answered them (tests/fixtures/r2-fixes/wire/practice-job-transcript.json,
// recorded by tests/r2PracticeJobWireContract.test.js), replayed through the
// app's real job client (`APIClient: PracticeJobService`, `PracticeJobRun`)
// and its models. Every request must be the recorded one: method, path,
// session header and body.
//
// The kill is a real one: the recorder ended the server process with question
// 1 out and two being written, and recorded what a new process on the same
// database said.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/StudyFeature/Tests
    .deletingLastPathComponent()   // …/Packages/StudyFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum JobTranscript {
    nonisolated(unsafe) static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/r2-fixes/wire/practice-job-transcript.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) -> [String: Any]? { steps?.first { $0["name"] as? String == name } }
    static func body(_ name: String) -> [String: Any] { step(name)?["body"] as? [String: Any] ?? [:] }
    static func jobId(_ name: String) -> String { body(name)["jobId"] as? String ?? "" }

    /// The recorded request's topics, in its order.
    static func skills(_ name: String) -> [CoachSkill] {
        let request = step(name)?["request"] as? [String: Any] ?? [:]
        let plan = request["plan"] as? [[String: Any]] ?? [request]
        return plan.compactMap { $0["skill"] as? [String: Any] }.map { skill in
            func text(_ key: String) -> String { skill[key] as? String ?? "" }
            return CoachSkill(subject: text("subject"), topic: text("topic"), skill: text("skill"), objective: text("objective"))
        }
    }

    /// The text the recorded grade request answered with.
    static func answer(_ name: String) -> String {
        let request = step(name)?["request"] as? [String: Any]
        let response = (request?["submissions"] as? [[String: Any]])?.first?["response"] as? [String: String]
        return response?["text"] ?? ""
    }

    /// The questions of a recorded job, by their place in the request.
    static func tokens(_ items: Any?) -> [String] {
        (items as? [[String: Any]] ?? []).compactMap { $0["itemToken"] as? String }
    }

    static func tokensAtTheEnd(_ events: String) -> [String] {
        let frames = step(events)?["frames"] as? [Any] ?? []
        return tokens(frames.compactMap { $0 as? [String: Any] }.first { $0["type"] as? String == "done" }?["items"])
    }
}

/// HTTP answered from the recording, one expected step for each request.
private final class JobReplay: URLProtocol, @unchecked Sendable {
    static let host = "practice-job-replay.test"
    /// A request that finds no server (between two processes).
    static let nobody = "nobody"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queue: [String] = []
    nonisolated(unsafe) private static var log: [String] = []
    nonisolated(unsafe) private static var problems: [String] = []
    nonisolated(unsafe) private static var held = false

    /// `holding`: a stream stops after its first question until `release`.
    static func reset(_ steps: [String], holding: Bool = false) {
        lock.withLock { queue = steps; log = []; problems = []; held = holding }
    }
    static func then(_ steps: String...) { lock.withLock { queue += steps } }
    static func release() { lock.withLock { held = false } }
    static var served: [String] { lock.withLock { log } }
    static var failures: [String] { lock.withLock { problems + queue.map { "never asked: \($0)" } } }
    private static func fail(_ text: String) { lock.withLock { problems.append(text) } }

    static func client() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [JobReplay.self]
        return APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(host)")!, requestTimeout: 5),
                         sessionIdentity: SessionIdentity(), sessionConfiguration: config, pathSatisfied: { true })
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private let stopLock = NSLock()
    private var stopped = false
    private var isStopped: Bool { stopLock.withLock { stopped } }
    override func stopLoading() { stopLock.withLock { stopped = true } }

    override func startLoading() {
        guard let url = request.url else { return }
        let next = Self.lock.withLock { () -> String? in
            guard !Self.queue.isEmpty else { return nil }
            Self.log.append(Self.queue[0])
            return Self.queue.removeFirst()
        }
        guard let next, next != Self.nobody, let step = JobTranscript.step(next) else {
            if next == nil { Self.fail("not expected: \(request.httpMethod ?? "") \(url.path)") }
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let submission = check(step, name: next, url: url)
        let frames = step["frames"] as? [Any]
        let response = HTTPURLResponse(
            url: url, statusCode: step["status"] as? Int ?? 500, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": frames == nil ? "application/json" : "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        guard let frames else {
            var text = Self.json(step["body"] ?? [String: Any]())
            if let submission { text = text.replacingOccurrences(of: "{{sub}}", with: submission) }
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let lines = frames.map { $0 as? String ?? Self.json($0) }
        let ended = step["ended"] as? String
        Task { await self.stream(lines, ended: ended) }
    }

    /// The recorded request, but for the ids the app mints. Returns the
    /// submission id, which the answer repeats.
    private func check(_ step: [String: Any], name: String, url: URL) -> String? {
        if request.httpMethod != step["method"] as? String { Self.fail("\(name): \(request.httpMethod ?? "")") }
        if url.path != step["path"] as? String || url.query != nil { Self.fail("\(name): \(url)") }
        if url.path.contains("/jobs"), request.value(forHTTPHeaderField: "X-Session-Id") != step["session"] as? String {
            Self.fail("\(name): the session")
        }
        let sent = Self.read(request)
        guard let want = step["request"] as? [String: Any] else {
            if !sent.isEmpty { Self.fail("\(name): a body") }
            return nil
        }
        var got = (try? JSONSerialization.jsonObject(with: sent)) as? [String: Any] ?? [:]
        if let id = got["requestId"] as? String, UUID(uuidString: id) != nil { got["requestId"] = "{{rid}}" }
        var submission: String?
        if var all = got["submissions"] as? [[String: Any]], all.count == 1 {
            submission = all[0]["submissionId"] as? String
            all[0]["submissionId"] = "{{sub}}"
            got["submissions"] = all
        }
        if !NSDictionary(dictionary: got).isEqual(to: want) { Self.fail("\(name): \(got) ≠ \(want)") }
        return submission
    }

    private func stream(_ lines: [String], ended: String?) async {
        for line in lines {
            guard !isStopped else { return }
            client?.urlProtocol(self, didLoad: Data("data: \(line)\n\n".utf8))
            guard line.contains(#""type":"item""#) else { continue }
            while Self.lock.withLock({ Self.held }), !isStopped { try? await Task.sleep(for: .milliseconds(5)) }
        }
        guard !isStopped else { return }
        switch ended {
        case nil: client?.urlProtocolDidFinishLoading(self)
        case "killed": client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        default: break   // the app closes it
        }
    }

    private static func json(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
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

@Suite("The practice job, replayed from the server's own transcript", .serialized,
       .enabled(if: JobTranscript.steps != nil))
@MainActor
struct PracticeJobWireReplayTests {

    private let session = "{{sid}}"

    private func launcher(_ bank: StudyBankModel, session: String = "{{sid}}") -> StudyLauncher {
        StudyLauncher(bank: bank, service: JobReplay.client(), reporting: nil, sessionIdProvider: { session },
                      isAvailable: { true })
    }

    private let quick = PracticeJobPolicy(pauses: Array(repeating: .milliseconds(20), count: 4))

    /// The five-question set of `left-create` and `killed-create`, loading.
    private func open(_ bank: StudyBankModel) throws -> (StudySessionModel, Task<Void, Never>) {
        let study = launcher(bank)
        study.startTopic(try #require(JobTranscript.skills("killed-create").first), origin: .topic)
        let model = try #require(study.activeSession?.model)
        model.jobPolicy = quick
        return (model, Task { await model.start() })
    }

    private func tokens(_ model: StudySessionModel) -> [String] { model.states.map(\.item.itemToken) }

    @Test("PracticeJobService reads every answer of the job routes: ticket, events, snapshot, cancel, 404")
    func service() async throws {
        let api = JobReplay.client()
        let plan = JobTranscript.skills("killed-create").map { (skill: $0, count: 5, avoid: [String]()) }
        let request = PracticeJobRequest(
            PracticePlanRequest(sessionId: session, entries: plan, mode: .practice, basis: .topic,
                                maxTotal: PracticeJobRequest.maxTotal), requestId: UUID().uuidString)
        JobReplay.reset(["killed-create", "review-events", "review-read", "left-cancel", "left-read"])
        let ticket = try await api.createJob(request)
        #expect(ticket == PracticeJobTicket(jobId: JobTranscript.jobId("killed-create"), requested: 5))

        let id = JobTranscript.jobId("review-create")
        var arrivals: [Int] = []
        var heartbeats = 0
        // Question 1 and 2 are the kind whose answer code checks.
        var checks: [String] = []
        var first: PracticeJobSnapshot?
        var last: PracticeJobSnapshot?
        for try await event in api.events(id: id, sessionId: session) {
            switch event {
            case .snapshot(let now): first = now
            case .item(let item): arrivals.append(item.index)
            case .checking(let index): checks.append("start \(index)")
            case .checkingDone(let index): checks.append("end \(index)")
            case .heartbeat: heartbeats += 1
            case .done(let now): last = now
            }
        }
        #expect(first == PracticeJobSnapshot(jobId: id, status: .running, requested: 5, items: []))
        #expect(arrivals == [0, 2, 3, 4, 1] && heartbeats == 1)
        #expect(checks == ["start 0", "end 0", "start 1", "end 1"])
        let end = try #require(last)
        #expect(end.status == .done && !end.short && end.items.map(\.index) == [0, 1, 2, 3, 4])
        #expect(try await api.job(id: id, sessionId: session) == end, "the same job, asked for on its own")

        let left = JobTranscript.jobId("left-create")
        try await api.cancelJob(id: left, sessionId: session)
        let stopped = try await api.job(id: left, sessionId: session)
        #expect(stopped.status == .cancelled && stopped.items.count == 1)

        // Another session's job doesn't exist, on every route.
        let other = "{{sid:2}}"
        JobReplay.then("gone-read", "gone-events", "gone-cancel")
        await #expect(throws: PracticeError.jobNotFound) { try await api.job(id: left, sessionId: other) }
        await #expect(throws: PracticeError.jobNotFound) {
            for try await _ in api.events(id: left, sessionId: other) {}
        }
        await #expect(throws: PracticeError.jobNotFound) { try await api.cancelJob(id: left, sessionId: other) }
        #expect(JobReplay.failures.isEmpty, "\(JobReplay.failures)")
    }

    @Test("A review over three topics opens on question 1; the others arrive out of order and take their places; the graded answer is saved")
    func review() async throws {
        JobReplay.reset(["review-create", "review-events"], holding: true)
        let (bank, _) = makeBank()
        let ids = try JobTranscript.skills("review-create").map {
            try #require(bank.ensureSkill($0, on: .saved, origin: .topic))
        }
        // The recorded slots: CHEM CALC MULT CHEM CALC.
        let skills = JobTranscript.skills("review-create")
        let entries = [0, 1, 2, 0, 1].map { StudyPlanEntry(skillId: ids[$0], skill: skills[$0]) }
        let model = StudySessionModel(kind: .quickReview, title: "Review", scope: StudyScope(), feedback: true,
                                      entries: entries, basis: .saved, shelf: .saved, bank: bank,
                                      service: JobReplay.client(), reporting: nil, sessionIdProvider: { "{{sid}}" })
        model.jobPolicy = quick
        let before = bank.data
        let loading = Task { await model.start() }
        await until({ model.phase == .ready }, "question 1")
        #expect(model.states.count == 1 && model.loadingMore && model.expectedTotal == 5)
        #expect(bank.data == before, "a question arrived, nobody answered it")
        JobReplay.release()
        await loading.value
        let made = JobTranscript.tokens(JobTranscript.body("review-read")["items"])
        #expect(tokens(model) == [0, 2, 4, 1, 3].map { made[$0] }, "each under its own topic, as planned")
        #expect(model.shortfall == 0 && model.stalled == nil && bank.data == before)
        #expect(!model.states.contains { $0.isBeingChecked }, "both checks ended")

        JobReplay.then("review-grade")
        model.setTypedAnswer(JobTranscript.answer("review-grade"))
        await model.submit()
        #expect(model.current?.result?.outcome == .correct)
        #expect(model.current?.result?.checked == true && model.current?.result?.steps.count == 5)
        #expect(bank.data.attempts.count == 1 && bank.data.skills.count == 3 && !model.saveFailed)
        #expect(JobReplay.failures.isEmpty, "\(JobReplay.failures)")
    }

    @Test("One question couldn't be written: a set of two, said as it is, never a failure")
    func shortSet() async throws {
        JobReplay.reset(["short-create", "short-events"])
        let (bank, _) = makeBank()
        let skills = JobTranscript.skills("short-create")
        let entries = try [0, 0, 1].map { i in
            StudyPlanEntry(skillId: try #require(bank.ensureSkill(skills[i], on: .saved, origin: .topic)), skill: skills[i])
        }
        let model = StudySessionModel(kind: .quickReview, title: "Review", scope: StudyScope(), feedback: true,
                                      entries: entries, basis: .saved, shelf: .saved, bank: bank,
                                      service: JobReplay.client(), reporting: nil, sessionIdProvider: { "{{sid}}" })
        await model.start()
        #expect(model.phase == .ready && model.stalled == nil)
        #expect(tokens(model) == JobTranscript.tokensAtTheEnd("short-events"))
        #expect(model.states.count == 2 && model.shortfall == 1 && model.expectedTotal == 2)
        #expect(JobReplay.failures.isEmpty, "\(JobReplay.failures)")
    }

    @Test("Practice this: one question, the same way")
    func oneQuestion() async throws {
        JobReplay.reset(["one-create", "one-events"])
        let source = (JobTranscript.step("one-create")?["request"] as? [String: Any])?["source"] as? [String: String]
        let launch = PracticeLaunch(skill: try #require(JobTranscript.skills("one-create").first),
                                    sourceQuestion: source?["q"], source: .practiceThis)
        let model = PracticeSessionModel(launch: launch, service: JobReplay.client(), reporting: nil,
                                         sessionIdProvider: { "{{sid}}" }, results: TransientPracticeResults())
        await model.start()
        #expect(model.phase == .ready)
        #expect([model.current?.item.itemToken] == JobTranscript.tokensAtTheEnd("one-events"))
        // Its end isn't waited for: the question is on screen.
        #expect(JobReplay.failures.isEmpty, "\(JobReplay.failures)")
    }

    @Test("Left on question 1: the job is stopped and the set is what it has; so it is when picked up after a relaunch")
    func leaving() async throws {
        JobReplay.reset(["left-create", "left-events", "left-cancel"])
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        let onDisk = store.loadPending()
        model.leave()
        await loading.value
        await until({ JobReplay.served.last == "left-cancel" }, "the cancel")
        #expect(bank.data.isEmpty && bank.unfinishedSessions.count == 1)

        // The app died before it could note that: it asks once and knows.
        // Then the same with a session that isn't the job's any more (404).
        for (step, session) in [("left-read", "{{sid}}"), ("gone-read", "{{sid:2}}")] {
            store.savePending(onDisk)
            JobReplay.then(step)
            let relaunched = StudyBankModel(store: store, preferences: prefs)
            let (unfinished, shelf) = try #require(relaunched.unfinishedSessions.first)
            let study = launcher(relaunched, session: session)
            study.resume(unfinished, shelf: shelf)
            let resumed = try #require(study.activeSession?.model)
            await resumed.start()
            #expect(resumed.phase == .ready && resumed.states.count == 1 && !resumed.loadingMore, "\(step)")
            #expect(resumed.stalled == nil && relaunched.data.isEmpty, "\(step)")
            #expect(!relaunched.isStillWriting(id: unfinished.id, on: shelf), "\(step)")
        }
        #expect(JobReplay.failures.isEmpty, "\(JobReplay.failures)")
    }

    @Test("The server is killed while it writes the set, and comes back: the whole set arrives, and saved topics and progress are as they were until an answer")
    func serverKilled() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KilledServer-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let (bank, _) = makeBank(store: try SwiftDataStudyBankStore(url: url))
        // Something to lose: a topic, answered once.
        let earlier = StudyLauncher(bank: bank, service: FakePlanService(), reporting: nil, sessionIdProvider: { "s" },
                                    isAvailable: { true })
        earlier.startTopic(calcSkill, origin: .topic)
        let done = try #require(earlier.activeSession?.model)
        await done.start()
        done.select(choiceId: "a")
        await done.submit()
        done.finish()
        let before = bank.data
        let progress = ProgressSummary(data: before)
        #expect(before.skills.count == 1 && before.attempts.count == 1)

        JobReplay.reset(["killed-create", "killed-events", JobReplay.nobody, JobReplay.nobody, "killed-read",
                         "killed-events-after"], holding: true)
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        let first = tokens(model)
        #expect(first.count == 1 && bank.data == before)
        JobReplay.release()   // and the connection drops: the process is gone
        await loading.value

        #expect(tokens(model) == JobTranscript.tokensAtTheEnd("killed-events-after"))
        #expect(model.states.count == 5 && tokens(model).first == first.first, "question 1 is the one on screen")
        #expect(model.phase == .ready && model.index == 0 && !model.loadingMore)
        #expect(model.shortfall == 0 && model.stalled == nil && model.notice == nil, "the student saw no error")
        #expect(bank.data == before && ProgressSummary(data: bank.data) == progress)
        #expect(try SwiftDataStudyBankStore(url: url).load() == before)

        // A question made by the first process, graded by the second.
        JobReplay.then("killed-grade")
        model.setTypedAnswer(JobTranscript.answer("killed-grade"))
        await model.submit()
        #expect(model.current?.result?.outcome == .correct)
        #expect(model.current?.result?.checked == false, "code didn't work this one out")
        #expect(bank.data.attempts.count == 2 && bank.data.skills.count == 2)
        #expect(try SwiftDataStudyBankStore(url: url).load().attempts.count == 2)
        #expect(JobReplay.failures.isEmpty, "\(JobReplay.failures)")
    }
}
