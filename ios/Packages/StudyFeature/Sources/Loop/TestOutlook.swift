import Foundation
import PersistenceKit

/// What the student is told when they set a test date: how many reviews the
/// subject's topics really get before it. Worked out by walking the review
/// list day by day, as if every ready review were done and right, so the
/// daily cap and the other subjects' reviews are counted.
public struct TestOutlook: Equatable, Sendable {
    /// The subject's topics that still have a review planned for this test.
    public let topics: Int
    /// Reviews each of those gets before the test (when cramming: by the end
    /// of tomorrow), fewest first.
    public let reviews: [Int]
    /// Shown as it is.
    public let line: String

    /// `tests` are all the student's tests, this one included. Nil when the
    /// test day has passed.
    public init?(test: SubjectTest, data: StudyBankData, tests: [SubjectTest], now: Date, calendar: Calendar) {
        let today = StudyDay(now, calendar: calendar)
        let daysLeft = today.days(to: test.testDay)
        guard daysLeft >= 0,
              let plan = ReviewSchedule.plan(daysUntilTest: min(test.setOn, today).days(to: test.testDay)) else { return nil }
        let subject = data.skills.filter(test.covers)
        // The last day that helps: the day before the test, or tomorrow when cramming.
        let last = plan.isCramming ? today.adding(1) : test.testDay.adding(-1)

        // Only counting answers matter, and without items they stay counting.
        var ahead = StudyBankData(skills: data.skills, attempts: Eligibility.independentAttempts(in: data))
        ahead.settleFutureDates(now: now)
        var counts: [UUID: Int] = [:]
        for skill in subject {
            let due = ReviewSchedule.nextReview(for: skill, in: ahead, tests: tests, now: now, calendar: calendar)
            if let due, due <= last { counts[skill.id] = 0 }
        }
        var day = today
        while day <= last {
            // Midday, so no clock change moves it to another day.
            let moment = day == today ? now : day.start(in: calendar).addingTimeInterval(12 * 3600)
            for entry in ReviewQueue(data: ahead, tests: tests, now: moment, calendar: calendar).ready {
                counts[entry.skillId]? += 1
                let id = "outlook-\(ahead.attempts.count)"
                ahead.attempts.append(StudyAttempt(itemId: id, skillId: entry.skillId, submissionId: id, at: moment,
                                                   correct: true, isFirst: true, serverEligible: true, origin: "practice"))
            }
            let after = ReviewQueue(data: ahead, tests: tests, now: moment, calendar: calendar)
            guard let next = after.next else { break }
            day = next.day
        }

        topics = counts.count
        reviews = counts.values.sorted()
        if subject.isEmpty {
            line = LoopCopy.noTopics
        } else if plan.isCramming {
            let review = topics == 0 ? LoopCopy.noneLeft
                : LoopCopy.tomorrow(topics: topics, reviewed: reviews.filter { $0 > 0 }.count)
            line = LoopCopy.cramming(daysUntilTest: daysLeft) + " " + review
        } else if let most = reviews.last, most > 0 {
            line = LoopCopy.planned(topics: topics, most: most, everyTopic: reviews.first == most,
                                    without: reviews.filter { $0 == 0 }.count)
        } else {
            line = LoopCopy.noneLeft
        }
    }
}
