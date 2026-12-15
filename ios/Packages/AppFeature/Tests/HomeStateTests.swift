import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature

@Suite("HomeState")
@MainActor
struct HomeStateTests {

    /// Thursday 2026-09-24 10:00 UTC; the week under test starts that day at
    /// 00:00.
    private let now = Date(timeIntervalSince1970: 1_790_244_000)
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func makeStore(at date: Date? = nil) -> CurriculumProgressStore {
        let stamp = date ?? now
        return CurriculumProgressStore(preferences: InMemoryPreferenceStore(), now: { stamp })
    }

    private func build(_ store: CurriculumProgressStore, streak: Int = 0) -> HomeState {
        HomeState.build(streak: streak, progress: store, now: now, calendar: calendar)
    }

    private var unit1: CurriculumFeature.Unit { MercuriusCurriculum.units[0] }

    @Test("Fresh path: next stop is Lesson 1, offered as a start")
    func freshPath() {
        let state = build(makeStore())
        #expect(state.next == .lesson(unit1.lessons[0]))
        #expect(!state.hasProgress)
        #expect(!state.resumesNext)
        #expect(state.primaryActionTitle == "Start Lesson 1")
        #expect(state.week.done == 0)
        #expect(state.weekLabel == "This week · 0\u{00A0}of\u{00A0}2\u{00A0}lessons")
        #expect(state.greeting(hour: 9) == "Good morning! Your first lesson is ready when you are.")
    }

    @Test("Lesson 1 opened but not finished: continue it, and Merc names it")
    func resumesOpenedLesson() {
        let store = makeStore()
        store.markOpened(unit1.lessons[0].id)
        let state = build(store)
        #expect(state.resumesNext)
        #expect(state.primaryActionTitle == "Continue · Lesson 1: \(unit1.lessons[0].title)")
        #expect(state.greeting(hour: 15) == "Welcome back! Let's pick up “\(unit1.lessons[0].title)”.")
    }

    @Test("Reviewing an earlier lesson: Merc names the lesson Continue opens, not the one opened last")
    func greetingNamesTheContinueLesson() {
        let store = makeStore()
        store.markCompleted(unit1.lessons[0].id)
        store.markCompleted(unit1.lessons[1].id)
        store.markOpened(unit1.lessons[2].id)
        store.markInProgress(unit1.lessons[2].id, conversationId: UUID())
        // Back to Lesson 1 for a review, then Home.
        store.markOpened(unit1.lessons[0].id)
        let third = unit1.lessons[2]
        let state = build(store)
        #expect(state.next == .lesson(third))
        #expect(state.primaryActionTitle == "Continue · Lesson 3: \(third.title)")
        #expect(state.greeting(hour: 15) == "Welcome back! Let's pick up “\(third.title)”.")

        // Opening another unit's first lesson doesn't move it either.
        store.markOpened(MercuriusCurriculum.units[1].lessons[0].id)
        #expect(build(store).greeting(hour: 15) == "Welcome back! Let's pick up “\(third.title)”.")
    }

    @Test("Two lessons done this week: next is Lesson 3, the week ring is full")
    func weekGoalMet() {
        let store = makeStore()
        store.markCompleted(unit1.lessons[0].id)
        store.markCompleted(unit1.lessons[1].id)
        let state = build(store)
        #expect(state.next == .lesson(unit1.lessons[2]))
        #expect(state.hasProgress)
        #expect(state.primaryActionTitle == "Continue · Lesson 3: \(unit1.lessons[2].title)")
        #expect(state.week.done == 2)
        #expect(state.weekLabel == "This week · 2\u{00A0}of\u{00A0}2\u{00A0}lessons")
        #expect(state.weekProgress == 1)
        #expect(state.greeting(hour: 19) == "Good evening! This week's goal is done — anything more is a bonus.")
    }

    @Test("Past the goal the label counts lessons instead of reading '3 of 2'")
    func pastGoal() {
        let store = makeStore()
        for lesson in unit1.lessons.prefix(3) { store.markCompleted(lesson.id) }
        let state = build(store)
        #expect(state.weekLabel == "This week · 3\u{00A0}lessons")
        #expect(state.weekAccessibilityLabel == "This week: 3 lessons done. Weekly goal met.")
        #expect(state.weekProgress == 1)
    }

    @Test("Lessons finished last week don't count toward this one")
    func lastWeekDoesNotCount() {
        let lastWeek = now.addingTimeInterval(-8 * 86_400)
        let store = makeStore(at: lastWeek)
        store.markCompleted(unit1.lessons[0].id)
        let state = build(store)
        #expect(state.week.done == 0)
        #expect(state.greeting(hour: 12) == "Good afternoon! Your next lesson is waiting.")
    }

    @Test("All of a unit's lessons done: the unit check is the next stop")
    func unitCheckNext() {
        let store = makeStore()
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        let state = build(store)
        #expect(state.next == .unitTest(unit1))
        #expect(state.primaryActionTitle == "Take the Unit 1 check")
        #expect(state.greeting(hour: 9) == "Unit 1's lessons are done. Ready for the check?")
    }

    @Test("A live streak leads the greeting; a 1-day streak doesn't")
    func streakGreeting() {
        #expect(build(makeStore(), streak: 4).greeting(hour: 9) == "Day 4 — let's keep your streak alive!")
        #expect(build(makeStore(), streak: 1).greeting(hour: 9).hasPrefix("Good morning!"))
        #expect(build(makeStore(), streak: -3).streak == 0)
    }

    @Test("The whole path finished: no next stop, and the CTA offers a review")
    func pathFinished() {
        let store = makeStore()
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
            store.markUnitMastered(unit.id)
        }
        let state = build(store)
        #expect(state.next == nil)
        #expect(state.primaryActionTitle == "Review your lessons")
        #expect(state.greeting(hour: 9) == "You've finished the whole path. Chat with me any time to go deeper.")
    }

    @Test("A reminder opens the frontier lesson; a unit check frontier opens nothing specific")
    func frontierLessonId() {
        let store = makeStore()
        #expect(store.frontierLessonId == unit1.lessons[0].id)
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        #expect(store.frontierLessonId == nil)
    }

    @Test("The late-night opener is a neutral hello, not encouragement to stay up (AUD-44)")
    func openers() {
        for hour in [22, 23, 0, 2, 4] {
            #expect(HomeState.opener(hour: hour) == "Hi there!")
        }
        #expect(HomeState.opener(hour: 5) == "Good morning!")
        #expect(HomeState.opener(hour: 12) == "Good afternoon!")
        #expect(HomeState.opener(hour: 17) == "Good evening!")
        for hour in 0..<24 {
            let line = HomeState.opener(hour: hour).lowercased()
            #expect(!line.contains("late"), "hour \(hour): \(line)")
            #expect(!line.contains("perfect time"), "hour \(hour): \(line)")
        }
    }

    @Test("The celebration's next stop mirrors the path's")
    func celebrationStop() {
        #expect(AppShellView.celebrationStop(.lesson(unit1.lessons[1]))
                == .lesson(number: 2, title: unit1.lessons[1].title))
        #expect(AppShellView.celebrationStop(.unitTest(unit1))
                == .unitTest(unitNumber: unit1.number, unitTitle: unit1.title))
    }
}

// AUD-50: on an iPhone SE, Home's reminder card pushed "Chat with Merc"
// below the fold.
@Suite("Home on short screens")
struct HomeShortScreenTests {

    @Test("An SE's 647 pt is short; every Face ID iPhone is not")
    func compactHeight() {
        #expect(HomeView.isCompactHeight(647))
        #expect(!HomeView.isCompactHeight(728))   // 13 mini, inside its safe area
        #expect(!HomeView.isCompactHeight(839))   // 16 Pro Max
        #expect(!HomeView.isCompactHeight(0))     // first layout pass
    }

    @Test("Merc shrinks on a short screen, and at accessibility sizes")
    func mercSizes() {
        #expect(HomeView.mercSize(compactHeight: false, accessibility: false) == 216)
        #expect(HomeView.mercSize(compactHeight: false, accessibility: true) == 150)
        #expect(HomeView.mercSize(compactHeight: true, accessibility: false) == 120)
        #expect(HomeView.mercSize(compactHeight: true, accessibility: true) == 120)
    }
}
