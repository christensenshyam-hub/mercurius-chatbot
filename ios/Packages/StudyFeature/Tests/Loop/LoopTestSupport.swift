import Foundation
@testable import StudyFeature
import PersistenceKit

/// A calendar for tests: Gregorian, Sunday first, in a named zone.
func loopCalendar(_ zone: String = "America/Chicago") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.locale = Locale(identifier: "en_US")
    calendar.firstWeekday = 1
    return calendar
}

let chicago = loopCalendar()

/// Day 0 of the fixtures: Monday, January 5, 2026.
let dayZero = StudyDay(year: 2026, month: 1, day: 5)

/// Day `n`, at a local time.
func at(_ n: Int, _ hour: Int = 17, _ minute: Int = 0, in calendar: Calendar = chicago) -> Date {
    var parts = dayZero.adding(n).components
    parts.hour = hour
    parts.minute = minute
    return calendar.date(from: parts)!
}

/// A bank built from dated answers: `.init(3, true)` is a right first answer on day 3.
struct LoopBank {
    var data = StudyBankData()

    @discardableResult
    mutating func skill(_ name: String = "Chain rule", subject: String = "Mathematics", savedOn day: Int = 0,
                        in calendar: Calendar = chicago) -> StudySkill {
        let skill = StudySkill(subject: subject, topic: "Topic", skill: name, objective: "", createdAt: at(day, 16, in: calendar))
        data.skills.append(skill)
        return skill
    }

    /// Returns the item id.
    @discardableResult
    mutating func answer(_ skill: StudySkill, _ correct: Bool, at date: Date, hint: Bool = false, revealed: Bool = false,
                         item: String? = nil) -> String {
        let count = data.attempts.count
        let item = item ?? "item-\(count)"
        if data.item(id: item) == nil {
            data.items.append(StudyItem(id: item, skillId: skill.id, question: "Q", responseType: "numeric", choices: [],
                                        unit: nil, itemToken: "tok", origin: "practice", createdAt: date))
        }
        data.recordAttempt(StudyAttempt(itemId: item, skillId: skill.id, submissionId: "s-\(count)", at: date,
                                        correct: correct, isFirst: true, hintsSeen: hint, revealed: revealed,
                                        serverEligible: !hint && !revealed, origin: "practice"))
        return item
    }

    /// One skill with answers on the given days ("+" right, "-" missed),
    /// a minute apart in the order given.
    static func history(_ answers: [(Int, Bool)], savedOn: Int = 0) -> (bank: LoopBank, skill: StudySkill) {
        var bank = LoopBank()
        let skill = bank.skill(savedOn: savedOn)
        for (index, answer) in answers.enumerated() {
            bank.answer(skill, answer.1, at: at(answer.0, 17, index))
        }
        return (bank, skill)
    }
}

/// "0+ 2+ 9-" as answers.
func parse(_ text: String) -> [(Int, Bool)] {
    text.split(separator: " ").map { (Int($0.dropLast())!, $0.last == "+") }
}
