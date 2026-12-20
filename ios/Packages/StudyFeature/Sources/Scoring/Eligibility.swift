import Foundation
import PersistenceKit

/// Which attempts count as independent results (spec §8), derived on read
/// from the attempts every time, so an invalidation, a report or a deletion
/// is reflected at once and nothing is ever counted twice.
///
/// An attempt counts only when ALL hold:
/// - the server's grade said `eligible` (its SEALED origin is `practice` or
///   `test`, no hint, no reveal, no feedback before the grade, the first
///   graded submission it saw for the item);
/// - it is the first graded submission for its item on this device (a
///   retry after a miss is assisted practice, never independent);
/// - it carries no hint/reveal flag and its origin is practice or test
///   (belt and braces: an arbitrary new id never qualifies on its own);
/// - its item is not reported or found wrong.
///
/// "Merc asks" replies never reach here: no code path in the chat writes an
/// attempt. Viewing an answer or asking homework questions writes nothing.
public enum Eligibility {
    public static let eligibleOrigins: Set<String> = ["practice", "test"]

    public static func isIndependent(_ attempt: StudyAttempt, item: StudyItem?) -> Bool {
        guard attempt.serverEligible, attempt.isFirst, !attempt.hintsSeen, !attempt.revealed,
              eligibleOrigins.contains(attempt.origin) else { return false }
        if let item, item.isExcluded { return false }
        return true
    }

    /// Every independent attempt in the bank, oldest first.
    public static func independentAttempts(in data: StudyBankData) -> [StudyAttempt] {
        let items = Dictionary(data.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return data.attempts
            .filter { isIndependent($0, item: items[$0.itemId]) }
            .sorted { $0.at < $1.at }
    }
}

/// One skill's recent independent performance (spec §8): the last five
/// eligible attempts, raw counts, limited evidence, and a reason for review
/// only when the evidence supports one. No mastery percentage.
public struct SkillProgress: Equatable, Sendable, Identifiable {
    public let skill: StudySkill
    /// The last five independent attempts, newest first.
    public let recent: [StudyAttempt]

    public var id: UUID { skill.id }

    public static let window = 5

    public init(skill: StudySkill, independent: [StudyAttempt]) {
        self.skill = skill
        self.recent = Array(independent.filter { $0.skillId == skill.id }
            .sorted { $0.at > $1.at }
            .prefix(Self.window))
    }

    public var attempted: Int { recent.count }
    public var correct: Int { recent.filter(\.correct).count }
    public var missed: Int { attempted - correct }
    public var hasNoAttempts: Bool { recent.isEmpty }
    /// One or two attempts: shown, but marked as limited evidence.
    public var isLimitedEvidence: Bool { (1...2).contains(attempted) }
    /// When the window starts (the oldest of the recent attempts).
    public var windowStart: Date? { recent.last?.at }
    public var lastMiss: Date? { recent.first { !$0.correct }?.at }

    /// Worth revisiting: a real recent miss, or the student asked for it.
    /// Never a guessed weakness.
    public var isWorthRevisiting: Bool { missed > 0 || skill.prioritized }

    /// "You missed 2 of your last 4 questions." (real values, plural
    /// aware), or the student's own request. Nil when there is no reason.
    public var reviewReason: String? {
        if missed > 0 { return StudyCopy.missedReason(missed: missed, of: attempted) }
        if skill.prioritized { return StudyCopy.savedForReviewReason }
        return nil
    }

    /// "2 of your last 4 correct · since Dec 3", or the empty state.
    public func countsLabel(calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let start = windowStart else { return StudyCopy.noAttempts }
        return StudyCopy.countsLabel(correct: correct, attempted: attempted,
                                     since: StudyCopy.shortDate(start, calendar: calendar, locale: locale))
    }
}

/// Everything the Progress screen shows, derived from the bank.
public struct ProgressSummary: Equatable, Sendable {
    public struct SubjectGroup: Equatable, Sendable, Identifiable {
        public let subject: String
        public let skills: [SkillProgress]
        public var id: String { subject }
    }

    public let groups: [SubjectGroup]
    /// Skills with a real reason to review, most misses first.
    public let worthRevisiting: [SkillProgress]
    public let totalIndependent: Int

    public init(data: StudyBankData) {
        let independent = Eligibility.independentAttempts(in: data)
        let all = data.skills.map { SkillProgress(skill: $0, independent: independent) }
        var bySubject: [String: [SkillProgress]] = [:]
        for progress in all { bySubject[progress.skill.displaySubject, default: []].append(progress) }
        groups = bySubject.keys.sorted { lhs, rhs in
            // "Unassigned" last; the rest alphabetically.
            if lhs == StudyBankData.unassignedSubject { return false }
            if rhs == StudyBankData.unassignedSubject { return true }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }.map { subject in
            SubjectGroup(subject: subject, skills: bySubject[subject, default: []].sorted {
                ($0.recent.first?.at ?? $0.skill.lastUsedAt) > ($1.recent.first?.at ?? $1.skill.lastUsedAt)
            })
        }
        worthRevisiting = all.filter(\.isWorthRevisiting).sorted { lhs, rhs in
            if lhs.missed != rhs.missed { return lhs.missed > rhs.missed }
            if lhs.skill.prioritized != rhs.skill.prioritized { return lhs.skill.prioritized }
            return (lhs.lastMiss ?? .distantPast) > (rhs.lastMiss ?? .distantPast)
        }
        totalIndependent = independent.count
    }
}

/// The Study home card's line (spec §8 "You practiced 3 chemistry topics
/// this week. Try a 5-question review."), from real values only.
public enum WeeklyRecap {
    /// Skills with a graded attempt (any kind) in the last seven days,
    /// counted once each.
    public static func line(data: StudyBankData, now: Date, reviewSize: Int) -> String? {
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600)
        let ids = Set(data.attempts.filter { $0.at >= weekAgo && $0.at <= now }.map(\.skillId))
        let skills = data.skills.filter { ids.contains($0.id) }
        guard !skills.isEmpty else { return nil }
        let subjects = Set(skills.map { $0.displaySubject })
        let subject = subjects.count == 1 && skills[0].assigned ? subjects.first : nil
        return StudyCopy.weeklyRecap(count: skills.count, subject: subject, reviewSize: reviewSize)
    }
}
