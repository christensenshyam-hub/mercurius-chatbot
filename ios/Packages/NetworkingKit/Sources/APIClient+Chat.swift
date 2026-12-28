import Foundation

extension APIClient {
    /// Stream a chat response from the server.
    ///
    /// Returns an `AsyncThrowingStream` that yields `ChatStreamEvent`s as
    /// they arrive. The stream:
    /// - emits zero or more `.delta` events as text chunks arrive,
    /// - emits exactly one `.complete` event when the server finishes,
    /// - or emits one `.streamError` if the server reports a recoverable
    ///   error mid-stream,
    /// - or throws `APIError` if the transport fails.
    ///
    /// Implementation notes:
    /// - We use a `URLSessionDataDelegate` (not `URLSession.bytes(for:)`)
    ///   because the latter has a documented buffering issue over HTTP/2
    ///   SSE on iOS 17 that can delay events by seconds or drop them
    ///   entirely.
    /// - Every call runs on the client's one `streamSession`, so a turn
    ///   reuses the previous turn's connection (no new TCP + TLS handshake
    ///   per message). Its delegate, `SSEStreamRouter`, hands this task's
    ///   callbacks to the task's own `SSEDataDelegate`. Ending the stream
    ///   early (Stop, a new chat, a dropped consumer) cancels this task only.
    /// - Timeouts are the session's: `streamingTimeout` without a byte
    ///   (60 s) and four times that for the whole reply (240 s).
    public func streamChat(
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        streamChat(messages: messages, sessionId: sessionId, responseMode: responseMode,
                   imageId: imageId, options: .none)
    }

    /// `streamChat` with Spec R2's coaching fields. `.none` sends exactly the
    /// body a build before Spec R2 sent.
    public func streamChat(
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?,
        options: ChatRequestOptions
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let request: URLRequest
            do {
                try requirePermission()
                request = try Self.buildChatRequest(
                    baseURL: environmentBaseURL,
                    timeout: streamingTimeout,
                    messages: messages,
                    sessionId: sessionId,
                    responseMode: responseMode,
                    imageId: imageId,
                    options: options
                )
            } catch {
                continuation.finish(throwing: error)
                return
            }

            let delegate = SSEDataDelegate(continuation: continuation, pathSatisfied: pathSatisfied) { payload in
                let event = try parseChatEvent(from: payload)
                self.noteUnder13(in: event)
                return event
            }
            let task = streamSession.dataTask(with: request)
            streamRouter.register(delegate, for: task)
            task.resume()

            // Cancel this stream's task only: the session, and the
            // connections it keeps for the next turn, stay.
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Request construction

    static func buildChatRequest(
        baseURL: URL,
        timeout: TimeInterval,
        messages: [ChatMessageDTO],
        sessionId: String,
        responseMode: ResponseMode,
        imageId: String?,
        options: ChatRequestOptions = .none
    ) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("api/chat")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "x-trace-id")

        struct Body: Encodable {
            let messages: [ChatMessageDTO]
            let sessionId: String
            let responseMode: String
            // Optional: synthesized Encodable omits it when nil, so text-only
            // turns send no `imageId` and the server treats them normally.
            let imageId: String?
            // What this build can render natively (blocks_v1 cards/checks).
            // Old servers strip unknown fields — safe against any backend.
            let capabilities: [String]
            // Spec R2 (all optional, omitted when nil): the request's own id,
            // the thread's tutoring style, a one-turn directive and a card
            // reply. A server from before Spec R2 strips unknown fields.
            let requestId: String?
            let tutoring: String?
            let directive: String?
            let coach: CoachReplyPayload?
            // R2 fixes pass 2: the card that was open when this was asked.
            let openCard: OpenCardPayload?
        }
        // Without coach_v1 the body is exactly what a build before Spec R2
        // sent: none of the coaching fields go out.
        let coaching = options.coachCapable
        do {
            request.httpBody = try JSONEncoder().encode(Body(
                messages: messages,
                sessionId: sessionId,
                responseMode: responseMode.rawValue,
                imageId: imageId,
                capabilities: ClientCapabilities.tokens(coach: coaching, luna: options.showsLuna,
                                                          mars: options.showsMars),
                requestId: coaching ? options.requestId : nil,
                tutoring: coaching ? options.tutoring?.rawValue : nil,
                directive: coaching ? options.directive?.rawValue : nil,
                coach: coaching ? options.coach : nil,
                openCard: coaching && options.coach == nil ? options.openCard : nil
            ))
        } catch {
            throw APIError.invalidRequest(reason: "Failed to encode chat body")
        }
        return request
    }
}
