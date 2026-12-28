import Foundation
import Testing
@testable import StudyFeature
import PersistenceKit

@Suite("Progress labels (R2 fixes, section 8 item 5)")
struct ProgressLabelTests {
    struct Fixture: CustomTestStringConvertible, Sendable {
        let answers: String
        let today: Int
        let level: ProgressLabel
        let why: String
        init(_ answers: String, on today: Int, _ level: ProgressLabel, _ why: String) {
            (self.answers, self.today, self.level, self.why) = (answers, today, level, why)
        }
        var testDescription: String { "\(answers.isEmpty ? "none" : answers) on day \(today): \(level) (\(why))" }
    }

    private func standing(_ answers: String, on today: Int, hour: Int = 20) -> SkillStanding {
        let (bank, skill) = LoopBank.history(parse(answers))
        return SkillStanding(skill: skill, data: bank.data, now: at(today, hour), calendar: chicago)
    }

    static let fixtures: [Fixture] = [
        Fixture("", on: 0, .notTried, "no answers"),
        Fixture("", on: 90, .notTried, "never becomes anything by waiting"),
        // Not tried to Limited evidence.
        Fixture("0+", on: 0, .limitedEvidence, "one answer"),
        Fixture("0-", on: 0, .limitedEvidence, "one miss"),
        Fixture("0+ 1+", on: 1, .limitedEvidence, "two answers on two days"),
        Fixture("0+ 0+ 0+ 0+", on: 0, .limitedEvidence, "all on one day"),
        Fixture("0+ 8+", on: 8, .limitedEvidence, "two answers can't be Kept it"),
        Fixture("0- 1- 2-", on: 2, .limitedEvidence, "no other rule fits"),
        Fixture("0- 1+ 1+", on: 1, .limitedEvidence, "right answers on one day only"),
        Fixture("0+ 1+ 2-", on: 2, .limitedEvidence, "a miss never raises a label"),
        // Limited evidence to Getting there.
        Fixture("0- 1+ 2+", on: 2, .gettingThere, "two of three on two days"),
        Fixture("0+ 1- 2+", on: 2, .gettingThere, "two of three on two days"),
        Fixture("0+ 1+ 2- 3+", on: 3, .gettingThere, "the next right answer"),
        // To Solid for now.
        Fixture("0+ 1+ 2+", on: 2, .solidForNow, "three in a row, from Limited"),
        Fixture("0+ 0+ 1+", on: 1, .solidForNow, "three in a row on two days"),
        Fixture("0+ 1+ 1+ 1+", on: 1, .solidForNow, "the run covers two days"),
        Fixture("0- 1+ 2+ 3+", on: 3, .solidForNow, "from Getting there"),
        Fixture("0- 1+ 1+ 1+", on: 1, .limitedEvidence, "three in a row on one day"),
        // Solid for now lasts 14 days.
        Fixture("0+ 1+ 2+", on: 16, .solidForNow, "day 14 after the latest right answer"),
        Fixture("0+ 1+ 2+", on: 17, .gettingThere, "day 15 after it"),
        // To Kept it.
        Fixture("0+ 1+ 2+ 9+", on: 9, .keptIt, "seven days later, from Solid"),
        Fixture("0+ 1+ 2+ 8+", on: 8, .solidForNow, "six days later"),
        Fixture("0- 1+ 2+ 9+", on: 9, .keptIt, "from Getting there"),
        Fixture("0+ 0+ 7+", on: 7, .keptIt, "from Limited evidence"),
        Fixture("0+ 1+ 2+ 30+", on: 30, .keptIt, "from an aged Solid"),
        Fixture("0+ 1+ 5- 9+", on: 9, .gettingThere, "a miss in between isn't kept"),
        Fixture("0+ 0+ 8+", on: 8, .keptIt, "the gap before the third answer"),
        Fixture("0+ 8+ 9+", on: 9, .keptIt, "the gap before the second, once there are three"),
        Fixture("0+ 8+ 8+", on: 8, .keptIt, "the same, on two days"),
        Fixture("0+ 8+ 9- 10+", on: 10, .gettingThere, "a miss since the gap: not kept"),
        Fixture("0+ 1+ 2+ 9+", on: 200, .keptIt, "doesn't expire"),
        Fixture("0+ 1+ 2+ 9+ 10+", on: 10, .keptIt, "a right answer never lowers it"),
        // A miss drops one level, from each.
        Fixture("0+ 1+ 2+ 9+ 10-", on: 10, .solidForNow, "Kept to Solid"),
        Fixture("0+ 1+ 2+ 9+ 10- 11-", on: 11, .gettingThere, "Kept, two misses"),
        Fixture("0+ 1+ 2+ 9+ 10- 11- 12-", on: 12, .limitedEvidence, "Kept, three misses"),
        Fixture("0+ 1+ 2+ 9+ 10- 11- 12- 13-", on: 13, .limitedEvidence, "never back to Not tried"),
        Fixture("0+ 1+ 2+ 3-", on: 3, .gettingThere, "Solid to Getting"),
        Fixture("0- 1+ 2+ 3-", on: 3, .limitedEvidence, "Getting to Limited"),
        Fixture("0+ 1+ 2+ 20-", on: 20, .limitedEvidence, "an aged Solid drops from Getting there"),
        Fixture("0+ 1+ 2+ 2-", on: 2, .gettingThere, "a miss on the same day still drops"),
        // Back up after a miss.
        Fixture("0+ 1+ 2+ 9+ 10- 11+", on: 11, .solidForNow, "stays Solid"),
        Fixture("0+ 1+ 2+ 3- 4+ 5+ 6+", on: 6, .solidForNow, "three in a row again"),
        // A miss doesn't restart the 14 days: they run from the last right answer.
        Fixture("0+ 1+ 2+ 9+ 10-", on: 23, .solidForNow, "day 14 after day 9"),
        Fixture("0+ 1+ 2+ 9+ 10-", on: 24, .gettingThere, "day 15 after day 9"),
        Fixture("0+ 1+ 2+ 9+ 200-", on: 200, .gettingThere, "Kept drops to a Solid that has aged"),
        Fixture("0+ 1+ 2+ 9+ 200- 201-", on: 201, .limitedEvidence, "and the next miss drops from there"),
    ]

    @Test("Every rule and every move between labels, with dates", arguments: fixtures)
    func levels(fixture: Fixture) {
        #expect(standing(fixture.answers, on: fixture.today).level == fixture.level)
    }

    @Test("A miss never raises a label and drops at most one; a right answer never lowers one")
    func everyShortHistory() {
        let order: [ProgressLabel] = [.notTried, .limitedEvidence, .gettingThere, .solidForNow, .keptIt]
        func rank(_ label: ProgressLabel) -> Int { order.firstIndex(of: label)! }
        let gaps = [0, 1, 7]
        var checked = 0
        // Every history of up to four answers with gaps of 0, 1 or 7 days.
        func grow(_ answers: [(Int, Bool)], _ before: ProgressLabel) {
            guard answers.count < 4 else { return }
            for gap in answers.isEmpty ? [0] : gaps {
                for correct in [true, false] {
                    let next = answers + [((answers.last?.0 ?? 0) + gap, correct)]
                    let (bank, skill) = LoopBank.history(next)
                    let after = SkillStanding(skill: skill, data: bank.data, now: at(next.last!.0, 23), calendar: chicago).level
                    if correct {
                        #expect(rank(after) >= rank(before), "\(next)")
                    } else {
                        #expect(rank(after) == max(rank(before) - 1, 1), "\(next)")
                    }
                    checked += 1
                    grow(next, after)
                }
            }
        }
        grow([], .notTried)
        #expect(checked == 2 + 12 + 72 + 432)
    }

    @Test("Check due covers any tried label once the review day begins, and keeps the level under it")
    func checkDue() {
        // First learned day 0, so the first check is day 2.
        let before = standing("0+", on: 1, hour: 23)
        #expect(!before.isCheckDue)
        #expect(before.label == .limitedEvidence)
        #expect(before.review == dayZero.adding(2))
        let due = standing("0+", on: 2, hour: 0)
        #expect(due.label == .checkDue)
        #expect(due.level == .limitedEvidence)
        // Right on day 2, then day 9: next checks on days 9 and 30.
        #expect(standing("0+ 0+ 2+", on: 9).label == .checkDue)
        #expect(standing("0+ 0+ 2+", on: 9).level == .solidForNow)
        #expect(standing("0+ 0+ 2+ 9+", on: 29).label == .keptIt)
        #expect(standing("0+ 0+ 2+ 9+", on: 30).label == .checkDue)
        #expect(standing("0+ 0+ 2+ 9+", on: 30).level == .keptIt)
        #expect(standing("0+ 1- 2+", on: 2).label == .gettingThere)
        #expect(standing("0+ 1- 2+", on: 3).label == .checkDue)
    }

    @Test("A skill never tried is Not tried yet, even past its review day")
    func neverTriedIsNotDue() {
        let row = standing("", on: 40)
        #expect(row.label == .notTried)
        #expect(!row.isCheckDue)
    }

    @Test("Only first answers on fresh, unaided problems count")
    func onlyIndependent() {
        var bank = LoopBank()
        let skill = bank.skill()
        let missed = bank.answer(skill, false, at: at(0))
        bank.answer(skill, true, at: at(0, 18), item: missed) // the retry
        bank.answer(skill, true, at: at(1), hint: true)
        bank.answer(skill, true, at: at(2), revealed: true)
        let reported = bank.answer(skill, true, at: at(3))
        bank.data.markReported(itemId: reported)
        let row = SkillStanding(skill: skill, data: bank.data, now: at(3, 20), calendar: chicago)
        #expect(row.answered == 1)
        #expect(row.correct == 0)
        #expect(row.level == .limitedEvidence)
    }

    @Test("Days are the calendar's: near midnight, and in another zone")
    func timeZones() {
        var bank = LoopBank()
        let skill = bank.skill()
        // 11:50 pm, 11:55 pm and 12:05 am in Chicago: one evening in Los Angeles.
        bank.answer(skill, true, at: at(0, 23, 50))
        bank.answer(skill, true, at: at(0, 23, 55))
        bank.answer(skill, true, at: at(1, 0, 5))
        let now = at(1, 1)
        #expect(SkillStanding(skill: skill, data: bank.data, now: now, calendar: chicago).level == .solidForNow)
        let west = SkillStanding(skill: skill, data: bank.data, now: now, calendar: loopCalendar("America/Los_Angeles"))
        #expect(west.level == .limitedEvidence)
        #expect(west.days == 1)
    }

    @Test("Seven days across a DST change are seven days, though they are 167 hours")
    func daylightSaving() {
        // Clocks go forward on Sunday, March 8, 2026.
        let start = dayZero.days(to: StudyDay(year: 2026, month: 3, day: 5))
        let (bank, skill) = LoopBank.history([(start, true), (start, true), (start + 7, true)], savedOn: start)
        #expect(at(start + 7, 17).timeIntervalSince(at(start, 17)) == 167 * 3600)
        let row = SkillStanding(skill: skill, data: bank.data, now: at(start + 7, 20), calendar: chicago)
        #expect(row.level == .keptIt)
    }

    @Test("Clock moved back: nothing is lost, and answers from later days add no day")
    func clockMovedBack() {
        let row = standing("0+ 1+ 2+ 9+", on: 1)
        #expect(row.answered == 4)
        #expect(row.level == .solidForNow)
        #expect(row.lastAnswered == dayZero.adding(1))
        let earlier = standing("5+ 6+ 7+", on: 1)
        #expect(earlier.level == .limitedEvidence, "all on one day now")
        #expect(earlier.answered == 3)
        #expect(earlier.review == dayZero.adding(2), "a review day that stays put")
    }

    @Test("An answer dated ahead never raises a label by waiting", arguments: [
        "0+ 1+ 20+", "0+ 1- 20+", "0- 1+ 20+ 21+", "0+ 0+ 20+", "0+ 1+ 2+ 20-", "20+ 21+ 30+",
    ])
    func futureAnswerNeverRaises(answers: String) {
        let order: [ProgressLabel] = [.notTried, .limitedEvidence, .gettingThere, .solidForNow, .keptIt]
        func rank(_ label: ProgressLabel) -> Int { order.firstIndex(of: label)! }
        var (bank, skill) = LoopBank.history(parse(answers))
        func level(_ day: Int) -> ProgressLabel {
            SkillStanding(skill: skill, data: bank.data, now: at(day, 20), calendar: chicago).level
        }
        // Read as it was saved, up to the day before the wrong date.
        var last = level(2)
        for day in 3...19 {
            #expect(rank(level(day)) <= rank(last), "day \(day)")
            last = level(day)
        }
        // Settled at the first launch after the clock was corrected: the same label, and no rise ever.
        let before = level(2)
        let changed = bank.data.settleFutureDates(now: at(2, 20))
        #expect(changed)
        #expect(level(2) == before)
        last = before
        for day in 3...60 {
            #expect(rank(level(day)) <= rank(last), "settled, day \(day)")
            last = level(day)
        }
    }

    @Test("Settling changes only dates that are ahead, once")
    func settling() {
        var (bank, _) = LoopBank.history(parse("0+ 1+ 20-"))
        let late = bank.skill("Later", savedOn: 20)
        bank.answer(late, true, at: at(20, 18))
        let before = bank.data
        let changed = bank.data.settleFutureDates(now: at(3))
        #expect(changed)
        #expect(bank.data.attempts.prefix(2) == before.attempts.prefix(2))
        #expect(abs(bank.data.attempts[2].at.timeIntervalSince(before.attempts[1].at)) < 1)
        #expect(bank.data.attempts[2].at > before.attempts[1].at, "still the last answer")
        #expect(bank.data.skill(id: late.id)?.createdAt == at(3))
        #expect(abs(bank.data.attempts[3].at.timeIntervalSince(at(3))) < 1, "nothing earlier to go by: now")
        #expect(bank.data.attempts.map(\.correct) == before.attempts.map(\.correct))
        let once = bank.data
        let again = bank.data.settleFutureDates(now: at(3))
        #expect(!again)
        let later = bank.data.settleFutureDates(now: at(40))
        #expect(!later)
        #expect(bank.data == once)
        // A clock corrected by minutes changes nothing.
        var (near, _) = LoopBank.history(parse("0+"))
        let nearChanged = near.data.settleFutureDates(now: at(0, 16, 30))
        #expect(!nearChanged)
    }

    @MainActor
    @Test("Settled dates are saved in the real store")
    func settledDatesAreSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try SwiftDataStudyBankStore(url: folder.appendingPathComponent("StudyBank.store"))
        let (bank, skill) = LoopBank.history(parse("0+ 1+ 20+"))
        try store.save(bank.data)
        var loaded = store.load()
        loaded.skills[0].createdAt = at(20) // a skill saved with the clock ahead
        let changed = loaded.settleFutureDates(now: at(2))
        #expect(changed)
        try store.save(loaded)
        let again = store.load()
        #expect(again.attempts.allSatisfy { $0.at < at(2) })
        #expect(again.skill(id: skill.id)?.createdAt == at(2))
    }

    @Test("The summary is counts and dates, never a percentage")
    func summary() {
        let locale = Locale(identifier: "en_US")
        #expect(standing("", on: 0).summary(calendar: chicago, locale: locale) == "No first answers on fresh problems yet.")
        #expect(standing("0+", on: 0).summary(calendar: chicago, locale: locale)
            == "1 of 1 first answer right, on 1 day. Last one Jan 5. Next check Jan 7.")
        #expect(standing("0+ 1- 2+", on: 5).summary(calendar: chicago, locale: locale)
            == "2 of 3 first answers right, on 3 days. Last one Jan 7. Check due since Jan 8.")
        #expect(ProgressLabel.allCases.map(\.title)
            == ["Not tried yet", "Limited evidence", "Getting there", "Solid for now", "Kept it", "Check due"])
    }
}
