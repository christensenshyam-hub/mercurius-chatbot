import Foundation
import Testing
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

/// A notification center that keeps what it is given, as iOS would.
@MainActor
final class FakeNotificationCenter: ReviewNotificationCenter {
    var status: ReminderPermission
    var grants = true
    private(set) var asked = 0
    private(set) var pending: [String: ReviewReminder] = [:]
    /// Another feature's request, which must never be touched.
    let foreign = "mercurius.other.1"

    init(_ status: ReminderPermission = .notAsked) { self.status = status }

    func permission() async -> ReminderPermission { status }

    func requestPermission() async -> Bool {
        if status == .notAsked {
            asked += 1
            status = grants ? .allowed : .denied
        }
        return status == .allowed
    }

    func pendingIds() async -> [String] { [foreign] + pending.keys }

    func remove(ids: [String]) {
        precondition(!ids.contains(foreign))
        for id in ids { pending[id] = nil }
    }

    func add(_ reminder: ReviewReminder) async throws { pending[reminder.id] = reminder }

    /// The clock passes `now`: what was due goes off and is gone.
    func deliver(until now: Date, calendar: Calendar) -> [Date] {
        let due = pending.values.compactMap { reminder -> (String, Date)? in
            guard let date = calendar.date(from: reminder.fireDate(in: calendar)), date <= now else { return nil }
            return (reminder.id, date)
        }
        for (id, _) in due { pending[id] = nil }
        return due.map(\.1)
    }
}

@Suite("Test dates and reminders, wired (R2 fixes, section 9 items 1 and 2)")
@MainActor
struct ReviewPlanModelTests {
    /// One device whose clock and time zone the test moves.
    @MainActor
    private final class Device {
        var now = at(0, 17)
        var calendar = chicago
        let bank: StudyBankModel
        let center: FakeNotificationCenter
        let file = ReviewPlanFile(url: nil)
        private(set) var model: ReviewPlanModel!

        init(_ data: StudyBankData = StudyBankData(), _ status: ReminderPermission = .allowed, reminders: Bool = true) {
            bank = StudyBankModel(store: InMemoryStudyBankStore(data),
                                  preferences: StudyPreferences(defaults: UserDefaults(suiteName: "plan-\(UUID())")!))
            center = FakeNotificationCenter(status)
            open(reminders: reminders)
        }

        /// The app opens (again), agreed.
        func open(tests: Bool = true, reminders: Bool = true) {
            model = ReviewPlanModel(bank: bank, file: file, center: center, offersTests: tests, offersReminders: reminders,
                                    now: { [unowned self] in now }, calendar: { [unowned self] in calendar })
            model.refresh(isPermitted: true)
        }

    }

    private func bank(_ count: Int, subject: String = "Math") -> StudyBankData {
        var bank = LoopBank()
        for n in 0..<count { bank.answer(bank.skill("\(subject) \(n)", subject: subject), true, at: at(0, 16, n)) }
        return bank.data
    }

    @Test("A date is set, moved and removed; the review list follows, and a relaunch keeps it")
    func setChangeRemove() async {
        let device = Device(bank(1))
        func days() -> [Int] { device.model.queue.days.map { dayZero.days(to: $0.day) } }
        #expect(days() == [2])
        #expect(device.model.setTest(subject: "Math", on: at(5)))
        #expect(days().first == 1)
        #expect(device.model.setTest(subject: "math", on: at(30)))
        #expect(device.model.upcomingTests.count == 1)
        #expect(days().first == 5)
        device.open()
        #expect(device.model.test(for: "Math")?.testDay == dayZero.adding(30))
        #expect(device.model.removeTest(subject: "Math"))
        #expect(device.model.upcomingTests.isEmpty)
        #expect(days() == [2])
        #expect(!device.model.setTest(subject: "Math", on: at(-1)))
    }

    @Test("The saved dates reach the study loop, before the bank is read too, and go with an erase")
    func passesDatesOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "plan-loop-\(UUID())"))
        let loop = StudyLoopStore(defaults: defaults)
        let file = ReviewPlanFile(url: nil)
        let bank = StudyBankModel(store: InMemoryStudyBankStore(bank(1)), preferences: StudyPreferences(defaults: defaults),
                                  loop: loop)
        func open(tests: Bool = true) -> ReviewPlanModel {
            ReviewPlanModel(bank: bank, file: file, center: nil, offersTests: tests, offersReminders: false,
                            now: { at(0, 17) }, calendar: { chicago })
        }
        let model = open()
        #expect(model.tests.isEmpty && loop.tests.isEmpty)
        model.setTest(subject: "Math", on: at(10))
        #expect(model.tests.count == 1 && loop.tests == model.tests)
        #expect(ReviewPlanModel.savedTests(in: file) == model.tests)
        #expect(open(tests: false).tests.isEmpty && loop.tests.isEmpty, "flag off")
        let again = open()
        #expect(loop.tests.count == 1)
        again.eraseAll()
        #expect(loop.tests.isEmpty && ReviewPlanModel.savedTests(in: file).isEmpty)
    }

    @Test("A topic there under two names is one review, as on the Progress screen")
    func twins() {
        var saved = LoopBank()
        saved.answer(saved.skill("Chain rule"), true, at: at(0, 16))
        saved.data.skills.append(StudySkill(subject: "chain rule", topic: "", skill: "", objective: "", createdAt: at(0, 16)))
        let device = Device(saved.data)
        #expect(device.model.queue.days.flatMap(\.entries).map(\.name) == ["Chain rule"])
        #expect(LoopProgress(saved: device.bank.data, transient: device.bank.transient, tests: device.model.tests,
                             now: device.now, calendar: chicago).queue == device.model.queue)
    }

    @Test("The same date again changes nothing, and a past test goes a week later")
    func sameDateAndPast() {
        let device = Device(bank(1))
        device.model.setTest(subject: "Math", on: at(5))
        device.now = at(3)
        device.model.setTest(subject: "Math", on: at(5))
        #expect(device.model.test(for: "Math")?.setOn == dayZero)
        device.now = at(6)
        device.open()
        #expect(device.model.upcomingTests.isEmpty)
        device.now = at(14)
        device.open()
        let saved = device.file.load().flatMap { try? JSONDecoder().decode(ReviewPlanModel.Saved.self, from: $0) }
        #expect(saved?.tests.isEmpty == true)
    }

    @Test("Nothing asks iOS until the student says yes, after a date")
    func permissionOrder() async {
        let device = Device(bank(1), .notAsked)
        await device.model.settled()
        device.model.setTest(subject: "Math", on: at(10))
        await device.model.settled()
        #expect(device.center.asked == 0 && device.center.pending.isEmpty)
        #expect(device.model.asksAboutReminders)
        #expect(await device.model.turnOnReminders())
        await device.model.settled()
        #expect(device.center.asked == 1 && !device.center.pending.isEmpty)
        #expect(!device.model.asksAboutReminders)
    }

    @Test("No, in the app or in iOS: nothing is scheduled, and it isn't offered again")
    func declined() async {
        let inApp = Device(bank(1), .notAsked)
        inApp.model.declineReminders()
        #expect(!inApp.model.asksAboutReminders && inApp.center.asked == 0)

        let inIOS = Device(bank(1), .notAsked)
        inIOS.center.grants = false
        inIOS.model.setTest(subject: "Math", on: at(10))
        #expect(await inIOS.model.turnOnReminders() == false)
        await inIOS.model.settled()
        #expect(inIOS.center.pending.isEmpty && !inIOS.model.asksAboutReminders)
    }

    @Test("With no test date the switch isn't shown, and nothing leads to iOS's question")
    func noDateNoQuestion() async {
        let device = Device(bank(1), .notAsked)
        #expect(!device.model.showsReminderSwitch)
        #expect(await device.model.turnOnReminders() == false)
        #expect(device.center.asked == 0 && device.model.permission != .denied)
        // Not taken for an answer: the offer still comes after a date.
        #expect(device.model.asksAboutReminders)
        device.model.setTest(subject: "Math", on: at(10))
        #expect(device.model.showsReminderSwitch)
        #expect(await device.model.turnOnReminders())
        // On without a date: the off switch stays until it is used.
        device.model.removeTest(subject: "Math")
        #expect(device.model.showsReminderSwitch)
        device.model.turnOffReminders()
        #expect(!device.model.showsReminderSwitch)
    }

    @Test("testDates off: what was pending goes, nothing new is planned, the dates wait and Delete my data still erases them")
    func testDatesOff() async {
        let device = Device(bank(3))
        device.model.setTest(subject: "Math", on: at(10))
        await device.model.turnOnReminders()
        await device.model.settled()
        #expect(!device.center.pending.isEmpty)

        device.open(tests: false)
        await device.model.settled()
        #expect(device.center.pending.isEmpty)
        #expect(!device.model.offersReminders && !device.model.remindersOn && !device.model.showsReminderSwitch)
        device.model.refresh(isPermitted: true)
        await device.model.settled()
        #expect(device.center.pending.isEmpty)

        // On again: as the student left it.
        device.open()
        await device.model.settled()
        #expect(!device.center.pending.isEmpty && device.model.upcomingTests.count == 1)

        device.open(tests: false)
        device.model.eraseAll()
        await device.model.settled()
        #expect(device.file.load() == nil && device.center.pending.isEmpty)
    }

    @Test("The off switch, the flag, the gate and Delete my data each clear what is pending")
    func everythingClears() async {
        func scheduled() async -> Device {
            let device = Device(bank(3))
            device.model.setTest(subject: "Math", on: at(10))
            await device.model.turnOnReminders()
            await device.model.settled()
            #expect(!device.center.pending.isEmpty)
            return device
        }
        let off = await scheduled()
        off.model.turnOffReminders()
        await off.model.settled()
        #expect(off.center.pending.isEmpty)

        let flag = await scheduled()
        flag.open(reminders: false)
        await flag.model.settled()
        #expect(flag.center.pending.isEmpty && !flag.model.remindersOn)

        let gate = await scheduled()
        gate.model.refresh(isPermitted: false)
        await gate.model.settled()
        #expect(gate.center.pending.isEmpty)
        gate.model.refresh(isPermitted: true)
        await gate.model.settled()
        #expect(!gate.center.pending.isEmpty)

        let erased = await scheduled()
        erased.model.eraseAll()
        await erased.model.settled()
        #expect(erased.center.pending.isEmpty && erased.model.upcomingTests.isEmpty && !erased.model.remindersOn)
        #expect(erased.file.load() == nil)
    }

    @Test("A review done early takes its reminder away; the words name no topic")
    func followsTheBank() async throws {
        let device = Device(bank(1))
        await device.model.turnOnReminders()
        await device.model.settled()
        #expect(device.center.pending.keys.sorted() == [ReviewReminder.idPrefix + dayZero.adding(2).description])
        let reminder = try #require(device.center.pending.values.first)
        #expect(!(reminder.title + reminder.body).contains("Math"))
        device.bank.clearSavedTopics()
        for _ in 0..<200 where !device.center.pending.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
            await device.model.settled()
        }
        #expect(device.center.pending.isEmpty)
    }

    private func isQuiet(_ date: Date, _ calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.weekday, .hour], from: date)
        let hour = parts.hour!
        return hour >= 21 || hour < 7 || ((2...6).contains(parts.weekday!) && (8..<15).contains(hour))
    }

    /// Weeks of a random student: opening the app, picking times, moving
    /// dates, flying, relaunching. Everything that goes off is checked.
    @Test("Wired: nothing ever goes off in a quiet window, or twice in a day", arguments: 0..<25)
    func neverQuiet(seed: Int) async {
        var random = Seeded(UInt64(seed) &* 7919 &+ 17)
        var data = bank(6)
        data.skills += bank(6, subject: "Biology").skills
        let device = Device(data)
        await device.model.turnOnReminders()
        let zones = ["America/Chicago", "Asia/Tokyo", "Europe/London", "America/Los_Angeles", "Pacific/Auckland"]
        var fired: [Date] = []
        var bad: [String] = []
        for _ in 0..<60 {
            let until = device.now.addingTimeInterval(Double(Int.random(in: 1...40, using: &random)) * 1800)
            fired += device.center.deliver(until: until, calendar: device.calendar).map { date in
                if isQuiet(date, device.calendar) { bad.append("quiet \(date)") }
                return date
            }
            let days = fired.map { StudyDay($0, calendar: device.calendar) }
            if Set(days).count != days.count { bad.append("two on a day") }
            device.now = until
            switch Int.random(in: 0..<6, using: &random) {
            case 0: device.model.setReminderTime(ReminderTime(minuteOfDay: Int.random(in: 0..<1440, using: &random)))
            case 1: device.model.setTest(subject: "Math", on: until.addingTimeInterval(Double(Int.random(in: 0...40, using: &random)) * 86_400))
            case 2: device.model.removeTest(subject: "Math")
            case 3:
                device.calendar = loopCalendar(zones.randomElement(using: &random)!)
                // Which day an earlier alert counts for is the old zone's.
                fired = []
                device.model.refresh(isPermitted: true)
            case 4: device.open()
            default: device.model.refresh(isPermitted: true)
            }
            await device.model.settled()
        }
        #expect(bad.isEmpty, "\(bad.prefix(3))")
    }
}

/// SplitMix64, so a failing seed fails again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
