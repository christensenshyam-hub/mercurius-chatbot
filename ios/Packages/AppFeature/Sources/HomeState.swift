import Foundation
import CurriculumFeature
import DesignSystem
import NetworkingKit
import PersistenceKit

/// Everything Home shows about where the student is: streak, this week's
/// plan, and the next stop on the path. Built from the stores by `build`,
/// then rendered by `HomeView` without further lookups, so the copy rules
/// below are plain functions of this value.
struct HomeState: Equatable {
    /// The course Home leads into. Basics shows no streak and no weekly
    /// goal (BEGINNER_GUIDE §2.5): only its next lesson and lessons finished.
    var track: CurriculumTrack = .deepDive
    /// A streak the server confirmed recently; 0 otherwise. Always 0 on
    /// Basics.
    let streak: Int
    /// The streak was confirmed today: today's chat or lesson is done, so
    /// Merc says the day is saved instead of asking for it. Always false on
    /// Basics.
    var streakSavedToday: Bool = false
    let week: WeeklyPlan
    /// The path's frontier. Nil once every lesson and unit check is done.
    let next: MercuriusCurriculum.PathStop?
    /// The next stop is a lesson the student has started (a conversation
    /// exists, or a pilot-player attempt), so Home offers to continue it
    /// rather than to start something new. Opening a lesson isn't starting
    /// it: a fresh lesson opens on its intro, whose way out leaves it
    /// unstarted (AUD-33), so "Continue" and "Welcome back" there would
    /// claim a lesson the student never began.
    let resumesNext: Bool
    /// At least one lesson of `track` is complete.
    let hasProgress: Bool
    /// Lessons of `track` finished (Basics says it in words).
    var completedCount: Int = 0
    /// A unit check that is open but not passed while `next` has moved on to
    /// a later unit's lesson: Home still offers it, as a quieter button, so
    /// it isn't lost (retention audit finding 10).
    var pendingCheck: CurriculumFeature.Unit?
    /// Basics is finished and the Deep dive still has somewhere to go: Home
    /// leads into it (retention audit finding 11).
    var offersDeepDive = false
    /// Where "Take the Deep dive" goes: the Deep dive's own next stop.
    var deepDiveNext: MercuriusCurriculum.PathStop?
    /// The free chat "Chat with Merc" reopens, when it is worth picking up
    /// (retention audit finding 9). Never on Basics.
    var lastChat: LastChat?
    /// The finished course's certificate, earned: Home offers "See your
    /// certificate" under its main button, since the check's own "Get your
    /// certificate" card goes once that result closes. Nil mid-course, and on
    /// Basics while "Take the Deep dive" leads (the Basics path offers it).
    var certificate: CertificateKind?

    /// A recent free-chat thread with at least one exchange.
    struct LastChat: Equatable {
        let id: UUID
        /// The thread's on-device title (its first message from the
        /// student), when it has words of the student's own.
        let title: String?

        /// How long a thread counts as recent.
        static let window: TimeInterval = 7 * 86_400

        /// The thread the chat opens on (the latest non-lesson one), if it
        /// is recent and has a full exchange. Reads only this device's store.
        @MainActor
        static func latest(in store: ChatStore?, now: Date = Date()) -> LastChat? {
            guard let store, let id = store.latestConversationId(),
                  let convo = store.loadConversation(conversationId: id),
                  ChatMode(rawValue: convo.mode) != nil,
                  convo.hasExchange,
                  now.timeIntervalSince(convo.updatedAt) <= window
            else { return nil }
            // "[Shared an image]" and other app-written placeholders aren't a title.
            let title = convo.title.flatMap { $0.hasPrefix("[") ? nil : $0 }
            return LastChat(id: id, title: title)
        }
    }

    /// - Parameter movesPastPendingCheck: when the frontier is an unpassed
    ///   unit check but a later unit has a lesson open, `next` is that lesson
    ///   and the check moves to `pendingCheck`. The iPhone's Home passes
    ///   true; the Mac's Today, which has no second slot for the check,
    ///   keeps the check as its next stop.
    /// - Parameter hasStartedAttempt: whether a lesson has a saved
    ///   lesson-player (pilot) attempt, which starts it without a
    ///   conversation. With `progress`'s in-progress state, the only thing
    ///   that makes the next lesson resume (`resumesNext`); having opened it
    ///   doesn't.
    @MainActor
    static func build(
        streak: Int,
        streakSavedToday: Bool = false,
        progress: CurriculumProgressStore,
        track: CurriculumTrack = .deepDive,
        hasStartedAttempt: (String) -> Bool = { _ in false },
        lastChat: LastChat? = nil,
        movesPastPendingCheck: Bool = false,
        certificateEarned: (CertificateKind) -> Bool = { _ in false },
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> HomeState {
        let (next, pendingCheck) = homeStop(in: track, progress: progress,
                                            movesPastPendingCheck: movesPastPendingCheck)
        let deepDiveNext = track == .basics && next == nil
            ? deepDiveLead(progress: progress, movesPastPendingCheck: movesPastPendingCheck) : nil
        let resumesNext: Bool
        if case .lesson(let lesson) = next {
            // Started, not merely opened (see `resumesNext`).
            resumesNext = progress.state(of: lesson.id) == .inProgress || hasStartedAttempt(lesson.id)
        } else {
            resumesNext = false
        }
        let completed = progress.totalCompleted(in: track)
        return HomeState(
            track: track,
            streak: track == .basics ? 0 : max(streak, 0),
            streakSavedToday: track == .basics ? false : streakSavedToday,
            week: WeeklyPlan.compute(progress: progress, track: track, now: now, calendar: calendar),
            next: next,
            resumesNext: resumesNext,
            hasProgress: completed > 0,
            completedCount: completed,
            pendingCheck: pendingCheck,
            offersDeepDive: deepDiveNext != nil,
            deepDiveNext: deepDiveNext,
            lastChat: track == .basics ? nil : lastChat,
            certificate: Self.certificate(track: track, finished: next == nil && deepDiveNext == nil,
                                          earned: certificateEarned)
        )
    }

    /// Where "next" leads in `track`: the path's frontier, or, with
    /// `movesPastPendingCheck`, the next open lesson when the frontier is an
    /// unpassed unit check (units are independent), with that check as
    /// `pendingCheck`. Home, its Deep dive lead and the certificate card's
    /// "Take the Deep dive" all build on it (through `homeStop`), so they
    /// agree.
    @MainActor
    static func nextStop(
        in track: CurriculumTrack,
        progress: CurriculumProgressStore,
        movesPastPendingCheck: Bool
    ) -> (stop: MercuriusCurriculum.PathStop?, pendingCheck: CurriculumFeature.Unit?) {
        let frontier = progress.frontier(in: track)
        if movesPastPendingCheck, case .unitTest(let unit) = frontier,
           let lesson = progress.nextLesson(in: track) {
            return (.lesson(lesson), unit)
        }
        return (frontier, nil)
    }

    /// What Home leads to in `track`: `nextStop`, except that the lesson the
    /// student left half-finished beats the path's order (units are
    /// independent, so it can sit past the frontier; see `lessonLeftMidway`).
    /// Only over a lesson: a check the Mac keeps as its one next stop stays
    /// put. Home and its Deep dive lead both resolve it here, so they agree.
    @MainActor
    static func homeStop(
        in track: CurriculumTrack,
        progress: CurriculumProgressStore,
        movesPastPendingCheck: Bool
    ) -> (stop: MercuriusCurriculum.PathStop?, pendingCheck: CurriculumFeature.Unit?) {
        let (next, pendingCheck) = nextStop(in: track, progress: progress,
                                            movesPastPendingCheck: movesPastPendingCheck)
        if case .lesson = next, let left = lessonLeftMidway(in: track, progress: progress) {
            return (.lesson(left), pendingCheck)
        }
        return (next, pendingCheck)
    }

    /// The lesson the student last opened, when they had started it (its
    /// conversation exists) and left it unfinished: Home's Continue reopens
    /// it, even in a later unit than the frontier (every unit's first lesson
    /// is open). Opened isn't started: a lesson merely opened, or one
    /// already complete (a review), doesn't count. Home (and its Deep dive
    /// lead) only; reminders keep `nextStop`'s path order.
    @MainActor
    static func lessonLeftMidway(in track: CurriculumTrack,
                                 progress: CurriculumProgressStore) -> Lesson? {
        guard let id = progress.lastOpenedLessonId,
              progress.state(of: id) == .inProgress,
              let unit = track.unit(containingLesson: id),
              let lesson = unit.lessons.first(where: { $0.id == id }),
              progress.isLessonUnlocked(lesson, in: unit)
        else { return nil }
        return lesson
    }

    /// The certificate Home offers: `track`'s, once its path is finished
    /// (with nowhere else to lead) and the certificate is earned.
    static func certificate(track: CurriculumTrack, finished: Bool,
                            earned: (CertificateKind) -> Bool) -> CertificateKind? {
        guard finished else { return nil }
        let kind: CertificateKind = track == .basics ? .basics : .deepDive
        return earned(kind) ? kind : nil
    }

    /// Where "Take the Deep dive" goes for a Basics graduate: the Deep
    /// dive's next stop, resolved as its own Home will show it. Nil once the
    /// Deep dive has nowhere left to go (no such button then).
    @MainActor
    static func deepDiveLead(progress: CurriculumProgressStore,
                             movesPastPendingCheck: Bool) -> MercuriusCurriculum.PathStop? {
        homeStop(in: .deepDive, progress: progress, movesPastPendingCheck: movesPastPendingCheck).stop
    }

    /// What the primary button opens: the Deep dive's next stop when it
    /// leads there (the host makes the Deep dive the course first, see
    /// `primarySwitchesToDeepDive`), else the next stop.
    var primaryStop: MercuriusCurriculum.PathStop? {
        offersDeepDive ? deepDiveNext : next
    }

    /// The primary button makes the Deep dive the followed course.
    var primarySwitchesToDeepDive: Bool { offersDeepDive }

    /// The week ring shows: the Deep dive, with somewhere to go, and a goal
    /// that can still be met or already was (`showsWeekGoal`).
    var showsWeek: Bool { track == .deepDive && next != nil && Self.showsWeekGoal(week) }

    /// Whether "This week · N of 2 lessons" is worth showing: while a lesson
    /// is left to count toward it, or once this week's goal is met. With
    /// every lesson done and only a unit check left (checks aren't
    /// lessons), "0 of 2 lessons" is a goal nothing can meet. Home's ring
    /// and the Mac's Today week card both follow it.
    static func showsWeekGoal(_ week: WeeklyPlan) -> Bool {
        week.projectedFinish != nil || week.done >= week.goal
    }

    /// Basics' line in place of the week: lessons finished, in words.
    var basicsProgressLine: String? {
        guard track == .basics, completedCount > 0 else { return nil }
        return completedCount == 1 ? "You've finished 1 Basics lesson." : "You've finished \(completedCount) Basics lessons."
    }

    // MARK: - Copy

    /// The primary CTA: the next stop, named.
    var primaryActionTitle: String {
        if offersDeepDive { return Self.deepDiveTitle }
        if track == .basics {
            switch next {
            case .lesson(let lesson):
                if !hasProgress && !resumesNext { return "Start the Basics" }
                return "Continue Basics: \(lesson.title)"
            case .unitTest, nil:
                return "Review your Basics lessons"
            }
        }
        switch next {
        case .lesson(let lesson):
            // Lesson numbers restart in each unit, so name the unit too
            // ("Lesson 2.1"), as the Mac's Today and unit page do.
            let code = Self.lessonCode(lesson, in: track)
            if !hasProgress && !resumesNext {
                return "Start Lesson \(code)"
            }
            return "Continue · Lesson \(code): \(lesson.title)"
        case .unitTest(let unit):
            return "Take the Unit \(Self.unitNumber(unit)) check"
        case nil:
            return "Review your lessons"
        }
    }

    /// Basics' second Home button: the path, not the free chat (whose
    /// Socratic tutor asks questions back instead of answering).
    static let basicsSecondaryTitle = "All Basics lessons"
    static let basicsSecondaryHint = "Opens the list of Basics lessons"

    /// Basics done: the way on is the Deep dive (the words "Your path"
    /// uses for it).
    static let deepDiveTitle = "Take the Deep dive"

    /// The pending check's quieter button.
    var pendingCheckTitle: String? {
        pendingCheck.map { "Take the Unit \(Self.unitNumber($0)) check" }
    }

    static let pendingCheckHint = "Opens the unit check"

    /// The finished course's way to its certificate: the words the Basics
    /// path uses for it.
    static let certificateTitle = "See your certificate"

    /// "Opens your AI Literacy Course certificate to print or share."
    var certificateHint: String? {
        certificate.map { "Opens your \($0.courseName) certificate to print or share." }
    }

    /// "Chat with Merc", or "Pick up your last chat" when there is one worth
    /// picking up (the same button: it always reopened that thread).
    var chatActionTitle: String {
        lastChat == nil ? "Chat with Merc" : "Pick up your last chat"
    }

    /// The last chat's title, as a caption under its button.
    var lastChatCaption: String? {
        lastChat?.title.map { "“\($0)”" }
    }

    var chatActionAccessibilityLabel: String {
        guard let title = lastChat?.title else { return chatActionTitle }
        return "\(chatActionTitle): \(title)"
    }

    var chatActionHint: String {
        lastChat == nil ? "Opens a free-form conversation with the tutor"
            : "Reopens your last conversation with Merc"
    }

    var primaryActionHint: String {
        if offersDeepDive {
            if case .lesson(let lesson) = deepDiveNext,
               lesson.id == MercuriusCurriculum.units.first?.lessons.first?.id {
                return "Opens Lesson 1 of the Deep dive"
            }
            return "Opens the Deep dive where you left off"
        }
        switch next {
        case .lesson: return "Opens the lesson"
        case .unitTest: return "Opens the unit check"
        case nil: return "Opens your learning path"
        }
    }

    /// "This week · 1 of 2 lessons". Past the goal it counts lessons instead
    /// of reading "3 of 2".
    var weekLabel: String {
        // Non-breaking spaces keep the count whole when the label wraps at
        // large text ("This week ·" / "0 of 2 lessons", never "· 0" / "of 2").
        if week.done > week.goal {
            return "This week · \(week.done)\u{00A0}lessons"
        }
        return "This week · \(week.done)\u{00A0}of\u{00A0}\(week.goal)\u{00A0}lessons"
    }

    var weekAccessibilityLabel: String {
        let lessons = week.done == 1 ? "lesson" : "lessons"
        if week.done > week.goal {
            return "This week: \(week.done) \(lessons) done. Weekly goal met."
        }
        return "This week: \(week.done) of \(week.goal) \(lessons) done."
    }

    /// 0…1 for the week ring.
    var weekProgress: Double {
        guard week.goal > 0 else { return 0 }
        return min(1, Double(week.done) / Double(week.goal))
    }

    /// Merc's opening line. `hour` is the local hour (0–23). A live streak
    /// leads, then the line about the next stop (in place of the hello), so
    /// the streak never hides where to go next (retention audit finding 9).
    /// Once today is saved it says so rather than asking for today again;
    /// on Day 1, not yet saved today, it names what keeps the streak going.
    func greeting(hour: Int) -> String {
        if track == .basics { return basicsGreeting(hour: hour) }
        let (hello, line) = pathLine(hour: hour)
        if streak > 1 {
            if streakSavedToday {
                return "Day \(streak) — today's streak is saved. \(line)"
            }
            return "Day \(streak) — let's keep your streak alive! \(line)"
        }
        let greeting = [hello, line].compactMap { $0 }.joined(separator: " ")
        if streak == 1 && !streakSavedToday {
            return "\(greeting) \(Self.dayOneStake)"
        }
        return greeting
    }

    /// The Day-1 stake: a streak begun on an earlier day, not yet saved today.
    static let dayOneStake = "One chat or lesson today makes it a 2-day streak."

    /// The greeting's two halves: a hello (nil where the line needs none)
    /// and what it says about the next stop.
    private func pathLine(hour: Int) -> (hello: String?, line: String) {
        let hello = Self.opener(hour: hour)
        switch next {
        case nil:
            return (nil, "You've finished the whole path. Chat with me any time to go deeper.")
        case .unitTest(let unit):
            return (nil, "Unit \(Self.unitNumber(unit))'s lessons are done. Ready for the check?")
        case .lesson(let lesson):
            // The lesson the Continue button opens — not the one opened last,
            // which a review visit can make an earlier lesson.
            if resumesNext {
                return ("Welcome back!", "Let's pick up “\(lesson.title)”.")
            }
            if week.done >= week.goal {
                return (hello, "This week's goal is done — anything more is a bonus.")
            }
            if !hasProgress {
                return (hello, "Your first lesson is ready when you are.")
            }
            return (hello, "Your next lesson is waiting.")
        }
    }

    /// Basics' hello: calm, no streak, no exclamation marks (BEGINNER_GUIDE
    /// §1.2, §2.5). Finished, it points back at the lessons — the buttons
    /// under it — and not at the free chat, the Socratic tutor that Basics
    /// learners are kept out of (review 2026-10-22).
    private func basicsGreeting(hour: Int) -> String {
        let hello = Self.opener(hour: hour).replacingOccurrences(of: "!", with: ".")
        switch next {
        case .lesson(let lesson):
            if resumesNext { return "Welcome back. Let's pick up “\(lesson.title)”." }
            if !hasProgress { return "\(hello) Your first Basics lesson is ready when you are." }
            return "\(hello) Your next Basics lesson is ready when you are."
        case .unitTest, nil:
            return offersDeepDive ? Self.basicsFinishedDeepDiveLine : Self.basicsFinishedLine
        }
    }

    /// Basics finished with the Deep dive still ahead: Home's hello points
    /// at it, the button under it.
    static let basicsFinishedDeepDiveLine = "You've finished the Basics. The Deep dive is ready when you are."

    /// What Merc says on Home once every Basics lesson is done. The Mac's
    /// Today shows these words in its hero card instead.
    static let basicsFinishedLine = "You've finished the Basics. Go back over any lesson any time."

    /// A plain hello. Between 10 PM and 5 AM it stays neutral: it used to
    /// cheer a teenager on to study at 2 AM ("Up late? Perfect time to
    /// learn."), which a learning app for minors shouldn't (AUD-44).
    static func opener(hour: Int) -> String {
        switch hour {
        case 5..<12:  return "Good morning!"
        case 12..<17: return "Good afternoon!"
        case 17..<22: return "Good evening!"
        default:      return "Hi there!"
        }
    }

    /// The path's code for a lesson, unit then lesson ("1.3"), in the form
    /// the Mac writes (`MacNightCopy.lessonCode`). Just the lesson's number
    /// if no unit of `track` holds it.
    static func lessonCode(_ lesson: Lesson, in track: CurriculumTrack) -> String {
        guard let unit = track.unit(containingLesson: lesson.id) else { return "\(lesson.number)" }
        return "\(unitNumber(unit)).\(lesson.number)"
    }

    /// "01" reads as "1" in a sentence.
    static func unitNumber(_ unit: CurriculumFeature.Unit) -> String {
        Int(unit.number).map(String.init) ?? unit.number
    }
}

extension CurriculumProgressStore {
    /// The Deep dive's next lesson id — what a tapped reminder opens. Steps
    /// past an unpassed unit check (`nextLesson(in:)`); nil once every
    /// lesson is done.
    @MainActor
    var frontierLessonId: String? {
        nextLessonId(in: .deepDive)
    }
}
