import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Spec R2 Pass 4, end to end on the client: the §13 demo and the ignore path,
// replayed from what the real server sent
// (tests/fixtures/spec-r2/wire/pass4-transcript.json, recorded by
// tests/specR2Pass4WireContract.test.js). Everything goes through the REAL
// APIClient (photo upload, the SSE chat stream and its parser, practice items
// and grading) over a URLProtocol that answers from the recording and records
// a problem for any request that is not the recorded one (same keys, the
// server's own ids and tokens echoed back, the client's requestId on every
// frame).
//
// What it proves:
// - spec §13 item 3: a photographed chemistry question gets its answer and,
//   with no tap, one "Merc asks" card; a wrong tap gets a smaller question on
//   the same card; the right tap finishes it with "Try one on your own"; the
//   fresh item is answered and graded once as an independent first attempt.
//   Second path: the card is never touched and the next question goes at once
//   as a new question (not a card reply), with its own card; nothing records
//   a miss, a dismissal or a reply.
// - spec §10: the local pilot recorder (CoachTelemetry) sees exactly the
//   events the launch kit counts, and its counts agree with the server's
//   /metrics deltas over the same walk (`metrics` in the transcript): cards
//   shown = coach_card_total{open}, eligible answers = open + unavailable +
//   none{dropped} + none{model}, closes = coach_reply_total{finished|explained}.
//   The device can't count a card the server dropped or didn't choose; there is
//   none on this walk (docs/spec-r2/launch/pilot-plan.md section 3).

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/ChatFeature/Tests
    .deletingLastPathComponent()   // …/Packages/ChatFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum Replay4 {
    static let root: [String: Any]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass4-transcript.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }()

    static var steps: [[String: Any]] { root?["steps"] as? [[String: Any]] ?? [] }

    static func step(_ name: String) -> [String: Any]? {
        steps.first { $0["name"] as? String == name }
    }

    static func request(_ name: String) -> [String: Any]? {
        step(name)?["request"] as? [String: Any]
    }

    static func lastUserText(_ name: String) -> String? {
        (request(name)?["messages"] as? [[String: String]])?.last?["content"]
    }

    /// That step's `complete.reply` (what `{{reply:<step>}}` stands for).
    static func reply(_ name: String) -> String? {
        (step(name)?["frames"] as? [Any])?
            .compactMap { $0 as? [String: Any] }
            .first { $0["type"] as? String == "complete" }?["reply"] as? String
    }

    static func metric(_ key: String) -> Int {
        ((root?["metrics"] as? [String: Any])?[key] as? NSNumber)?.intValue ?? -1
    }
}

/// The recorded photo bytes, as the app's preparer would hand them over.
private struct Replay4Preparer: ImagePreparing {
    func prepare(imageData: Data, fileName: String?) throws -> APIClient.ImageUploadInput {
        let data = Replay4.request("demo-photo-upload")?["data"] as? String ?? ""
        return APIClient.ImageUploadInput(contentType: "image/jpeg", base64Data: data, fileName: nil)
    }
}

/// HTTP for the real APIClient. Each request must be the next expected
/// step's recorded request; it is answered with that step's status and
/// body, or (for /api/chat) its frames as an SSE stream carrying the
/// client's own requestId.
final class Replay4URLProtocol: URLProtocol, @unchecked Sendable {
    static let host = "pass4-replay.test"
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
    static func reset() { lock.withLock { queue = []; bound = [:]; log = []; problems = [] } }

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
        let name: String? = Self.lock.withLock { Self.queue.isEmpty ? nil : Self.queue.removeFirst() }
        guard let name, let step = Replay4.step(name) else {
            Self.fail("an unexpected request to \(url.path)")
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        Self.lock.withLock { Self.log.append(name) }
        if url.path != step["path"] as? String { Self.fail("\(name): path \(url.path)") }
        if request.httpMethod != (step["method"] as? String ?? "POST") { Self.fail("\(name): method") }
        var requestId = ""
        if let want = step["request"] as? [String: Any] {
            if let got = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                requestId = got["requestId"] as? String ?? ""
                Self.check(got, matches: want, step: name)
            } else {
                Self.fail("\(name): the request body isn't JSON")
            }
        }
        let status = step["status"] as? Int ?? 500
        let data: Data
        let contentType: String
        if let frames = step["frames"] as? [Any] {
            contentType = "text/event-stream"
            data = Self.lock.withLock { Self.sse(frames, requestId: requestId) }
        } else {
            contentType = "application/json"
            let reply = Self.lock.withLock { Self.unbind(step["body"] ?? [:]) }
            data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// The recorded frames as the server streams them (lock held).
    private static func sse(_ frames: [Any], requestId: String) -> Data {
        var text = ""
        for frame in frames {
            if let done = frame as? String {
                text += "data: \(done)\n\n"
                continue
            }
            let object = unbind(frame)
            guard let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                  let line = String(data: json, encoding: .utf8) else { continue }
            text += "data: \(line.replacingOccurrences(of: "{{rid}}", with: requestId))\n\n"
        }
        return Data(text.utf8)
    }

    /// The recorded request with the client's own values bound: `{{rid}}` is
    /// this request's requestId, `{{sub:N}}` the client's submission id (the
    /// first sighting binds), `{{reply:<step>}}` that step's answer text. The
    /// test host is a Mac, so the platform token is read as the phone's.
    private static func check(_ got: [String: Any], matches want: [String: Any], step: String) {
        var got = got
        if let caps = got["capabilities"] as? [String] {
            // `safety_v1` came after the recording.
            let recorded = (want["capabilities"] as? [String])?.contains(ClientCapabilities.safetyV1) == true
            got["capabilities"] = caps.filter { recorded || $0 != ClientCapabilities.safetyV1 }
                .map { $0 == "platform_mac" ? "platform_ios" : $0 }
        }
        // Recorded before R2 fixes pass 2: the app now names the open card it
        // asks past (`openCard`, checked in ChatViewModelCardHelpTests).
        if want["openCard"] == nil { got["openCard"] = nil }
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
        guard let text = want as? String else { return want }
        if text == "{{rid}}" {
            let value = got as? String ?? ""
            return value.isEmpty ? text : value
        }
        if let range = text.range(of: #"^\{\{reply:([a-z0-9-]+)\}\}$"#, options: .regularExpression) {
            let name = String(text[range].dropFirst(8).dropLast(2))
            return Replay4.reply(name) ?? text
        }
        if text.range(of: #"^\{\{sub:\d+\}\}$"#, options: .regularExpression) != nil {
            return lock.withLock { () -> String in
                if let value = bound[text] { return value }
                let value = got as? String ?? text
                bound[text] = value
                return value
            }
        }
        return text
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

private final class Replay4Sink: CoachTelemetrySink, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [CoachTelemetryRecord] = []
    var records: [CoachTelemetryRecord] { lock.withLock { stored } }
    func write(_ record: CoachTelemetryRecord) { lock.withLock { stored.append(record) } }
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

@Suite("Pass 4 end to end: the §13 demo and the ignore path over the real APIClient, with the pilot recorder",
       .serialized, .enabled(if: Replay4.root != nil))
@MainActor
struct DemoWireReplayTests {

    nonisolated private static let sessionId = "{{sid}}"

    private func makeAPIClient() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Replay4URLProtocol.self]
        return APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(Replay4URLProtocol.host)")!,
                                                     requestTimeout: 5, streamingTimeout: 5),
                         sessionIdentity: SessionIdentity(), sessionConfiguration: config,
                         pathSatisfied: { true })
    }

    private func makeModel(api: APIClient, telemetry: CoachTelemetry) -> ChatViewModel {
        let model = ChatViewModel(chatClient: api, modeClient: FakeModeClient(),
                                  sessionIdProvider: { Self.sessionId },
                                  imageUploader: api, preparer: Replay4Preparer())
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst })
        model.configureTelemetry(telemetry)
        return model
    }

    /// Send the step's question (with the photo when `photo`) and wait for
    /// its card.
    private func ask(_ model: ChatViewModel, _ step: String, photo: Bool = false) async throws -> UUID {
        if photo {
            model.attachImage(data: Data([0x01]))
            await waitUntil({ model.pendingImage != nil }, "\(step): the photo is ready")
            Replay4URLProtocol.expect("demo-photo-upload")
        }
        Replay4URLProtocol.expect(step)
        model.draft = try #require(Replay4.lastUserText(step))
        #expect(model.composerReplyTarget == nil, "\(step) goes as a new question, never as a card reply")
        model.send()
        await waitUntil({ model.phase == .idle && model.messages.last?.coach?.status == .open }, "\(step): its card")
        return try #require(model.messages.last?.id)
    }

    @Test("Photo → answer + automatic card → wrong tap → smaller question → right tap → one independent attempt; an ignored card costs nothing")
    func demo() async throws {
        Replay4URLProtocol.reset()
        defer { Replay4URLProtocol.reset() }
        let api = makeAPIClient()
        let sink = Replay4Sink()
        let defaults = try #require(UserDefaults(suiteName: "pass4-demo-\(UUID().uuidString)"))
        let telemetry = CoachTelemetry(defaults: defaults, sink: sink)

        // --- The demo (spec §13 item 3) ---
        let model = makeModel(api: api, telemetry: telemetry)
        let chem = try await ask(model, "demo-chemistry", photo: true)
        let answer = try #require(model.messages.first { $0.id == chem })
        #expect(answer.content.contains("4 mol H₂O"), "the answer, with its units, is on screen")
        #expect(model.messages.filter { $0.role == .user }.count == 1, "no tap started anything")
        #expect(model.messages.first { $0.role == .user }?.image != nil, "the photo turn")

        // A wrong tap: the SAME card asks a smaller question.
        Replay4URLProtocol.expect("demo-reply-wrong")
        #expect(model.answerCard(messageId: chem, choiceId: "a"))
        await waitUntil({ model.phase == .idle && model.messages.first { $0.id == chem }?.coach?.card?.turn == 1 },
                        "the smaller question")
        #expect(model.messages.first { $0.id == chem }?.coach?.status == .open)
        #expect(model.messages.filter { $0.coach?.card != nil }.count == 1, "never a second card")

        // The right tap: finished, "Try one on your own".
        Replay4URLProtocol.expect("demo-reply-right")
        #expect(model.answerCard(messageId: chem, choiceId: "a"))
        await waitUntil({ model.phase == .idle && model.messages.first { $0.id == chem }?.coach?.status == .finished },
                        "the close")
        let launch = try #require(model.practiceLaunch(for: chem))
        #expect(launch.source == .tryOnYourOwn)

        // One fresh item, answered and graded once.
        let results = TransientPracticeResults()
        let session = PracticeSessionModel(launch: launch, service: api, reporting: api,
                                           sessionIdProvider: { Self.sessionId }, results: results,
                                           telemetry: model.telemetry)
        Replay4URLProtocol.expect("demo-try-one")
        await session.start()
        #expect(session.phase == .ready)
        #expect(session.current?.item.unit == "mol H₂O")
        session.setTypedAnswer("6 mol H2O")
        Replay4URLProtocol.expect("demo-grade")
        await session.submit()
        #expect(session.current?.result?.outcome == .correct)
        #expect(results.independent.map(\.correct) == [true], "one independent result: 1 of 1")

        // --- The ignore path: a new chat ---
        let other = makeModel(api: api, telemetry: telemetry)
        let first = try await ask(other, "ignore-chemistry")
        // The card sits untouched; the student types the next question at once.
        let next = try await ask(other, "ignore-next-question")
        #expect(next != first)
        #expect(other.messages.first { $0.id == first }?.coach?.status != .finished, "no close, no miss")
        #expect(other.messages.filter { $0.role == .user }.allSatisfy { $0.coachReply == nil },
                "both turns are questions, neither a card reply")

        // --- Every request was the recorded one ---
        #expect(Replay4URLProtocol.failures.isEmpty, "\(Replay4URLProtocol.failures)")
        #expect(Replay4URLProtocol.pending == 0)
        #expect(Replay4URLProtocol.served == [
            "demo-photo-upload", "demo-chemistry", "demo-reply-wrong", "demo-reply-right", "demo-try-one", "demo-grade",
            "ignore-chemistry", "ignore-next-question",
        ])

        // --- The pilot recorder (spec §10) ---
        let records = telemetry.recent
        #expect(sink.records == records, "the device log gets exactly what the list holds")
        let demoEvents: [CoachTelemetryRecord] = [
            .init(event: .firstQuestion, fields: ["mode": "ask", "photo": "yes"]),
            .init(event: .newQuestion, fields: ["mode": "ask", "photo": "yes", "card_live": "no"]),
            .init(event: .answerRendered, fields: ["card": "expected"]),
            .init(event: .eligibleAnswer, fields: ["card": "shown"]),
            .init(event: .cardDisplayed, fields: ["active": "yes", "retried": "no"]),
            .init(event: .cardReply, fields: ["reply": "choice", "step": "1"]),
            .init(event: .firstCoachReply, fields: ["reply": "choice"]),
            .init(event: .cardReply, fields: ["reply": "choice", "step": "2"]),
            .init(event: .exchangeFinished, fields: ["outcome": "finished", "turns": "2", "invalidated": "no", "by": "student"]),
            .init(event: .practiceStarted, fields: ["source": "try_on_your_own"]),
            .init(event: .independentSubmission, fields: ["origin": "practice"]),
        ]
        let ignoreEvents: [CoachTelemetryRecord] = [
            .init(event: .newQuestion, fields: ["mode": "ask", "photo": "no", "card_live": "no"]),
            .init(event: .answerRendered, fields: ["card": "expected"]),
            .init(event: .eligibleAnswer, fields: ["card": "shown"]),
            .init(event: .cardDisplayed, fields: ["active": "yes", "retried": "no"]),
            // Moving on is recorded on the question (card_live), never as a failure.
            .init(event: .newQuestion, fields: ["mode": "ask", "photo": "no", "card_live": "yes"]),
            .init(event: .answerRendered, fields: ["card": "expected"]),
            .init(event: .eligibleAnswer, fields: ["card": "shown"]),
            .init(event: .cardDisplayed, fields: ["active": "yes", "retried": "no"]),
        ]
        #expect(records == demoEvents + ignoreEvents, "\(records.map { "\($0.event.rawValue) \($0.fields)" })")
        #expect(telemetry.count(.dismissed) == 0, "ignoring is not a dismissal")
        #expect(telemetry.count(.firstCoachReply) == 1, "only the demo's card was answered")

        // The device's counts and the server's /metrics deltas over the same walk.
        // A retried card (`retried=yes`) is the server's `coach_retry_total{open}`; none on this walk.
        #expect(telemetry.count(.cardDisplayed) == Replay4.metric("card_open") + Replay4.metric("retry_open"))
        let withoutCard = ["card_unavailable", "card_none_dropped", "card_none_model"].map(Replay4.metric)
        #expect(withoutCard == [0, 0, 0], "every eligible answer got its card")
        #expect(telemetry.count(.eligibleAnswer) == Replay4.metric("card_open") + withoutCard.reduce(0, +),
                "coverage's denominator")
        // `coach_reply_total{invalidated}` ("Merc was wrong", `invalidated=yes`) is the third close; none on this walk.
        #expect(telemetry.count(.exchangeFinished) == Replay4.metric("reply_finished") + Replay4.metric("reply_explained"))
        #expect(!records.contains { $0.fields["invalidated"] == "yes" })
        #expect(Replay4.metric("reply_open") + Replay4.metric("reply_finished") == 2,
                "the server counts every reply; the device only the first per card")

        // No text, id, subject, skill or grade in any field.
        for record in records {
            for (key, value) in record.fields {
                #expect(CoachTelemetry.isAllowed(key: key, value: value))
                #expect(!["chemistry", "limiting", "mol", "sid"].contains { value.contains($0) }, "\(key)=\(value)")
            }
        }
    }
}
