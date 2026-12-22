import Testing
import Foundation
@testable import NetworkingKit

// R2 fixes pass 1: practice as a job (docs/r2-fixes/CONTRACT-PASS1.md
// section 4). The wire form, lenient decoding, the stream's own limits, and
// `PracticeJobRun` picking a job up again. Times are scaled down: production's
// 30 s idle limit is 0.4 s here.

private let sid = "sess_abcdef1234567890"
private let jobId = "job_0123456789abcdefABCDEF-x"
private let skill = CoachSkill(subject: "Biology", topic: "Cells", skill: "Cell organelles",
                               objective: "Match an organelle to its job.")

private func itemJSON(_ index: Int, type: String = "single_choice", withIndex: Bool = true) -> String {
    let place = withIndex ? #","index":\#(index),"planIndex":0"# : ""
    return #"{"itemToken":"s1.i\#(index)","itemId":"i\#(index)","origin":"practice","responseType":"\#(type)","#
        + #""question":"Question \#(index)?","choices":[{"id":"a","label":"A"},{"id":"b","label":"B"},"#
        + #"{"id":"c","label":"C"}],"genVersion":1\#(place)}"#
}

private func jobJSON(_ status: String, _ items: [Int], type: String? = nil, extra: String = "") -> String {
    let head = type.map { #""type":"\#($0)","# } ?? ""
    return #"{\#(head)"jobId":"\#(jobId)","status":"\#(status)","requested":5,"items":["#
        + items.map { itemJSON($0) }.joined(separator: ",") + #"],"short":false,"error":null\#(extra)}"#
}

private func frame(_ json: String) -> String { "data: \(json)\n\n" }
private func itemFrame(_ index: Int) -> String {
    frame(#"{"type":"item","index":\#(index),"item":\#(itemJSON(index))}"#)
}
private let heartbeat = frame(#"{"type":"heartbeat"}"#)

private func makeClient(idle: TimeInterval = 0.4) -> APIClient {
    APIClient(environment: APIEnvironment(baseURL: URL(string: "https://stub.mercurius.test")!, requestTimeout: 2,
                                          streamingTimeout: 5, practiceJobIdleTimeout: idle),
              sessionIdentity: SessionIdentity(), sessionConfiguration: stubbedSessionConfiguration(),
              pathSatisfied: { true })
}

private func request(count: Int = 5) -> PracticeJobRequest {
    PracticeJobRequest(PracticePlanRequest(sessionId: sid, entries: [(skill: skill, count: count, avoid: ["Seen?"])],
                                           mode: .practice, basis: .topic, maxTotal: PracticeJobRequest.maxTotal),
                       requestId: "request-0001")
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var requests: [URLRequest] = []
    @discardableResult
    func add(_ request: URLRequest) -> Int {
        lock.withLock {
            requests.append(request)
            lines.append("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
            return lines.filter { $0 == lines.last }.count
        }
    }
    var all: [String] { lock.withLock { lines } }
    var sent: [URLRequest] { lock.withLock { requests } }
    func count(_ suffix: String) -> Int { all.filter { $0.hasSuffix(suffix) }.count }
}

private let created = #"{"jobId":"\#(jobId)","requested":5,"status":"running"}"#
private func json(_ body: String, status: Int = 200) -> StubURLProtocol.Mode {
    .response(status: status, headers: ["Content-Type": "application/json"], data: Data(body.utf8))
}

@Suite("Practice job: lenient decoding")
struct PracticeJobDecodingTests {
    private func job(_ json: String) throws -> PracticeJobSnapshot? {
        PracticeFrames.job(try JSONDecoder().decode(PracticeFrames.RawJob.self, from: Data(json.utf8)))
    }

    @Test("One bad question drops that question, never the set; the rest are in order")
    func badItems() throws {
        let body = #"{"jobId":"j","status":"done","requested":"five","short":"x","error":7,"items":["#
            + [itemJSON(3), #"{"index":1,"question":4}"#, "null", itemJSON(2, type: "essay"), itemJSON(4, withIndex: false),
               itemJSON(0), itemJSON(0)].joined(separator: ",") + "]}"
        let snapshot = try #require(try job(body))
        #expect(snapshot.items.map(\.index) == [0, 3])
        #expect(snapshot.status == .done && !snapshot.short && snapshot.failure == nil && !snapshot.crisis)
    }

    @Test("Events: an unknown type, [DONE] and an unreadable one are skipped; an unreadable last status still ends it")
    func events() {
        #expect(PracticeFrames.jobEvent(#"{"type":"progress","percent":40}"#) == nil)
        #expect(PracticeFrames.jobEvent("[DONE]") == nil)
        #expect(PracticeFrames.jobEvent("not json") == nil)
        #expect(PracticeFrames.jobEvent(#"{"type":"item","index":1,"item":{"question":3}}"#) == nil)
        #expect(PracticeFrames.jobEvent(#"{"type":"heartbeat"}"#) == .heartbeat)
        let bare = #"{"type":"item","index":2,"item":\#(itemJSON(2, withIndex: false))}"#
        if case .item(let item)? = PracticeFrames.jobEvent(bare) {
            #expect(item.index == 2 && item.item.itemId == "i2")
        } else {
            Issue.record("the event's own index is enough")
        }
        #expect(PracticeFrames.jobEvent(jobJSON("resting", [0], type: "snapshot")) == nil)
        if case .done(let end)? = PracticeFrames.jobEvent(jobJSON("resting", [0], type: "done")) {
            #expect(end.status == .done && end.items.count == 1)
        } else {
            Issue.record("the last event ends the job")
        }
    }

    @Test("A job with no question says why, as /api/practice/items does")
    func failures() throws {
        func error(_ code: String, _ message: String = "Why.") throws -> Error {
            let body = #"{"jobId":"j","status":"failed","requested":1,"items":[],"short":true,"#
                + #""error":{"code":"\#(code)","message":"\#(message)"}}"#
            return try #require(try job(body)).error
        }
        #expect(try error("timeout") as? PracticeError == .timedOut(message: "Why."))
        #expect(try error("cannot_generate") as? PracticeError == .cannotGenerate(message: "Why."))
        #expect(try error("invalid_result") as? PracticeError == .invalidResult(message: "Why."))
        #expect(try error("api_error") as? APIError == .server(status: 502))
        #expect(try error("daily_limit") as? APIError == .quotaExceeded(message: "Why.", retryAfter: nil))
        #expect(try error("spend_cap") as? APIError
                == .serviceUnavailable(code: "spend_cap", message: "Why.", retryAfter: nil))
        #expect(try error("something_new") as? PracticeError == .invalidResult(message: "Why."))
        #expect(try error("crisis") as? APIError == .crisisSupport(message: "Why."))
        let crisis = try #require(try job(jobJSON("done", [0], extra: #","crisis":true"#)))
        #expect(crisis.crisis)
        if case APIError.crisisSupport = crisis.error {} else { Issue.record("crisis comes first") }
    }
}

extension APIClientEndToEndTests {

    @Test("Practice job: the session id goes in the header only, on all four routes")
    func jobRequests() async throws {
        let log = Log()
        StubURLProtocol.handler = { request in
            log.add(request)
            let path = request.url?.path ?? ""
            if path.hasSuffix("/events") {
                return .stream { stub in
                    stub.yield(frame(jobJSON("done", [0], type: "snapshot")))
                    stub.finish()
                }
            }
            if path.hasSuffix("/cancel") { return json(#"{"status":"cancelled"}"#) }
            return path.hasSuffix("/jobs") ? json(created, status: 202) : json(jobJSON("running", [0]))
        }
        let client = makeClient()
        let ticket = try await client.createJob(request())
        #expect(ticket == PracticeJobTicket(jobId: jobId, requested: 5))
        #expect(try await client.job(id: jobId, sessionId: sid).items.count == 1)
        for try await _ in client.events(id: jobId, sessionId: sid) {}
        try await client.cancelJob(id: jobId, sessionId: sid)
        #expect(log.all == ["POST /api/practice/jobs", "GET /api/practice/jobs/\(jobId)",
                            "GET /api/practice/jobs/\(jobId)/events", "POST /api/practice/jobs/\(jobId)/cancel"])
        for sent in log.sent {
            #expect(sent.value(forHTTPHeaderField: "X-Session-Id") == sid)
            #expect(sent.url?.absoluteString.contains(sid) == false)
            #expect(!String(decoding: sent.bodyData(), as: UTF8.self).contains(sid))
        }
        let body = try #require(try JSONSerialization.jsonObject(with: log.sent[0].bodyData()) as? [String: Any])
        #expect(Set(body.keys) == ["plan", "mode", "basis", "requestId"])
        #expect(body["requestId"] as? String == "request-0001")
        // One skill: the one-item form, with the question it came from.
        let one = PracticeJobRequest(PracticeItemsRequest(sessionId: sid, skill: skill, sourceQuestion: "Why?"),
                                     requestId: "request-0002")
        let single = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(one)) as? [String: Any])
        #expect(Set(single.keys) == ["skill", "count", "mode", "source", "requestId"])
        // An id that isn't the server's never becomes a path.
        await #expect(throws: PracticeError.jobNotFound) { _ = try await client.job(id: "../me", sessionId: sid) }
        #expect(log.all.count == 4)
    }

    @Test("Practice job: a whole test is one job of ten")
    func jobOfTen() throws {
        #expect(request(count: 10).plan?.map(\.count) == [10])
        #expect(PracticePlanRequest(sessionId: sid, entries: [(skill: skill, count: 10, avoid: [])], mode: .test)
            .plan.map(\.count) == [5], "the items route still takes five")
    }

    @Test("Practice job: 404 and 405 on create mean no jobs here; a refusal is the shared one; a 404 later is a job gone",
          arguments: [404, 405])
    func jobErrors(status: Int) async throws {
        StubURLProtocol.handler = { _ in json("<html>Cannot POST</html>", status: status) }
        let client = makeClient()
        await #expect(throws: PracticeError.jobsUnsupported) { _ = try await client.createJob(request()) }
        StubURLProtocol.handler = { _ in json(#"{"error":"job_not_found","message":"Gone."}"#, status: 404) }
        await #expect(throws: PracticeError.jobNotFound) { _ = try await client.job(id: jobId, sessionId: sid) }
        await #expect(throws: PracticeError.jobNotFound) {
            for try await _ in client.events(id: jobId, sessionId: sid) {}
        }
        StubURLProtocol.handler = { _ in json(#"{"error":"crisis","crisis":true,"message":"Support."}"#, status: 503) }
        await #expect(throws: APIError.crisisSupport(message: "Support.")) { _ = try await client.createJob(request()) }
    }

    @Test("Practice job stream: its own session, 30 s without a byte and 150 s in all; the chat's limits are unchanged")
    func jobStreamLimits() {
        let client = APIClient(environment: .production, sessionConfiguration: stubbedSessionConfiguration())
        let config = client.practiceJobSession.configuration
        #expect(config.timeoutIntervalForRequest == 30)
        #expect(config.timeoutIntervalForResource == 150)
        #expect(client.practiceJobSession !== client.streamSession)
        #expect(client.streamSession.configuration.timeoutIntervalForRequest == 60)
        #expect(client.streamSession.configuration.timeoutIntervalForResource == 240)
    }

    @Test("Practice job stream: questions arrive as they are written; heartbeats keep a quiet stream open past the idle limit")
    func jobStreamHeartbeats() async throws {
        StubURLProtocol.handler = { _ in
            .stream { stub in
                stub.yield(frame(jobJSON("running", [], type: "snapshot")))
                for _ in 0..<8 {   // twice the idle limit with nothing new
                    try? await Task.sleep(for: .milliseconds(100))
                    stub.yield(heartbeat)
                }
                stub.yield(itemFrame(0))
                stub.yield(frame(jobJSON("done", [0], type: "done")) + "data: [DONE]\n\n")
                stub.finish()
            }
        }
        var events: [PracticeJobEvent] = []
        for try await event in makeClient().events(id: jobId, sessionId: sid) { events.append(event) }
        #expect(events.filter { $0 == .heartbeat }.count == 8)
        #expect(events.count == 11)
        if case .done? = events.last {} else { Issue.record("the last event is the end") }
    }

    // MARK: - PracticeJobRun

    @MainActor
    private func follow(_ run: PracticeJobRun) async throws -> (seen: [Int], end: PracticeJobSnapshot?) {
        let seen = Seen()
        let end = try await run.follow { items in
            for item in items where !seen.indexes.contains(item.index) { seen.indexes.append(item.index) }
            return true
        }
        return (seen.indexes, end)
    }

    @MainActor
    private func makeRun(pauses: [Duration] = [.milliseconds(20), .milliseconds(20), .milliseconds(20)])
        async throws -> PracticeJobRun {
        let run = PracticeJobRun(service: makeClient(), request: request(), policy: PracticeJobPolicy(pauses: pauses))
        try await run.open()
        return run
    }

    @Test("Practice job run: a stream that stalls past the idle limit is replaced: snapshot, then the stream again")
    @MainActor
    func runSurvivesAStall() async throws {
        let log = Log()
        StubURLProtocol.handler = { request in
            let nth = log.add(request)
            let path = request.url?.path ?? ""
            if path.hasSuffix("/jobs") { return json(created, status: 202) }
            guard path.hasSuffix("/events") else { return json(jobJSON("running", [0, 1])) }
            return .stream { stub in
                if nth == 1 {
                    stub.yield(frame(jobJSON("running", [0], type: "snapshot")))
                    return   // silence
                }
                stub.yield(frame(jobJSON("running", [0, 1], type: "snapshot")))
                stub.yield(itemFrame(2))
                stub.yield(frame(jobJSON("done", [0, 1, 2], type: "done")))
                stub.finish()
            }
        }
        let run = try await makeRun()
        let (seen, end) = try await follow(run)
        #expect(seen == [0, 1, 2])
        #expect(end?.status == .done && run.isOver)
        #expect(log.all.dropFirst() == ["GET /api/practice/jobs/\(jobId)/events", "GET /api/practice/jobs/\(jobId)",
                                        "GET /api/practice/jobs/\(jobId)/events"])
    }

    @Test("Practice job run: with the connection gone it gives up after a few tries, and can go on later with the same job")
    @MainActor
    func runIsBounded() async throws {
        let log = Log()
        let back = Flag()
        StubURLProtocol.handler = { request in
            log.add(request)
            if request.url?.path.hasSuffix("/jobs") == true { return json(created, status: 202) }
            return back.isSet ? json(jobJSON("done", [0, 1])) : .urlError(.networkConnectionLost)
        }
        let run = try await makeRun()
        await #expect(throws: APIError.connectionLost) { _ = try await self.follow(run) }
        #expect(log.all.count == 1 + 4, "one job; the stream, then three more looks")
        #expect(!run.isOver)
        back.set()
        let (seen, end) = try await follow(run)
        #expect(seen == [0, 1] && end?.status == .done)
        #expect(log.count("/jobs") == 1)
    }

    @Test("Practice job run: back in the app, it asks for the job at once instead of waiting on the old connection")
    @MainActor
    func runWakes() async throws {
        let log = Log()
        StubURLProtocol.handler = { request in
            log.add(request)
            let path = request.url?.path ?? ""
            if path.hasSuffix("/jobs") { return json(created, status: 202) }
            guard path.hasSuffix("/events") else { return json(jobJSON("done", [0, 1, 2, 3, 4])) }
            return .stream { stub in
                for _ in 0..<100 {
                    stub.yield(heartbeat)
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        let run = try await makeRun()
        let following = Task { try await self.follow(run) }
        while log.count("/events") == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        let started = ContinuousClock.now
        run.wake()
        let (seen, _) = try await following.value
        #expect(seen == [0, 1, 2, 3, 4])
        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(log.count("/events") == 1)
    }

    @Test("Practice job run: left before the job's id came back, the job is stopped as soon as it does")
    @MainActor
    func runLeftWhileOpening() async throws {
        let log = Log()
        StubURLProtocol.handler = { request in
            log.add(request)
            if request.url?.path.hasSuffix("/cancel") == true { return json(#"{"status":"cancelled"}"#) }
            return .delayed(seconds: 0.3, status: 202, data: Data(created.utf8))
        }
        let run = PracticeJobRun(service: makeClient(), request: request())
        let opening = Task { try await run.open() }
        while log.all.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        opening.cancel()
        await #expect(throws: CancellationError.self) { try await opening.value }
        let deadline = Date().addingTimeInterval(3)
        while log.count("/cancel") == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log.count("/cancel") == 1)
        #expect(log.count("/events") == 0)
    }

    @Test("Practice job run: a lost answer to the first request is asked again under the same request id")
    @MainActor
    func runReopens() async throws {
        let log = Log()
        StubURLProtocol.handler = { request in
            log.add(request) == 1 ? .urlError(.networkConnectionLost) : json(created, status: 202)
        }
        let run = try await makeRun()
        #expect(run.jobId == jobId)
        let ids = log.sent.compactMap {
            (try? JSONSerialization.jsonObject(with: $0.bodyData()) as? [String: Any])?["requestId"] as? String
        }
        #expect(ids == ["request-0001", "request-0001"])
    }
}

@MainActor
private final class Seen { var indexes: [Int] = [] }

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
