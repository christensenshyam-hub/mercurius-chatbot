import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// R2 fixes pass 1, section 3 item 4: a set is a job on the server. The app
// opens on question 1, the others join it, and a dropped, stalled or closed
// connection never loses the set. The real APIClient runs against a scripted
// server; its 30 s idle limit is 0.4 s here.

/// A practice server whose job streams are scripted, one script for each
/// connection (the last one repeats).
final class PracticeJobServer: URLProtocol, @unchecked Sendable {
    enum Step: Sendable {
        /// The stream's first event: the job as it is.
        case snapshot
        /// Question `index` is written, and sent.
        case item(Int)
        /// Written, and not sent: this connection is already bad.
        case write(Int)
        case heartbeats(Int)
        case wait(TimeInterval)
        case raw(String)
        /// The job ends (`done`, `failed`, `cancelled`), and the stream with it.
        case end(String, error: String? = nil, crisis: Bool = false)
        /// It ends while nobody is connected.
        case endUnseen(String)
        case drop
        /// Nothing more on this connection, not even a close.
        case silence
        /// Wait until the test says so.
        case gate
    }

    static let host = "practice-jobs.test"
    static let jobId = "job_abcdefghijklmnop1234"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var scripts: [[Step]] = []
    nonisolated(unsafe) private static var log: [String] = []
    nonisolated(unsafe) private static var sessions: Set<String> = []
    nonisolated(unsafe) private static var bodies: [Data] = []
    nonisolated(unsafe) private static var written: [Int] = []
    nonisolated(unsafe) private static var state = (status: "running", error: String?.none, crisis: false)
    nonisolated(unsafe) private static var connections = 0
    nonisolated(unsafe) private static var opened = 0
    nonisolated(unsafe) private static var createStatus = 202
    nonisolated(unsafe) private static var questionNames: [Int: String] = [:]
    nonisolated(unsafe) private static var gone = false
    nonisolated(unsafe) private static var gradeHeld = false
    /// More fields of every grade.
    nonisolated(unsafe) private static var gradeFields = ""

    static func grades(with fields: String) { lock.withLock { gradeFields = fields } }

    static func reset(_ scripts: [[Step]], createStatus: Int = 202) {
        lock.withLock {
            self.scripts = scripts
            self.createStatus = createStatus
            log = []; sessions = []; bodies = []; written = []; connections = 0; opened = 0; questionNames = [:]
            state = ("running", nil, false)
            gone = false
            gradeHeld = false
            gradeFields = ""
        }
    }

    /// Grades wait until this is false again.
    static func set(gradeHeld: Bool) { lock.withLock { self.gradeHeld = gradeHeld } }

    /// How the next request for a job is answered.
    static func set(createStatus: Int) { lock.withLock { self.createStatus = createStatus } }

    static var requests: [String] { lock.withLock { log } }
    static func count(_ suffix: String) -> Int { requests.filter { $0.hasSuffix(suffix) }.count }
    static var sessionHeaders: Set<String> { lock.withLock { sessions } }
    static func body(_ i: Int) -> [String: Any] {
        lock.withLock { (try? JSONSerialization.jsonObject(with: bodies[i])) as? [String: Any] ?? [:] }
    }
    static func openGate() { lock.withLock { opened += 1 } }
    /// The job as it is on the server, whatever the app heard.
    static func set(written: [Int], status: String) { lock.withLock { self.written = written; state.status = status } }
    static func name(_ index: Int, _ question: String) { lock.withLock { questionNames[index] = question } }
    static func forget() { lock.withLock { gone = true } }

    static func client() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PracticeJobServer.self]
        return APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(host)")!, requestTimeout: 3,
                                                     practiceJobIdleTimeout: 0.4),
                         sessionIdentity: SessionIdentity(), sessionConfiguration: config, pathSatisfied: { true })
    }

    // MARK: Wire

    private static func item(_ index: Int) -> String {
        let question = questionNames[index] ?? "Question \(index)?"
        return #"{"itemToken":"s1.item-\#(index)","itemId":"item-\#(index)","origin":"practice","index":\#(index),"#
            + #""responseType":"single_choice","question":"\#(question)","genVersion":1,"#
            + #""choices":[{"id":"a","label":"Right"},{"id":"b","label":"Wrong"},{"id":"c","label":"No"}]}"#
    }

    private static func job(type: String? = nil) -> String {
        lock.withLock {
            let head = type.map { #""type":"\#($0)","# } ?? ""
            let items = written.sorted().map(item).joined(separator: ",")
            let error = state.error.map { #"{"code":"\#($0)","message":"Told by the server."}"# } ?? "null"
            return #"{\#(head)"jobId":"\#(jobId)","status":"\#(state.status)","requested":5,"items":[\#(items)],"#
                + #""short":false,"error":\#(error)\#(state.crisis ? #","crisis":true"# : "")}"#
        }
    }

    private static func grade(_ body: Data) -> String {
        let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let results = (root?["submissions"] as? [[String: Any]] ?? []).map { submission -> String in
            let id = submission["submissionId"] as? String ?? ""
            let itemId = (submission["itemToken"] as? String ?? "").dropFirst(3)
            let right = (submission["response"] as? [String: String])?["choiceId"] == "a"
            return #"{"submissionId":"\#(id)","itemId":"\#(itemId)","origin":"practice","status":"graded","#
                + #""correct":\#(right),"solution":"Right","explanation":"Because.","eligible":true\#(lock.withLock { gradeFields })}"#
        }
        return #"{"results":[\#(results.joined(separator: ","))]}"#
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private let stopLock = NSLock()
    private var isStopped = false
    override func stopLoading() { stopLock.withLock { isStopped = true } }

    override func startLoading() {
        guard let url = request.url else { return }
        let body = Self.read(request)
        let (create, gone) = Self.lock.withLock { () -> (Int, Bool) in
            Self.log.append("\(request.httpMethod ?? "") \(url.path)")
            Self.bodies.append(body)
            if let session = request.value(forHTTPHeaderField: "X-Session-Id") { Self.sessions.insert(session) }
            return (Self.createStatus, Self.gone)
        }
        switch url.path {
        case "/api/practice/jobs":
            // A new job starts with nothing written.
            Self.lock.withLock { Self.written = []; Self.state = ("running", nil, false) }
            answer(url, create, create == 202
                   ? #"{"jobId":"\#(Self.jobId)","requested":5,"status":"running"}"# : #"{"error":"nope"}"#)
        case "/api/practice/items":
            let items = Self.lock.withLock { (0..<5).map(Self.item) }
                .map { #"{"planIndex":0,"# + $0.dropFirst() }.joined(separator: ",")
            answer(url, 200, #"{"items":[\#(items)],"short":false}"#)
        case "/api/practice/grade":
            guard Self.lock.withLock({ Self.gradeHeld }) else { return answer(url, 200, Self.grade(body)) }
            Task {
                let deadline = Date().addingTimeInterval(2)
                while Date() < deadline, Self.lock.withLock({ Self.gradeHeld }) {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                self.answer(url, 200, Self.grade(body))
            }
        case "/api/practice/feedback": answer(url, 502, "{}")
        case _ where gone: answer(url, 404, #"{"error":"job_not_found","message":"Gone."}"#)
        case _ where url.path.hasSuffix("/cancel"):
            Self.lock.withLock { if Self.state.status == "running" { Self.state.status = "cancelled" } }
            answer(url, 200, #"{"status":"cancelled"}"#)
        case _ where url.path.hasSuffix("/events"): stream(url)
        default: answer(url, 200, Self.job())
        }
    }

    private func answer(_ url: URL, _ status: Int, _ body: String) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func send(_ json: String) {
        guard !stopLock.withLock({ isStopped }) else { return }
        client?.urlProtocol(self, didLoad: Data("data: \(json)\n\n".utf8))
    }

    private func stream(_ url: URL) {
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let steps: [Step] = Self.lock.withLock {
            defer { Self.connections += 1 }
            return Self.scripts.isEmpty ? [] : Self.scripts[min(Self.connections, Self.scripts.count - 1)]
        }
        Task { await self.play(steps) }
    }

    private func play(_ steps: [Step]) async {
        for step in steps {
            switch step {
            case .snapshot: send(Self.job(type: "snapshot"))
            case .item(let index):
                Self.lock.withLock { Self.written.append(index) }
                send(#"{"type":"item","index":\#(index),"item":\#(Self.lock.withLock { Self.item(index) })}"#)
            case .write(let index): Self.lock.withLock { Self.written.append(index) }
            case .heartbeats(let count):
                for _ in 0..<count {
                    try? await Task.sleep(for: .milliseconds(100))
                    send(#"{"type":"heartbeat"}"#)
                }
            case .wait(let seconds): try? await Task.sleep(for: .seconds(seconds))
            case .raw(let json): send(json)
            case .end(let status, let error, let crisis):
                Self.lock.withLock { Self.state = (status, error, crisis) }
                send(Self.job(type: "done"))
                send("[DONE]")
                client?.urlProtocolDidFinishLoading(self)
                return
            case .endUnseen(let status): Self.lock.withLock { Self.state.status = status }
            case .drop:
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            case .silence: return
            case .gate:
                let deadline = Date().addingTimeInterval(8)
                while Date() < deadline {
                    let open = Self.lock.withLock { () -> Bool in
                        guard Self.opened > 0 else { return false }
                        Self.opened -= 1
                        return true
                    }
                    if open { break }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func read(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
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

private typealias Server = PracticeJobServer

@Suite("A practice set as a job", .serialized)
@MainActor
struct StudyJobSessionTests {

    private func launcher(_ bank: StudyBankModel) -> StudyLauncher {
        StudyLauncher(bank: bank, service: Server.client(), reporting: nil, sessionIdProvider: { "session-jobs" },
                      isAvailable: { true })
    }

    private func quick(_ model: StudySessionModel) {
        model.jobPolicy = PracticeJobPolicy(pauses: [.milliseconds(20), .milliseconds(20), .milliseconds(20)])
    }

    /// Five questions on one topic, loading.
    private func open(_ bank: StudyBankModel, feedback: Bool = true) throws -> (StudySessionModel, Task<Void, Never>) {
        let study = launcher(bank)
        study.startTopic(bioSkill, origin: .topic, feedback: feedback)
        let model = try #require(study.activeSession?.model)
        quick(model)
        return (model, Task { await model.start() })
    }

    private func ids(_ model: StudySessionModel) -> [String] { model.states.map(\.item.itemId) }

    @Test("It opens on question 1; the next ones join it; reaching one that isn't ready is a wait, said once when it ends")
    func opensOnTheFirst() async throws {
        Server.reset([[.snapshot, .item(0), .gate, .item(1), .item(2), .gate, .item(3), .item(4), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        #expect(ids(model) == ["item-0"] && model.loadingMore && model.expectedTotal == 5)
        #expect(model.arrival?.text == "Question 1 is ready.")
        #expect(!model.isWaitingForNext && !model.canAdvance, "still on question 1")

        model.select(choiceId: "a")
        await model.submit()
        #expect(model.isWaitingForNext && !model.isLastQuestion && !model.hasNext)
        model.advance()
        #expect(model.index == 0 && model.phase == .ready, "nothing to go to yet, and no error")
        #expect(model.stalled == nil && model.notice == nil)

        Server.openGate()
        await until({ model.states.count == 3 }, "questions 2 and 3")
        #expect(model.arrival?.text == "Question 2 is ready.", "said once, for the one waited for")
        #expect(model.index == 0, "the student moves on when they choose to")
        model.advance()
        #expect(model.index == 1 && !model.isWaitingForNext)
        Server.openGate()
        await loading.value
        #expect(ids(model) == (0..<5).map { "item-\($0)" })
        #expect(model.arrival?.text == "Question 2 is ready.", "nobody was waiting for the others")
        #expect(!model.loadingMore && model.shortfall == 0)
        #expect(Server.requests.filter { $0.contains("/jobs") }
                == ["POST /api/practice/jobs", "GET /api/practice/jobs/\(Server.jobId)/events"])
        #expect(Server.sessionHeaders == ["session-jobs"])
        #expect((Server.body(0)["plan"] as? [[String: Any]])?.first?["count"] as? Int == 5)
        #expect(bank.data.attempts.count == 1 && bank.data.skills.count == 1)
        #expect(bank.unfinishedSessions.count == 1 && !bank.isStillWriting(id: model.id, on: .saved))
    }

    @Test("The last question is the last one while the server still checks: no wait, and only the checked one says so")
    func checking() async throws {
        Server.reset([[.snapshot, .item(0), .item(1), .item(2), .item(3), .item(4),
                       .raw(#"{"type":"checking","index":1}"#), .gate,
                       .raw(#"{"type":"checking_done","index":1}"#), .gate, .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await until({ model.states.contains(where: \.isBeingChecked) }, "checking")
        #expect(model.states.filter(\.isBeingChecked).map(\.item.itemId) == ["item-1"])
        #expect(!model.loadingMore && model.expectedTotal == 5, "every question is here")
        Server.openGate()
        await until({ !model.states.contains(where: \.isBeingChecked) }, "checked")
        Server.openGate()
        await loading.value
        #expect(model.shortfall == 0 && !bank.isStillWriting(id: model.id, on: .saved))
        #expect(Server.count("/cancel") == 0)
    }

    @Test("Questions out of order take their planned place, but never one before the question on screen")
    func outOfOrder() async throws {
        Server.reset([[.snapshot, .item(0), .item(3), .item(2), .gate, .item(1), .item(4), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await until({ model.states.count == 3 }, "three questions")
        #expect(ids(model) == ["item-0", "item-2", "item-3"])
        model.select(choiceId: "a")
        await model.submit()
        model.advance()
        #expect(model.current?.item.itemId == "item-2")
        Server.openGate()
        await loading.value
        #expect(ids(model) == ["item-0", "item-2", "item-1", "item-3", "item-4"])
        #expect(model.current?.item.itemId == "item-2", "the one on screen stays")
    }

    @Test("A review over several topics files each question under its own")
    func slots() async throws {
        Server.reset([[.snapshot, .item(0), .item(2), .item(1), .end("done")]])
        let (bank, _) = makeBank()
        let plan = [chemSkill, bioSkill, chemSkill].map { skill in
            StudyPlanEntry(skillId: bank.ensureSkill(skill, on: .saved, origin: .topic)!, skill: skill)
        }
        let model = StudySessionModel(kind: .quickReview, title: "Review", scope: StudyScope(), feedback: true,
                                      entries: plan, shelf: .saved, bank: bank, service: Server.client(),
                                      reporting: nil, sessionIdProvider: { "s" })
        await model.start()
        // The job is asked for chemistry ×2, then biology: 0 and 1 are chemistry.
        #expect((Server.body(0)["plan"] as? [[String: Any]])?.compactMap { $0["count"] as? Int } == [2, 1])
        #expect(ids(model) == ["item-0", "item-2", "item-1"])
        let waiting = try #require(bank.pendingSet(id: model.id, on: .saved))
        #expect(waiting.items.map(\.skillId) == plan.map(\.skillId))
    }

    @Test("Dropped, stalled past the idle limit, or closed early: the set goes on where it was",
          arguments: [PracticeJobServer.Step.drop, .silence, .wait(0)])
    func reconnects(_ fault: PracticeJobServer.Step) async throws {
        Server.reset([[.snapshot, .item(0), .item(1), .write(2), fault],
                      [.snapshot, .item(3), .item(4), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(ids(model) == (0..<5).map { "item-\($0)" })
        #expect(model.stalled == nil && model.shortfall == 0 && model.phase == .ready)
        #expect(Server.requests.filter { $0.contains("/jobs") }
                == ["POST /api/practice/jobs", "GET /api/practice/jobs/\(Server.jobId)/events",
                    "GET /api/practice/jobs/\(Server.jobId)", "GET /api/practice/jobs/\(Server.jobId)/events"])
    }

    @Test("Heartbeats alone keep it waiting, on one connection")
    func heartbeats() async throws {
        Server.reset([[.snapshot, .heartbeats(9), .item(0), .heartbeats(9), .item(1), .raw(#"{"type":"news"}"#),
                       .raw(#"{"type":"item","index":2,"item":{"question":""}}"#), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(ids(model) == ["item-0", "item-1"])
        #expect(Server.count("/events") == 1)
        #expect(model.phase == .ready && model.shortfall == 3)
    }

    @Test("A saved question keeps whether its explanation was checked, and its steps; without the field it wasn't",
          arguments: [true, false])
    func keepsChecked(_ checked: Bool) async throws {
        Server.reset([[.snapshot, .item(0), .end("done")]])
        if checked { Server.grades(with: #","checked":true,"steps":["2 × 3 = 6"]"#) }
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.current?.isExplanationChecked == checked)
        let saved = try #require(bank.data.item(id: "item-0"))
        #expect(saved.checked == checked)
        #expect(saved.steps == (checked ? ["2 × 3 = 6"] : []))
    }

    @Test("A shorter set is a shorter set: it ends in its results, never as a failure")
    func shortSet() async throws {
        Server.reset([[.snapshot, .item(0), .item(2), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .ready && model.shortfall == 3 && model.expectedTotal == 2)
        for _ in 0..<2 {
            model.select(choiceId: "a")
            await model.submit()
            model.advance()
        }
        #expect(model.phase == .results && model.results.graded == 2 && model.results.correct == 2)
    }

    @Test("No question at all: what happened, and Try again makes a new job")
    func failed() async throws {
        Server.reset([[.snapshot, .end("failed", error: "api_error")], [.snapshot, .item(0), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .failed(reason: PracticeSessionModel.couldNotWrite, retryable: true))
        #expect(bank.unfinishedSessions.isEmpty && bank.data.isEmpty)
        await model.retryLoad()
        #expect(model.phase == .ready && ids(model) == ["item-0"])
        #expect(Server.count("POST /api/practice/jobs") == 2)
    }

    @Test("The connection doesn't come back: the questions here still work, and Try again goes on with the same job")
    func stalled() async throws {
        // (A moment before the drop, so question 1 is delivered and not lost with it.)
        Server.reset([[.snapshot, .item(0), .wait(0.1), .drop], [.drop], [.drop], [.drop],
                      [.snapshot, .item(1), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .ready && !model.loadingMore)
        #expect(model.stalled == .init(reason: "The connection dropped. Try again.", retryable: true))
        model.select(choiceId: "a")
        await model.submit()
        #expect(model.canAdvance && model.isLastQuestion, "the student can finish here")
        #expect(bank.isStillWriting(id: model.id, on: .saved))
        await model.returnedToForeground()   // or a tap on Try again
        #expect(ids(model) == ["item-0", "item-1"] && model.stalled == nil)
        #expect(Server.count("POST /api/practice/jobs") == 1)
    }

    @Test("A stalled test that is being graded: coming back to the app, or Try again, adds no question to it")
    func stalledTestSubmitted() async throws {
        Server.reset([[.snapshot, .item(0), .wait(0.1), .drop], [.drop], [.drop], [.drop],
                      [.snapshot, .item(1), .item(2), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank, feedback: false)
        await loading.value
        #expect(model.stalled != nil && ids(model) == ["item-0"])
        model.select(choiceId: "a")
        Server.set(gradeHeld: true)
        let submitting = Task { await model.submitTest() }
        await until({ Server.count("/api/practice/grade") == 1 }, "the grade was asked for")
        await model.returnedToForeground()
        await model.retryLoad()
        #expect(ids(model) == ["item-0"], "nothing the student never saw")
        Server.set(gradeHeld: false)
        await submitting.value
        #expect(model.phase == .results && model.session.itemOrder == ["item-0"])
        #expect(model.results.correct == 1 && model.results.ungraded == 0)
    }

    @Test("Cancelled on the server: the set is what it has")
    func cancelledElsewhere() async throws {
        Server.reset([[.snapshot, .item(0), .end("cancelled")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .ready && ids(model) == ["item-0"] && !model.loadingMore)
    }

    @Test("A crisis answer is support, whatever else came with it")
    func crisis() async throws {
        Server.reset([[.snapshot, .item(0), .write(1), .end("done", error: "crisis", crisis: true)]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .support)
        #expect(ids(model) == ["item-0"], "nothing is added under it")
    }

    @Test("Closing the set stops the job; a question that still comes is dropped; what it has can be picked up")
    func leaving() async throws {
        Server.reset([[.snapshot, .item(0), .gate, .item(1), .end("done")]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        model.leave()
        Server.openGate()
        await loading.value
        await until({ Server.count("/cancel") == 1 }, "the cancel")
        #expect(ids(model) == ["item-0"])
        #expect(bank.unfinishedSessions.count == 1 && !bank.isStillWriting(id: model.id, on: .saved))
        model.leave()
        #expect(Server.count("/cancel") == 1)
    }

    @Test("Finish with these questions: the job stops and the set goes on, a test included")
    func stopWriting() async throws {
        Server.reset([[.snapshot, .item(0), .item(1), .gate]])
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank, feedback: false)
        await until({ model.states.count == 2 }, "two questions")
        model.advance()
        #expect(model.isWaitingForNext)
        await model.submitTest()
        #expect(model.phase == .ready, "not while questions are coming")
        model.stopWriting()
        await loading.value
        #expect(!model.loadingMore && model.phase == .ready && model.shortfall == 0)
        model.select(choiceId: "a")
        await model.submitTest()
        #expect(model.phase == .results && model.results.graded == 1)
        await until({ Server.count("/cancel") == 1 }, "the cancel")
        Server.openGate()
    }

    @Test("Delete my data while questions are coming: what arrives after it is dropped, and the job stopped")
    func erased() async throws {
        Server.reset([[.snapshot, .item(0), .gate, .item(1), .end("done")]])
        let store = InMemoryStudyBankStore()
        let (bank, _) = makeBank(store: store)
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        #expect(store.loadPending().first?.job?.id == Server.jobId)
        bank.beginErase()
        bank.eraseAll()
        Server.openGate()
        await loading.value
        #expect(ids(model) == ["item-0"])
        #expect(bank.data.isEmpty && bank.unfinishedSessions.isEmpty && store.loadPending().isEmpty)
        await until({ Server.count("/cancel") == 1 }, "the cancel")
    }

    @Test("A server without jobs (404, 405) is asked the older way", arguments: [404, 405])
    func olderServer(status: Int) async throws {
        Server.reset([], createStatus: status)
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .ready && model.states.count == 5)
        #expect(Server.requests == ["POST /api/practice/jobs", "POST /api/practice/items"])
        #expect(!bank.isStillWriting(id: model.id, on: .saved))
    }

    @Test("On an older server too, Finish with these questions ends the wait, and what comes later is dropped")
    func olderServerStopped() async throws {
        let service = HeldPlanService()
        let (bank, _) = makeBank()
        let entry = StudyPlanEntry(skillId: bank.ensureSkill(bioSkill, on: .saved, origin: .topic)!, skill: bioSkill)
        let model = StudySessionModel(kind: .test, title: "Test", scope: StudyScope(), feedback: false,
                                      entries: Array(repeating: entry, count: 10), shelf: .saved, bank: bank,
                                      service: service, reporting: nil, sessionIdProvider: { "s" })
        let loading = Task { await model.start() }
        await until({ service.isHeld }, "the second request")
        model.goTo(4)
        #expect(model.states.count == 5 && model.isWaitingForNext)
        model.stopWriting()
        #expect(!model.isWaitingForNext && model.phase == .ready)
        service.release()
        await loading.value
        #expect(model.states.count == 5 && model.shortfall == 0)
    }

    @Test("A refused job is that refusal, not a second request")
    func refused() async throws {
        Server.reset([], createStatus: 500)
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .failed(reason: PracticeSessionModel.couldNotWrite, retryable: true))
        #expect(Server.requests == ["POST /api/practice/jobs"])
    }

    @Test("The request for a job fails: one tap on Try again sends the same request again, and the set opens")
    func refusedThenTriedAgain() async throws {
        Server.reset([[.snapshot, .item(0), .end("done")]], createStatus: 502)
        let (bank, _) = makeBank()
        let (model, loading) = try open(bank)
        await loading.value
        #expect(model.phase == .failed(reason: PracticeSessionModel.couldNotWrite, retryable: true))
        Server.set(createStatus: 202)
        await model.retryLoad()
        #expect(model.phase == .ready && ids(model) == ["item-0"])
        #expect(Server.count("POST /api/practice/jobs") == 2)
        let first = try #require(Server.body(0)["requestId"] as? String)
        #expect(Server.body(1)["requestId"] as? String == first, "so a job made by a lost answer is found, not made twice")
    }

    @Test("A question asked before doesn't come back as new")
    func repeats() async throws {
        Server.reset([[.snapshot, .item(0), .item(1), .end("done")]])
        let (bank, _) = makeBank()
        let (_, first) = try open(bank)
        await first.value
        Server.reset([[.snapshot, .item(10), .item(3), .item(4), .end("done")]])
        Server.name(3, "Question 1?")
        let (model, second) = try open(bank)
        await second.value
        #expect(ids(model) == ["item-4"], "10 has no place in the set, 3 repeats")
    }

    // MARK: - The app closed in the middle

    @Test("Killed after question 1: the set picks the job up again, in this order: what came since, then the rest")
    func relaunch() async throws {
        Server.reset([[.snapshot, .item(0), .silence], [.snapshot, .item(3), .item(4), .end("done")]])
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        // The process dies here: nothing more is written by the first model.
        let onDisk = store.loadPending()
        #expect(onDisk.first?.job?.slots.map(\.position) == [0, 1, 2, 3, 4])
        model.leave()
        await loading.value
        await until({ Server.count("/cancel") == 1 }, "the first model's own end")
        store.savePending(onDisk)
        Server.set(written: [0, 1, 2], status: "running")

        let relaunched = StudyBankModel(store: store, preferences: prefs)
        let (session, shelf) = try #require(relaunched.unfinishedSessions.first)
        #expect(StudyView.resumeLine(session, stillWriting: relaunched.isStillWriting(id: session.id, on: shelf))
                == "Question 1 of 5")
        let study = launcher(relaunched)
        study.resume(session, shelf: shelf)
        let resumed = try #require(study.activeSession?.model)
        await resumed.start()
        #expect(ids(resumed) == (0..<5).map { "item-\($0)" })
        #expect(resumed.phase == .ready && resumed.index == 0 && !resumed.loadingMore)
        #expect(Server.count("POST /api/practice/jobs") == 1, "no question is written twice")
        #expect(!relaunched.isStillWriting(id: session.id, on: shelf))
        #expect(relaunched.data.isEmpty, "still nobody has answered")
    }

    @Test("Killed before question 1: the set is there to open, and finds its questions; a day later it is gone")
    func relaunchBeforeTheFirst() async throws {
        Server.reset([[.snapshot, .silence], [.snapshot, .item(1), .end("done")]])
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let (model, loading) = try open(bank)
        await until({ !store.loadPending().isEmpty }, "the job's id")
        let onDisk = store.loadPending()
        #expect(bank.data.isEmpty)
        model.leave()
        await loading.value
        #expect(store.loadPending().isEmpty, "closed by the student with nothing in it: nothing to keep")

        await until({ Server.count("/cancel") == 1 }, "the first model's own end")
        Server.set(written: [0], status: "running")
        store.savePending(onDisk)
        var relaunched = StudyBankModel(store: store, preferences: prefs)
        let (session, shelf) = try #require(relaunched.unfinishedSessions.first)
        #expect(StudyView.resumeLine(session, stillWriting: true) == StudyCopy.notStarted)
        let study = launcher(relaunched)
        study.resume(session, shelf: shelf)
        let resumed = try #require(study.activeSession?.model)
        await resumed.start()
        #expect(ids(resumed) == ["item-0", "item-1"] && resumed.phase == .ready)

        // Picked up too late: the server has forgotten the job.
        store.savePending(onDisk)
        Server.forget()
        relaunched = StudyBankModel(store: store, preferences: prefs)
        let late = launcher(relaunched)
        late.resume(session, shelf: shelf)
        let gone = try #require(late.activeSession?.model)
        await gone.start()
        #expect(gone.phase == .failed(reason: PracticeSessionModel.questionsGone, retryable: true))
        #expect(relaunched.unfinishedSessions.isEmpty)
        Server.reset([[.snapshot, .item(0), .end("done")]])
        await gone.retryLoad()
        #expect(gone.phase == .ready && ids(gone) == ["item-0"])
        #expect((Server.body(0)["plan"] as? [[String: Any]])?.first?["count"] as? Int == 5,
                "Try again asks for the whole set, as planned")
        var old = onDisk
        old[0].session.createdAt = Date().addingTimeInterval(-PendingPracticeJob.maxAge - 60)
        store.savePending(old)
        #expect(StudyBankModel(store: store, preferences: prefs).unfinishedSessions.isEmpty)
    }

    @Test("Killed after an answer: the answer is saved, the rest still comes, and nothing is asked again")
    func relaunchAfterAnAnswer() async throws {
        Server.reset([[.snapshot, .item(0), .silence]])
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        let (model, loading) = try open(bank)
        await until({ model.phase == .ready }, "question 1")
        model.select(choiceId: "a")
        await model.submit()
        let onDisk = store.loadPending()
        #expect(onDisk.first?.job != nil && store.load().attempts.count == 1)
        model.leave()
        await loading.value
        await until({ Server.count("/cancel") == 1 }, "the first model's own end")
        store.savePending(onDisk)
        Server.set(written: [0, 1, 2], status: "done")

        let relaunched = StudyBankModel(store: store, preferences: prefs)
        #expect(relaunched.unfinishedSessions.count == 1)
        let (session, shelf) = try #require(relaunched.unfinishedSessions.first)
        let study = launcher(relaunched)
        study.resume(session, shelf: shelf)
        let resumed = try #require(study.activeSession?.model)
        await resumed.start()
        #expect(ids(resumed) == ["item-0", "item-1", "item-2"])
        #expect(resumed.index == 1 && resumed.phase == .ready, "on the first question not answered")
        resumed.select(choiceId: "a")
        await resumed.submit()
        #expect(relaunched.data.attempts.count == 2 && relaunched.data.items.count == 3)
        #expect(relaunched.data.skills.count == 1)
    }
}

/// A server without jobs that takes its time over the second five questions.
private final class HeldPlanService: PracticePlanServing, @unchecked Sendable {
    private let inner = FakePlanService()
    private let lock = NSLock()
    private var held: CheckedContinuation<Void, Never>?
    private var calls = 0

    var isHeld: Bool { lock.withLock { held != nil } }
    func release() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { held = nil }
            return held
        }
        waiting?.resume()
    }

    func practicePlan(_ request: PracticePlanRequest) async throws -> PracticePlanResponse {
        let call = lock.withLock { () -> Int in
            calls += 1
            return calls
        }
        if call > 1 {
            await withCheckedContinuation { continuation in lock.withLock { held = continuation } }
        }
        return try await inner.practicePlan(request)
    }

    func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse {
        try await inner.practiceItems(request)
    }

    func gradePractice(sessionId: String, submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult] {
        try await inner.gradePractice(sessionId: sessionId, submissions: submissions)
    }

    func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int,
                          token: String?, reply: PracticeAnswer?) async throws -> PracticeFeedback? {
        try await inner.practiceFeedback(sessionId: sessionId, itemToken: itemToken, response: response, turn: turn,
                                         token: token, reply: reply)
    }
}

/// The spec's done-when, through the job: a practice request killed while its
/// questions are being written changes nothing saved.
@Suite("Saving: a practice job killed mid-generation", .serialized)
@MainActor
struct KilledPracticeJobTests {
    enum Kill: String, CaseIterable, Sendable {
        case closedBeforeTheFirst, closedAfterTheFirst, droppedBeforeTheFirst, droppedAfterTheFirst, failed
    }

    @Test("Saved topics, items, attempts and sessions are exactly as before, in memory and on disk",
          arguments: Kill.allCases, [bioSkill, chemSkill])
    func nothingChanges(kill: Kill, skill: CoachSkill) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KilledJob-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let (bank, _) = makeBank(store: try SwiftDataStudyBankStore(url: url))
        bank.recordEncounter(skill: calcSkill, conversationId: UUID(), messageId: UUID())
        let earlier = StudyLauncher(bank: bank, service: FakePlanService(), reporting: nil, sessionIdProvider: { "s" },
                                    isAvailable: { true })
        earlier.startTopic(chemSkill, origin: .topic)
        let done = try #require(earlier.activeSession?.model)
        await done.start()
        done.select(choiceId: "a")
        await done.submit()
        done.finish()
        let before = bank.data
        let progress = ProgressSummary(data: before)
        #expect(before.skills.count == 2 && before.attempts.count == 1 && before.items.count == 5)

        let opening: [Server.Step] = switch kill {
        case .closedBeforeTheFirst: [.snapshot, .silence]
        case .closedAfterTheFirst: [.snapshot, .item(0), .silence]
        case .droppedBeforeTheFirst: [.snapshot, .drop]
        case .droppedAfterTheFirst: [.snapshot, .item(0), .drop]
        case .failed: [.snapshot, .end("failed", error: "timeout")]
        }
        Server.reset([opening, [.drop]])
        let study = StudyLauncher(bank: bank, service: Server.client(), reporting: nil, sessionIdProvider: { "s" },
                                  isAvailable: { true })
        study.startTopic(skill, origin: .topic)
        let model = try #require(study.activeSession?.model)
        model.jobPolicy = PracticeJobPolicy(pauses: [.milliseconds(10), .milliseconds(10)])
        let loading = Task { await model.start() }
        switch kill {
        case .closedBeforeTheFirst, .closedAfterTheFirst:
            await until({ Server.count("/events") == 1 }, "the stream")
            if kill == .closedAfterTheFirst { await until({ model.phase == .ready }, "question 1") }
            loading.cancel()
        default: break
        }
        await loading.value

        #expect(bank.data == before)
        #expect(bank.transient.isEmpty)
        #expect(ProgressSummary(data: bank.data) == progress)
        #expect(try SwiftDataStudyBankStore(url: url).load() == before)
        // Closed for good, an empty set leaves nothing to pick up either.
        model.leave()
        #expect(bank.unfinishedSessions.count == (model.states.isEmpty ? 0 : 1))
        #expect(bank.data == before)
    }
}
