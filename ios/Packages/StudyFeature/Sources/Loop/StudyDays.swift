import Foundation
import PersistenceKit

/// The local days on which the student studied. Days are only ever added:
/// removing a topic, reporting a question or changing time zone takes none
/// away. "Delete my data" removes the whole log. Dates only, nothing about
/// what was studied.
public struct StudyDayLog: Codable, Equatable, Sendable {
    public private(set) var days: Set<StudyDay>

    /// Only this week is ever shown, so the newest 60 are plenty. A number of
    /// days, not an age: a clock set ahead for a moment would make every real
    /// day look old.
    static let keepDays = 60

    public init(days: Set<StudyDay> = []) { self.days = days }

    /// Adds the days `data` shows. A day counts for one first answer on a
    /// fresh, unaided problem, right or wrong. A finished review is exactly
    /// that, so it needs no rule of its own. A question reported later still
    /// counts here (the student did the work), though not in Progress.
    /// Call it after every graded answer, in the zone the student is in then.
    public mutating func add(_ data: StudyBankData, now: Date, calendar: Calendar) {
        let today = StudyDay(now, calendar: calendar)
        for attempt in data.attempts where Eligibility.isIndependent(attempt, item: nil) {
            let day = StudyDay(attempt.at, calendar: calendar)
            // Already logged under the zone it happened in: the same moment
            // must not add a neighboring day after a flight. A day in the
            // future means the clock moved back.
            guard day <= today, !logged.contains(attempt.submissionId) else { continue }
            days.insert(day)
            logged.insert(attempt.submissionId)
        }
        days = Set(days.sorted().suffix(Self.keepDays))
        logged.formIntersection(data.attempts.map(\.submissionId))
    }

    /// Submission ids already on a day (local ids, never sent).
    private var logged: Set<String> = []
}

/// "Study days this week", in place of the message streak (R2 fixes, section
/// 8 item 4). It holds this week only: there is no earlier week, no best run
/// and no "missed" to show, so a screen can't show a reset or a loss.
///
/// The week is the calendar's own (Sunday or Monday first, by region).
public struct StudyDays: Equatable, Sendable {
    public static let defaultGoal = 3
    public static let goalRange = 1...7

    public let goal: Int
    /// This week's study days, in order, up to today.
    public let days: [StudyDay]
    /// All seven days of this week, studied or not, in the calendar's order.
    public let week: [StudyDay]

    public var count: Int { days.count }
    public var goalMet: Bool { count >= goal }

    public init(log: StudyDayLog, goal: Int = Self.defaultGoal, now: Date, calendar: Calendar) {
        let today = StudyDay(now, calendar: calendar)
        let back = (today.weekday - calendar.firstWeekday + 7) % 7
        let start = today.adding(-back)
        self.goal = Self.clampGoal(goal)
        days = log.days.filter { $0 >= start && $0 <= today }.sorted()
        week = (0..<7).map { start.adding($0) }
    }

    public static func clampGoal(_ goal: Int) -> Int {
        min(max(goal, goalRange.lowerBound), goalRange.upperBound)
    }

    /// "2 study days this week. Your goal is 3." A week with none yet names
    /// only the goal, so Monday never looks like something was lost.
    public var line: String { LoopCopy.studyDays(count: count, goal: goal) }

    /// What is ready next, in place of "Come back tomorrow to keep it going".
    public static func nextLine(_ queue: ReviewQueue, calendar: Calendar, locale: Locale = .current) -> String {
        if let first = queue.ready.first {
            return LoopCopy.ready(first: first.name, count: queue.ready.count, isReview: queue.ready.allSatisfy(\.tried))
        }
        guard let next = queue.next, let first = next.entries.first else { return LoopCopy.nothingScheduled }
        // Nothing learned yet has to wait for its day.
        guard first.tried else { return LoopCopy.firstProblem(first.name) }
        if queue.today.adding(1) == next.day { return LoopCopy.readyTomorrow(first.name) }
        let date = StudyCopy.shortDate(next.day.start(in: calendar), calendar: calendar, locale: locale)
        return LoopCopy.readyOn(first.name, date: date)
    }
}
