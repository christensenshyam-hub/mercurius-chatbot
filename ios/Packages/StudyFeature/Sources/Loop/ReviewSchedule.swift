import Foundation
import PersistenceKit

/// A test the student set for a subject.
public struct SubjectTest: Codable, Equatable, Sendable {
    public var subject: String
    public var testDay: StudyDay
    /// The day the student set (or last changed) it.
    public var setOn: StudyDay

    public init(subject: String, testDay: StudyDay, setOn: StudyDay) {
        self.subject = subject
        self.testDay = testDay
        self.setOn = setOn
    }

    /// By the fixed list (`StudySubject`), whatever name the date was set under.
    func covers(_ skill: StudySkill) -> Bool {
        StudySubject.canonical(subject).rawValue == skill.displaySubject
    }
}

/// When a skill is reviewed (R2 fixes, section 9 item 1). A review is one
/// fresh problem answered unaided, so only `SkillEvidence` answers move it.
///
/// With a test date, day 0 is the day the date was set, or the day the skill
/// was first learned if that is later. Rounding rule for `D` days remaining:
///   1. 15, 45 and 90 percent of `D`, to the nearest day, halves up.
///   2. The first is at least day 1 (never the day of first learning), each
///      next one at least a day later.
///   3. The last is at most day `D - 1`, the day before the test, and the
///      others move back to stay a day apart.
/// Rule 3 is why 5 days gives 1, 2, 4 (4.5 rounds to 5, the test day).
/// Three days out only has room for two reviews (days 1 and 2).
/// Two days or fewer: one review the next day, and it is called cramming.
///
/// A review done late covers every planned day up to then: they never pile
/// up. An answer before a planned day is extra practice and moves nothing. A
/// miss keeps the plan. Once the test (or the last planned day, if later) is
/// over, the gaps below take over again.
///
/// With no date the gaps are 2, 7, 21, then 60 days each time. The first
/// starts at the day of first learning. A correct answer on or after the due
/// day moves to the next gap; an early one moves nothing; a miss at any time
/// goes back to 2 days.
public enum ReviewSchedule {
    public static let percents = [15, 45, 90]
    public static let gaps = [2, 7, 21, 60]
    public static let crammingDays = 2

    public struct Plan: Equatable, Sendable {
        /// Days after day 0.
        public let days: [Int]
        /// Two days or fewer: too late to space anything, and the app says so
        /// (`TestOutlook.line`).
        public let isCramming: Bool
    }

    /// One skill's days. The daily cap can move them: see `ReviewQueue`.
    /// Nil when the test day has passed.
    public static func plan(daysUntilTest days: Int) -> Plan? {
        guard days >= 0 else { return nil }
        guard days > crammingDays else {
            return Plan(days: [1], isCramming: true)
        }
        var planned: [Int] = []
        for percent in percents {
            let nearest = (percent * days + 50) / 100
            planned.append(max(nearest, (planned.last ?? 0) + 1))
        }
        var latest = days - 1
        for index in planned.indices.reversed() {
            planned[index] = min(planned[index], latest)
            latest = planned[index] - 1
        }
        planned.removeAll { $0 < 1 }
        return Plan(days: planned, isCramming: false)
    }

    /// The review days for a skill, for a test. Nil when the skill was
    /// learned (or the date set) after the test.
    static func reviewDays(test: SubjectTest, learned: StudyDay) -> [StudyDay]? {
        let start = max(test.setOn, learned)
        return plan(daysUntilTest: start.days(to: test.testDay))?.days.map(start.adding)
    }

    /// A due problem the student did, right or wrong. The first ever on a
    /// skill fills its place in the day's five, but nothing was learned
    /// before it, so it is no review.
    struct Completion: Equatable, Sendable {
        let due: StudyDay
        let answer: SkillAnswer
        let isReview: Bool
    }

    struct State: Equatable, Sendable {
        /// The next review's day. Nil between a plan's last review and its test.
        let due: StudyDay?
        /// The rest of a test plan's days after `due`. Empty without one.
        let later: [StudyDay]
        let completions: [Completion]
        /// The latest answer was a miss.
        let lastWasMiss: Bool
    }

    /// `tests` are the ones covering this skill.
    static func state(_ evidence: SkillEvidence, tests: [SubjectTest]) -> State {
        let plans = tests.compactMap { test -> (from: StudyDay, through: StudyDay, testDay: StudyDay, days: [StudyDay])? in
            var test = test
            test.setOn = min(test.setOn, evidence.today) // clock moved back
            guard let days = reviewDays(test: test, learned: evidence.learned), let last = days.last else { return nil }
            return (test.setOn, max(test.testDay, last), test.testDay, days)
        }.sorted { $0.testDay < $1.testDay }

        var step = 0
        var gapDue = evidence.learned.adding(gaps[0])
        var lastDay: StudyDay?
        var completions: [Completion] = []

        func due(on day: StudyDay) -> StudyDay? {
            // The nearest test wins.
            guard let plan = plans.first(where: { $0.from <= day && day <= $0.through }) else { return gapDue }
            return plan.days.first { planned in lastDay.map { planned > $0 } ?? true }
        }

        for (index, answer) in evidence.answers.enumerated() {
            if let due = due(on: answer.day), answer.day >= due {
                completions.append(Completion(due: due, answer: answer, isReview: index > 0))
            }
            if !answer.correct {
                step = 0
                gapDue = answer.day.adding(gaps[0])
            } else if answer.day >= gapDue {
                step = min(step + 1, gaps.count - 1)
                gapDue = answer.day.adding(gaps[step])
            }
            lastDay = answer.day
        }
        let next = due(on: evidence.today)
        let plan = plans.first { $0.from <= evidence.today && evidence.today <= $0.through }
        return State(due: next, later: next.map { next in plan?.days.filter { $0 > next } ?? [] } ?? [], completions: completions,
                     lastWasMiss: evidence.answers.last.map { !$0.correct } ?? false)
    }

    /// The day a skill's next review is due, or nil when none is planned.
    public static func nextReview(for skill: StudySkill, in data: StudyBankData, tests: [SubjectTest],
                                  now: Date, calendar: Calendar) -> StudyDay? {
        let evidence = SkillEvidence(skill: skill, independent: Eligibility.independentAttempts(in: data),
                                     now: now, calendar: calendar)
        return state(evidence, tests: tests.filter { $0.covers(skill) }).due
    }
}

/// The reviews for today and the days ahead: at most five skills a day,
/// missed ones first, then the longest waiting. What doesn't fit waits for
/// the next day. Reviews already done today use up today's five.
public struct ReviewQueue: Equatable, Sendable {
    public static let dailyCap = 5

    public struct Entry: Equatable, Sendable {
        public let skillId: UUID
        public let name: String
        public let due: StudyDay
        public let missed: Bool
        /// Answered before. If not, it is a first problem, not a review.
        public let tried: Bool
        /// A test's planned days after `due`: reviews of their own, which
        /// come whether or not the student does this one.
        var later: [StudyDay] = []

        func due(on day: StudyDay) -> Entry {
            Entry(skillId: skillId, name: name, due: day, missed: missed, tried: tried)
        }
    }

    public struct Day: Equatable, Sendable {
        public let day: StudyDay
        public let entries: [Entry]
    }

    public let today: StudyDay
    public let doneToday: Int
    /// Days with a review, soonest first, if the student does each day's.
    public let days: [Day]

    /// Ready now.
    public var ready: [Entry] { days.first { $0.day == today }?.entries ?? [] }
    /// The first day after today with a review.
    public var next: Day? { days.first { $0.day > today } }

    public init(data: StudyBankData, tests: [SubjectTest], now: Date, calendar: Calendar) {
        let independent = Dictionary(grouping: Eligibility.independentAttempts(in: data), by: \.skillId)
        let today = StudyDay(now, calendar: calendar)
        var waiting: [Entry] = []
        var done = 0
        for skill in data.skills {
            let evidence = SkillEvidence(skill: skill, independent: independent[skill.id] ?? [], now: now, calendar: calendar)
            let state = ReviewSchedule.state(evidence, tests: tests.filter { $0.covers(skill) })
            if state.completions.contains(where: { $0.answer.day == today }) { done += 1 }
            if let due = state.due {
                waiting.append(Entry(skillId: skill.id, name: skill.shownName, due: due, missed: state.lastWasMiss,
                                     tried: !evidence.answers.isEmpty, later: state.later))
            }
        }
        waiting.sort {
            if $0.missed != $1.missed { return $0.missed }
            if $0.due != $1.due { return $0.due < $1.due }
            return $0.skillId.uuidString < $1.skillId.uuidString
        }

        var days: [Day] = []
        var day = today
        var room = max(0, Self.dailyCap - done)
        while !waiting.isEmpty {
            let taken = Array(waiting.filter { $0.due <= day }.prefix(room))
            if !taken.isEmpty {
                days.append(Day(day: day, entries: taken))
                let ids = Set(taken.map(\.skillId))
                waiting.removeAll { ids.contains($0.skillId) }
            }
            // Straight to the next day that has something.
            guard let earliest = waiting.map(\.due).min() else { break }
            day = max(day.adding(1), earliest)
            room = Self.dailyCap
        }
        self.today = today
        self.doneToday = done
        self.days = days
    }
}
