import Foundation

/// Spec R2 Pass 3: `POST /api/practice/items` with a `plan` — several skills
/// in ONE helper call (Quick review, Build a test; docs/spec-r2/API.md "Pass
/// 3: study"). The Pass 2 one-skill form (`PracticeItemsRequest`) is
/// unchanged and still used for "Practice this".
public struct PracticePlanRequest: Encodable, Equatable, Sendable {
    public struct Entry: Encodable, Equatable, Sendable {
        public let skill: PracticeItemsRequest.Skill
        public let count: Int
        public let avoid: [String]?
        public let level: PracticeLevel?
    }

    /// What the set is based on, echoed by the server (`lib/schemas.js`).
    public enum Basis: String, Encodable, Equatable, Sendable {
        case saved
        case topic
        case starter
        case source
    }

    public let sessionId: String
    public let plan: [Entry]
    public let mode: PracticeMode
    public let basis: Basis?

    /// ≤ 5 entries, ≤ 5 items in all, no skill twice (`lib/schemas.js`).
    public static let maxTotal = 5

    /// `entries` are (skill, count, avoid) in plan order; counts are clamped
    /// so the total stays within the server's cap (a job's is higher), and
    /// empty entries go.
    public init(sessionId: String, entries: [(skill: CoachSkill, count: Int, avoid: [String])], mode: PracticeMode,
                level: PracticeLevel? = nil, basis: Basis? = nil, maxTotal: Int = Self.maxTotal) {
        var remaining = maxTotal
        var plan: [Entry] = []
        for entry in entries where remaining > 0 {
            let count = min(max(entry.count, 1), remaining)
            remaining -= count
            // The one-skill request already knows the caps for every field.
            let single = PracticeItemsRequest(sessionId: sessionId, skill: entry.skill, mode: mode, count: count,
                                              avoid: entry.avoid, level: level)
            plan.append(Entry(skill: single.skill, count: count, avoid: single.avoid, level: level))
        }
        self.sessionId = sessionId
        self.plan = plan
        self.mode = mode
        self.basis = basis
    }
}

/// A plan response, validated like Pass 2 items.
public struct PracticePlanResponse: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// The plan entry it answers (0-based, in request order).
        public let planIndex: Int
        public let item: PracticeItem

        public init(planIndex: Int, item: PracticeItem) {
            self.planIndex = planIndex
            self.item = item
        }
    }

    public let items: [Item]
    /// Some entry came back with fewer items than asked for.
    public let short: Bool

    public init(items: [Item], short: Bool) {
        self.items = items
        self.short = short
    }
}

/// The plan form of `/api/practice/items`. A separate protocol so Pass 2's
/// practice doubles need nothing new; a server without it answers 400, and
/// the app falls back to one request per skill.
public protocol PracticePlanServing: PracticeServing {
    func practicePlan(_ request: PracticePlanRequest) async throws -> PracticePlanResponse
}

extension APIClient: PracticePlanServing {
    public func practicePlan(_ request: PracticePlanRequest) async throws -> PracticePlanResponse {
        let raw: PracticeFrames.RawItems = try await send(
            method: "POST", path: "/api/practice/items", body: request, long: true,
            mapError: { PracticeError.map(statusCode: $0, data: $1) })
        return PracticeFrames.planItems(raw, entries: request.plan.count)
    }
}
