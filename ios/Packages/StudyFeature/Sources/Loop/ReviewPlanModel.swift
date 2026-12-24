import Foundation
import Observation
import ChatFeature
import NetworkingKit
import PersistenceKit

/// What iOS says about notifications.
public enum ReminderPermission: Equatable, Sendable {
    case notAsked, allowed, denied
}

/// The notification center, as far as review reminders need it (AppFeature
/// has the real one; the tests have a fake).
@MainActor
public protocol ReviewNotificationCenter: AnyObject {
    func permission() async -> ReminderPermission
    /// Shows iOS's question the first time.
    func requestPermission() async -> Bool
    func pendingIds() async -> [String]
    func remove(ids: [String])
    func add(_ reminder: ReviewReminder) async throws
}

/// Test dates, the review list they shape, and the reminders for it (R2
/// fixes, section 9 items 1 and 2). It holds what the student set and does
/// the scheduling; the rules are in `ReviewSchedule` and
/// `ReviewReminderPlanner`. Everything stays on this device.
@MainActor
@Observable
public final class ReviewPlanModel {
    /// The file (v1). A later field must be optional, so an older file reads.
    struct Saved: Codable, Equatable {
        var v = 1
        var tests: [SubjectTest] = []
        var remindersOn = false
        /// The student answered "remind me?" once; it isn't offered again.
        var reminderAnswered = false
        var time = ReviewPlanModel.defaultTime
        var log = ReviewReminderLog()
    }

    /// 4 PM: after school, and allowed every day.
    nonisolated public static let defaultTime = ReminderTime(hour: 16, minute: 0)
    /// The picker's reach.
    nonisolated public static let farthestTest = 366
    /// How long a past test is kept (its last review can fall after it).
    nonisolated static let keepsPastTest = 7

    private var saved: Saved
    /// What iOS last said (nil: not asked yet in this run).
    public private(set) var permission: ReminderPermission?
    public private(set) var isAsking = false
    /// `R2Flag.testDates`. Off, no screen shows any of this and nothing is
    /// scheduled; the model stays to take back what an earlier launch left
    /// with iOS, and to erase its file with the rest.
    public let offersTests: Bool
    /// `R2Flag.reviewReminders`, which needs the test dates' screens.
    public let offersReminders: Bool

    @ObservationIgnored public let bank: StudyBankModel
    @ObservationIgnored private let file: ReviewPlanFile
    @ObservationIgnored private let center: ReviewNotificationCenter?
    /// The agreement is in force and the under-13 stop is down (the entry
    /// view says). Until it says so, nothing is scheduled.
    @ObservationIgnored private var isPermitted = false
    /// The last queued change to the notification center: each one removes
    /// and adds across several awaits, so they go one after the other.
    @ObservationIgnored private var lastOperation: Task<Void, Never>?
    @ObservationIgnored var now: () -> Date
    @ObservationIgnored var calendar: () -> Calendar

    public init(bank: StudyBankModel, file: ReviewPlanFile, center: ReviewNotificationCenter?,
                offersTests: Bool = true, offersReminders: Bool,
                now: @escaping () -> Date = Date.init, calendar: @escaping () -> Calendar = { .autoupdatingCurrent }) {
        self.bank = bank
        self.file = file
        self.center = center
        self.offersTests = offersTests
        self.offersReminders = offersTests && offersReminders
        self.now = now
        self.calendar = calendar
        self.saved = Self.read(file) ?? Saved()
        passTestsOn()
        forgetPastTests()
        watchBank()
    }

    private static func read(_ file: ReviewPlanFile) -> Saved? {
        file.load().flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    /// The saved dates, for `StudyLoopStore` before there is a bank to make this model with.
    public static func savedTests(in file: ReviewPlanFile) -> [SubjectTest] { read(file)?.tests ?? [] }

    private func passTestsOn() { bank.loop?.tests = tests }

    public var today: StudyDay { StudyDay(now(), calendar: calendar()) }

    // MARK: - Test dates

    /// Every date that shapes a review day: what labels, lists and reminders
    /// are worked out with. None with the flag off.
    var tests: [SubjectTest] { offersTests ? saved.tests : [] }

    /// The topics as Progress has them, each once with this run's answers,
    /// so Study's list, the reminders and Progress name the same reviews.
    private var data: StudyBankData { bank.data.shown(with: bank.transient).saved }

    /// Tests still to come, soonest first.
    public var upcomingTests: [SubjectTest] {
        saved.tests.filter { $0.testDay >= today }
            .sorted { ($0.testDay, $0.subject) < ($1.testDay, $1.subject) }
    }

    public func test(for subject: String) -> SubjectTest? {
        upcomingTests.first { Self.isSame($0.subject, subject) }
    }

    public var queue: ReviewQueue {
        ReviewQueue(data: data, tests: tests, now: now(), calendar: calendar())
    }

    /// The line under a date: how many reviews really fit before it.
    public func outlook(subject: String, on date: Date) -> String? {
        let test = newTest(subject: subject, on: date)
        return TestOutlook(test: test, data: data, tests: replacing(test), now: now(), calendar: calendar())?.line
    }

    /// Set or change a subject's date. False: it couldn't be saved.
    @discardableResult
    public func setTest(subject: String, on date: Date) -> Bool {
        let test = newTest(subject: subject, on: date)
        guard test.testDay >= today else { return false }
        guard save({ $0.tests = replacing(test) }) else { return false }
        bank.telemetry?.report(.testDateSet)
        replan()
        return true
    }

    @discardableResult
    public func removeTest(subject: String) -> Bool {
        guard save({ $0.tests.removeAll { Self.isSame($0.subject, subject) } }) else { return false }
        replan()
        return true
    }

    private func newTest(subject: String, on date: Date) -> SubjectTest {
        let day = StudyDay(date, calendar: calendar())
        // The same date again changes nothing, its reviews included.
        if let test = test(for: subject), test.testDay == day { return test }
        return SubjectTest(subject: subject, testDay: day, setOn: today)
    }

    private func replacing(_ test: SubjectTest) -> [SubjectTest] {
        saved.tests.filter { !Self.isSame($0.subject, test.subject) } + [test]
    }

    private static func isSame(_ one: String, _ other: String) -> Bool {
        StudyBankData.normalize(one) == StudyBankData.normalize(other)
    }

    private func forgetPastTests() {
        let earliest = today.adding(-Self.keepsPastTest)
        guard saved.tests.contains(where: { $0.testDay < earliest }) else { return }
        save { $0.tests.removeAll { $0.testDay < earliest } }
    }

    // MARK: - Reminders

    public var remindersOn: Bool { offersReminders && saved.remindersOn }
    public var reminderTime: ReminderTime { saved.time }
    /// Ask right after a date is set, until the student has answered once.
    public var asksAboutReminders: Bool { offersReminders && !saved.remindersOn && !saved.reminderAnswered }

    /// Whether a screen shows the reminders' switch: once a date is set, and
    /// as long as they are on (there is always an off switch).
    public var showsReminderSwitch: Bool { offersReminders && (!upcomingTests.isEmpty || remindersOn) }

    /// On school days a time in class moves (`QuietHours`): when that happens
    /// to the chosen one, the time it moves to.
    public var schoolDayTime: ReminderTime? {
        let moved = QuietHours.nearest(to: saved.time, schoolDay: true)
        return moved == saved.time ? nil : moved
    }

    public var weekendTime: ReminderTime? {
        let moved = QuietHours.nearest(to: saved.time, schoolDay: false)
        return moved == saved.time ? nil : moved
    }

    /// The student asked to be reminded. The only place that asks iOS, and
    /// iOS's question never comes without a test date.
    @discardableResult
    public func turnOnReminders() async -> Bool {
        guard offersReminders, let center, !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        let before = await center.permission()
        guard before != .notAsked || !upcomingTests.isEmpty else { return false }
        let granted = await center.requestPermission()
        permission = granted ? .allowed : .denied
        if before == .notAsked { bank.telemetry?.report(.reminder(granted ? .allowed : .declined)) }
        save {
            $0.reminderAnswered = true
            $0.remindersOn = granted
        }
        replan()
        return remindersOn
    }

    public func turnOffReminders() {
        save {
            $0.reminderAnswered = true
            $0.remindersOn = false
        }
        replan()
    }

    /// "Not now", under the first offer.
    public func declineReminders() {
        save { $0.reminderAnswered = true }
        bank.telemetry?.report(.reminder(.declined))
    }

    public func setReminderTime(_ time: ReminderTime) {
        guard time != saved.time else { return }
        save { $0.time = time }
        replan()
    }

    public func refreshPermission() async { permission = await center?.permission() }

    /// The entry view, on launch, when the app comes forward, on a clock or
    /// time zone change, and whenever consent or the under-13 stop changes.
    public func refresh(isPermitted: Bool) {
        self.isPermitted = isPermitted
        if isPermitted { forgetPastTests() }
        replan()
    }

    /// Every pending review reminder goes and the plan is made again. The log
    /// is saved before anything is handed to iOS: without it, a second alert
    /// on one day could be planned.
    private func replan() {
        guard let center else { return }
        let previous = lastOperation
        lastOperation = Task { [weak self] in
            await previous?.value
            let old = await center.pendingIds().filter { $0.hasPrefix(ReviewReminder.idPrefix) }
            if !old.isEmpty { center.remove(ids: old) }
            let permission = await center.permission()
            for reminder in self?.plan(permission) ?? [] { try? await center.add(reminder) }
        }
    }

    /// No await in here: what the student changed (or erased) meanwhile counts.
    private func plan(_ permission: ReminderPermission) -> [ReviewReminder] {
        self.permission = permission
        var log = saved.log
        let planned = ReviewReminderPlanner.plan(queue: queue, time: saved.time,
                                                 isOn: isPermitted && remindersOn && permission == .allowed,
                                                 log: &log, now: now(), calendar: calendar())
        guard log != saved.log else { return planned }
        return save { $0.log = log } ? planned : []
    }

    /// The tests wait here for the queued changes.
    func settled() async { await lastOperation?.value }

    /// An answer, a new or removed topic, a cleared bank: the plan follows.
    private func watchBank() {
        withObservationTracking { _ = (bank.data, bank.transient) } onChange: { [weak self] in
            Task { @MainActor in
                self?.replan()
                self?.watchBank()
            }
        }
    }

    // MARK: - Storage

    /// "Delete my data": dates, times, switch and log go, and with them every
    /// pending reminder.
    public func eraseAll() {
        saved = Saved()
        passTestsOn()
        try? file.save(nil)
        replan()
    }

    @discardableResult
    private func save(_ change: (inout Saved) -> Void) -> Bool {
        var next = saved
        change(&next)
        guard next != saved else { return true }
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(next), (try? file.save(data)) != nil else { return false }
        saved = next
        passTestsOn()
        return true
    }
}
