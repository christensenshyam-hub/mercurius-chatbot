import Foundation
import Testing
@testable import StudyFeature
import PersistenceKit

@Suite("Review reminders (R2 fixes, section 9 item 2)")
struct ReviewReminderPlannerTests {
    /// The rule, written again from the spec and read off a real clock.
    private func isQuiet(_ date: Date, _ calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.weekday, .hour], from: date)
        let hour = parts.hour!
        let schoolDay = (2...6).contains(parts.weekday!)
        return hour >= 21 || hour < 7 || (schoolDay && (8..<15).contains(hour))
    }

    /// `count` skills, one learned each day from `first`.
    private func bank(_ count: Int, from first: Int = 0) -> LoopBank {
        var bank = LoopBank()
        for n in 0..<count { bank.answer(bank.skill("s\(n)", savedOn: first + n), true, at: at(first + n)) }
        return bank
    }

    private func plan(_ bank: LoopBank, _ time: ReminderTime, now: Date, calendar: Calendar = chicago, isOn: Bool = true,
                      taken: Set<StudyDay> = []) -> [ReviewReminder] {
        var log = ReviewReminderLog()
        return replan(bank, time, &log, now: now, calendar: calendar, isOn: isOn, taken: taken)
    }

    private func replan(_ bank: LoopBank, _ time: ReminderTime, _ log: inout ReviewReminderLog, now: Date,
                        calendar: Calendar = chicago, isOn: Bool = true, taken: Set<StudyDay> = [],
                        tests: [SubjectTest] = []) -> [ReviewReminder] {
        let queue = ReviewQueue(data: bank.data, tests: tests, now: now, calendar: calendar)
        return ReviewReminderPlanner.plan(queue: queue, time: time, isOn: isOn, log: &log, taken: taken, now: now,
                                          calendar: calendar)
    }

    @Test("A reminder can't be made for any quiet minute of the week")
    func everyMinuteOfAWeek() {
        var allowed = 0
        for day in 0..<7 {
            for minute in 0..<1440 {
                let time = ReminderTime(hour: minute / 60, minute: minute % 60)
                let reminder = ReviewReminder(day: dayZero.adding(day), time: time)
                #expect((reminder == nil) == isQuiet(at(day, time.hour, time.minute), chicago))
                if reminder != nil { allowed += 1 }
            }
        }
        // Five school days of 1 + 6 hours, two weekend days of 14.
        #expect(allowed == 5 * 7 * 60 + 2 * 14 * 60)
    }

    static let clockChanges: [(String, Int, Int, Int)] = [
        ("America/Chicago", 2026, 3, 1), ("America/Chicago", 2026, 10, 25), ("Europe/London", 2026, 3, 22),
        ("Australia/Lord_Howe", 2026, 4, 1), ("America/Sao_Paulo", 2018, 10, 28), ("Africa/Cairo", 2026, 4, 19),
    ]

    @Test("Whatever time the student picks, nothing planned is quiet, on every weekday and across DST", arguments: clockChanges)
    func everyChosenMinute(zone: String, year: Int, month: Int, day: Int) {
        let calendar = loopCalendar(zone)
        let start = StudyDay(year: year, month: month, day: day)
        // 75 skills saved on the first day: five reviews a day from day 2 to day 16.
        let now = start.start(in: calendar).addingTimeInterval(13 * 3600)
        let skills = (0..<75).map {
            StudySkill(subject: "Biology", topic: "T", skill: "s\($0)", objective: "", createdAt: now)
        }
        let queue = ReviewQueue(data: StudyBankData(skills: skills), tests: [], now: now, calendar: calendar)
        #expect(queue.days.map(\.day) == (2...16).map(start.adding))
        var bad: [String] = []
        for minute in 0..<1440 {
            let chosen = ReminderTime(hour: minute / 60, minute: minute % 60)
            var log = ReviewReminderLog()
            let plan = ReviewReminderPlanner.plan(queue: queue, time: chosen, isOn: true, log: &log, now: now, calendar: calendar)
            if plan.count != 15 { bad.append("\(plan.count) for \(minute)") }
            if Set(plan.map(\.day)).count != plan.count { bad.append("two on a day for \(minute)") }
            for reminder in plan {
                let date = calendar.date(from: reminder.fireDate(in: calendar))!
                let clock = calendar.dateComponents([.hour, .minute], from: date)
                if clock.hour != reminder.time.hour || clock.minute != reminder.time.minute { bad.append("moved: \(reminder)") }
                if isQuiet(date, calendar) || date <= now { bad.append("\(reminder)") }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(3))")
    }

    static let moved: [(Int, Int, Int)] = [
        // chosen, on a school day, on a weekend
        (16 * 60, 16 * 60, 16 * 60),
        (7 * 60, 7 * 60, 7 * 60),
        (8 * 60, 7 * 60 + 59, 8 * 60),
        (10 * 60, 7 * 60 + 59, 10 * 60),
        (13 * 60, 15 * 60, 13 * 60),
        (14 * 60 + 59, 15 * 60, 14 * 60 + 59),
        (21 * 60, 20 * 60 + 59, 20 * 60 + 59),
        (60, 20 * 60 + 59, 20 * 60 + 59),
        (5 * 60, 7 * 60, 7 * 60),
        (11 * 60 + 29, 7 * 60 + 59, 11 * 60 + 29),
        (11 * 60 + 30, 15 * 60, 11 * 60 + 30),
    ]

    @Test("A quiet choice moves to the nearest allowed time", arguments: moved)
    func nearest(chosen: Int, school: Int, weekend: Int) {
        let time = ReminderTime(minuteOfDay: chosen)
        #expect(QuietHours.nearest(to: time, schoolDay: true).minuteOfDay == school)
        #expect(QuietHours.nearest(to: time, schoolDay: false).minuteOfDay == weekend)
    }

    @Test("Nearest is right for every minute, and a tie goes later")
    func nearestForEveryMinute() {
        for school in [true, false] {
            let allowed = (0..<1440).filter { QuietHours.isAllowed(ReminderTime(minuteOfDay: $0), schoolDay: school) }
            for minute in 0..<1440 {
                func distance(_ other: Int) -> Int { min(abs(other - minute), 1440 - abs(other - minute)) }
                let best = allowed.map(distance).min()!
                let found = QuietHours.nearest(to: ReminderTime(minuteOfDay: minute), schoolDay: school).minuteOfDay
                #expect(found == allowed.last { distance($0) == best })
            }
        }
    }

    @Test("Out-of-range times are pulled into the day")
    func validated() {
        #expect(ReminderTime(hour: 99, minute: -4) == ReminderTime(hour: 23, minute: 0))
        #expect(ReminderTime(hour: -1, minute: 75) == ReminderTime(hour: 0, minute: 59))
    }

    @Test("One a day, only on days with a review, and none with the switch off")
    func oneADay() {
        // Reviews due on days 2, 3 and 4 (Wednesday to Friday).
        let plan = plan(bank(3), ReminderTime(hour: 16, minute: 30), now: at(2, 9))
        #expect(plan.map(\.id) == ["mercurius.review.2026-01-07", "mercurius.review.2026-01-08", "mercurius.review.2026-01-09"])
        #expect(plan.allSatisfy { $0.fireDate(in: chicago).hour == 16 && $0.fireDate(in: chicago).minute == 30 })
        #expect(self.plan(bank(3), ReminderTime(hour: 16, minute: 30), now: at(2, 9), isOn: false).isEmpty)
        #expect(self.plan(LoopBank(), ReminderTime(hour: 16, minute: 30), now: at(2, 9)).isEmpty)
    }

    @Test("The same moment in whatever calendar the device uses, and tied to no zone",
          arguments: [Calendar.Identifier.gregorian, .buddhist, .japanese, .islamicUmmAlQura, .hebrew, .chinese])
    func deviceCalendar(identifier: Calendar.Identifier) throws {
        var device = Calendar(identifier: identifier)
        for zone in ["America/Chicago", "Asia/Tokyo"] {
            device.timeZone = try #require(TimeZone(identifier: zone))
            for n in stride(from: 0, through: 400, by: 7) {
                let day = dayZero.adding(n)
                let parts = try #require(ReviewReminder(day: day, time: ReminderTime(hour: 16, minute: 0))).fireDate(in: device)
                #expect(device.date(from: parts) == at(n, 16, in: loopCalendar(zone)), "\(day) \(zone)")
                // A calendar brings its zone, and a flight would then move the time.
                #expect(parts.calendar == nil && parts.timeZone == nil)
            }
        }
    }

    @Test("A day that already has a reminder gets no second")
    func takenDays() {
        let plan = plan(bank(3), ReminderTime(hour: 16, minute: 30), now: at(2, 9), taken: [dayZero.adding(3)])
        #expect(plan.map(\.day) == [dayZero.adding(2), dayZero.adding(4)])
    }

    @Test("Today only while its time is ahead")
    func today() {
        let one = bank(1)
        let time = ReminderTime(hour: 16, minute: 0)
        #expect(plan(one, time, now: at(2, 15, 59)).map(\.day) == [dayZero.adding(2)])
        #expect(plan(one, time, now: at(2, 16)).map(\.day) == [dayZero.adding(3)])
        #expect(plan(one, time, now: at(9, 12)).map(\.day) == [dayZero.adding(9)], "one, however late")
    }

    private let four = ReminderTime(hour: 16, minute: 0)
    private let seven = ReminderTime(hour: 19, minute: 0)

    @Test("No second one the same day: a changed time, a relaunch, the switch off and on")
    func neverTwiceADay() throws {
        // Due on days 2 and 3.
        let two = bank(2)
        var log = ReviewReminderLog()
        let first = replan(two, four, &log, now: at(2, 9))
        #expect(first.map(\.day) == [dayZero.adding(2), dayZero.adding(3)])
        // Day 2's went off at 16:00. At 16:30 the student picks 19:00.
        let changed = replan(two, seven, &log, now: at(2, 16, 30))
        #expect(changed.map(\.day) == [dayZero.adding(3)])
        #expect(log.lastFired == dayZero.adding(2))
        // Relaunched, from the saved log.
        var saved = try JSONDecoder().decode(ReviewReminderLog.self, from: JSONEncoder().encode(log))
        #expect(saved == log)
        let relaunched = replan(two, seven, &saved, now: at(2, 17))
        #expect(relaunched.map(\.day) == [dayZero.adding(3)])
        let off = replan(two, seven, &saved, now: at(2, 17, 5), isOn: false)
        #expect(off.isEmpty)
        let on = replan(two, seven, &saved, now: at(2, 17, 10))
        #expect(on.map(\.day) == [dayZero.adding(3)])
    }

    @Test("Before it goes off, a changed time moves it")
    func movedBeforeItsTime() {
        let one = bank(1)
        var log = ReviewReminderLog()
        _ = replan(one, four, &log, now: at(2, 9))
        let moved = replan(one, seven, &log, now: at(2, 15, 59))
        #expect(moved.map(\.day) == [dayZero.adding(2)])
        #expect(moved.first?.time == seven)
        #expect(log.lastFired == nil)
    }

    @Test("A flight brings no second one, west or east, or back over the date line")
    func flights() {
        let two = bank(2), three = bank(3)
        let west = loopCalendar("America/Los_Angeles")
        var log = ReviewReminderLog()
        _ = replan(two, four, &log, now: at(2, 9))
        // 16:30 in Chicago is 14:30 in Los Angeles: 16:00 comes round again.
        let afterWest = replan(two, four, &log, now: at(2, 16, 30), calendar: west)
        #expect(afterWest.map(\.day) == [dayZero.adding(3)])

        // Planned in Los Angeles, already past 16:00 in Chicago.
        var east = ReviewReminderLog()
        _ = replan(two, four, &east, now: at(2, 9), calendar: west)
        let afterEast = replan(two, seven, &east, now: at(2, 16, 30))
        #expect(afterEast.map(\.day) == [dayZero.adding(3)])

        // Went off in Tokyo on day 3, which is still day 2 in Honolulu.
        let tokyo = loopCalendar("Asia/Tokyo")
        var line = ReviewReminderLog()
        _ = replan(three, four, &line, now: at(3, 9, in: tokyo), calendar: tokyo)
        let later = replan(three, four, &line, now: at(3, 17, in: tokyo), calendar: loopCalendar("Pacific/Honolulu"))
        #expect(line.lastFired == dayZero.adding(3))
        #expect(later.allSatisfy { $0.day > dayZero.adding(3) })
    }

    @Test("An undone review is reminded once, however often the app is opened")
    func onceForEachReview() {
        var log = ReviewReminderLog()
        var fired: [StudyDay] = []
        let one = bank(1)
        for day in 0...40 {
            for hour in [9, 17, 20] {
                let now = at(day, hour)
                fired += replan(one, four, &log, now: now).map(\.day).filter { $0 == dayZero.adding(day) }
            }
        }
        #expect(fired == [dayZero.adding(2)])
    }

    @Test("With a test in 10 days, days 2, 5 and 9 each get one, though none is done")
    func onceForEachPlannedDay() {
        let one = bank(1)
        let test = SubjectTest(subject: one.data.skills[0].subject, testDay: dayZero.adding(10), setOn: dayZero)
        // The app is never opened again: all three are already with iOS.
        var log = ReviewReminderLog()
        #expect(replan(one, four, &log, now: at(0, 9), tests: [test]).map(\.day) == [2, 5, 9].map(dayZero.adding))
        // Opened every day, still nothing done: the same three, once each.
        log = ReviewReminderLog()
        var fired: [StudyDay] = []
        for day in 0...10 {
            for hour in [9, 17, 20] {
                fired += replan(one, four, &log, now: at(day, hour), tests: [test]).map(\.day).filter { hour == 9 && $0 == dayZero.adding(day) }
            }
        }
        #expect(fired == [2, 5, 9].map(dayZero.adding))
    }

    @Test("A new review of the same skill gets its own")
    func nextReviewIsNew() {
        var bank = LoopBank()
        let skill = bank.skill()
        bank.answer(skill, true, at: at(0))
        var log = ReviewReminderLog()
        let first = replan(bank, four, &log, now: at(0, 18))
        #expect(first.map(\.day) == [dayZero.adding(2)])
        let undone = replan(bank, four, &log, now: at(3, 9))
        #expect(undone.isEmpty, "gone off, still undone")
        bank.answer(skill, true, at: at(4, 9))
        let next = replan(bank, four, &log, now: at(4, 10))
        #expect(next.map(\.day) == [dayZero.adding(11)])
    }

    @Test("One reminder stands for every review ready that day")
    func oneForSeveral() {
        // Due on days 2 and 3. Planned after 16:00 on day 2, both wait for day 3.
        let two = bank(2)
        var log = ReviewReminderLog()
        let first = replan(two, four, &log, now: at(2, 17))
        #expect(first.map(\.day) == [dayZero.adding(3)])
        let after = replan(two, four, &log, now: at(3, 17))
        #expect(after.isEmpty)
        let muchLater = replan(two, four, &log, now: at(9, 9))
        #expect(muchLater.isEmpty)
    }

    @Test("A clock that was a year ahead doesn't silence reminders for a year")
    func clockWasAhead() {
        var two = bank(2)
        var log = ReviewReminderLog()
        _ = replan(two, four, &log, now: at(365, 9))
        _ = replan(two, four, &log, now: at(366, 9))
        #expect(log.lastFired == dayZero.adding(365))
        // Back on day 2, with a topic first learned that day.
        two.answer(two.skill("new", savedOn: 2), true, at: at(2, 8))
        let back = replan(two, four, &log, now: at(2, 9))
        #expect(back.map(\.day) == [dayZero.adding(4)], "the new review only")
        #expect(log.lastFired == dayZero.adding(2), "none today, to be safe")
    }

    @Test("Bounded in number and reach")
    func bounded() {
        let plan = plan(bank(200), ReminderTime(hour: 16, minute: 0), now: at(0, 12))
        #expect(plan.count == ReviewReminderPlanner.limit)
        let far = self.plan(bank(1, from: 100), ReminderTime(hour: 16, minute: 0), now: at(0, 12))
        #expect(far.allSatisfy { dayZero.days(to: $0.day) <= ReviewReminderPlanner.horizonDays })
    }

    @Test("Every reminder says the same thing and names no subject")
    func wording() {
        let plan = plan(bank(3), ReminderTime(hour: 16, minute: 0), now: at(0, 18))
        #expect(Set(plan.map(\.body)) == ["A short review is ready whenever you'd like it."])
    }
}
