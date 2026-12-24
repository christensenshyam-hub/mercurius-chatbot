import CryptoKit
import Foundation
import PersistenceKit

/// The achievements that replace "First Steps" (one message) and "Deep
/// Diver" (20 messages): a problem answered alone, a due review done, and a
/// skill still there after seven days (R2 fixes, section 8 item 3).
///
/// They come only from graded practice answers. Nothing in a chat can earn
/// one, so a message count can't, and neither can a safety turn.
/// Older achievements: see `AchievementPolicy`.
public struct EffortAchievement: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// The first fresh problem answered alone, right or wrong. Once.
        case ownAnswer
        /// The first due review finished, right or wrong. Once. Never the
        /// first answer on a skill: there was nothing to review.
        case reviewDone
        /// Right again seven or more days later. Once per skill.
        case keptSkill
    }

    public let kind: Kind
    public let skillId: UUID
    public let at: Date
    /// Days between the two right answers, for `keptSkill`.
    public let days: Int?
    /// The skill's subject and name as a digest salted with `skillId`: finds
    /// the skill again when its id has gone (merged with its twin, removed
    /// and added again), and says nothing readable. Achievements are kept
    /// even when topics aren't.
    private let key: String?

    init(kind: Kind, skill: StudySkill, at: Date, days: Int? = nil) {
        self.init(kind: kind, skillId: skill.id, at: at, days: days,
                  key: Self.key(skillId: skill.id, subject: skill.subject, name: skill.displayName))
    }

    init(kind: Kind, skillId: UUID, at: Date, days: Int? = nil, key: String? = nil) {
        self.kind = kind
        self.skillId = skillId
        self.at = at
        self.days = days
        self.key = key
    }

    private static func key(skillId: UUID, subject: String, name: String) -> String {
        let text = [skillId.uuidString, subject, StudyBankData.normalize(name)].joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether it was earned on a skill of this name, in this subject or
    /// with none given on one side.
    private func isNamed(as skill: StudySkill) -> Bool {
        guard let key else { return false }
        let subjects = skill.assigned ? [skill.subject, StudyBankData.unassignedSubject]
            : StudySubject.allCases.map(\.rawValue)
        return subjects.contains { Self.key(skillId: skillId, subject: $0, name: skill.displayName) == key }
    }

    /// Its skill among `skills`, by id, else by name. Nil once it was removed.
    func skill(in skills: [StudySkill]) -> StudySkill? {
        skills.first { $0.id == skillId } ?? skills.first(where: isNamed)
    }

    public var title: String {
        switch kind {
        case .ownAnswer: return "Your own answer"
        case .reviewDone: return "Review done"
        case .keptSkill: return "Still there"
        }
    }

    /// Plain information: what happened, not praise.
    public var detail: String {
        switch kind {
        case .ownAnswer: return "You answered a fresh problem on your own."
        case .reviewDone: return "You did a review when it was due."
        case .keptSkill: return "You still had this after \(days ?? SkillEvidence.keptAfterDays) days."
        }
    }

    /// For its row in the chat (`AchievementStore.show`). No topic names: only
    /// what happened.
    public var row: Achievement {
        let symbol = switch kind {
        case .ownAnswer: "pencil"
        case .reviewDone: "arrow.clockwise"
        case .keptSkill: "calendar"
        }
        return Achievement(id: "\(Achievement.effortPrefix)\(kind.rawValue).\(skillId)", title: title, detail: detail,
                           symbol: symbol)
    }

    /// `other` was earned for the same thing. Its skill may have another id
    /// by now: then the name says so, or the answer itself (the labels were
    /// edited to match another skill).
    private func isSame(_ other: EffortAchievement, in data: StudyBankData) -> Bool {
        guard kind == other.kind else { return false }
        if kind != .keptSkill || skillId == other.skillId { return true }
        guard data.skill(id: other.skillId) == nil, let skill = data.skill(id: skillId) else { return false }
        return other.at == at || other.isNamed(as: skill)
    }

    /// Those `data` shows that aren't in `earned` yet, oldest first. `data`
    /// has each skill once (`StudyBankData.shown`), as the screen does. The
    /// caller saves them; an earned one is never taken back, even if the
    /// topic is removed or the question reported later.
    public static func newlyEarned(in data: StudyBankData, tests: [SubjectTest], earned: [EffortAchievement],
                                   now: Date, calendar: Calendar) -> [EffortAchievement] {
        let independent = Dictionary(grouping: Eligibility.independentAttempts(in: data), by: \.skillId)
        var found: [EffortAchievement] = []
        for skill in data.skills {
            let evidence = SkillEvidence(skill: skill, independent: independent[skill.id] ?? [], now: now, calendar: calendar)
            func add(_ kind: Kind, _ at: Date, days: Int? = nil) {
                found.append(EffortAchievement(kind: kind, skill: skill, at: at, days: days))
            }
            if let first = evidence.answers.first { add(.ownAnswer, first.at) }
            if let review = ReviewSchedule.state(evidence, tests: tests.filter { $0.covers(skill) }).completions.first(where: \.isReview) {
                add(.reviewDone, review.answer.at)
            }
            if let index = evidence.answers.indices.first(where: { evidence.keptGap(at: $0) != nil }) {
                add(.keptSkill, evidence.answers[index].at, days: evidence.keptGap(at: index))
            }
        }
        var fresh: [EffortAchievement] = []
        for candidate in found.sorted(by: { $0.at < $1.at })
        where !(earned + fresh).contains(where: { candidate.isSame($0, in: data) }) {
            fresh.append(candidate)
        }
        return fresh
    }
}
