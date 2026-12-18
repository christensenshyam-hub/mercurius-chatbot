import Testing
import Foundation
@testable import EngagementFeature

/// Pins the weekly nudges' rotating copy: a student who is away doesn't get
/// the same two sentences sixteen times, the wording a given date gets never
/// changes on re-plan, and every variant keeps the copy rules (true in every
/// state, no guilt, no claims about lesson length or content).
struct ReminderPlannerWeeklyVarietyTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    /// Monday 2026-07-06 10:00 UTC, in the week that started Thursday the 2nd.
    private var morning: Date { date(2026, 7, 6, hour: 10) }

    private let wed = ReminderPlanner.wednesdaySlot.weekday
    private let sun = ReminderPlanner.sundaySlot.weekday

    private let nextUp = ReminderPlanner.NextUp(lessonId: "u2_l3", name: "Lesson 2.3 — How models learn")
    private let questionTitle = ReminderPlanner.NextUp(lessonId: "b1_l1",
                                                       name: "Basics Lesson 1.1 — What is an AI chatbot?")

    private func plan(now: Date? = nil, done: Int = 0,
                      nextUp: ReminderPlanner.NextUp? = nil) -> [ReminderPlanner.PlannedReminder] {
        let now = now ?? morning
        let week = ReminderPlanner.WeekProgress(
            weekStart: ReminderPlanner.weekStart(containing: now, calendar: calendar), done: done, goal: 2)
        return ReminderPlanner.weeklyPlan(now: now, calendar: calendar, week: week, nextUp: nextUp)
    }

    private func weekday(_ r: ReminderPlanner.PlannedReminder) -> Int {
        calendar.component(.weekday, from: calendar.date(from: r.fireDate)!)
    }

    /// Every line any slot can say, generic and named.
    private var allLines: [String] {
        [wed, sun].flatMap { weekday in
            [0, 1].flatMap { done in
                ReminderPlanner.weeklyVariants(weekday: weekday, done: done).indices.flatMap { v in
                    [nil, nextUp, questionTitle].map {
                        ReminderPlanner.weeklyLine(weekday: weekday, done: done, nextUp: $0, variant: v)
                    }
                }
            }
        }
    }

    @Test("An away student's eight weeks: no slot repeats its line the next week")
    func consecutiveWeeksDiffer() {
        for nudgeFor in [nil, nextUp] {
            let w = plan(nextUp: nudgeFor)
            for slot in [wed, sun] {
                let bodies = w.filter { weekday($0) == slot }.map(\.body)
                #expect(bodies.count >= ReminderPlanner.weeklyHorizonWeeks - 1)
                for (a, b) in zip(bodies, bodies.dropFirst()) {
                    #expect(a != b, "\(a)")
                }
                // Four weeks in a row use all four variants.
                #expect(Set(bodies.prefix(4)).count == 4, "\(bodies)")
            }
        }
    }

    @Test("Re-planning a day or a week later keeps every already-planned nudge's wording")
    func stableAcrossReplans() {
        let first = plan()
        let byId = Dictionary(uniqueKeysWithValues: first.map { ($0.id, $0.body) })
        for later in [date(2026, 7, 7, hour: 9), date(2026, 7, 9, hour: 9), date(2026, 7, 13, hour: 20)] {
            let replanned = plan(now: later)
            let shared = replanned.filter { byId[$0.id] != nil }
            #expect(!shared.isEmpty)
            for r in shared {
                #expect(r.body == byId[r.id], "\(r.id)")
            }
        }
    }

    @Test("The variant follows the app week: Sunday and Wednesday share it, the next week steps on")
    func indexFollowsAppWeek() {
        let index = { ReminderPlanner.weeklyVariantIndex(fire: $0, calendar: self.calendar) }
        // Thursday 2 July through Wednesday 8 July 2026 is one app week.
        let thursday = index(date(2026, 7, 2))
        #expect(index(date(2026, 7, 5, hour: 18)) == thursday)
        #expect(index(date(2026, 7, 8, hour: 19)) == thursday)
        #expect(index(date(2026, 7, 9)) == thursday + 1)
        #expect(index(date(2026, 7, 12, hour: 18)) == thursday + 1)
        // Across the year's end: no week-of-year reset.
        #expect(index(date(2027, 1, 3, hour: 18)) == index(date(2026, 12, 27, hour: 18)) + 1)
        #expect(index(date(2027, 1, 6, hour: 19)) == index(date(2026, 12, 30, hour: 19)) + 1)
        // Before the reference date it still steps one per week.
        #expect(index(date(1999, 1, 10)) == index(date(1999, 1, 3)) + 1)
    }

    @Test("Across the year's end and a DST change, consecutive weeks still differ")
    func yearEndAndDST() {
        var chicago = Calendar(identifier: .gregorian)
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        for now in [chicago.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!,
                    chicago.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 9))!] {
            let week = ReminderPlanner.WeekProgress(
                weekStart: ReminderPlanner.weekStart(containing: now, calendar: chicago), done: 0, goal: 2)
            let w = ReminderPlanner.weeklyPlan(now: now, calendar: chicago, week: week)
            for slot in [wed, sun] {
                let bodies = w.filter {
                    chicago.component(.weekday, from: chicago.date(from: $0.fireDate)!) == slot
                }.map(\.body)
                for (a, b) in zip(bodies, bodies.dropFirst()) {
                    #expect(a != b, "\(a)")
                }
            }
        }
    }

    @Test("Variant 0 is the original line, so the -NotifPreview demo is unchanged")
    func firstVariantIsOriginal() {
        #expect(ReminderPlanner.weeklyLine(weekday: wed, done: 0)
                == "This week's lesson is waiting — six minutes with Merc?")
        #expect(ReminderPlanner.weeklyLine(weekday: sun, done: 1)
                == "One lesson down this week. Ready for the next one with Merc?")
        // The index wraps both ways.
        let count = ReminderPlanner.weeklyVariants(weekday: wed, done: 0).count
        #expect(ReminderPlanner.weeklyLine(weekday: wed, done: 0, variant: count)
                == ReminderPlanner.weeklyLine(weekday: wed, done: 0, variant: 0))
        #expect(ReminderPlanner.weeklyLine(weekday: wed, done: 0, variant: -1)
                == ReminderPlanner.weeklyLine(weekday: wed, done: 0, variant: count - 1))
    }

    @Test("Each slot has two to four distinct variants, generic and named")
    func variantCounts() {
        for weekday in [wed, sun] {
            for done in [0, 1] {
                let variants = ReminderPlanner.weeklyVariants(weekday: weekday, done: done)
                #expect((2...4).contains(variants.count))
                #expect(Set(variants.map(\.generic)).count == variants.count)
                #expect(Set(variants.map { $0.named("X.") }).count == variants.count)
            }
        }
    }

    @Test("Named variants say the lesson once, with no doubled punctuation")
    func namedVariantsPunctuation() {
        for weekday in [wed, sun] {
            for done in [0, 1] {
                for v in ReminderPlanner.weeklyVariants(weekday: weekday, done: done).indices {
                    for title in [nextUp, questionTitle] {
                        let line = ReminderPlanner.weeklyLine(weekday: weekday, done: done, nextUp: title, variant: v)
                        #expect(line.components(separatedBy: title.name).count == 2, "\(line)")
                        for doubled in ["?.", "..", ".?", "!.", "  "] {
                            #expect(!line.contains(doubled), "\(line)")
                        }
                        #expect(line.last.map { ".?!".contains($0) } == true, "\(line)")
                    }
                }
            }
        }
    }

    @Test("Every line keeps the copy rules: no new week, no guilt, no streak, no length claims")
    func copyRules() {
        let banned = ["new week", "streak", "miss", "forgot", "behind", "lost", "don't", "last chance",
                      "hurry", "tonight", "this evening", "today", "new lesson"]
        for line in allLines {
            for word in banned {
                #expect(!line.localizedCaseInsensitiveContains(word), "\(word): \(line)")
            }
            #expect(!line.contains("👋"))
        }
        // Only the original lines carry the "six minutes" claim; the new
        // variants make no claim about how long a lesson takes.
        let lengthClaim = try! NSRegularExpression(pattern: #"\bminutes?\b|\b\d+\s?min\b"#, options: [.caseInsensitive])
        for weekday in [wed, sun] {
            for done in [0, 1] {
                for v in ReminderPlanner.weeklyVariants(weekday: weekday, done: done).indices.dropFirst() {
                    for title in [nil, nextUp] {
                        let line = ReminderPlanner.weeklyLine(weekday: weekday, done: done, nextUp: title, variant: v)
                        let range = NSRange(line.startIndex..., in: line)
                        #expect(lengthClaim.firstMatch(in: line, range: range) == nil, "\(line)")
                    }
                }
            }
        }
    }

    @Test("Every line fits a banner: generic lines short, named lines short around the title")
    func lengthBudget() {
        for weekday in [wed, sun] {
            for done in [0, 1] {
                for variant in ReminderPlanner.weeklyVariants(weekday: weekday, done: done) {
                    #expect(variant.generic.count <= 80, "\(variant.generic)")
                    // The words around the lesson's name.
                    #expect(variant.named("").count <= 60, "\(variant.named(""))")
                }
            }
        }
    }
}
