import Foundation
import PersistenceKit

/// One answer that counts: a first answer on a fresh, unaided problem
/// (`Eligibility.isIndependent`).
struct SkillAnswer: Equatable, Sendable {
    let at: Date
    let day: StudyDay
    let correct: Bool
}

/// A skill's counting answers, oldest first: the one input to the labels,
/// the review schedule and the effort achievements.
///
/// Answers dated in the future (the clock was ahead) still count, but earn
/// nothing from their date: see `FutureDates`.
/// Time zones: answers are stored as moments and put on days in the
/// calendar's current zone, so travel can move one near midnight to the
/// neighboring day.
struct SkillEvidence: Sendable {
    let answers: [SkillAnswer]
    /// The day of first learning: the skill was saved, or its first answer if earlier.
    let learned: StudyDay
    let today: StudyDay

    /// `independent` is `Eligibility.independentAttempts(in:)`; other skills' answers are ignored.
    init(skill: StudySkill, independent: [StudyAttempt], now: Date, calendar: Calendar) {
        let today = StudyDay(now, calendar: calendar)
        let mine = FutureDates.settled(independent.filter { $0.skillId == skill.id }, savedAt: skill.createdAt, now: now)
        answers = mine.map {
            let at = min($0.at, now)
            return SkillAnswer(at: at, day: StudyDay(at, calendar: calendar), correct: $0.correct)
        }
        let saved = min(StudyDay(skill.createdAt, calendar: calendar), today)
        learned = min(saved, answers.first?.day ?? saved)
        self.today = today
    }

    static let keptAfterDays = 7

    /// Days since the previous correct answer, when answer `index` shows the
    /// skill was kept: correct, seven or more days after a correct one, with
    /// no miss in between (a miss means it had to be relearned).
    func keptGap(at index: Int) -> Int? {
        guard index > 0, answers[index].correct, answers[index - 1].correct else { return nil }
        let gap = answers[index - 1].day.days(to: answers[index].day)
        return gap >= Self.keptAfterDays ? gap : nil
    }
}

/// Answers dated later than now: the clock was ahead when they were given,
/// so their real day is unknown. Each is read as given right after the
/// skill's last answer with a believable date (or when the skill was saved,
/// if there is none). That keeps the answer and makes no gap before it, so by
/// itself it can't show a kept skill or a review done.
enum FutureDates {
    /// A clock corrected by a few minutes isn't a wrong date.
    static let slack: TimeInterval = 3600

    /// One skill's answers, oldest first, with future dates replaced.
    static func settled(_ attempts: [StudyAttempt], savedAt: Date, now: Date) -> [StudyAttempt] {
        var sorted = attempts.enumerated()
            .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        let latest = now.addingTimeInterval(slack)
        guard let first = sorted.firstIndex(where: { $0.at > latest }) else { return sorted }
        // A millisecond apart, so the order survives saving.
        let step = 0.001
        let count = Double(sorted.count + 1)
        let anchor = first > 0 ? sorted[first - 1].at : savedAt > latest ? now.addingTimeInterval(-step * count) : savedAt
        for index in first..<sorted.count {
            sorted[index].at = anchor.addingTimeInterval(step * Double(index - first + 1))
        }
        return sorted
    }
}

extension StudyBankData {
    /// Replaces future dates for good, by the rule in `FutureDates`. Without
    /// it, a wrong date would start to count once that day came. Call it on
    /// launch and before recording a graded answer, and save the bank when it
    /// returns true. (If the app isn't opened between the clock being
    /// corrected and that day, nothing can tell the date was wrong.)
    @discardableResult
    public mutating func settleFutureDates(now: Date) -> Bool {
        let latest = now.addingTimeInterval(FutureDates.slack)
        guard attempts.contains(where: { $0.at > latest }) || skills.contains(where: { $0.createdAt > latest }) else {
            return false
        }
        var dates: [UUID: Date] = [:]
        let independent = Dictionary(grouping: Eligibility.independentAttempts(in: self), by: \.skillId)
        for index in skills.indices {
            let skill = skills[index]
            for attempt in FutureDates.settled(independent[skill.id] ?? [], savedAt: skill.createdAt, now: now) {
                dates[attempt.id] = attempt.at
            }
            if skill.createdAt > latest { skills[index].createdAt = now }
        }
        for index in attempts.indices where attempts[index].at > latest {
            // One that doesn't count (a retry, a hint) only needs a date that isn't ahead.
            attempts[index].at = dates[attempts[index].id] ?? now
        }
        return true
    }
}
