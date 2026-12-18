import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import NetworkingKit
import PersistenceKit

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

    /// Home as the iPhone builds it: an unpassed check doesn't hold it.
    private func build(_ store: CurriculumProgressStore, streak: Int = 0,
                       savedToday: Bool = false,
                       lastChat: HomeState.LastChat? = nil,
                       track: CurriculumTrack = .deepDive) -> HomeState {
        HomeState.build(streak: streak, streakSavedToday: savedToday, progress: store, track: track,
                        lastChat: lastChat, movesPastPendingCheck: true, now: now, calendar: calendar)
    }

    private var unit1: CurriculumFeature.Unit { MercuriusCurriculum.units[0] }

    @Test("Fresh path: next stop is Lesson 1, offered as a start")
    func freshPath() {
        let state = build(makeStore())
        #expect(state.next == .lesson(unit1.lessons[0]))
        #expect(!state.hasProgress)
        #expect(!state.resumesNext)
        #expect(state.primaryActionTitle == "Start Lesson 1.1")
        #expect(state.week.done == 0)
        #expect(state.weekLabel == "This week · 0\u{00A0}of\u{00A0}2\u{00A0}lessons")
        #expect(state.greeting(hour: 9) == "Good morning! Your first lesson is ready when you are.")
    }

    // Opening a lesson isn't starting it: a fresh lesson opens on its intro,
    // whose way out ("Not now") leaves it unstarted (AUD-33). Only a started
    // lesson (a conversation, or a pilot-player attempt) is "continued".

    @Test("Lesson 1 opened but not started (intro only): still Start Lesson 1.1")
    func openedOnlyIsNotResumed() {
        let store = makeStore()
        store.markOpened(unit1.lessons[0].id)
        let state = build(store)
        #expect(!state.resumesNext)
        #expect(state.primaryActionTitle == "Start Lesson 1.1")
        #expect(state.greeting(hour: 15) == "Good afternoon! Your first lesson is ready when you are.")
    }

    @Test("Lesson 1 started but not finished: continue it, and Merc names it")
    func resumesStartedLesson() {
        let store = makeStore()
        store.markOpened(unit1.lessons[0].id)
        store.markInProgress(unit1.lessons[0].id, conversationId: UUID())
        let state = build(store)
        #expect(state.resumesNext)
        #expect(state.primaryActionTitle == "Continue · Lesson 1.1: \(unit1.lessons[0].title)")
        #expect(state.greeting(hour: 15) == "Welcome back! Let's pick up “\(unit1.lessons[0].title)”.")
    }

    @Test("A lesson-player attempt counts as started")
    func resumesPlayerAttempt() {
        let store = makeStore()
        store.markOpened(unit1.lessons[0].id)
        let lessonId = unit1.lessons[0].id
        let state = HomeState.build(streak: 0, progress: store, hasStartedAttempt: { $0 == lessonId },
                                    movesPastPendingCheck: true, now: now, calendar: calendar)
        #expect(state.resumesNext)
        #expect(state.primaryActionTitle == "Continue · Lesson 1.1: \(unit1.lessons[0].title)")
        #expect(state.greeting(hour: 15) == "Welcome back! Let's pick up “\(unit1.lessons[0].title)”.")
        // Another lesson's attempt doesn't.
        let other = HomeState.build(streak: 0, progress: store, hasStartedAttempt: { $0 == "u2_l1" },
                                    movesPastPendingCheck: true, now: now, calendar: calendar)
        #expect(!other.resumesNext)
    }

    @Test("Lessons 1 and 2 done, Lesson 3 only opened: Continue the path, but no \"Welcome back\"")
    func openedNextLessonIsNotWelcomedBack() {
        // Finished last week, so this week's goal isn't what the line says.
        let store = makeStore(at: now.addingTimeInterval(-8 * 86_400))
        store.markCompleted(unit1.lessons[0].id)
        store.markCompleted(unit1.lessons[1].id)
        store.markOpened(unit1.lessons[2].id)
        let third = unit1.lessons[2]
        let state = build(store)
        #expect(state.next == .lesson(third))
        #expect(state.hasProgress)
        #expect(!state.resumesNext)
        #expect(state.primaryActionTitle == "Continue · Lesson 1.3: \(third.title)")
        #expect(state.greeting(hour: 15) == "Good afternoon! Your next lesson is waiting.")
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
        #expect(state.primaryActionTitle == "Continue · Lesson 1.3: \(third.title)")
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
        #expect(state.primaryActionTitle == "Continue · Lesson 1.3: \(unit1.lessons[2].title)")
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

    @Test("A unit's lessons done but the next unit open: Home leads on, and still offers the check")
    func pendingCheckDoesNotPinHome() {
        let store = makeStore()
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        let unit2 = MercuriusCurriculum.units[1]
        let state = build(store)
        #expect(state.next == .lesson(unit2.lessons[0]))
        #expect(state.pendingCheck == unit1)
        #expect(state.primaryActionTitle == "Continue · Lesson 2.1: \(unit2.lessons[0].title)")
        #expect(state.primaryActionHint == "Opens the lesson")
        #expect(state.pendingCheckTitle == "Take the Unit 1 check")
        #expect(HomeState.pendingCheckHint == "Opens the unit check")
        #expect(!state.greeting(hour: 9).contains("Ready for the check"))

        // Moving on into Unit 2 keeps the check offered, not leading.
        store.markCompleted(unit2.lessons[0].id)
        let later = build(store)
        #expect(later.next == .lesson(unit2.lessons[1]))
        #expect(later.pendingCheck == unit1)

        // Passing it takes the quieter button away.
        store.markUnitMastered(unit1.id)
        #expect(build(store).pendingCheck == nil)
    }

    @Test("Lesson numbers restart in each unit, so the button names the unit: Unit 2's first lesson is Lesson 2.1")
    func lessonCodeNamesTheUnit() {
        let store = makeStore()
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        store.markUnitMastered(unit1.id)
        let unit2 = MercuriusCurriculum.units[1]
        let state = build(store)
        #expect(state.next == .lesson(unit2.lessons[0]))
        #expect(unit2.lessons[0].number == 1)
        #expect(HomeState.lessonCode(unit2.lessons[0], in: .deepDive) == "2.1")
        #expect(state.primaryActionTitle == "Continue · Lesson 2.1: \(unit2.lessons[0].title)")
        #expect(!state.primaryActionTitle.contains("Lesson 1:"))

        // A lesson no unit of the track holds keeps its bare number.
        #expect(HomeState.lessonCode(unit2.lessons[0], in: .basics) == "1")
    }

    #if os(macOS)
    @Test("The iPhone's lesson code is the one the Mac's Today shows for the same lesson")
    func lessonCodeMatchesMac() {
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons {
                let mac = MacNightCopy.lessonCode(unitNumber: Int(unit.number) ?? 0, lessonNumber: lesson.number)
                #expect(HomeState.lessonCode(lesson, in: .deepDive) == mac, "\(lesson.id)")
            }
        }
        // And through Today itself, past Unit 1.
        let store = makeStore()
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        store.markUnitMastered(unit1.id)
        let state = build(store)
        let today = MacTodayView.upNext(state: state, progress: store)
        #expect(today.buttonTitle == "Start Lesson 2.1")
        #expect(state.primaryActionTitle.hasPrefix("Continue · Lesson 2.1: "))
    }
    #endif

    @Test("With no lesson left anywhere, the open check is the next stop again")
    func lastCheckLeads() {
        let store = makeStore()
        let units = MercuriusCurriculum.units
        for unit in units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
        }
        for unit in units.dropLast() { store.markUnitMastered(unit.id) }
        let last = units[units.count - 1]
        let state = build(store)
        #expect(state.next == .unitTest(last))
        #expect(state.pendingCheck == nil)
        #expect(state.primaryActionTitle == "Take the Unit \(Int(last.number) ?? 0) check")
        #expect(state.greeting(hour: 9) == "Unit \(Int(last.number) ?? 0)'s lessons are done. Ready for the check?")
    }

    @Test("Every lesson done in an earlier week, a check open: no \"0 of 2 lessons\" ring")
    func noUnmeetableWeekGoal() {
        let units = MercuriusCurriculum.units
        // Finished two weeks before the week under test.
        let store = makeStore(at: now.addingTimeInterval(-14 * 86_400))
        for unit in units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
        }
        for unit in units.dropLast() { store.markUnitMastered(unit.id) }
        let state = build(store)
        #expect(state.next == .unitTest(units[units.count - 1]))
        #expect(state.week.done == 0)
        #expect(state.week.projectedFinish == nil)
        #expect(!state.showsWeek, "no lesson is left to meet the goal with")
        #expect(!HomeState.showsWeekGoal(state.week))
        #expect(state.greeting(hour: 9) == "Unit \(Int(units[units.count - 1].number) ?? 0)'s lessons are done. Ready for the check?")
        // The Mac's Today, which keeps the check as its next stop, agrees.
        let today = HomeState.build(streak: 0, progress: store, now: now, calendar: calendar)
        #expect(!HomeState.showsWeekGoal(today.week))
    }

    @Test("Every lesson done this week, goal met: the ring stays, a true count")
    func finishedThisWeekKeepsMetGoal() {
        let units = MercuriusCurriculum.units
        let store = makeStore()
        for unit in units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
        }
        let state = build(store)
        #expect(state.week.done >= state.week.goal)
        #expect(state.showsWeek)
    }

    @Test("A lesson still left: the week ring shows, even at 0 of 2")
    func lessonLeftKeepsRing() {
        let store = makeStore(at: now.addingTimeInterval(-14 * 86_400))
        for lesson in unit1.lessons.dropLast() { store.markCompleted(lesson.id) }
        let state = build(store)
        #expect(state.week.done == 0)
        #expect(state.showsWeek)
        #expect(HomeState.showsWeekGoal(state.week))
    }

    @Test("The Mac's Today keeps an open check as its next stop")
    func todayKeepsCheck() {
        let store = makeStore()
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        let state = HomeState.build(streak: 0, progress: store, now: now, calendar: calendar)
        #expect(state.next == .unitTest(unit1))
        #expect(state.pendingCheck == nil)
        #expect(state.primaryActionTitle == "Take the Unit 1 check")
        #expect(state.greeting(hour: 9) == "Unit 1's lessons are done. Ready for the check?")
    }

    @Test("A live streak leads the greeting, then the next stop's line; a 1-day streak doesn't")
    func streakGreeting() {
        #expect(build(makeStore(), streak: 4).greeting(hour: 9)
                == "Day 4 — let's keep your streak alive! Your first lesson is ready when you are.")
        #expect(build(makeStore(), streak: 1).greeting(hour: 9).hasPrefix("Good morning!"))
        #expect(build(makeStore(), streak: -3).streak == 0)
    }

    @Test("Today saved: Merc says so instead of asking for today again")
    func savedTodayGreeting() {
        #expect(build(makeStore(), streak: 4, savedToday: true).greeting(hour: 9)
                == "Day 4 — today's streak is saved. Your first lesson is ready when you are.")
        // Not saved yet: as before.
        #expect(build(makeStore(), streak: 4, savedToday: false).greeting(hour: 9)
                == "Day 4 — let's keep your streak alive! Your first lesson is ready when you are.")
    }

    @Test("Day 1, not yet saved today: the hello and the next stop, then the Day-1 stake")
    func dayOneStake() {
        #expect(build(makeStore(), streak: 1).greeting(hour: 9)
                == "Good morning! Your first lesson is ready when you are. One chat or lesson today makes it a 2-day streak.")
        // Resuming a started lesson: the welcome-back line first, the stake
        // after it.
        let store = makeStore()
        store.markOpened(unit1.lessons[0].id)
        store.markInProgress(unit1.lessons[0].id, conversationId: UUID())
        #expect(build(store, streak: 1).greeting(hour: 15)
                == "Welcome back! Let's pick up “\(unit1.lessons[0].title)”. One chat or lesson today makes it a 2-day streak.")
    }

    @Test("Day 1 already saved today, and no streak: the greeting is unchanged")
    func dayOneSavedAndZeroUnchanged() {
        #expect(build(makeStore(), streak: 1, savedToday: true).greeting(hour: 9)
                == "Good morning! Your first lesson is ready when you are.")
        #expect(build(makeStore(), streak: 0).greeting(hour: 9)
                == "Good morning! Your first lesson is ready when you are.")
        // A saved flag without a streak (a stale cache) changes nothing.
        #expect(build(makeStore(), streak: 0, savedToday: true).greeting(hour: 9)
                == "Good morning! Your first lesson is ready when you are.")
    }

    @Test("Basics: no streak, no saved line, no stake")
    func basicsIgnoresTheSave() {
        for (streak, saved) in [(1, false), (1, true), (5, true), (5, false)] {
            let state = build(makeStore(), streak: streak, savedToday: saved, track: .basics)
            #expect(!state.streakSavedToday)
            #expect(state.streak == 0)
            #expect(state.greeting(hour: 9) == "Good morning. Your first Basics lesson is ready when you are.")
        }
    }

    @Test("The streak no longer hides where to go: it joins each line, in place of the hello")
    func streakJoinsEveryLine() {
        let store = makeStore()
        store.markOpened(unit1.lessons[0].id)
        store.markInProgress(unit1.lessons[0].id, conversationId: UUID())
        #expect(build(store, streak: 6).greeting(hour: 15)
                == "Day 6 — let's keep your streak alive! Let's pick up “\(unit1.lessons[0].title)”.")

        let goalMet = makeStore()
        goalMet.markCompleted(unit1.lessons[0].id)
        goalMet.markCompleted(unit1.lessons[1].id)
        #expect(build(goalMet, streak: 3).greeting(hour: 19)
                == "Day 3 — let's keep your streak alive! This week's goal is done — anything more is a bonus.")

        let finished = makeStore()
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons { finished.markCompleted(lesson.id) }
            finished.markUnitMastered(unit.id)
        }
        #expect(build(finished, streak: 9).greeting(hour: 9)
                == "Day 9 — let's keep your streak alive! You've finished the whole path. Chat with me any time to go deeper.")
        // Without a streak every line reads exactly as before.
        #expect(build(store).greeting(hour: 15) == "Welcome back! Let's pick up “\(unit1.lessons[0].title)”.")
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

    @Test("A reminder opens the next lesson, past an unpassed check; nothing once every lesson is done")
    func frontierLessonId() {
        let store = makeStore()
        #expect(store.frontierLessonId == unit1.lessons[0].id)
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        #expect(store.frontierLessonId == MercuriusCurriculum.units[1].lessons[0].id)
        #expect(store.nextLessonId(in: .deepDive) == MercuriusCurriculum.units[1].lessons[0].id)
        #expect(store.frontierLessonId(in: .deepDive) == nil)   // the path's own frontier is the check
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
        }
        #expect(store.frontierLessonId == nil)
    }

    @Test("nextStop: the frontier, or past an unpassed check when asked; Basics has no checks")
    func nextStopResolver() {
        let store = makeStore()
        let fresh = HomeState.nextStop(in: .deepDive, progress: store, movesPastPendingCheck: true)
        #expect(fresh.stop == .lesson(unit1.lessons[0]))
        #expect(fresh.pendingCheck == nil)
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        let moved = HomeState.nextStop(in: .deepDive, progress: store, movesPastPendingCheck: true)
        #expect(moved.stop == .lesson(MercuriusCurriculum.units[1].lessons[0]))
        #expect(moved.pendingCheck == unit1)
        // The Mac's Today keeps the check as its next stop.
        let kept = HomeState.nextStop(in: .deepDive, progress: store, movesPastPendingCheck: false)
        #expect(kept.stop == .unitTest(unit1))
        #expect(kept.pendingCheck == nil)
        store.markUnitMastered(unit1.id)
        #expect(HomeState.nextStop(in: .deepDive, progress: store, movesPastPendingCheck: true).pendingCheck == nil)
        for lesson in BasicsCurriculum.allLessons { store.markCompleted(lesson.id) }
        let basics = HomeState.nextStop(in: .basics, progress: store, movesPastPendingCheck: true)
        #expect(basics.stop == nil)
        #expect(basics.pendingCheck == nil)
    }

    // MARK: - Basics graduates (retention audit finding 11)

    @Test("Basics finished: Home leads into the Deep dive, with All Basics lessons beside it")
    func basicsGraduateTakesTheDeepDive() {
        let store = makeStore()
        for lesson in BasicsCurriculum.allLessons { store.markCompleted(lesson.id) }
        let state = build(store, track: .basics)
        #expect(state.next == nil)
        #expect(state.offersDeepDive)
        #expect(state.deepDiveNext == .lesson(unit1.lessons[0]))
        #expect(state.primaryActionTitle == "Take the Deep dive")
        #expect(state.primaryActionHint == "Opens Lesson 1 of the Deep dive")
        #expect(state.primaryActionTitle != HomeState.basicsSecondaryTitle)
        #expect(state.greeting(hour: 9) == "You've finished the Basics. The Deep dive is ready when you are.")
        #expect(!state.greeting(hour: 9).contains("!"))
        #expect(!state.greeting(hour: 9).lowercased().contains("chat"))

        // Part way into the Deep dive already: it picks up there.
        store.markCompleted(unit1.lessons[0].id)
        let partWay = build(store, track: .basics)
        #expect(partWay.deepDiveNext == .lesson(unit1.lessons[1]))
        #expect(partWay.primaryActionHint == "Opens the Deep dive where you left off")
    }

    @Test("Take the Deep dive switches the course and opens the Deep dive's stop, past an unpassed check")
    func deepDiveLeadStepsPastCheck() {
        let store = makeStore()
        for lesson in BasicsCurriculum.allLessons { store.markCompleted(lesson.id) }
        // Deep dive Unit 1's lessons done, its check not passed.
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        let state = build(store, track: .basics)
        #expect(state.primarySwitchesToDeepDive)
        #expect(state.primaryStop == .lesson(MercuriusCurriculum.units[1].lessons[0]))
        // The same stop the certificate card's button opens on the iPhone...
        #expect(HomeState.deepDiveLead(progress: store, movesPastPendingCheck: true) == state.primaryStop)
        // ...and the Deep dive Home the student lands on, with the check beside it.
        let landed = build(store)
        #expect(landed.next == state.primaryStop)
        #expect(landed.pendingCheck == unit1)
        // The Mac keeps the check, as its Today does.
        #expect(HomeState.deepDiveLead(progress: store, movesPastPendingCheck: false) == .unitTest(unit1))
        // Not on Basics: the button opens Home's own next stop.
        let deepDive = build(store)
        #expect(!deepDive.primarySwitchesToDeepDive)
        #expect(deepDive.primaryStop == deepDive.next)
    }

    @Test("No Deep dive lead once the Deep dive is finished too")
    func noDeepDiveLeadWhenFinished() {
        let store = makeStore()
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
            store.markUnitMastered(unit.id)
        }
        #expect(HomeState.deepDiveLead(progress: store, movesPastPendingCheck: true) == nil)
        #expect(HomeState.deepDiveLead(progress: store, movesPastPendingCheck: false) == nil)
    }

    @Test("Basics and the Deep dive both finished: Home offers the Basics review, as before")
    func bothFinished() {
        let store = makeStore()
        for lesson in BasicsCurriculum.allLessons { store.markCompleted(lesson.id) }
        for unit in MercuriusCurriculum.units {
            for lesson in unit.lessons { store.markCompleted(lesson.id) }
            store.markUnitMastered(unit.id)
        }
        let state = build(store, track: .basics)
        #expect(!state.offersDeepDive)
        #expect(state.primaryActionTitle == "Review your Basics lessons")
        #expect(state.greeting(hour: 9) == HomeState.basicsFinishedLine)
    }

    @Test("Basics in progress never offers the Deep dive")
    func basicsInProgressNoDeepDive() {
        #expect(!build(makeStore(), track: .basics).offersDeepDive)
        #expect(!build(makeStore()).offersDeepDive)
    }

    // MARK: - The last free chat (retention audit finding 9)

    @Test("A recent chat to pick up renames the chat button and shows its title")
    func lastChatButton() {
        let none = build(makeStore())
        #expect(none.chatActionTitle == "Chat with Merc")
        #expect(none.chatActionAccessibilityLabel == "Chat with Merc")
        #expect(none.chatActionHint == "Opens a free-form conversation with the tutor")
        #expect(none.lastChatCaption == nil)

        let chat = HomeState.LastChat(id: UUID(), title: "Why do chatbots make things up?")
        let state = build(makeStore(), lastChat: chat)
        #expect(state.chatActionTitle == "Pick up your last chat")
        #expect(state.lastChatCaption == "“Why do chatbots make things up?”")
        #expect(state.chatActionAccessibilityLabel == "Pick up your last chat: Why do chatbots make things up?")
        #expect(state.chatActionHint == "Reopens your last conversation with Merc")

        let untitled = build(makeStore(), lastChat: HomeState.LastChat(id: UUID(), title: nil))
        #expect(untitled.chatActionTitle == "Pick up your last chat")
        #expect(untitled.lastChatCaption == nil)
        #expect(untitled.chatActionAccessibilityLabel == "Pick up your last chat")

        // Basics never offers the free chat.
        #expect(build(makeStore(), lastChat: chat, track: .basics).lastChat == nil)
    }

    @Test("LastChat: the thread the chat reopens, only when recent and with a full exchange")
    func lastChatFromStore() {
        // The store stamps `updatedAt` with the real clock.
        let now = Date()
        let store = InMemoryChatStore()
        #expect(HomeState.LastChat.latest(in: store, now: now) == nil)
        #expect(HomeState.LastChat.latest(in: nil, now: now) == nil)

        func say(_ role: String, _ text: String, in id: UUID, at date: Date) {
            store.append(StoredMessage(id: UUID(), role: role, content: text, createdAt: date), to: id)
        }
        let id = store.createConversation(mode: .socratic)
        say("user", "  What is a token?\nAsking for class. ", in: id, at: now)
        // The student's turn alone isn't an exchange yet.
        #expect(HomeState.LastChat.latest(in: store, now: now) == nil)
        say("assistant", "Good question. What do you think?", in: id, at: now)
        let found = HomeState.LastChat.latest(in: store, now: now)
        #expect(found?.id == id)
        #expect(found?.title == "What is a token? Asking for class.")

        // More than a week later it isn't "recent".
        #expect(HomeState.LastChat.latest(in: store, now: now.addingTimeInterval(8 * 86_400)) == nil)

        // A lesson thread never counts, and doesn't hide the free chat.
        let lesson = store.createCurriculumConversation()
        say("user", "[CURRICULUM: Unit 1, Lesson 1] Teach me", in: lesson, at: now.addingTimeInterval(60))
        say("assistant", "Let's begin.", in: lesson, at: now.addingTimeInterval(61))
        #expect(HomeState.LastChat.latest(in: store, now: now)?.id == id)

        // A fresh empty chat is what the button opens: nothing to pick up.
        _ = store.createConversation(mode: .socratic)
        #expect(HomeState.LastChat.latest(in: store, now: now.addingTimeInterval(120)) == nil)
    }

    @Test("A photo-only first turn gives no title, but the chat is still offered")
    func photoOnlyChatHasNoTitle() {
        let now = Date()
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .socratic)
        store.append(StoredMessage(id: UUID(), role: "user", content: "[Shared an image]", createdAt: now), to: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "Nice photo!", createdAt: now), to: id)
        let found = HomeState.LastChat.latest(in: store, now: now)
        #expect(found?.id == id)
        #expect(found?.title == nil)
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

    // MARK: - The lesson left half-finished

    private var unit3: CurriculumFeature.Unit { MercuriusCurriculum.units[2] }

    @Test("A lesson started in a later unit and left mid-way: Continue reopens it, not the frontier")
    func continueReopensTheLessonLeftMidway() {
        let store = makeStore()
        store.markCompleted(unit1.lessons[0].id)
        store.markCompleted(unit1.lessons[1].id)
        let left = unit3.lessons[0]
        store.markOpened(left.id)
        store.markInProgress(left.id, conversationId: UUID())
        let state = build(store)
        #expect(state.next == .lesson(left))
        #expect(state.resumesNext)
        #expect(state.greeting(hour: 15) == "Welcome back! Let's pick up “\(left.title)”.")
        // The Mac's Today builds the same way (no move past a check).
        let today = HomeState.build(streak: 0, progress: store, now: now, calendar: calendar)
        #expect(today.next == .lesson(left))
        #expect(today.resumesNext)
    }

    @Test("A later unit's lesson only opened, not started: Home stays on the frontier")
    func openedOnlyDoesNotMoveHome() {
        let store = makeStore()
        store.markCompleted(unit1.lessons[0].id)
        store.markCompleted(unit1.lessons[1].id)
        store.markOpened(unit3.lessons[0].id)
        #expect(build(store).next == .lesson(unit1.lessons[2]))
    }

    @Test("The last lesson opened is complete (a review): Home stays on the frontier")
    func reviewDoesNotMoveHome() {
        let store = makeStore()
        store.markCompleted(unit1.lessons[0].id)
        store.markOpened(unit3.lessons[0].id)
        store.markInProgress(unit3.lessons[0].id, conversationId: UUID())
        store.markCompleted(unit3.lessons[0].id)
        store.markOpened(unit3.lessons[0].id)
        #expect(build(store).next == .lesson(unit1.lessons[1]))
    }

    @Test("A half-finished lesson in the other course doesn't move this course's Home")
    func otherTrackDoesNotMoveHome() {
        let store = makeStore()
        store.markOpened(unit3.lessons[0].id)
        store.markInProgress(unit3.lessons[0].id, conversationId: UUID())
        #expect(build(store, track: .basics).next == .lesson(BasicsCurriculum.units[0].lessons[0]))
    }

    @Test("Basics follows the same rule: its half-finished lesson in a later unit comes back")
    func basicsReopensTheLessonLeftMidway() {
        let store = makeStore()
        let left = BasicsCurriculum.units[1].lessons[0]
        store.markOpened(left.id)
        store.markInProgress(left.id, conversationId: UUID())
        let state = build(store, track: .basics)
        #expect(state.next == .lesson(left))
        #expect(state.resumesNext)
    }

    @Test("An unpassed check the Mac keeps as its next stop isn't replaced")
    func macKeepsThePendingCheck() {
        let store = makeStore()
        for lesson in unit1.lessons { store.markCompleted(lesson.id) }
        store.markOpened(unit3.lessons[0].id)
        store.markInProgress(unit3.lessons[0].id, conversationId: UUID())
        let today = HomeState.build(streak: 0, progress: store, now: now, calendar: calendar)
        #expect(today.next == .unitTest(unit1))
        // The iPhone moves past it to the lesson left mid-way, the check beside it.
        let home = build(store)
        #expect(home.next == .lesson(unit3.lessons[0]))
        #expect(home.pendingCheck == unit1)
    }

    @Test("A Basics graduate's Deep dive lesson left mid-way: Take the Deep dive reopens it, as that Home will")
    func deepDiveLeadReopensTheLessonLeftMidway() {
        let store = makeStore()
        for lesson in BasicsCurriculum.allLessons { store.markCompleted(lesson.id) }
        let left = unit3.lessons[0]
        store.markOpened(left.id)
        store.markInProgress(left.id, conversationId: UUID())
        let state = build(store, track: .basics)
        #expect(state.primarySwitchesToDeepDive)
        #expect(state.primaryStop == .lesson(left))
        #expect(state.primaryActionHint == "Opens the Deep dive where you left off")
        // The certificate card's button, and the Deep dive Home it lands on, agree.
        #expect(HomeState.deepDiveLead(progress: store, movesPastPendingCheck: true) == .lesson(left))
        #expect(build(store).next == state.primaryStop)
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
