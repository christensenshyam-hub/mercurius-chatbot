import Foundation
import PersistenceKit

/// What the app says about a skill (R2 fixes, section 8 item 5), from counts
/// and dates of first answers on fresh, unaided problems. No percentages.
///
/// The spec's rules, and how its gaps are read (the stricter way each time):
///
/// - The label is worked out by replaying the answers in order. A correct
///   answer gives the best label the evidence supports, and never lowers one.
/// - A miss drops exactly one level: Kept it, Solid for now, Getting there,
///   Limited evidence. It never goes back to "Not tried yet", and a miss
///   never raises a label. So right, right, miss stays at Limited evidence
///   until the next right answer, although two of the last three are right.
/// - Limited evidence comes first: with one or two answers, or all on one
///   day, no higher label is possible, not even Kept it. It is also the
///   floor when no other rule is met (say, three misses on three days).
/// - Getting there: two of the last three right, and those right answers are
///   on at least two days.
/// - Solid for now: the current run of right answers is three or longer and
///   covers at least two days. It lasts through day 14 after the latest right
///   answer; on day 15 it reads Getting there, and a miss then drops from
///   there. A miss never restarts the 14 days.
/// - Kept it: a right answer seven or more calendar days after the previous
///   right one, with no miss between them. It counts from the third answer on,
///   wherever it sits in the current run of right answers. It doesn't expire;
///   a check does come due.
/// - Same-day repeats count as answers but never as another day.
/// - Check due is shown over any label but "Not tried yet" once the review
///   day has begun, the same moment the review appears in the day's list.
///   The label underneath is kept in `level`.
/// - Time zones and answers dated in the future: see `SkillEvidence`.
public enum ProgressLabel: String, CaseIterable, Sendable {
    case notTried
    case limitedEvidence
    case gettingThere
    case solidForNow
    case keptIt
    case checkDue

    public var title: String {
        switch self {
        case .notTried: return "Not tried yet"
        case .limitedEvidence: return "Limited evidence"
        case .gettingThere: return "Getting there"
        case .solidForNow: return "Solid for now"
        case .keptIt: return "Kept it"
        case .checkDue: return "Check due"
        }
    }

    static let solidLastsDays = 14

    /// The level from the answers alone (never `checkDue`).
    static func level(_ evidence: SkillEvidence) -> ProgressLabel {
        var level = ProgressLabel.notTried
        var lastRight: StudyDay?
        for index in evidence.answers.indices {
            let answer = evidence.answers[index]
            level = level.aged(from: lastRight, to: answer.day)
            if answer.correct {
                level = level.higher(earned(evidence, through: index))
                lastRight = answer.day
            } else {
                level = level.droppedOne
            }
        }
        return level.aged(from: lastRight, to: evidence.today)
    }

    /// What the answers up to `index` (a right one) support.
    private static func earned(_ evidence: SkillEvidence, through index: Int) -> ProgressLabel {
        let answers = evidence.answers[...index]
        guard answers.count >= 3, Set(answers.map(\.day)).count >= 2 else { return .limitedEvidence }
        let run = answers.reversed().prefix { $0.correct }
        if (index - run.count + 1...index).contains(where: { evidence.keptGap(at: $0) != nil }) { return .keptIt }
        if run.count >= 3, Set(run.map(\.day)).count >= 2 { return .solidForNow }
        // Two right answers on two days among the last three.
        let right = answers.suffix(3).filter(\.correct)
        return Set(right.map(\.day)).count >= 2 ? .gettingThere : .limitedEvidence
    }

    private static let ladder: [ProgressLabel] = [.notTried, .limitedEvidence, .gettingThere, .solidForNow, .keptIt]

    private var rank: Int { Self.ladder.firstIndex(of: self) ?? 0 }

    private func higher(_ other: ProgressLabel) -> ProgressLabel { other.rank > rank ? other : self }

    private var droppedOne: ProgressLabel { Self.ladder[max(rank - 1, 1)] }

    /// `lastRight` is never nil at Solid for now.
    private func aged(from lastRight: StudyDay?, to day: StudyDay) -> ProgressLabel {
        guard self == .solidForNow, let lastRight else { return self }
        return lastRight.days(to: day) > Self.solidLastsDays ? .gettingThere : self
    }
}

/// One skill's row on the Progress screen.
public struct SkillStanding: Equatable, Sendable, Identifiable {
    public let skillId: UUID
    public let name: String
    /// The label from the answers, without the check-due overlay.
    public let level: ProgressLabel
    public let answered: Int
    public let correct: Int
    /// Different days with an answer.
    public let days: Int
    public let lastAnswered: StudyDay?
    /// The next review's day, past or future.
    public let review: StudyDay?
    public let isCheckDue: Bool

    public var id: UUID { skillId }
    /// What to show.
    public var label: ProgressLabel { isCheckDue ? .checkDue : level }

    public init(skill: StudySkill, data: StudyBankData, tests: [SubjectTest] = [], now: Date, calendar: Calendar) {
        self.init(skill: skill, independent: Eligibility.independentAttempts(in: data), tests: tests,
                  now: now, calendar: calendar)
    }

    /// Every skill in the bank, in its order.
    public static func all(in data: StudyBankData, tests: [SubjectTest] = [], now: Date,
                           calendar: Calendar) -> [SkillStanding] {
        let independent = Dictionary(grouping: Eligibility.independentAttempts(in: data), by: \.skillId)
        return data.skills.map {
            SkillStanding(skill: $0, independent: independent[$0.id] ?? [], tests: tests, now: now, calendar: calendar)
        }
    }

    private init(skill: StudySkill, independent: [StudyAttempt], tests: [SubjectTest], now: Date, calendar: Calendar) {
        let evidence = SkillEvidence(skill: skill, independent: independent, now: now, calendar: calendar)
        let due = ReviewSchedule.state(evidence, tests: tests.filter { $0.covers(skill) }).due
        skillId = skill.id
        name = skill.displayName
        level = ProgressLabel.level(evidence)
        answered = evidence.answers.count
        correct = evidence.answers.filter(\.correct).count
        days = Set(evidence.answers.map(\.day)).count
        lastAnswered = evidence.answers.last?.day
        review = due
        isCheckDue = !evidence.answers.isEmpty && (due.map { $0 <= evidence.today } ?? false)
    }

    /// "3 of 4 first answers right, on 3 days. Last one Dec 20. Next check Dec 28."
    public func summary(calendar: Calendar, locale: Locale = .current) -> String {
        guard let lastAnswered else { return LoopCopy.noAnswers }
        func date(_ day: StudyDay) -> String {
            StudyCopy.shortDate(day.start(in: calendar), calendar: calendar, locale: locale)
        }
        var line = LoopCopy.counts(correct: correct, answered: answered, days: days, last: date(lastAnswered))
        if let review {
            line += " " + (isCheckDue ? LoopCopy.checkDueSince(date(review)) : LoopCopy.nextCheck(date(review)))
        }
        return line
    }
}
