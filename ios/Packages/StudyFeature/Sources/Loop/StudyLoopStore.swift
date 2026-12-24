import Foundation
import Observation
import PersistenceKit

/// What the learning loop keeps on this device: the days the student studied,
/// the weekly goal and the effort achievements (R2 fixes, section 8 items 3
/// and 4). Dates, a number and three kinds of note; nothing about what was
/// studied, so it is kept whether or not topics are saved. Both "Clear saved
/// topics" and "Delete my data" empty it.
///
/// `StudyBankModel` tells it about every change to the bank. It only ever
/// adds: no call here can take a day or an achievement away except a clear.
@MainActor
@Observable
public final class StudyLoopStore {
    /// Everything a clear removes, for an undo of "Clear saved topics".
    public struct Contents: Codable, Equatable, Sendable {
        var log = StudyDayLog()
        var earned: [EffortAchievement] = []
    }

    static let contentsKey = "study.loop.v1"
    static let goalKey = "study.loop.weeklyGoal"
    public static let allKeys = [contentsKey, goalKey]

    private var contents: Contents
    /// Study days wanted each week, picked on the Progress screen.
    public private(set) var goal: Int

    /// Newest first.
    public var earned: [EffortAchievement] { contents.earned.sorted { $0.at > $1.at } }

    /// Earned by the latest answer that earned something, in this run. Empty
    /// after a clear; an undo brings back `earned`, not this.
    public private(set) var justEarned: [EffortAchievement] = []

    /// Off (neither `studyDays` nor `effortRewards` is on): nothing new is
    /// counted. A clear still empties what an earlier run kept.
    @ObservationIgnored public let isOn: Bool
    /// The student's saved test dates, which move the days a review is due
    /// (`ReviewPlanModel` keeps them and passes them on). Not kept here.
    @ObservationIgnored public var tests: [SubjectTest] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var calendar: () -> Calendar = { .current }

    public init(defaults: UserDefaults, isOn: Bool = true) {
        self.isOn = isOn
        self.defaults = defaults
        contents = defaults.data(forKey: Self.contentsKey)
            .flatMap { try? JSONDecoder().decode(Contents.self, from: $0) } ?? Contents()
        goal = (defaults.object(forKey: Self.goalKey) as? Int).map(StudyDays.clampGoal) ?? StudyDays.defaultGoal
    }

    /// This week, as of now.
    public var week: StudyDays { StudyDays(log: contents.log, goal: goal, now: now(), calendar: calendar()) }

    public var isEmpty: Bool { contents == Contents() }

    public func setGoal(_ goal: Int) {
        self.goal = StudyDays.clampGoal(goal)
        defaults.set(self.goal, forKey: Self.goalKey)
    }

    /// The bank changed (or was read at launch). Only first answers to fresh
    /// problems without help add anything (`Eligibility`), so a chat, a
    /// saved topic or a repeat never does.
    func record(_ data: StudyBankData) {
        guard isOn else { return }
        var next = contents
        next.log.add(data, now: now(), calendar: calendar())
        let new = EffortAchievement.newlyEarned(in: data, tests: tests, earned: next.earned, now: now(),
                                                calendar: calendar())
        next.earned += new
        guard next != contents else { return }
        contents = next
        if !new.isEmpty { justEarned = new }
        save()
    }

    /// "Clear saved topics". The goal is a setting and stays. What it
    /// returns puts everything back (`restore`).
    @discardableResult
    public func clear() -> Contents {
        let before = contents
        contents = Contents()
        justEarned = []
        defaults.removeObject(forKey: Self.contentsKey)
        return before
    }

    public func restore(_ contents: Contents) {
        self.contents = contents
        save()
    }

    /// "Delete my data".
    public func eraseAll() {
        clear()
        goal = StudyDays.defaultGoal
        defaults.removeObject(forKey: Self.goalKey)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(contents) else { return }
        defaults.set(data, forKey: Self.contentsKey)
    }
}
