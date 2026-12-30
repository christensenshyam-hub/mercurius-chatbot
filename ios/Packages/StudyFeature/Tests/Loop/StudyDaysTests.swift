import Foundation
import Testing
@testable import StudyFeature
import PersistenceKit

@Suite("Study days this week (R2 fixes, section 8 item 4)")
struct StudyDaysTests {
    private func week(_ log: StudyDayLog, today: Int, goal: Int = 3, calendar: Calendar = chicago) -> StudyDays {
        StudyDays(log: log, goal: goal, now: at(today, 20), calendar: calendar)
    }

    private func log(_ bank: LoopBank, today: Int) -> StudyDayLog {
        var log = StudyDayLog()
        log.add(bank.data, now: at(today, 20), calendar: chicago)
        return log
    }

    @Test("A day counts for one fresh problem tried, right or wrong, and once however many")
    func whatCounts() {
        let (bank, _) = LoopBank.history(parse("0- 1+ 1+ 1-"))
        let days = week(log(bank, today: 1), today: 1)
        #expect(days.days == [dayZero, dayZero.adding(1)])
        #expect(days.count == 2)
    }

    @Test("The week is seven days from the calendar's first, with the study days and today in it", arguments: [1, 2])
    func wholeWeek(firstWeekday: Int) {
        var calendar = chicago
        calendar.firstWeekday = firstWeekday
        let (bank, _) = LoopBank.history(parse("0+ 2+"))
        for today in 2..<9 {
            let days = week(log(bank, today: today), today: today, calendar: calendar)
            #expect(days.week.count == 7 && days.week.first?.weekday == firstWeekday)
            #expect(zip(days.week, days.week.dropFirst()).allSatisfy { $0.adding(1) == $1 })
            #expect(days.week.contains(dayZero.adding(today)) && Set(days.days).isSubset(of: days.week))
        }
    }

    @Test("A finished due review counts")
    func reviewCounts() {
        let (bank, skill) = LoopBank.history(parse("0+ 2-"))
        let evidence = SkillEvidence(skill: skill, independent: bank.data.attempts, now: at(2, 20), calendar: chicago)
        #expect(ReviewSchedule.state(evidence, tests: []).completions.count == 1)
        #expect(week(log(bank, today: 2), today: 2).count == 2)
    }

    @Test("Saving a topic, a retry, a hint first or a revealed answer don't")
    func whatDoesNot() {
        var bank = LoopBank()
        let skill = bank.skill()
        let item = bank.answer(skill, false, at: at(0))
        bank.answer(skill, true, at: at(1), item: item)
        bank.answer(skill, true, at: at(2), hint: true)
        bank.answer(skill, true, at: at(3), revealed: true)
        #expect(week(log(bank, today: 3), today: 3).days == [dayZero])
        #expect(log(LoopBank.history([]).bank, today: 0).days.isEmpty)
    }

    @Test("Nothing takes a day away: a reported question, a removed topic, a flight, a clock moved back")
    func neverLost() {
        var (bank, _) = LoopBank.history(parse("0+ 1+"))
        var log = log(bank, today: 1)
        let before = log.days
        bank.data.markReported(itemId: "item-0")
        log.add(bank.data, now: at(1, 21), calendar: chicago)
        #expect(log.days == before)
        log.add(StudyBankData(), now: at(1, 21), calendar: chicago)
        #expect(log.days == before)
        log.add(StudyBankData(), now: at(0, 1), calendar: chicago)
        #expect(log.days == before)
    }

    @Test("A clock set far ahead and back takes no day away, with the topics saved or gone", arguments: [true, false])
    func clockAheadAndBack(saved: Bool) {
        var (bank, skill) = LoopBank.history(parse("0+ 1+ 2-"))
        var log = log(bank, today: 2)
        bank.answer(skill, true, at: at(99))
        log.add(saved ? bank.data : StudyBankData(), now: at(99, 20), calendar: chicago)
        #expect(week(log, today: 2).count == 3)
        bank.data.settleFutureDates(now: at(2, 20))
        log.add(saved ? bank.data : StudyBankData(), now: at(2, 20), calendar: chicago)
        #expect(week(log, today: 2).count == 3)
    }

    @Test("A flight adds no second day for the same answer")
    func flight() {
        var bank = LoopBank()
        bank.answer(bank.skill(), true, at: at(0, 23))
        var log = log(bank, today: 1)
        log.add(bank.data, now: at(1, 20), calendar: loopCalendar("Asia/Tokyo"))
        #expect(log.days == [dayZero])
    }

    @Test("An answer dated in the future waits until its day")
    func futureAnswer() {
        let (bank, _) = LoopBank.history(parse("5+"))
        var log = log(bank, today: 1)
        #expect(log.days.isEmpty)
        log.add(bank.data, now: at(5, 20), calendar: chicago)
        #expect(log.days == [dayZero.adding(5)])
    }

    @Test("The week is the calendar's, Sunday or Monday first")
    func weekEdges() {
        // Day 0 is a Monday, so day -1 is a Sunday.
        let log = StudyDayLog(days: Set((-2...6).map(dayZero.adding)))
        #expect(week(log, today: 5).days.first == dayZero.adding(-1))
        #expect(week(log, today: 5).count == 7)
        #expect(week(log, today: 6).days == [dayZero.adding(6)], "a new week")
        var monday = chicago
        monday.firstWeekday = 2
        #expect(week(log, today: 6, calendar: monday).count == 7)
        #expect(week(log, today: 3).days.last == dayZero.adding(3), "nothing past today")
    }

    @Test("The week with a DST change has seven days")
    func daylightSaving() {
        let sunday = dayZero.days(to: StudyDay(year: 2026, month: 3, day: 8))
        let log = StudyDayLog(days: Set((0..<7).map { dayZero.adding(sunday + $0) }))
        #expect(week(log, today: sunday + 6).count == 7)
    }

    @Test("The goal is 3 unless the student picks 1 to 7")
    func goal() {
        #expect(StudyDays(log: StudyDayLog(), now: at(0), calendar: chicago).goal == 3)
        #expect([0, 1, 7, 8].map(StudyDays.clampGoal) == [1, 1, 7, 7])
        let log = StudyDayLog(days: [dayZero, dayZero.adding(1)])
        #expect(week(log, today: 1, goal: 2).goalMet)
        #expect(!week(log, today: 1, goal: 3).goalMet)
    }

    @Test("No line shows a reset, a loss or a zero")
    func lines() {
        let log = StudyDayLog(days: [dayZero, dayZero.adding(1)])
        #expect(week(log, today: 1).line == "2 study days this week. Your goal is 3.")
        #expect(week(log, today: 1, goal: 2).line == "2 study days this week. That's your goal.")
        #expect(week(log, today: 6).line == "Your goal this week is 3 study days.")
        #expect(week(log, today: 6, goal: 1).line == "Your goal this week is 1 study day.")
    }

    @Test("The log survives saving, and keeps the newest 60 days")
    func saved() throws {
        let (bank, _) = LoopBank.history((0..<70).map { ($0, true) })
        var log = log(bank, today: 69)
        #expect(try JSONDecoder().decode(StudyDayLog.self, from: JSONEncoder().encode(log)) == log)
        #expect(log.days == Set((10..<70).map(dayZero.adding)))
        log.add(bank.data, now: at(69, 21), calendar: chicago)
        #expect(log.days.count == 60, "the old ones don't come back")
    }

    @Test("What is ready next, instead of 'come back tomorrow'")
    func next() {
        func line(_ bank: LoopBank, today: Int) -> String {
            let queue = ReviewQueue(data: bank.data, tests: [], now: at(today), calendar: chicago)
            return StudyDays.nextLine(queue, calendar: chicago, locale: Locale(identifier: "en_US"))
        }
        var bank = LoopBank()
        #expect(line(bank, today: 0) == "Ready when you are: a fresh problem on any topic.")
        bank.answer(bank.skill("Chain rule"), true, at: at(0))
        #expect(line(bank, today: 0) == "Next up: a short review of Chain rule, ready Jan 7.")
        #expect(line(bank, today: 1) == "Next up: a short review of Chain rule, ready tomorrow.")
        #expect(line(bank, today: 2) == "Ready now: a short review of Chain rule.")
        bank.answer(bank.skill("Limits", savedOn: 1), true, at: at(1))
        #expect(line(bank, today: 3) == "Ready now: 2 short reviews, starting with Chain rule.")
    }

    @Test("A topic nobody has practiced is a first problem, never a review")
    func nextUntried() {
        var bank = LoopBank()
        func line(_ today: Int) -> String {
            let queue = ReviewQueue(data: bank.data, tests: [], now: at(today), calendar: chicago)
            return StudyDays.nextLine(queue, calendar: chicago, locale: Locale(identifier: "en_US"))
        }
        bank.skill("Punnett squares")
        #expect(line(0) == "Ready when you are: a first problem on Punnett squares.")
        #expect(line(3) == "Ready now: a first problem on Punnett squares.")
        bank.answer(bank.skill("Limits", savedOn: 1), true, at: at(1))
        #expect(line(3) == "Ready now: 2 short problems, starting with Punnett squares.")
    }
}

@Suite("Effort achievements (R2 fixes, section 8 item 3)")
struct EffortAchievementTests {
    private func earned(_ answers: String, today: Int, before: [EffortAchievement] = []) -> [EffortAchievement] {
        let (bank, _) = LoopBank.history(parse(answers))
        return EffortAchievement.newlyEarned(in: bank.data, tests: [], earned: before, now: at(today, 20), calendar: chicago)
    }

    @Test("An own answer, a due review, a skill kept seven days")
    func rules() {
        #expect(earned("", today: 0).isEmpty)
        #expect(earned("0-", today: 0).map(\.kind) == [.ownAnswer])
        #expect(earned("0+ 1+", today: 1).map(\.kind) == [.ownAnswer], "early practice is not a due review")
        #expect(earned("0+ 2-", today: 2).map(\.kind) == [.ownAnswer, .reviewDone])
        #expect(earned("0+ 2+ 8+", today: 8).map(\.kind) == [.ownAnswer, .reviewDone], "six days")
        #expect(earned("0+ 2+ 9+", today: 9).map(\.kind) == [.ownAnswer, .reviewDone, .keptSkill])
        #expect(earned("0+ 2+ 5- 9+", today: 9).map(\.kind) == [.ownAnswer, .reviewDone], "missed in between")
    }

    @Test("The first answer on a topic is no review, however long it was saved")
    func firstAnswerIsNoReview() {
        #expect(earned("5-", today: 5).map(\.kind) == [.ownAnswer])
        #expect(earned("5+ 7+", today: 7).map(\.kind) == [.ownAnswer], "not due for a week after a late first answer")
        #expect(earned("5- 7+", today: 7).map(\.kind) == [.ownAnswer, .reviewDone])
    }

    @Test("Worded as information, with the real number of days")
    func words() {
        let kept = earned("0+ 8+", today: 8).last
        #expect(kept?.detail == "You still had this after 8 days.")
        #expect(kept?.days == 8)
        #expect(earned("0+", today: 0).first?.detail == "You answered a fresh problem on your own.")
        #expect(earned("0+ 2+", today: 2).last?.detail == "You did a review when it was due.")
    }

    @Test("Each is new once; keeping a second skill is new again")
    func once() {
        var bank = LoopBank()
        for name in ["one", "two"] {
            let skill = bank.skill(name)
            bank.answer(skill, true, at: at(0))
            bank.answer(skill, true, at: at(7))
            bank.answer(skill, true, at: at(20))
        }
        func fresh(_ before: [EffortAchievement]) -> [EffortAchievement] {
            EffortAchievement.newlyEarned(in: bank.data, tests: [], earned: before, now: at(20, 20), calendar: chicago)
        }
        let first = fresh([])
        #expect(first.filter { $0.kind == .ownAnswer }.count == 1)
        #expect(first.filter { $0.kind == .reviewDone }.count == 1)
        #expect(first.filter { $0.kind == .keptSkill }.count == 2)
        #expect(fresh(first).isEmpty)
    }

    @Test("An answer dated ahead earns no kept skill and no review, however long it waits")
    func futureAnswer() {
        for day in 2...19 {
            #expect(earned("0+ 1+ 20+", today: day).map(\.kind) == [.ownAnswer], "day \(day)")
        }
        var (bank, _) = LoopBank.history(parse("0+ 1+ 20+"))
        bank.data.settleFutureDates(now: at(2))
        for day in [2, 8, 12, 19, 20, 30] {
            let found = EffortAchievement.newlyEarned(in: bank.data, tests: [], earned: [], now: at(day, 20), calendar: chicago)
            #expect(found.map(\.kind) == [.ownAnswer], "settled, day \(day)")
        }
    }

    @Test("Aided answers and any number of chat questions earn nothing")
    func notMessages() {
        var bank = LoopBank()
        let skill = bank.skill()
        bank.data.skills[0].encounterCount = 500
        bank.answer(skill, true, at: at(0), hint: true)
        bank.answer(skill, true, at: at(9), revealed: true)
        #expect(EffortAchievement.newlyEarned(in: bank.data, tests: [], earned: [], now: at(9), calendar: chicago).isEmpty)
    }
}

@Suite("Loop copy")
struct LoopCopyTests {
    @Test("No percentage, streak, countdown or guilt in any line")
    func calm() {
        var lines = [LoopCopy.noAnswers, LoopCopy.nothingScheduled, LoopCopy.reminderTitle, LoopCopy.reminderBody,
                     LoopCopy.counts(correct: 1, answered: 3, days: 2, last: "Jan 5"), LoopCopy.checkDueSince("Jan 5"),
                     LoopCopy.nextCheck("Jan 5"), LoopCopy.ready(first: "Limits", count: 2),
                     LoopCopy.ready(first: "Limits", count: 1, isReview: false), LoopCopy.firstProblem("Limits"),
                     LoopCopy.ready(first: "Limits", count: 2, isReview: false), LoopCopy.readyTomorrow("Limits"),
                     LoopCopy.readyOn("Limits", date: "Jan 5"), LoopCopy.noTopics, LoopCopy.noneLeft,
                     LoopCopy.planned(topics: 1, most: 3, everyTopic: true, without: 0),
                     LoopCopy.planned(topics: 4, most: 1, everyTopic: true, without: 0),
                     LoopCopy.planned(topics: 12, most: 3, everyTopic: false, without: 2),
                     LoopCopy.tomorrow(topics: 1, reviewed: 1), LoopCopy.tomorrow(topics: 3, reviewed: 3),
                     LoopCopy.tomorrow(topics: 12, reviewed: 5)]
        lines += [LoopCopy.readyTitle, LoopCopy.readyNote, LoopCopy.testDatesTitle, LoopCopy.testDatesNote,
                  LoopCopy.addTestDate, LoopCopy.changeTestDate, LoopCopy.saveDate, LoopCopy.removeDate,
                  LoopCopy.dateNotSaved, LoopCopy.testOn("Jan 5"), LoopCopy.reminderOffer, LoopCopy.reminderToggle]
        lines += [LoopCopy.reminderRules, LoopCopy.remindMe, LoopCopy.noReminder, LoopCopy.turnOffLater,
                  LoopCopy.schoolDays("3 PM"), LoopCopy.weekends("3 PM"), LoopCopy.everyDay("3 PM"),
                  LoopCopy.notificationsOff, LoopCopy.openSettings]
        lines += (0...7).map { LoopCopy.studyDays(count: $0, goal: 3) }
        lines += (0...2).map(LoopCopy.cramming)
        lines += EffortAchievement.Kind.allCases.flatMap { kind -> [String] in
            let achievement = EffortAchievement(kind: kind, skillId: UUID(), at: at(0), days: 8)
            return [achievement.title, achievement.detail]
        }
        let banned = ["%", "percent", "streak", "lost", "missed", "don't forget", "hurry", "days left", "keep it going",
                      "come back", "failed", "—", "!"]
        for line in lines {
            for word in banned { #expect(!line.lowercased().contains(word), "\(line)") }
        }
    }
}
