import Testing
import Foundation
@testable import NetworkingKit

// Retention audit, finding 19: every chat turn used to open its own
// URLSession, so every message paid a new TCP + TLS handshake. Streams now
// share the client's one `streamSession`. These pin what must not change
// with it: a stream that ends early cancels only its own task, a finished or
// cancelled stream leaves nothing behind, and the 60 s idle timeout and the
// 240 s whole-reply cap still end a reply. (The connection reuse itself is
// proven over real sockets in `StreamConnectionReuseTests`.)
//
// An extension of `APIClientEndToEndTests`: every stubbed test shares the
// static `StubURLProtocol.handler`, so they belong to that `.serialized`
// suite.

private func makeStreamClient(streamingTimeout: TimeInterval = 5) -> APIClient {
    APIClient(
        environment: APIEnvironment(
            baseURL: URL(string: "https://stub.mercurius.test")!,
            requestTimeout: 2,
            streamingTimeout: streamingTimeout
        ),
        sessionIdentity: SessionIdentity(),
        sessionConfiguration: stubbedSessionConfiguration(),
        pathSatisfied: { true }
    )
}

private func turn(_ client: APIClient, _ text: String = "hi") -> AsyncThrowingStream<ChatStreamEvent, Error> {
    client.streamChat(messages: [ChatMessageDTO(role: "user", content: text)], sessionId: "sid")
}

private func outcome(
    _ stream: AsyncThrowingStream<ChatStreamEvent, Error>
) async -> (events: [ChatStreamEvent], error: Error?) {
    var events: [ChatStreamEvent] = []
    do {
        for try await event in stream { events.append(event) }
        return (events, nil)
    } catch {
        return (events, error)
    }
}

private let completeFrame = #"data: {"type":"complete","reply":"Hi","mode":"socratic"}"# + "\n\n"

/// Polls until `condition` holds or `seconds` pass; whether it held.
private func eventually(within seconds: Double = 2, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

/// Which turn a stubbed request is: the text of its one message.
private func turnText(_ request: URLRequest) -> String {
    let body = request.bodyData()
    guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
          let messages = json["messages"] as? [[String: Any]],
          let content = messages.last?["content"] as? String else { return "" }
    return content
}

extension APIClientEndToEndTests {

    @Test("Stream session: production keeps the 60 s idle timeout and the 240 s whole-reply cap")
    func streamSessionTimeouts() {
        let client = APIClient(environment: .production, sessionConfiguration: stubbedSessionConfiguration())
        let config = client.streamSession.configuration
        #expect(config.timeoutIntervalForRequest == 60)
        #expect(config.timeoutIntervalForResource == 240)
        #expect(config.urlCache == nil)
        #expect(config.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(config.waitsForConnectivity == false)
        // The JSON session's 30 s / 60 s would cut a long reply off.
        #expect(client.urlSession !== client.streamSession)
    }

    @Test("Stream session: one session for every turn, and a finished turn leaves nothing behind")
    func streamSessionSharedAcrossTurns() async {
        StubURLProtocol.handler = { _ in
            .stream { stub in
                stub.yield(#"data: {"type":"delta","text":"Hi"}"# + "\n\n")
                stub.yield(completeFrame)
                stub.finish()
            }
        }
        let client = makeStreamClient()
        let session = client.streamSession
        for _ in 0..<3 {
            let result = await outcome(turn(client))
            #expect(result.error == nil)
            #expect(result.events.count == 2)
            #expect(await eventually { client.streamRouter.activeCount == 0 })
        }
        // Still the same session, still usable: nothing invalidated it.
        #expect(client.streamSession === session)
        var tasks: [URLSessionTask] = []
        await withCheckedContinuation { done in
            session.getAllTasks { tasks = $0; done.resume() }
        }
        #expect(tasks.isEmpty, "every turn's task is done")
    }

    @Test("Stream session: ending a stream early cancels its task, and the next turn still streams")
    func streamSessionStopCancelsOnlyItsTask() async throws {
        StubURLProtocol.handler = { request in
            if turnText(request) == "slow" {
                return .stream { stub in
                    stub.yield(#"data: {"type":"delta","text":"Tokens"}"# + "\n\n")
                    // Far longer than the test waits for the cancel.
                    try? await Task.sleep(for: .seconds(4))
                    stub.yield(completeFrame)
                    stub.finish()
                }
            }
            return .stream { stub in
                stub.yield(completeFrame)
                stub.finish()
            }
        }
        let client = makeStreamClient()

        // Stop after the first word: the consumer goes away.
        var first: [ChatStreamEvent] = []
        for try await event in turn(client, "slow") {
            first.append(event)
            break
        }
        #expect(first == [.delta(text: "Tokens")])
        // The cancel reached the task: it completed and was forgotten, long
        // before the stub would have finished on its own.
        #expect(await eventually(within: 1.5) { client.streamRouter.activeCount == 0 })

        let next = await outcome(turn(client, "next"))
        #expect(next.error == nil)
        #expect(next.events.count == 1)
    }

    @Test("Stream session: cancelling one turn leaves another turn on the same session running")
    func streamSessionCancelIsPerStream() async {
        StubURLProtocol.handler = { request in
            if turnText(request) == "stopped" {
                return .stream { stub in
                    stub.yield(#"data: {"type":"delta","text":"Never"}"# + "\n\n")
                    try? await Task.sleep(for: .seconds(4))
                    stub.finish()
                }
            }
            return .stream { stub in
                stub.yield(#"data: {"type":"delta","text":"Still"}"# + "\n\n")
                try? await Task.sleep(for: .milliseconds(400))
                stub.yield(#"data: {"type":"delta","text":" here"}"# + "\n\n")
                stub.yield(completeFrame)
                stub.finish()
            }
        }
        let client = makeStreamClient()
        let stopped = Task { await outcome(turn(client, "stopped")) }
        let kept = Task { await outcome(turn(client, "kept")) }
        try? await Task.sleep(for: .milliseconds(150))
        stopped.cancel()

        let result = await kept.value
        #expect(result.error == nil)
        #expect(result.events.count == 3)
        #expect(result.events.first == .delta(text: "Still"))
        _ = await stopped.value
        #expect(await eventually { client.streamRouter.activeCount == 0 })
    }

    @Test("Stream session: a stream that goes silent after its headers still times out")
    func streamSessionIdleTimeout() async {
        StubURLProtocol.handler = { _ in
            .stream { stub in
                stub.yield(#"data: {"type":"delta","text":"Tokens are"}"# + "\n\n")
                // Then nothing, for longer than the idle timeout.
                try? await Task.sleep(for: .seconds(5))
                stub.finish()
            }
        }
        let client = makeStreamClient(streamingTimeout: 1)
        let started = Date()
        let result = await outcome(turn(client))
        #expect(Date().timeIntervalSince(started) < 4, "the idle timeout ended it, not the stub")
        #expect(result.events == [.delta(text: "Tokens are")])
        // Headers in hand: a reply cut off mid-way, worth a Retry.
        #expect(result.error as? APIError == .connectionLost)
        #expect(await eventually { client.streamRouter.activeCount == 0 })
    }

    @Test("Stream session: a reply that never ends is cut at the whole-reply cap, four idle timeouts")
    func streamSessionWholeReplyCap() async {
        StubURLProtocol.handler = { _ in
            .stream { stub in
                // A word every 300 ms keeps the idle timeout from firing.
                for _ in 0..<40 {
                    stub.yield(#"data: {"type":"delta","text":"."}"# + "\n\n")
                    try? await Task.sleep(for: .milliseconds(300))
                }
                stub.finish()
            }
        }
        let client = makeStreamClient(streamingTimeout: 1)
        let started = Date()
        let result = await outcome(turn(client))
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed >= 3.5 && elapsed < 8, "cut at about 4 s, got \(elapsed)")
        #expect(!result.events.isEmpty)
        #expect(result.error != nil)
        #expect(await eventually { client.streamRouter.activeCount == 0 })
    }
}
