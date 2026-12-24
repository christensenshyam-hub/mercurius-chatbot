import Foundation

// R2 fixes, pass 1: practice as a job (docs/r2-fixes/CONTRACT-PASS1.md
// section 4). The server answers with a job id at once and writes the
// questions one by one; the app opens on the first and the rest join it.

/// `POST /api/practice/jobs`: the body of `/api/practice/items` (its one-skill
/// or its plan form) plus `requestId`. The session id goes in the
/// `X-Session-Id` header, never in the body or the URL.
public struct PracticeJobRequest: Encodable, Equatable, Sendable {
    public let sessionId: String
    /// The same id again is the same job, so sending it twice is safe.
    public let requestId: String
    public let skill: PracticeItemsRequest.Skill?
    public let count: Int?
    public let avoid: [String]?
    public let source: PracticeItemsRequest.Source?
    public let level: PracticeLevel?
    public let plan: [PracticePlanRequest.Entry]?
    public let mode: PracticeMode
    public let basis: PracticePlanRequest.Basis?

    /// Questions in one job (`lib/schemas.js` `PRACTICE_PER_JOB`): a whole test.
    public static let maxTotal = 10

    private enum CodingKeys: String, CodingKey {
        case requestId, skill, count, avoid, source, level, plan, mode, basis
    }

    public init(_ request: PracticeItemsRequest, requestId: String) {
        self.sessionId = request.sessionId
        self.requestId = requestId
        self.skill = request.skill
        self.count = request.count
        self.avoid = request.avoid
        self.source = request.source
        self.level = request.level
        self.plan = nil
        self.mode = request.mode
        self.basis = nil
    }

    public init(_ request: PracticePlanRequest, requestId: String) {
        self.sessionId = request.sessionId
        self.requestId = requestId
        self.skill = nil
        self.count = nil
        self.avoid = nil
        self.source = nil
        self.level = nil
        self.plan = request.plan
        self.mode = request.mode
        self.basis = request.basis
    }
}

public enum PracticeJobStatus: String, Equatable, Sendable {
    case running
    case done
    case failed
    case cancelled
}

/// The answer to `createJob`: the questions come later.
public struct PracticeJobTicket: Equatable, Sendable {
    public let jobId: String
    public let requested: Int
    public let status: PracticeJobStatus

    public init(jobId: String, requested: Int, status: PracticeJobStatus = .running) {
        self.jobId = jobId
        self.requested = requested
        self.status = status
    }
}

/// One question of a job and its place in it.
public struct PracticeJobItem: Equatable, Sendable {
    /// 0-based, in the order the request asked (a plan's entries one after
    /// the other). Questions can arrive in any order.
    public let index: Int
    public let item: PracticeItem

    public init(index: Int, item: PracticeItem) {
        self.index = index
        self.item = item
    }
}

/// A job as it is now (`GET /api/practice/jobs/:id`, and the stream's first
/// and last events).
public struct PracticeJobSnapshot: Equatable, Sendable {
    /// Why a job ended with no question.
    public struct Failure: Equatable, Sendable {
        public let code: String
        public let message: String?

        public init(code: String, message: String?) {
            self.code = code
            self.message = message
        }
    }

    public let jobId: String
    public let status: PracticeJobStatus
    public let requested: Int
    public let items: [PracticeJobItem]
    public let short: Bool
    public let failure: Failure?
    public let crisis: Bool

    public init(jobId: String, status: PracticeJobStatus, requested: Int, items: [PracticeJobItem],
                short: Bool = false, failure: Failure? = nil, crisis: Bool = false) {
        self.jobId = jobId
        self.status = status
        self.requested = requested
        self.items = items
        self.short = short
        self.failure = failure
        self.crisis = crisis
    }

    public var isRunning: Bool { status == .running }

    /// The error a screen shows when the job left it with nothing: the same
    /// ones `/api/practice/items` answers with.
    public var error: Error {
        if crisis { return APIError.crisisSupport(message: failure?.message ?? APIClient.crisisFallbackMessage) }
        switch failure?.code {
        case "crisis":
            return APIError.crisisSupport(message: failure?.message ?? APIClient.crisisFallbackMessage)
        case "cannot_generate": return PracticeError.cannotGenerate(message: failure?.message)
        case "timeout": return PracticeError.timedOut(message: failure?.message)
        case "daily_limit":
            guard let message = failure?.message else { return PracticeError.invalidResult(message: nil) }
            return APIError.quotaExceeded(message: message, retryAfter: nil)
        case let code? where ServerRefusalCode.isRefusal(code) || code == "coach_disabled":
            return APIError.serviceUnavailable(code: code, message: failure?.message ?? PracticeError.unavailableCopy,
                                               retryAfter: nil)
        case "api_error": return APIError.server(status: 502)
        default: return PracticeError.invalidResult(message: failure?.message)
        }
    }
}

/// `GET /api/practice/jobs/:id/events`.
public enum PracticeJobEvent: Equatable, Sendable {
    /// The first event of every connection: the job as it is now.
    case snapshot(PracticeJobSnapshot)
    case item(PracticeJobItem)
    /// The server started checking question `index`'s answer. The only time
    /// "Merc is checking his work…" is true.
    case checking(Int)
    /// That check is over.
    case checkingDone(Int)
    /// Nothing new, still working (every 10 s).
    case heartbeat
    /// The last event: nothing more will come.
    case done(PracticeJobSnapshot)
}

// MARK: - Lenient decoding

extension PracticeFrames {
    struct RawTicket: Decodable {
        let jobId: String
        let requested: CoachFrames.Tolerant<Int>?
        let status: CoachFrames.Tolerant<String>?
    }

    struct RawJobItem: Decodable {
        let index: CoachFrames.Tolerant<Int>?
        let item: PracticeItem?

        init(from decoder: Decoder) throws {
            index = try decoder.container(keyedBy: Key.self)
                .decodeIfPresent(CoachFrames.Tolerant<Int>.self, forKey: .index)
            item = PracticeFrames.item(try RawItem(from: decoder))
        }

        private enum Key: String, CodingKey { case index }
    }

    struct RawJob: Decodable {
        struct Failure: Decodable {
            let code: String?
            let message: String?
        }

        let jobId: String?
        let status: CoachFrames.Tolerant<String>?
        let requested: CoachFrames.Tolerant<Int>?
        /// One malformed question is dropped on its own, never the set.
        let items: [CoachFrames.Tolerant<RawJobItem>]?
        let short: CoachFrames.Tolerant<Bool>?
        let error: CoachFrames.Tolerant<Failure>?
        @LenientFlag var crisis: Bool
    }

    /// `data` of one event: its type, and for `item` the question.
    struct RawJobEvent: Decodable {
        let type: String
        let index: CoachFrames.Tolerant<Int>?
        let item: CoachFrames.Tolerant<RawJobItem>?
    }

    static func ticket(_ raw: RawTicket) -> PracticeJobTicket {
        PracticeJobTicket(jobId: raw.jobId, requested: raw.requested?.value ?? 0,
                          status: raw.status?.value.flatMap(PracticeJobStatus.init(rawValue:)) ?? .running)
    }

    /// Nil when it says no status this app knows (`unknown` stands in for the
    /// stream's last event, which means the job is over).
    static func job(_ raw: RawJob, unknown: PracticeJobStatus? = nil) -> PracticeJobSnapshot? {
        guard let status = raw.status?.value.flatMap(PracticeJobStatus.init(rawValue:)) ?? unknown else { return nil }
        var indexes = Set<Int>()
        var ids = Set<String>()
        // A question without its place is dropped, never guessed into one.
        let items = (raw.items ?? []).compactMap(\.value).compactMap { raw -> PracticeJobItem? in
            guard let index = raw.index?.value, index >= 0, let item = raw.item,
                  indexes.insert(index).inserted, ids.insert(item.itemId).inserted else { return nil }
            return PracticeJobItem(index: index, item: item)
        }
        let failure = raw.error?.value.flatMap { error in
            error.code.map { PracticeJobSnapshot.Failure(code: $0, message: jobText(error.message)) }
        }
        return PracticeJobSnapshot(jobId: raw.jobId ?? "", status: status, requested: raw.requested?.value ?? items.count,
                                   items: items.sorted { $0.index < $1.index }, short: raw.short?.value ?? false,
                                   failure: failure, crisis: raw.crisis)
    }

    /// One stream payload. Nil for `[DONE]`, a type this app doesn't know and
    /// anything it can't read: a bad event never ends the set.
    static func jobEvent(_ payload: String) -> PracticeJobEvent? {
        let data = Data(payload.utf8)
        guard payload != "[DONE]", let raw = try? JSONDecoder().decode(RawJobEvent.self, from: data) else { return nil }
        switch raw.type {
        case "heartbeat": return .heartbeat
        case "checking", "checking_done":
            guard let index = raw.index?.value, index >= 0 else { return nil }
            return raw.type == "checking" ? .checking(index) : .checkingDone(index)
        case "item":
            guard let job = raw.item?.value, let item = job.item,
                  let index = raw.index?.value ?? job.index?.value, index >= 0 else { return nil }
            return .item(PracticeJobItem(index: index, item: item))
        case "snapshot":
            return (try? JSONDecoder().decode(RawJob.self, from: data)).flatMap { job($0) }.map { .snapshot($0) }
        case "done":
            return (try? JSONDecoder().decode(RawJob.self, from: data)).flatMap { job($0, unknown: .done) }.map { .done($0) }
        default: return nil
        }
    }

    private static func jobText(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}
