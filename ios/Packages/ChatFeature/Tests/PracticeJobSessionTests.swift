import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// R2 fixes pass 1, section 3 item 4: "Practice this" asks for its one
// question as a job. The stream itself is tested in NetworkingKit
// (`PracticeJobTests`) and on whole sets in StudyFeature.

private let skill = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                               objective: "Find product yield from the starting amounts of two reactants.")

/// A job service: each stream takes the next script, and the last one stays.
private final class StubJobService: PracticeJobService, @unchecked Sendable {
    enum Script: Sendable {
        case events([PracticeJobEvent])
        case fails(APIError)
        /// Open until the app closes it.
        case hangs
        /// These, then open until the test ends it.
        case live([PracticeJobEvent])
    }

    private let lock = NSLock()
    private var log: [String] = []
    private var made: [PracticeJobRequest] = []
    private var scripts: [Script]
    let supported: Bool

    init(_ scripts: [Script], supported: Bool = true) {
        self.scripts = scripts
        self.supported = supported
    }

    private var stream: AsyncThrowingStream<PracticeJobEvent, Error>.Continuation?
    func send(_ event: PracticeJobEvent) { _ = lock.withLock { stream }?.yield(event) }
    func end() { lock.withLock { stream }?.finish() }

    var calls: [String] { lock.withLock { log } }
    var requests: [PracticeJobRequest] { lock.withLock { made } }

    func createJob(_ request: PracticeJobRequest) async throws -> PracticeJobTicket {
        let count = lock.withLock { () -> Int in
            log.append("create")
            made.append(request)
            return made.count
        }
        guard supported else { throw PracticeError.jobsUnsupported }
        return PracticeJobTicket(jobId: "job-\(count)", requested: 1)
    }

    func job(id: String, sessionId: String) async throws -> PracticeJobSnapshot {
        lock.withLock { log.append("look \(id)") }
        return snapshot(.running, [], id: id)
    }

    func events(id: String, sessionId: String) -> AsyncThrowingStream<PracticeJobEvent, Error> {
        let script = lock.withLock { () -> Script in
            log.append("events \(id)")
            return scripts.count > 1 ? scripts.removeFirst() : scripts[0]
        }
        return AsyncThrowingStream { continuation in
            switch script {
            case .events(let events):
                for event in events { continuation.yield(event) }
                continuation.finish()
            case .fails(let error): continuation.finish(throwing: error)
            case .hangs: break
            case .live(let events):
                events.forEach { continuation.yield($0) }
                lock.withLock { stream = continuation }
            }
        }
    }

    func cancelJob(id: String, sessionId: String) async throws {
        lock.withLock { log.append("cancel \(id)") }
    }

    func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse {
        lock.withLock { log.append("items") }
        return PracticeItemsResponse(items: [item(9)], short: false)
    }

    func gradePractice(sessionId: String, submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult] { [] }

    func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int,
                          token: String?, reply: PracticeAnswer?) async throws -> PracticeFeedback? { nil }
}

private func item(_ index: Int) -> PracticeItem {
    PracticeItem(itemToken: "sealed-\(index)", itemId: "i\(index)", origin: "practice", responseType: .singleChoice,
                 question: "Question \(index)?",
                 choices: [CoachChoice(id: "a", label: "3 mol"), CoachChoice(id: "b", label: "4 mol"),
                           CoachChoice(id: "c", label: "6 mol")])
}

private func snapshot(_ status: PracticeJobStatus, _ indexes: [Int], id: String = "job-1", code: String? = nil,
                      crisis: Bool = false) -> PracticeJobSnapshot {
    PracticeJobSnapshot(jobId: id, status: status, requested: 1,
                        items: indexes.map { PracticeJobItem(index: 0, item: item($0)) },
                        short: indexes.isEmpty,
                        failure: code.map { PracticeJobSnapshot.Failure(code: $0, message: "Told by the server.") },
                        crisis: crisis)
}

@MainActor
private final class Results: PracticeResultRecording {
    let inner = TransientPracticeResults()
    var isCurrent = true
    var savesResults: Bool { inner.savesResults }
    func record(_ attempt: PracticeAttempt) { inner.record(attempt) }
    func exclude(itemId: String) { inner.exclude(itemId: itemId) }
}

@Suite("Practice: one question as a job")
@MainActor
struct PracticeJobSessionTests {

    private func makeModel(_ service: StubJobService, results: PracticeResultRecording? = nil) -> PracticeSessionModel {
        let model = PracticeSessionModel(launch: PracticeLaunch(skill: skill, sourceQuestion: "Why?", source: .practiceThis),
                                         service: service, reporting: nil, sessionIdProvider: { "session-practice" },
                                         results: results ?? TransientPracticeResults())
        model.jobPolicy = PracticeJobPolicy(pauses: [.milliseconds(5), .milliseconds(5)])
        return model
    }

    private func until(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(condition())
    }

    @Test("The question is on screen as soon as it comes, and said once")
    func opens() async {
        let service = StubJobService([.events([.snapshot(snapshot(.running, [])), .heartbeat,
                                               .item(PracticeJobItem(index: 0, item: item(1)))])])
        let model = makeModel(service)
        await model.start()
        #expect(model.phase == .ready && model.current?.item.itemId == "i1")
        #expect(model.arrival == PracticeArrival(itemId: "i1", text: "Your question is ready."))
        #expect(service.calls == ["create", "events job-1"])
        #expect(service.requests[0].skill?.skill == "Limiting reactants" && service.requests[0].source?.q == "Why?")
    }

    @Test("A dropped stream is picked up; one that stays down is an honest failure, and Try again is the same job")
    func drops() async {
        let ready = StubJobService.Script.events([.snapshot(snapshot(.done, [1]))])
        let service = StubJobService([.fails(.connectionLost), ready])
        let model = makeModel(service)
        await model.start()
        #expect(model.phase == .ready)
        #expect(service.calls == ["create", "events job-1", "look job-1", "events job-1"])

        let down = StubJobService([.fails(.connectionLost), .fails(.connectionLost), .fails(.connectionLost), ready])
        let second = makeModel(down)
        await second.start()
        #expect(second.phase == .failed(reason: "The connection dropped. Try again.", retryable: true))
        await second.retry()
        #expect(second.phase == .ready)
        #expect(down.requests.count == 1)
    }

    @Test("A failure on the server says what happened, never \"The server hit an error\"; Try again is a new job")
    func failures() async {
        let service = StubJobService([.events([.done(snapshot(.failed, [], code: "api_error"))]),
                                      .events([.done(snapshot(.done, [2]))])])
        let model = makeModel(service)
        await model.start()
        #expect(model.phase == .failed(reason: "Merc couldn't write a question just now. Try again.", retryable: true))
        await model.retry()
        #expect(model.phase == .ready && model.current?.item.itemId == "i2")
        #expect(Set(service.requests.map(\.requestId)).count == 2)
        for error: Error in [APIError.server(status: 500), APIError.decoding(underlying: "x"),
                             APIError.unknown(underlying: "HTTP 418"), PracticeError.jobNotFound] {
            guard case .failed(let reason, let retryable) = PracticeSessionModel.failure(for: error) else {
                Issue.record("a failure")
                continue
            }
            #expect(!reason.lowercased().contains("server") && retryable)
        }
    }

    @Test("A crisis answer is support, not a question")
    func crisis() async {
        let service = StubJobService([.events([.done(snapshot(.done, [1], code: "crisis", crisis: true))])])
        let model = makeModel(service)
        await model.start()
        #expect(model.phase == .support && model.current == nil)
    }

    @Test("Closing the screen stops the job, whether the view goes away or its task is cancelled")
    func leaving() async {
        for cancelsTask in [true, false] {
            let service = StubJobService([.hangs])
            let model = makeModel(service)
            let loading = Task { await model.start() }
            await until { service.calls.contains("events job-1") }
            if cancelsTask { loading.cancel() } else { model.leave() }
            await loading.value
            await until { service.calls.contains("cancel job-1") }
            #expect(model.current == nil && model.phase != .ready)
        }
    }

    @Test("After Delete my data, a question still on its way is dropped and its job stopped")
    func erased() async {
        let results = Results()
        results.isCurrent = false
        let service = StubJobService([.events([.snapshot(snapshot(.running, [1]))])])
        let model = makeModel(service, results: results)
        await model.start()
        #expect(model.current == nil && model.phase != .ready)
        await until { service.calls.contains("cancel job-1") }
    }

    @Test("The question opens at once; it says Merc is checking only while the server is")
    func checking() async {
        let service = StubJobService([.live([.snapshot(snapshot(.running, [])),
                                             .item(PracticeJobItem(index: 0, item: item(1)))])])
        let model = makeModel(service)
        await model.start()
        #expect(model.phase == .ready && model.current?.isBeingChecked == false)
        service.send(.checking(0))
        await until { model.current?.isBeingChecked == true }
        service.send(.checkingDone(0))
        await until { model.current?.isBeingChecked == false }
        service.send(.checking(0))
        await until { model.current?.isBeingChecked == true }
        service.end()   // a dropped stream: nothing is known to be checked any more
        await until { model.current?.isBeingChecked == false }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.phase == .ready && service.calls == ["create", "events job-1"], "nothing left to go back for")
    }

    @Test("Leaving a question that is being checked stops listening, not the check")
    func leavingWhileChecked() async {
        let service = StubJobService([.live([.item(PracticeJobItem(index: 0, item: item(1))), .checking(0)])])
        let model = makeModel(service)
        await model.start()
        await until { model.current?.isBeingChecked == true }
        model.leave()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(service.calls == ["create", "events job-1"])
    }

    @Test("A server without jobs is asked the older way")
    func olderServer() async {
        let service = StubJobService([.hangs], supported: false)
        let model = makeModel(service)
        await model.start()
        #expect(model.phase == .ready && model.current?.item.itemId == "i9")
        #expect(service.calls == ["create", "items"])
    }
}
