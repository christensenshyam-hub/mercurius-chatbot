import Testing
import Foundation
@testable import NetworkingKit

// Retention audit, finding 18: the per-minute limit offered a Retry that was
// refused again, because its `retryAfterSec` was dropped on both wire
// shapes. It is read now, and `retryWait` is how long Retry should wait.

@Suite("Per-minute limit: the wait reaches Retry")
struct RateLimitWaitTests {

    // The server's chat copy (server.js, the /api/chat refuseIfRateLimited).
    private let chatCopy = "You're moving fast! Take a moment to think about what we've discussed so far. You can send again in 42 seconds."

    @Test("The chat stream's rate_limited frame is a refusal carrying its wait, its copy as written")
    func sseFrame() throws {
        let event = try parseChatEvent(
            from: #"{"type":"error","code":"rate_limited","error":"\#(chatCopy)","retryAfterSec":42,"retryable":true}"#
        )
        #expect(event == .refusal(code: "rate_limited", message: chatCopy, retryAfter: 42))
        let refusal = try #require(event?.serverRefusal)
        #expect(refusal.isRetryable)
        #expect(refusal.retryWait == 42)
        #expect(refusal.studentMessage() == chatCopy)
    }

    @Test("A rate_limited frame from a server that sends no wait still refuses, with Retry free")
    func sseFrameWithoutWait() throws {
        let event = try parseChatEvent(from: #"{"type":"error","code":"rate_limited","error":"Slow down."}"#)
        let refusal = try #require(event?.serverRefusal)
        #expect(refusal.isRetryable)
        #expect(refusal.retryWait == nil)
    }

    @Test("A JSON 429 rate_limited carries retryAfterSec, quoted or not")
    func jsonBody() {
        let bodies: [(String, TimeInterval?)] = [
            (#"{"error":"rate_limited","message":"Too many requests. Try again in a moment.","retryAfterSec":37}"#, 37),
            (#"{"error":"rate_limited","message":"Too many requests.","retryAfterSec":"12"}"#, 12),
            (#"{"error":"rate_limited","message":"Too many requests."}"#, nil),
        ]
        for (body, wait) in bodies {
            #expect(throws: APIError.rateLimited(retryAfter: wait)) {
                try APIClient.validate(statusCode: 429, data: Data(body.utf8))
            }
            #expect(APIError.rateLimited(retryAfter: wait).retryWait == wait)
        }
    }

    @Test("Only the per-minute limit holds Retry: busy, restarting and a network's daily allowance don't")
    func onlyRateLimitHolds() {
        #expect(ServerRefusal(code: "busy", message: "Busy.", retryAfter: 60).retryWait == nil)
        #expect(ServerRefusal(code: "restarting", message: "Restarting.", retryAfter: 5).retryWait == nil)
        // Cellular data gets past a network's allowance now: Retry stays free.
        let network = ServerRefusal(code: "daily_limit", message: "This network has reached today's usage limit.",
                                    retryAfter: 3600, scope: "ip")
        #expect(network.isRetryable)
        #expect(network.retryWait == nil)
        #expect(APIError.quotaExceeded(message: "m", retryAfter: 3600, scope: "ip").retryWait == nil)
        #expect(APIError.serviceUnavailable(code: "busy", message: "m", retryAfter: 60).retryWait == nil)
        #expect(APIError.timeout.retryWait == nil)
    }

    @Test("A wait that isn't a short positive number holds Retry for at most two minutes, or not at all")
    func waitBounds() {
        #expect(APIError.rateLimited(retryAfter: 10_000).retryWait == ServerRefusal.maxRetryWait)
        #expect(ServerRefusal.maxRetryWait == 120)
        #expect(APIError.rateLimited(retryAfter: 0).retryWait == nil)
        #expect(APIError.rateLimited(retryAfter: -5).retryWait == nil)
        #expect(APIError.rateLimited(retryAfter: .infinity).retryWait == nil)
        #expect(APIError.rateLimited(retryAfter: .nan).retryWait == nil)
    }

    @Test("A JSON 429 with a wait names no duration (Retry counts it down); without one, the old copy")
    func copyWithWait() {
        let withWait = APIError.rateLimited(retryAfter: 30)
        #expect(withWait.userFacingMessage == "Too many requests at once. Try again in a moment.")
        #expect(withWait.isRetryable)
        #expect(APIError.rateLimited().userFacingMessage
                == "Too many requests at once. Wait a minute, then try again.")
        // A wait that is no wait keeps the old copy.
        #expect(APIError.rateLimited(retryAfter: 0).userFacingMessage
                == APIError.rateLimited().userFacingMessage)
        for error in [withWait, APIError.rateLimited()] {
            #expect(!error.userFacingMessage.lowercased().contains("connection"))
        }
    }
}

extension APIClientEndToEndTests {

    @Test("Stream: a JSON 429 rate_limited before bytes throws rateLimited with the server's wait")
    func streamingRateLimitedWait() async {
        StubURLProtocol.handler = { _ in
            .response(
                status: 429,
                headers: ["Content-Type": "application/json", "Retry-After": "37"],
                data: Data(#"{"error":"rate_limited","message":"Mercurius is getting a lot of messages from this network right now. Try again in a minute.","retryAfterSec":37}"#.utf8)
            )
        }
        let client = APIClient(
            environment: APIEnvironment(baseURL: URL(string: "https://stub.mercurius.test")!,
                                        requestTimeout: 2, streamingTimeout: 5),
            sessionIdentity: SessionIdentity(),
            sessionConfiguration: stubbedSessionConfiguration()
        )
        do {
            for try await _ in client.streamChat(messages: [ChatMessageDTO(role: "user", content: "hi")],
                                                 sessionId: "sid") {
                Issue.record("No events before a refusal")
            }
            Issue.record("Expected a throw")
        } catch let error as APIError {
            #expect(error == .rateLimited(retryAfter: 37))
            #expect(error.retryWait == 37)
        } catch {
            Issue.record("Expected APIError, got \(error)")
        }
    }
}
