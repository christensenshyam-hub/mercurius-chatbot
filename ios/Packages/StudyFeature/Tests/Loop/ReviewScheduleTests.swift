import Foundation
import Testing
@testable import StudyFeature
import PersistenceKit

@Suite("Review schedule (R2 fixes, section 9 item 1)")
struct ReviewScheduleTests {
    private func test(on day: Int, setOn: Int = 0, subject: String = "Mathematics") -> SubjectTest {
        SubjectTest(subject: subject, testDay: dayZero.adding(day), setOn: dayZero.adding(setOn))
    }

    private func due(_ answers: String, tests: [SubjectTest] = [], savedOn: Int = 0, today: Int) -> Int? {
        let (bank, skill) = LoopBank.history(parse(answers), savedOn: savedOn)
        return ReviewSchedule.nextReview(for: skill, in: bank.data, tests: tests, now: at(today, 20), calendar: chicago)
            .map { dayZero.days(to: $0) }
    }

    static let planned: [(Int, [Int])] = [
        (5, [1, 2, 4]), (10, [2, 5, 9]), (14, [2, 6, 13]), (30, [5, 14, 27]),
        (2, [1]), (1, [1]), (0, [1]),
        // Between them.
        (3, [1, 2]), (4, [1, 2, 3]), (7, [1, 3, 6]),
    ]

    @Test("The spec's days", arguments: planned)
    func examples(daysOut: Int, days: [Int]) {
        #expect(ReviewSchedule.plan(daysUntilTest: daysOut)?.days == days)
    }

    @Test("Every horizon from 0 to 60: spacing, range, count and order")
    func everyHorizon() throws {
        var previous: [Int] = []
        for horizon in 0...60 {
            let plan = try #require(ReviewSchedule.plan(daysUntilTest: horizon))
            #expect(plan.isCramming == (horizon <= 2))
            #expect(plan.days.count == (horizon <= 2 ? 1 : horizon == 3 ? 2 : 3), "\(horizon)")
            #expect((plan.days.first ?? 0) >= 1, "\(horizon): never the day of first learning")
            #expect(zip(plan.days, plan.days.dropFirst()).allSatisfy { $1 - $0 >= 1 }, "\(horizon)")
            if horizon > 2 { #expect((plan.days.last ?? 0) < horizon, "\(horizon): before the test") }
            // A test further away never brings a review closer.
            #expect(zip(previous, plan.days).allSatisfy { $0 <= $1 }, "\(horizon)")
            previous = plan.days
            // "About" 15, 45 and 90 percent: within a day where there is room.
            if horizon >= 7 {
                for (day, percent) in zip(plan.days, ReviewSchedule.percents) {
                    #expect(abs(Double(day) - Double(percent * horizon) / 100) <= 1, "\(horizon)")
                }
            }
        }
        #expect(ReviewSchedule.plan(daysUntilTest: -1) == nil)
    }

    @Test("A test date: reviews on days 2, 5 and 9, then none until the test")
    func testDate() {
        let tests = [test(on: 10)]
        #expect(due("0+", tests: tests, today: 0) == 2)
        #expect(due("0+ 1+", tests: tests, today: 1) == 2, "extra practice moves nothing")
        #expect(due("0+ 2+", tests: tests, today: 2) == 5)
        #expect(due("0+ 2-", tests: tests, today: 2) == 5, "a miss keeps the plan")
        #expect(due("0+ 2+ 5+", tests: tests, today: 5) == 9)
        #expect(due("0+ 2+ 5+ 9+", tests: tests, today: 9) == nil)
        #expect(due("0+", tests: tests, today: 4) == 2, "overdue, still one")
        #expect(due("0+ 6+", tests: tests, today: 6) == 9, "one late review covers both missed days")
        #expect(due("0+ 2+ 5+ 9+", tests: tests, today: 11) == 30, "after the test, the gaps again: 2, 7, then 21 from day 9")
    }

    @Test("Day 0 is the later of setting the date and first learning the skill")
    func dayZeroOfAPlan() {
        // Learned day 0, date set on day 4 for day 14: 10 days out.
        #expect(due("0+ 4+", tests: [test(on: 14, setOn: 4)], today: 4) == 6)
        // Date set on day 0, skill first learned on day 4.
        #expect(due("4+", tests: [test(on: 14)], savedOn: 4, today: 4) == 6)
        // Learned after the test: the test says nothing about it.
        #expect(due("4+", tests: [test(on: 3)], savedOn: 4, today: 4) == 6)
    }

    @Test("Two days out: one review the next day")
    func cramming() {
        #expect(due("0+", tests: [test(on: 2)], today: 0) == 1)
        #expect(due("0+ 1+", tests: [test(on: 2)], today: 1) == nil)
        #expect(due("0+", tests: [test(on: 0)], today: 0) == 1)
    }

    @Test("Another subject's test changes nothing; of two tests the nearest leads")
    func whichTest() {
        #expect(due("0+ 2+", tests: [test(on: 10, subject: "Biology")], today: 2) == 9)
        #expect(due("0+", tests: [test(on: 10, subject: "mathematics")], today: 0) == 2)
        #expect(due("0+", tests: [test(on: 30), test(on: 5)], today: 0) == 1)
        #expect(due("0+", tests: [test(on: 30), test(on: 5)], today: 6) == 5, "then the later one")
    }

    @Test("No date: 2, 7, 21, 60 days, and 60 again")
    func gaps() {
        #expect(due("", today: 0) == 2)
        #expect(due("0+", today: 0) == 2)
        #expect(due("0+ 2+", today: 2) == 9)
        #expect(due("0+ 2+ 9+", today: 9) == 30)
        #expect(due("0+ 2+ 9+ 30+", today: 30) == 90)
        #expect(due("0+ 2+ 9+ 30+ 90+", today: 90) == 150)
        #expect(due("0+ 2+ 5+", today: 5) == 9, "early practice moves nothing")
        #expect(due("0+ 4+", today: 4) == 11, "a late review counts from the day it was done")
        #expect(due("0+ 2+ 2+", today: 2) == 9, "a second one the same day moves nothing")
    }

    @Test("A miss at any step returns to the 2-day gap")
    func missReturns() {
        #expect(due("0-", today: 0) == 2)
        #expect(due("0+ 2-", today: 2) == 4)
        #expect(due("0+ 2+ 9+ 30-", today: 30) == 32)
        #expect(due("0+ 2+ 9+ 15-", today: 15) == 17, "before the due day too")
        #expect(due("0+ 2+ 9- 11+", today: 11) == 18, "and climbs again")
        #expect(due("0+ 2- 2+", today: 2) == 4)
    }

    @Test("Days hold across DST and in unusual zones", arguments: [
        "America/Chicago", "Australia/Lord_Howe", "America/Sao_Paulo", "Asia/Kathmandu", "Pacific/Kiritimati", "UTC",
    ])
    func zones(zone: String) {
        let calendar = loopCalendar(zone)
        // Every day of 2018, a year with a midnight DST change in São Paulo.
        let first = StudyDay(year: 2018, month: 1, day: 1)
        for offset in 0..<365 {
            let day = first.adding(offset)
            let start = day.start(in: calendar)
            #expect(StudyDay(start, calendar: calendar) == day)
            #expect(StudyDay(start.addingTimeInterval(-1), calendar: calendar) == day.adding(-1))
        }
        for start in [60, 90, 270, 300] {
            let learned = first.adding(start)
            let evening = learned.start(in: calendar).addingTimeInterval(20 * 3600)
            let skill = StudySkill(subject: "Biology", topic: "T", skill: "S", objective: "", createdAt: evening)
            let due = ReviewSchedule.nextReview(for: skill, in: StudyBankData(skills: [skill]), tests: [],
                                                now: evening, calendar: calendar)
            #expect(due == learned.adding(2))
        }
    }

    @Test("A test day stays its day after a flight, and is saved as a plain date")
    func testDayTravels() throws {
        let saved = try JSONEncoder().encode(test(on: 10))
        #expect(String(decoding: saved, as: UTF8.self).contains("\"2026-01-15\""))
        #expect(try JSONDecoder().decode(SubjectTest.self, from: saved) == test(on: 10))
        #expect(throws: (any Error).self) { try JSONDecoder().decode(StudyDay.self, from: Data("\"soon\"".utf8)) }
    }

    @Test("Clock moved back: a date set in the future still plans from today")
    func clockMovedBack() {
        #expect(due("0+", tests: [test(on: 14, setOn: 9)], today: 4) == 6)
    }

    // MARK: - The day's list

    private func queue(_ bank: LoopBank, tests: [SubjectTest] = [], today: Int) -> ReviewQueue {
        ReviewQueue(data: bank.data, tests: tests, now: at(today, 16), calendar: chicago)
    }

    @Test("Five skills a day, missed first, then the longest waiting; the rest wait a day")
    func dailyCap() {
        var bank = LoopBank()
        for n in 0..<7 { bank.answer(bank.skill("old \(n)", savedOn: n), true, at: at(n)) }
        let missed = bank.skill("missed", savedOn: 7)
        bank.answer(missed, false, at: at(7))
        let list = queue(bank, today: 10)
        #expect(list.ready.map(\.name) == ["missed", "old 0", "old 1", "old 2", "old 3"])
        #expect(list.next?.day == dayZero.adding(11))
        #expect(list.next?.entries.map(\.name) == ["old 4", "old 5", "old 6"])
    }

    @Test("Reviews done today use up the five")
    func doneToday() {
        var bank = LoopBank()
        let skills = (0..<7).map { bank.skill("skill \($0)") }
        for skill in skills { bank.answer(skill, true, at: at(0)) }
        #expect(queue(bank, today: 2).ready.count == 5)
        for skill in skills.prefix(4) { bank.answer(skill, true, at: at(2, 9)) }
        #expect(queue(bank, today: 2).doneToday == 4)
        #expect(queue(bank, today: 2).ready.count == 1)
        bank.answer(skills[4], false, at: at(2, 9))
        let full = queue(bank, today: 2)
        #expect(full.ready.isEmpty)
        #expect(full.next?.day == dayZero.adding(3))
        #expect(full.next?.entries.count == 2)
    }

    @Test("Never more than five on any day, and no skill twice", arguments: [1, 6, 23, 80])
    func capHolds(count: Int) {
        var bank = LoopBank()
        for n in 0..<count { bank.answer(bank.skill("s\(n)", savedOn: n % 4), n % 3 > 0, at: at(n % 4)) }
        let days = queue(bank, today: 5).days
        #expect(days.allSatisfy { $0.entries.count <= ReviewQueue.dailyCap })
        let ids = days.flatMap { $0.entries.map(\.skillId) }
        #expect(ids.count == count)
        #expect(Set(ids).count == count)
        #expect(days.allSatisfy { day in day.entries.allSatisfy { $0.due <= day.day } })
    }

    @Test("An answer dated ahead is no finished review and uses up none of today's five")
    func futureAnswerIsNoReview() {
        let (bank, _) = LoopBank.history(parse("0+ 1+ 20+"))
        for day in 2...19 {
            let list = queue(bank, today: day)
            #expect(list.doneToday == 0, "day \(day)")
            #expect(list.ready.map(\.due) == [dayZero.adding(2)], "day \(day)")
        }
    }

    // MARK: - What the student is told

    /// `count` skills answered on day 0, then the line shown when the test is set that day.
    private func outlook(_ count: Int, testOn day: Int, other: Int = 0) -> TestOutlook? {
        var bank = LoopBank()
        for n in 0..<count { bank.answer(bank.skill("s\(n)"), true, at: at(0)) }
        for n in 0..<other { bank.answer(bank.skill("b\(n)", subject: "Biology"), false, at: at(0)) }
        let test = test(on: day)
        return TestOutlook(test: test, data: bank.data, tests: [test], now: at(0, 20), calendar: chicago)
    }

    @Test("One topic: its real number of reviews")
    func outlookForOne() {
        #expect(outlook(1, testOn: 10)?.line == "3 short reviews are planned before your test.")
        #expect(outlook(1, testOn: 3)?.line == "2 short reviews are planned before your test.")
        #expect(outlook(0, testOn: 10)?.line == "Save a topic in this subject and its reviews are planned before your test.")
        #expect(outlook(1, testOn: -1) == nil)
    }

    @Test("Up to five topics: each gets them all")
    func outlookForFive() {
        #expect(outlook(5, testOn: 10)?.reviews == [3, 3, 3, 3, 3])
        #expect(outlook(5, testOn: 10)?.line == "3 short reviews of each topic are planned before your test.")
    }

    @Test("More than five: the cap's real effect, never a promise it can't keep")
    func outlookForMany() {
        #expect(outlook(10, testOn: 5)?.reviews == [1, 1, 1, 1, 1, 3, 3, 3, 3, 3])
        #expect(outlook(10, testOn: 5)?.line == "Up to 3 short reviews of each topic are planned before your test, at most 5 a day.")
        #expect(outlook(12, testOn: 10)?.reviews.first == 2)
        #expect(outlook(12, testOn: 10)?.line == "Up to 3 short reviews of each topic are planned before your test, at most 5 a day.")
        let crowded = outlook(30, testOn: 5)
        #expect(crowded?.reviews.filter { $0 == 0 }.count == 10)
        #expect(crowded?.line.hasSuffix("That leaves 10 of 30 topics with no review before it.") == true)
    }

    @Test("Two days or fewer says it is cramming, and how many topics fit tomorrow")
    func outlookWhenCramming() {
        let fades = "This is cramming: it can help for the test, but it fades fast."
        #expect(outlook(1, testOn: 2)?.line == "Your test is very close. \(fades) One review is set for tomorrow.")
        #expect(outlook(3, testOn: 1)?.line == "Your test is tomorrow. \(fades) One review of each topic is set for tomorrow.")
        #expect(outlook(1, testOn: 0)?.line
            == "Your test is today, so there's no time to space reviews before it. One review is set for tomorrow.")
        #expect(outlook(12, testOn: 2)?.line
            == "Your test is very close. \(fades) There's room for 5 of 12 topics tomorrow, at most 5 reviews a day.")
    }

    @Test("Another subject's reviews take their share of the five")
    func outlookSharesTheCap() {
        // Four missed Biology topics are due on day 2 and go first.
        #expect(outlook(5, testOn: 3)?.reviews == [2, 2, 2, 2, 2])
        #expect(outlook(5, testOn: 3, other: 4)?.reviews == [1, 1, 1, 1, 2])
    }

    @Test("Every line the student can be told matches doing each day's list", arguments: [3, 5, 8, 14])
    func outlookMatchesARealStudent(daysOut: Int) {
        var bank = LoopBank()
        let skills = (0..<9).map { bank.skill("s\($0)") }
        for skill in skills { bank.answer(skill, true, at: at(0)) }
        let test = test(on: daysOut)
        let told = TestOutlook(test: test, data: bank.data, tests: [test], now: at(0, 20), calendar: chicago)
        var done: [UUID: Int] = [:]
        for day in 0..<daysOut {
            for entry in queue(bank, tests: [test], today: day).ready {
                bank.answer(skills.first { $0.id == entry.skillId }!, true, at: at(day, 16))
                done[entry.skillId, default: 0] += 1
            }
        }
        #expect(told?.reviews == skills.map { done[$0.id] ?? 0 }.sorted())
    }
}
