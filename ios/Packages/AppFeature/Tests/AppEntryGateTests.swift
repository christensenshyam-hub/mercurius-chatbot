import Foundation
import Testing
import CurriculumFeature
import EngagementFeature
@testable import AppFeature

@Suite("AppEntryView gate decision")
struct AppEntryGateTests {

    @Test("Fresh install: no consent, no onboarding → gate")
    func freshInstall() {
        #expect(AppEntryView.showsGate(consentVersion: 0, hasSeenOnboarding: false, clearedThisLaunch: false))
    }

    @Test("Pre-2.3.0 install: onboarding done but consent never recorded → gate")
    func preConsentInstall() {
        #expect(AppEntryView.showsGate(consentVersion: 0, hasSeenOnboarding: true, clearedThisLaunch: false))
    }

    @Test("Current consent and onboarding done → no gate")
    func consented() {
        #expect(!AppEntryView.showsGate(consentVersion: 1, hasSeenOnboarding: true, clearedThisLaunch: false))
    }

    @Test("Consent without onboarding still runs the full flow")
    func consentedButNeverOnboarded() {
        #expect(AppEntryView.showsGate(consentVersion: 1, hasSeenOnboarding: false, clearedThisLaunch: false))
    }

    @Test("Completing the flow in this launch clears the gate even if the stored flags read stale")
    func clearedThisLaunchWins() {
        // The UI tests pin `-consentVersion 0` through the argument domain,
        // which shadows the flow's own write for the whole process.
        #expect(!AppEntryView.showsGate(consentVersion: 0, hasSeenOnboarding: false, clearedThisLaunch: true))
        #expect(!AppEntryView.showsGate(consentVersion: 0, hasSeenOnboarding: true, clearedThisLaunch: true))
    }

    @Test("Withdrawing consent (version reset, flag cleared) re-gates")
    func withdrawal() {
        #expect(AppEntryView.showsGate(consentVersion: 0, hasSeenOnboarding: true, clearedThisLaunch: false))
    }
}

@Suite("AppEntryView reminder consent guard")
struct ReminderConsentGuardTests {

    @Test("Consent current: re-plan from the preferences")
    func consentCurrentPlans() {
        // Also "Your path", where consent is recorded while the gate still
        // shows: the reminders chosen there must stand.
        #expect(AppEntryView.reminderReplan(consentVersion: ConsentGate.currentVersion, clearedThisLaunch: false) == .plan)
        // Cleared this launch under a pinned stale flag (the UI tests).
        #expect(AppEntryView.reminderReplan(consentVersion: 0, clearedThisLaunch: true) == .plan)
    }

    @Test("Consent missing, stale, or withdrawn: cancel everything, schedule nothing")
    func consentMissingCancels() {
        // A 2.2 upgrader on the gate, a first run, the under-13 and paused
        // screens, and a withdrawal all read consent version 0.
        #expect(AppEntryView.reminderReplan(consentVersion: 0, clearedThisLaunch: false) == .cancel)
        #expect(AppEntryView.reminderReplan(consentVersion: ConsentGate.currentVersion - 1, clearedThisLaunch: false) == .cancel)
    }
}

// AUD-36: the reminder planner counts the same Thursday week as the
// curriculum's WeeklyPlan, and the composition root hands it that plan.
@Suite("Weekly nudges read the weekly plan")
struct WeeklyNudgeWiringTests {

    @Test("The planner's week starts on the same Thursday as WeeklyPlan's, on every weekday")
    @MainActor
    func sameWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        // Two weeks of days, across the DST change on 1 November 2026.
        for dayOffset in 0..<14 {
            for hour in [0, 9, 23] {
                let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 26 + dayOffset, hour: hour))!
                let plan = WeeklyPlan.compute(progress: progress, now: date, calendar: calendar)
                #expect(ReminderPlanner.weekStart(containing: date, calendar: calendar) == plan.weekStart)
            }
        }
    }

    @Test("The weekly plan maps straight into the planner's week, and two done means no nudge")
    @MainActor
    func mapsPlan() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 10))!
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore(), now: { monday })
        let unit1 = MercuriusCurriculum.units[0]

        var week = AppEntryView.weekProgress(WeeklyPlan.compute(progress: progress, now: monday, calendar: calendar))
        #expect(week.done == 0)
        #expect(week.goal == ReminderPlanner.defaultWeeklyGoal)
        #expect(ReminderPlanner.weeklyPlan(now: monday, calendar: calendar, week: week).first?.fireDate.day == 8)

        progress.markCompleted(unit1.lessons[0].id)
        progress.markCompleted(unit1.lessons[1].id)
        week = AppEntryView.weekProgress(WeeklyPlan.compute(progress: progress, now: monday, calendar: calendar))
        #expect(week.done == 2)
        #expect(week.goalMet)
        let nudges = ReminderPlanner.weeklyPlan(now: monday, calendar: calendar, week: week)
        #expect(!nudges.contains { $0.fireDate.month == 7 && $0.fireDate.day == 8 })
        #expect(nudges.first?.fireDate.day == 12)
    }

    @Test("A finished course gets no weekly nudges: no lesson is left to be ready", arguments: [CurriculumTrack.basics, .deepDive])
    @MainActor
    func finishedCourseNoNudges(track: CurriculumTrack) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let finishedOn = calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 10))!
        // Two weeks on: nothing was (or can be) completed this week.
        let later = calendar.date(byAdding: .day, value: 14, to: finishedOn)!
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore(), now: { finishedOn })
        for lesson in track.allLessons { progress.markCompleted(lesson.id) }
        // Every unit check passed too (the Deep dive's certificate).
        for unit in track.units where track.hasUnitTests { progress.markUnitMastered(unit.id) }
        #expect(progress.frontierLessonId(in: track) == nil)
        #expect(progress.frontier(in: track) == nil)

        let week = AppEntryView.weekProgress(WeeklyPlan.compute(progress: progress, track: track,
                                                                now: later, calendar: calendar),
                                             frontier: progress.frontier(in: track))
        #expect(week.done == 0)
        #expect(week.nextCheckUnit == nil)
        #expect(ReminderPlanner.weeklyPlan(now: later, calendar: calendar, week: week).isEmpty)
        #expect(ReminderPlanner.schedule(now: later, calendar: calendar, daily: nil, week: week).isEmpty)
    }

    @Test("Every Deep-dive lesson done with checks still open: one nudge a week, about the next check")
    @MainActor
    func onlyChecksLeftNudgesTheCheck() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let finishedOn = calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 10))!
        let later = calendar.date(byAdding: .day, value: 14, to: finishedOn)!
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore(), now: { finishedOn })
        for lesson in CurriculumTrack.deepDive.allLessons { progress.markCompleted(lesson.id) }
        // Units 1–3 passed; Unit 4's check is the path's next stop.
        let units = MercuriusCurriculum.units
        for unit in units.prefix(3) { progress.markUnitMastered(unit.id) }
        #expect(progress.frontier(in: .deepDive) == .unitTest(units[3]))

        let plan = WeeklyPlan.compute(progress: progress, track: .deepDive, now: later, calendar: calendar)
        let week = AppEntryView.weekProgress(plan, frontier: progress.frontier(in: .deepDive))
        #expect(week.courseFinished)
        #expect(week.nextCheckUnit == "4")
        let nudges = ReminderPlanner.weeklyPlan(now: later, calendar: calendar, week: week)
        #expect(nudges.count == ReminderPlanner.weeklyHorizonWeeks - 1)
        #expect(nudges.allSatisfy { $0.body == "Unit 4's lessons are done. Ready for the check?" })
        #expect(nudges.allSatisfy { $0.fireDate.hour == 18 })

        // Passing it moves the nudge on to Unit 5's check.
        progress.markUnitMastered(units[3].id)
        let after = AppEntryView.weekProgress(plan, frontier: progress.frontier(in: .deepDive))
        #expect(after.nextCheckUnit == "5")

        // Without the frontier (an older caller), the old silence holds.
        #expect(ReminderPlanner.weeklyPlan(now: later, calendar: calendar,
                                           week: AppEntryView.weekProgress(plan)).isEmpty)
    }

    @Test("A course with a lesson left still gets its weekly nudges", arguments: [CurriculumTrack.basics, .deepDive])
    @MainActor
    func unfinishedCourseKeepsNudges(track: CurriculumTrack) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 10))!
        let later = calendar.date(byAdding: .day, value: 14, to: monday)!
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore(), now: { monday })
        for lesson in track.allLessons.dropLast() { progress.markCompleted(lesson.id) }

        let week = AppEntryView.weekProgress(WeeklyPlan.compute(progress: progress, track: track,
                                                                now: later, calendar: calendar))
        #expect(!ReminderPlanner.weeklyPlan(now: later, calendar: calendar, week: week).isEmpty)
    }
}

// No network before consent: the lesson player pilot's config fetch
// (GET /api/lesson-player/config) waits for recorded consent, like the
// reminders, so a first run, the under-13 block, the paused screen and a
// withdrawn install never reach the server from the gate.
@Suite("Lesson player config waits for consent")
struct LessonPlayerConfigConsentTests {

    @Test("No consent, stale consent, the under-13 block or a withdrawal: no fetch")
    func noFetchBeforeConsent() {
        // A first run, the under-13 and paused screens, and a withdrawal all
        // read consent version 0; a version bump reads the old version.
        #expect(!AppEntryView.fetchesLessonPlayerConfig(consentVersion: 0, clearedThisLaunch: false, arguments: []))
        #expect(!AppEntryView.fetchesLessonPlayerConfig(
            consentVersion: ConsentGate.currentVersion - 1, clearedThisLaunch: false, arguments: []))
    }

    @Test("Consent recorded (at launch, or on the limits screen before Your path): fetch")
    func fetchOnceConsented() {
        #expect(AppEntryView.fetchesLessonPlayerConfig(
            consentVersion: ConsentGate.currentVersion, clearedThisLaunch: false, arguments: []))
        #expect(AppEntryView.fetchesLessonPlayerConfig(consentVersion: 0, clearedThisLaunch: true, arguments: []))
    }

    @Test("UI tests stay network-free")
    func uiTestsNeverFetch() {
        // `testHookArguments` passes arguments through in DEBUG (swift test).
        #expect(!AppEntryView.fetchesLessonPlayerConfig(
            consentVersion: ConsentGate.currentVersion, clearedThisLaunch: false,
            arguments: [AppEnvironment.uiTestArgument]))
    }

    /// A source scan, so a later unconditional fetch fails here rather than
    /// in a privacy check of a shipped build.
    @Test("AppEntryView's only lesson player config fetch sits in the consent-keyed task")
    func fetchOnlyBehindConsent() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // AppFeature
            .appendingPathComponent("Sources/AppEntryView.swift")
        let code = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }
            .joined(separator: "\n")
        let fetches = code.ranges(of: "lessonPlayerConfig()")
        #expect(fetches.count == 1)
        for fetch in fetches {
            let before = code[..<fetch.lowerBound]
            let task = try #require(before.range(of: ".task", options: .backwards))
            let block = code[task.lowerBound..<fetch.lowerBound]
            #expect(block.hasPrefix(".task(id: fetchesLessonPlayerConfig)"))
            #expect(block.contains("guard fetchesLessonPlayerConfig else { return }"))
        }
    }
}
