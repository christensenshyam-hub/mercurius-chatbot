import Foundation
import Testing
@testable import AppFeature
@testable import NetworkingKit
import ChatFeature
import CurriculumFeature
import EngagementFeature
import PersistenceKit
import SettingsFeature
@testable import StudyFeature
import UserNotifications

@Suite("Basics for adults only")
@MainActor
struct BasicsAccessTests {
    @Test("Who is offered Basics", arguments: [
        (true, AgeBand?.some(.adult18plus), false, true), (true, .some(.teen13to17), false, false),
        (true, .some(.teen13to17), true, false), (true, .some(.under13), true, false),
        (true, nil, false, false), (true, nil, true, true),
        (false, .some(.teen13to17), false, true), (false, nil, false, true),
    ])
    func rule(flagOn: Bool, band: AgeBand?, isTheirs: Bool, offered: Bool) {
        #expect(BasicsAccess.isOffered(flagOn: flagOn, band: band, isTheirCourse: isTheirs) == offered)
    }

    /// Everything that lists or opens a course asks the same store.
    private func apply(_ band: AgeBand?, flagOn: Bool = true,
                       _ tracks: CurriculumTrackStore, _ progress: CurriculumProgressStore) -> CertificateCenter {
        let certificates = CertificateCenter.make(progress: progress, defaults: freshDefaults("basics"))
        let lock = AgeLock(store: AgeBandStore(keychain: InMemoryKeychain()), legacyDefaults: freshDefaults("basics"),
                           policy: .current, retryDelay: .zero)
        if let band { lock.record(band) }
        BasicsAccess.apply(flagOn: flagOn, ageLock: lock, tracks: tracks, progress: progress, certificates: certificates)
        return certificates
    }

    @Test("13 to 17: gone from the courses, the track, a link and the certificates; the choice is kept")
    func teen() {
        let tracks = CurriculumTrackStore(preferences: InMemoryPreferenceStore())
        tracks.choose(.basics)
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let certificates = apply(.teen13to17, tracks, progress)
        #expect(tracks.track == .deepDive && tracks.courses == [.deepDive])
        tracks.choose(.basics)
        #expect(tracks.track == .deepDive)
        #expect(!certificates.kinds.contains(.basics))
        #expect(tracks.hasChosenBasics)
        _ = apply(.teen13to17, flagOn: false, tracks, progress)
        #expect(tracks.track == .basics && tracks.courses == CurriculumTrack.allCases)
    }

    @Test("Never asked an age: hidden, unless Basics is already their course")
    func unknown() {
        let tracks = CurriculumTrackStore(preferences: InMemoryPreferenceStore())
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        _ = apply(nil, tracks, progress)
        #expect(tracks.courses == [.deepDive])
        progress.markCompleted("b1_l1")
        #expect(tracks.courses == CurriculumTrack.allCases)
    }

    @Test("Adults keep both courses")
    func adult() {
        let tracks = CurriculumTrackStore(preferences: InMemoryPreferenceStore())
        let certificates = apply(.adult18plus, tracks, CurriculumProgressStore(preferences: InMemoryPreferenceStore()))
        #expect(tracks.courses == CurriculumTrack.allCases)
        #expect(certificates.kinds.contains(.basics))
    }
}

@Suite("Two onboarding screens")
@MainActor
struct ShortOnboardingTests {
    @Test("Age, then the agreement, then Ask")
    func route() {
        #expect(OnboardingFlow.initialStep(for: .full, short: true) == .age)
        #expect(OnboardingFlow.step(afterAge: .teen13to17, short: true) == .welcome)
        #expect(OnboardingFlow.step(afterAge: .adult18plus, short: true) == .welcome)
        #expect(OnboardingFlow.initialStep(for: .full, band: .adult18plus, short: true) == .welcome)
        #expect(OnboardingFlow.initialStep(for: .gateOnly, short: true) == .age)
        #expect(OnboardingFlow.initialStep(for: .gateOnly, band: .teen13to17, short: true) == .welcome)
        // Closed between agreeing and landing: straight on to Ask.
        let resumed = OnboardingFlow.initialStep(for: .full, band: .teen13to17, consentCurrent: true, short: true)
        #expect(OnboardingFlow.opensOnAsk(initial: resumed, mode: .full, landsOnAsk: true))
    }

    @Test("Under 13 stops before the agreement, whatever else is on record")
    func under13() {
        #expect(OnboardingFlow.step(afterAge: .under13, short: true) == .underThirteen)
        #expect(OnboardingFlow.initialStep(for: .full, band: .under13, consentCurrent: true, short: true) == .underThirteen)
        #expect(OnboardingFlow.initialStep(for: .gateOnly, band: .under13, short: true) == .underThirteen)
    }

    @Test("Flag off: the four screens, in their order")
    func flagOff() {
        #expect(OnboardingFlow.initialStep(for: .full) == .meet)
        #expect(OnboardingFlow.stepAfterMeet(band: nil) == .age)
        #expect(OnboardingFlow.step(afterAge: .teen13to17) == .disclosure)
        #expect(OnboardingFlow.stepAfterLimits(mode: .full) == .path)
    }

    @Test("The agreement: three rows that say what the four screens said, and the counts only when there are any")
    func copy() {
        let rows = GateDraftCopy.welcomeRows(mentionsUsage: false).map(\.text)
        #expect(rows.count == 3)
        #expect(rows[0].contains("sent through our server to Anthropic's Claude"))
        for part in ["30 days", "180", "Settings", "Deleting the app doesn't", "flagged", "law"] {
            #expect(rows[1].contains(part), "\(part)")
        }
        #expect(rows[2].contains("anonymous ID"))
        #expect(!rows.joined().contains("We count"))
        let counted = GateDraftCopy.welcomeRows(mentionsUsage: true)
        #expect(counted.count == 3 && counted[2].text.hasSuffix(GateDraftCopy.usageCounts))
    }
}

@Suite("Review reminders and the app around them")
@MainActor
struct ReviewReminderWiringTests {
    @Test("The request goes off at the student's time in any device calendar, and isn't tied to a zone",
          arguments: [Calendar.Identifier.gregorian, .buddhist, .japanese])
    func request(identifier: Calendar.Identifier) throws {
        let day = StudyDay(year: 2027, month: 1, day: 5)
        let reminder = try #require(ReviewReminder(day: day, time: ReminderTime(hour: 16, minute: 0)))
        let device = Calendar(identifier: identifier)
        let request = SystemReviewNotificationCenter.request(for: reminder, deviceCalendar: device)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        let parts = trigger.dateComponents
        #expect(!trigger.repeats)
        #expect(device.date(from: parts) == day.start(in: device).addingTimeInterval(16 * 3600))
        #expect(parts.calendar == nil && parts.timeZone == nil)
    }

    @Test("iOS itself reads the request as that moment, on this machine's calendar")
    func nextTriggerDate() throws {
        let day = StudyDay(Date(), calendar: .current).adding(40)
        let reminder = try #require(ReviewReminder(day: day, time: ReminderTime(hour: 16, minute: 0)))
        let request = SystemReviewNotificationCenter.request(for: reminder)
        let next = try #require((request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate())
        #expect(StudyDay(next, calendar: .current) == day)
        #expect(Calendar.current.component(.hour, from: next) == 16)
    }

    @Test("The older reminders stop only where review reminders can be set", arguments: [
        (true, true, true, true), (false, true, true, false), (true, false, true, false), (true, true, false, false),
    ])
    func retires(tests: Bool, reminders: Bool, hasStudy: Bool, retired: Bool) {
        let flags = R2Flags([.testDates: tests, .reviewReminders: reminders])
        #expect(AppEnvironment.retiresOlderReminders(flags: flags, hasStudy: hasStudy) == retired)
    }

    @Test("testDates off: the plan is still there to clear and erase, and no screen shows it")
    func planWithoutTestDates() throws {
        let bank = StudyBankModel(store: InMemoryStudyBankStore(),
                                  preferences: StudyPreferences(defaults: freshDefaults("plan")))
        func plan(_ flags: R2Flags, hasStudy: Bool = true) -> ReviewPlanModel? {
            AppEnvironment.makeReviewPlan(flags: flags, hasStudy: hasStudy, bank: bank, file: ReviewPlanFile(url: nil),
                                          center: SystemReviewNotificationCenter())
        }
        let off = try #require(plan(R2Flags([.testDates: false])))
        #expect(!off.offersTests && !off.offersReminders)
        let on = try #require(plan(R2Flags()))
        #expect(on.offersTests && on.offersReminders)
        #expect(plan(R2Flags(), hasStudy: false) == nil)
    }
}

@Suite("Delete my data: test dates, reminders and counts")
@MainActor
struct ReturnDataErasureTests {
    @MainActor
    private final class Center: ReviewNotificationCenter {
        var ids: Set<String> = ["mercurius.other"]
        func permission() async -> ReminderPermission { .allowed }
        func requestPermission() async -> Bool { true }
        func pendingIds() async -> [String] { Array(ids) }
        func remove(ids: [String]) { self.ids.subtract(ids) }
        func add(_ reminder: ReviewReminder) async throws { ids.insert(reminder.id) }
    }

    @Test("The eraser empties all four, and touches nobody else's notification")
    func erases() async {
        let device = Device()
        await device.gate.start()
        _ = device.type(age: "16")
        #expect(device.gate.agree())
        let app = device.app!
        app.usage.agreed(isFirstRun: true)
        #expect(!app.usage.queue.waiting.isEmpty)
        #expect(device.defaults.object(forKey: "usageEvents.firstWeek") != nil)

        let center = Center()
        let file = ReviewPlanFile(url: nil)
        let now = Date()
        let store = InMemoryStudyBankStore(StudyBankData(skills: [
            StudySkill(subject: "Math", topic: "T", skill: "S", objective: "", createdAt: now)]))
        let bank = StudyBankModel(store: store, preferences: StudyPreferences(defaults: freshDefaults("erase")))
        let reviews = ReviewPlanModel(bank: bank, file: file, center: center, offersReminders: true)
        reviews.refresh(isPermitted: true)
        reviews.setTest(subject: "Math", on: now.addingTimeInterval(20 * 86_400))
        await reviews.turnOnReminders()
        await reviews.settled()
        #expect(center.ids.count > 1 && file.load() != nil)

        var eraser = app.localDataEraser
        eraser.reviews = reviews
        eraser.studyBank = bank
        eraser.erase()
        await reviews.settled()
        #expect(center.ids == ["mercurius.other"])
        #expect(file.load() == nil && reviews.upcomingTests.isEmpty && !reviews.remindersOn)
        #expect(app.usage.queue.waiting.isEmpty)
        #expect(device.defaults.object(forKey: "usageEvents.firstWeek") == nil)
    }

    @Test("The app's own eraser and Settings hold the same review plan")
    func wired() {
        let device = Device()
        #if os(iOS)
        #expect(device.app.localDataEraser.reviews === device.app.studyLauncher.reviews)
        #expect(device.app.studyLauncher.reviews != nil)
        device.flags = R2Flags([.testDates: false])
        device.relaunch()
        #expect(device.app.studyLauncher.reviews == nil)
        #expect(device.app.localDataEraser.reviews != nil)
        #else
        #expect(device.app.reviewPlan == nil && device.app.studyLauncher.reviews == nil, "no Study on the Mac")
        #endif
        #expect(device.app.localDataEraser.telemetry === device.app.coachTelemetry)
    }
}
