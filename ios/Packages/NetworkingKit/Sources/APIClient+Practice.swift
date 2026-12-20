import Foundation

/// The practice surface `ChatFeature` depends on (Spec R2 Pass 2), so tests
/// can inject stubs. `APIClient` is the real one.
public protocol PracticeServing: Sendable {
    /// Fresh items on one skill (`POST /api/practice/items`, one `helper`
    /// call on the server, within today's quotas).
    func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse
    /// Deterministic grading, no model call (`POST /api/practice/grade`).
    func gradePractice(sessionId: String, submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult]
    /// One targeted question after a miss, or the next turn of it
    /// (`POST /api/practice/feedback`). `reply` is nil on the opening turn.
    func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int,
                          token: String?, reply: PracticeAnswer?) async throws -> PracticeFeedback?
}

extension APIClient: PracticeServing {
    public func practiceItems(_ request: PracticeItemsRequest) async throws -> PracticeItemsResponse {
        let raw: PracticeFrames.RawItems = try await send(
            method: "POST", path: "/api/practice/items", body: request,
            mapError: { PracticeError.map(statusCode: $0, data: $1) })
        return PracticeFrames.items(raw)
    }

    public func gradePractice(sessionId: String,
                              submissions: [PracticeSubmission]) async throws -> [PracticeGradeResult] {
        let raw: PracticeFrames.RawGrade = try await send(
            method: "POST", path: "/api/practice/grade",
            body: PracticeGradeBody(sessionId: sessionId, submissions: submissions))
        return PracticeFrames.results(raw)
    }

    public func practiceFeedback(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int,
                                 token: String?, reply: PracticeAnswer?) async throws -> PracticeFeedback? {
        let raw: PracticeFrames.RawFeedback = try await send(
            method: "POST", path: "/api/practice/feedback",
            body: Self.practiceFeedbackBody(sessionId: sessionId, itemToken: itemToken, response: response,
                                            turn: turn, token: token, reply: reply))
        return PracticeFrames.feedback(raw)
    }

    struct PracticeGradeBody: Encodable, Equatable {
        let sessionId: String
        let submissions: [PracticeSubmission]
    }

    /// `{sessionId, itemToken, response, turn, token?, choiceId? | text?}`:
    /// nil keys are left out, never sent as `null`.
    struct PracticeFeedbackBody: Encodable, Equatable {
        let sessionId: String
        let itemToken: String
        let response: PracticeAnswer
        let turn: Int
        let token: String?
        let choiceId: String?
        let text: String?
    }

    static func practiceFeedbackBody(sessionId: String, itemToken: String, response: PracticeAnswer, turn: Int,
                                     token: String?, reply: PracticeAnswer?) -> PracticeFeedbackBody {
        var choiceId: String?
        var text: String?
        switch reply {
        case .choice(let id)?: choiceId = id
        case .text(let typed)?: text = typed.cappedUTF16(CoachReplyPayload.textLimit)
        case nil: break
        }
        return PracticeFeedbackBody(sessionId: sessionId, itemToken: itemToken, response: response, turn: turn,
                                    token: token, choiceId: choiceId, text: text)
    }
}
