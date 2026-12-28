import Foundation
import NetworkingKit

/// One graded practice attempt, as the app keeps it (Spec R2 §7–§8). Only
/// the server's grade fills it: `eligible` is the server's verdict on
/// whether the attempt was independent (fresh item, first submission, no
/// hint, no reveal). A "Merc asks" reply never makes one of these.
public struct PracticeAttempt: Equatable, Sendable, Codable, Identifiable {
    public let itemId: String
    public let skill: CoachSkill
    /// Server-sealed origin (`practice` or `test`).
    public let origin: String
    public let correct: Bool
    public let eligible: Bool
    public let submittedAt: Date
    /// Where the item came from in the app.
    public let launchSource: PracticeLaunch.Source
    /// Reported as a problem: kept out of every score pending review.
    public internal(set) var excluded: Bool
    /// The submission the grade answered (Pass 3: the study bank dedupes on
    /// it, so a retry or relaunch replay is never counted twice). Optional:
    /// attempts recorded before Pass 3 have none.
    public let submissionId: String?
    /// The server's comparison reason for a miss (`wrong_unit`, `sign`…).
    public let reason: String?
    /// The item as the student saw it (Pass 3 caches it with the result so
    /// a session can be resumed and its stems avoided next time).
    public let item: PracticeItem?
    /// The grade's `checked` and `steps`. Optional: an attempt recorded
    /// before R2 fixes pass 2 has neither, which means not checked.
    public let checked: Bool?
    public let steps: [String]?

    public var id: String { itemId }

    public init(itemId: String, skill: CoachSkill, origin: String, correct: Bool, eligible: Bool,
                submittedAt: Date, launchSource: PracticeLaunch.Source, excluded: Bool = false,
                submissionId: String? = nil, reason: String? = nil, item: PracticeItem? = nil,
                checked: Bool? = nil, steps: [String]? = nil) {
        self.itemId = itemId
        self.skill = skill
        self.origin = origin
        self.correct = correct
        self.eligible = eligible
        self.submittedAt = submittedAt
        self.launchSource = launchSource
        self.excluded = excluded
        self.submissionId = submissionId
        self.reason = reason
        self.item = item
        self.checked = checked
        self.steps = steps
    }

    /// Counts toward independent results: eligible and not excluded.
    public var countsAsIndependent: Bool { eligible && !excluded }
}

/// Where graded attempts go. Pass 3's study bank implements it on the
/// device when the student has opted in; until then (or when they decline)
/// `TransientPracticeResults` keeps them for the open practice screen only.
@MainActor
public protocol PracticeResultRecording: AnyObject {
    /// Results outlive this practice screen.
    var savesResults: Bool { get }
    /// False once everything was erased ("Delete my data"): a question still
    /// on its way is dropped.
    var isCurrent: Bool { get }
    /// Record an attempt. Recording the same item again changes nothing
    /// (spec §8: an outcome is recorded once). Throws when the device
    /// couldn't save it: nothing was kept, and the same attempt may be
    /// recorded again.
    func record(_ attempt: PracticeAttempt) throws
    /// A reported item: excluded from scores pending resolution.
    func exclude(itemId: String)
}

extension PracticeResultRecording {
    public var isCurrent: Bool { true }
}

/// Results held in memory for one practice screen (the study bank is off).
@MainActor
public final class TransientPracticeResults: PracticeResultRecording {
    public private(set) var attempts: [PracticeAttempt] = []
    /// Items reported before they were graded: their grade, if one comes,
    /// is excluded too.
    private var excludedIds: Set<String> = []

    public init() {}

    public var savesResults: Bool { false }

    public func record(_ attempt: PracticeAttempt) {
        guard !attempts.contains(where: { $0.itemId == attempt.itemId }) else { return }
        var attempt = attempt
        if excludedIds.contains(attempt.itemId) { attempt.excluded = true }
        attempts.append(attempt)
    }

    public func exclude(itemId: String) {
        excludedIds.insert(itemId)
        for idx in attempts.indices where attempts[idx].itemId == itemId {
            attempts[idx].excluded = true
        }
    }

    /// Independent results: eligible, not excluded.
    public var independent: [PracticeAttempt] { attempts.filter(\.countsAsIndependent) }
}
