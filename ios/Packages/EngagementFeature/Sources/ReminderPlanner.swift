import Foundation
import PersistenceKit

/// Plans the reminder notifications:
///
/// - **Daily** — one-off reminders through the last day a chat can still save
///   the streak: rotating Merc-voiced copy, with that LAST SAVE DAY's slot
///   upgraded to a streak-defense line (the day after a missed day — the
///   only day the streak is really on the line). A repeating trigger can
///   only ever say the same sentence and can't know about the streak; planning a short
///   window (re-planned on every launch / foreground / streak change) lets the
///   copy rotate, keeps the streak number accurate, and means the pings stop
///   when the streak lapses even if the app is never opened again.
/// - **Weekly** — two nudges a week (Sunday evening, Wednesday evening),
///   planned as one-off dated reminders for the app's Thursday-to-Wednesday
///   week and the weeks after it, re-planned on every refresh. A week whose
///   lesson goal is already met gets none: a student who is on pace isn't
///   nagged (AUD-36). They keep going for a while when the student is away —
///   that's their job — capped at two a week for `weeklyHorizonWeeks` weeks
///   past the last re-plan, and turned off with one switch. Once every
///   lesson is done they stop, except for one a week about the next unit
///   check while one is still open.
///
/// Pure — every input is explicit — so rotation and defense selection are
/// unit-testable without touching `UNUserNotificationCenter`.
public enum ReminderPlanner {

    /// Which Merc appears on the banner — rendered from the procedural art at
    /// schedule time, so every notification carries a matching pose (a wave
    /// for hellos, a pondering Merc for questions, a dozing Merc when the
    /// streak is about to fall asleep).
    public enum Pose: String, Sendable, CaseIterable {
        case wave, happy, thinking, celebrate, sleep
    }

    public struct PlannedReminder: Equatable, Sendable {
        /// Stable identifier ("mercurius.reminder.2026-07-06",
        /// "mercurius.weekly.2026-07-08") so re-planning replaces rather than
        /// duplicates.
        public let id: String
        /// Local wall-clock fire time: year/month/day/hour/minute.
        public let fireDate: DateComponents
        public let body: String
        public let pose: Pose
        /// The line under the title naming the next lesson ("Next up:
        /// Lesson 2.3 — How models learn"), on daily reminders that have
        /// one. Nil leaves the notification without a subtitle.
        public let subtitle: String?

        public init(id: String, fireDate: DateComponents, body: String, pose: Pose,
                    subtitle: String? = nil) {
            self.id = id
            self.fireDate = fireDate
            self.body = body
            self.pose = pose
            self.subtitle = subtitle
        }
    }

    // MARK: - The next lesson

    /// The student's real next lesson, so a reminder can name it rather than
    /// say "this week's lesson". Built by the composition root from the same
    /// next-stop logic Home uses (EngagementFeature can't see the
    /// curriculum); nil when there is nothing true to name — a finished
    /// course, a unit check as the next stop, or a student who has only
    /// chatted and never started the path — and the reminders keep their
    /// generic copy.
    public struct NextUp: Equatable, Sendable {
        /// The lesson a tapped reminder opens.
        public let lessonId: String
        /// How the reminder names it: "Lesson 2.3 — How models learn",
        /// "Basics Lesson 1.2 — What a chatbot is".
        public let name: String

        public init(lessonId: String, name: String) {
            self.lessonId = lessonId
            self.name = name
        }

        /// The daily reminders' subtitle.
        public var subtitle: String { "Next up: \(name)" }
    }

    /// Identifier prefix for every planned daily reminder — the scheduler
    /// uses it to find and clear previous plans.
    public static let idPrefix = "mercurius.reminder."

    /// Identifier prefix for the weekly nudges. Disjoint from `idPrefix`, so
    /// clearing one family never touches the other. Builds before AUD-36
    /// scheduled two repeating requests under it ("mercurius.weekly.wed" and
    /// "….sun"); the scheduler's clear-by-prefix removes them on upgrade.
    public static let weeklyIdPrefix = "mercurius.weekly."

    // MARK: - Weekly nudges

    /// This week's lessons against the weekly goal. Built by the composition
    /// root from the curriculum's `WeeklyPlan` (EngagementFeature can't see
    /// the curriculum).
    public struct WeekProgress: Equatable, Sendable {
        /// Thursday 00:00 local: the start of the week `done` counts.
        public let weekStart: Date
        /// Lessons first completed this week.
        public let done: Int
        public let goal: Int
        /// The followed course has no lesson left to finish, so no weekly
        /// nudge ("This week's first lesson is ready") can be true.
        public let courseFinished: Bool
        /// With every lesson done, the unit ("4") whose check is the next
        /// stop on the path, while one is still open; nil otherwise. The
        /// weekly nudge points at it instead of going silent: the Deep
        /// dive's certificate needs every check (`checkPlan`).
        public let nextCheckUnit: String?

        public init(weekStart: Date, done: Int, goal: Int, courseFinished: Bool = false,
                    nextCheckUnit: String? = nil) {
            self.weekStart = weekStart
            self.done = max(done, 0)
            self.goal = max(goal, 1)
            self.courseFinished = courseFinished
            self.nextCheckUnit = courseFinished ? nextCheckUnit : nil
        }

        public var goalMet: Bool { done >= goal }

        /// Nothing known about this week: nothing done, the default goal.
        public static func unknown(now: Date, calendar: Calendar = .current) -> WeekProgress {
            WeekProgress(weekStart: ReminderPlanner.weekStart(containing: now, calendar: calendar),
                         done: 0, goal: defaultWeeklyGoal)
        }
    }

    /// The lessons-a-week goal (the curriculum's `WeeklyPlan` default).
    public static let defaultWeeklyGoal = 2

    /// How many weeks of nudges one plan covers, starting with this one.
    /// Every launch and foreground re-plans, so a student who opens the app
    /// keeps a full window; one who stops hears nothing after this many
    /// weeks (16 nudges at most).
    public static let weeklyHorizonWeeks = 8

    /// Gregorian weekday the app's week starts on (Thursday, as `WeeklyPlan`).
    static let weekStartWeekday = 5

    /// The most recent Thursday 00:00 (local to `calendar`) at or before
    /// `date` — the same week `WeeklyPlan` counts.
    public static func weekStart(containing date: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: today)
        let daysBack = (weekday - weekStartWeekday + 7) % 7
        let thursday = calendar.date(byAdding: .day, value: -daysBack, to: today) ?? today
        return calendar.startOfDay(for: thursday)
    }

    /// One of the two weekly slots.
    struct WeeklySlot: Sendable {
        /// Gregorian weekday (1 = Sunday … 7 = Saturday).
        let weekday: Int
        let hour: Int
        let minute: Int
        let pose: Pose
    }

    /// Sunday evening (the middle of the app's week) and Wednesday evening
    /// (its last day).
    static let sundaySlot = WeeklySlot(weekday: 1, hour: 18, minute: 0, pose: .happy)
    static let wednesdaySlot = WeeklySlot(weekday: 4, hour: 19, minute: 0, pose: .wave)
    static let weeklySlots = [sundaySlot, wednesdaySlot]

    /// One way of saying a weekly nudge: the generic line, and the line that
    /// names the next lesson (`named` gets the lesson's name already ended
    /// as a sentence, "Lesson 2.3 — How models learn.").
    struct WeeklyVariant: Sendable {
        let generic: String
        let named: @Sendable (String) -> String
    }

    /// The weekly nudge copy, by slot and by whether a lesson is done this
    /// week. A student who drifts away gets two of these a week for
    /// `weeklyHorizonWeeks` weeks, so each case rotates (see
    /// `weeklyVariantIndex`) rather than repeating one sentence sixteen
    /// times. The first variant of each is the original line (the
    /// `-NotifPreview` demo shows it).
    ///
    /// Copy rules, as for `dailyLines`: warm, no guilt, no streak talk, no
    /// lecturing. Every line has to be true whenever it can fire: the course
    /// isn't finished (no nudges then) but nothing more is known — so no
    /// lesson counts beyond "this week", no claims about what a lesson
    /// contains or how long it takes, no "new week" on Sunday (the middle of
    /// the Thursday week), and no time of day (a banner can be read later).
    static func weeklyVariants(weekday: Int, done: Int) -> [WeeklyVariant] {
        switch (weekday == wednesdaySlot.weekday, done > 0) {
        case (true, false):
            return [
                WeeklyVariant(generic: "This week's lesson is waiting — six minutes with Merc?",
                              named: { "This week's lesson is waiting: \($0) Six minutes with Merc?" }),
                WeeklyVariant(generic: "Merc's got your next lesson ready. Want to dive in?",
                              named: { "Merc's got your next lesson ready: \($0)" }),
                WeeklyVariant(generic: "Room for one lesson this week? Merc's ready when you are.",
                              named: { "Room for one lesson this week? Next up: \($0)" }),
                WeeklyVariant(generic: "Up for some learning with Merc? Your next lesson is ready.",
                              named: { "Up for some learning with Merc? Next up: \($0)" }),
            ]
        case (true, true):
            return [
                WeeklyVariant(generic: "One more lesson rounds out your week — six minutes with Merc?",
                              named: { "One more lesson rounds out your week. Next up: \($0)" }),
                WeeklyVariant(generic: "Nice work this week. Up for another lesson with Merc?",
                              named: { "Nice work this week. Up for another? Next up: \($0)" }),
                WeeklyVariant(generic: "You've already learned something this week. Keep it going with Merc?",
                              named: { "You've already learned something this week. Next up: \($0)" }),
                WeeklyVariant(generic: "Good momentum this week. Merc's ready for your next lesson.",
                              named: { "Good momentum this week. Next up: \($0)" }),
            ]
        case (false, false):
            return [
                WeeklyVariant(generic: "This week's first lesson is ready — six minutes with Merc?",
                              named: { "This week's first lesson is ready: \($0) Six minutes with Merc?" }),
                WeeklyVariant(generic: "Your next lesson with Merc is ready whenever you are.",
                              named: { "Ready whenever you are. Next up: \($0)" }),
                WeeklyVariant(generic: "Got a quiet moment? Your next lesson with Merc is ready.",
                              named: { "Got a quiet moment? Next up with Merc: \($0)" }),
                WeeklyVariant(generic: "Curious what's next? Merc has your next lesson ready.",
                              named: { "Curious what's next? Merc has it ready: \($0)" }),
            ]
        case (false, true):
            return [
                WeeklyVariant(generic: "One lesson down this week. Ready for the next one with Merc?",
                              named: { "One lesson down this week. Next up: \($0)" }),
                WeeklyVariant(generic: "Nice start this week. Your next lesson with Merc is ready.",
                              named: { "Nice start this week. Next up: \($0)" }),
                WeeklyVariant(generic: "You're making progress this week. Another lesson with Merc?",
                              named: { "You're making progress this week. Next up with Merc: \($0)" }),
                WeeklyVariant(generic: "Keep the week going? Merc has your next lesson ready.",
                              named: { "Keep the week going? Next up: \($0)" }),
            ]
        }
    }

    /// What a weekly nudge says, given how many of the week's lessons are
    /// done. Sunday is the middle of the Thursday week, never "a new week".
    /// Only used while the week's goal isn't met.
    /// With `nextUp`, the nudge names that lesson instead of "this week's
    /// lesson"; without it, the generic lines stay. `variant` picks one of
    /// `weeklyVariants` (wrapping); the plan passes `weeklyVariantIndex`.
    static func weeklyLine(weekday: Int, done: Int, nextUp: NextUp? = nil, variant: Int = 0) -> String {
        let variants = weeklyVariants(weekday: weekday, done: done)
        let chosen = variants[((variant % variants.count) + variants.count) % variants.count]
        guard let name = nextUp?.name else { return chosen.generic }
        // A title can end a sentence itself ("What is an AI chatbot?"):
        // never follow it with a second full stop.
        let ended = name.last.map { ".?!".contains($0) } == true ? name : name + "."
        return chosen.named(ended)
    }

    /// Which variant a weekly nudge firing on `fire` uses: the number of
    /// app weeks (Thursday to Wednesday) since a fixed one. It depends on the
    /// fire date alone, so the constant re-plans (launch, foreground, a
    /// finished lesson) never reshuffle a planned nudge, and consecutive
    /// weeks always differ. Both of one week's nudges share the index (they
    /// draw from different lists). Calendar-agnostic: it counts whole local
    /// days between Thursdays, so it holds across DST and the year's end.
    static func weeklyVariantIndex(fire: Date, calendar: Calendar) -> Int {
        let reference = weekStart(containing: Date(timeIntervalSinceReferenceDate: 0), calendar: calendar)
        let thisWeek = weekStart(containing: fire, calendar: calendar)
        let days = calendar.dateComponents([.day], from: reference, to: thisWeek).day ?? 0
        // Floor division, so dates before the reference still step weekly.
        return days >= 0 ? days / 7 : -((-days + 6) / 7)
    }

    /// The weekly nudges from `now` on: two a week for `weeks` weeks starting
    /// with `week`'s, as one-off dated reminders. The current week's count
    /// picks its copy, and a met goal drops its nudges; later weeks start at
    /// zero. Slots already past are dropped. A finished course gets none:
    /// there is no lesson left for a nudge to point at. With `nextUp`, every
    /// nudge names that lesson (it stays the next one until the student
    /// finishes it, and finishing it re-plans). The wording rotates week by
    /// week (`weeklyVariantIndex`), so a student who is away doesn't get the
    /// same two sentences for the whole horizon.
    public static func weeklyPlan(
        now: Date,
        calendar: Calendar = .current,
        week: WeekProgress,
        weeks: Int = weeklyHorizonWeeks,
        nextUp: NextUp? = nil
    ) -> [PlannedReminder] {
        if week.courseFinished {
            // Only unit checks left: one nudge a week, about the next check.
            return checkPlan(now: now, calendar: calendar, week: week, weeks: weeks)
        }
        var reminders: [PlannedReminder] = []
        let startWeekday = calendar.component(.weekday, from: week.weekStart)
        for offset in 0..<max(weeks, 0) {
            let done = offset == 0 ? week.done : 0
            if done >= week.goal { continue }
            guard let start = calendar.date(byAdding: .day, value: 7 * offset, to: week.weekStart) else { continue }
            for slot in weeklySlots {
                let daysIn = (slot.weekday - startWeekday + 7) % 7
                guard let day = calendar.date(byAdding: .day, value: daysIn, to: start),
                      let fire = calendar.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: day),
                      fire > now
                else { continue }
                var comps = calendar.dateComponents([.year, .month, .day], from: fire)
                comps.hour = slot.hour
                comps.minute = slot.minute
                reminders.append(PlannedReminder(
                    id: weeklyIdPrefix + dayKey(comps),
                    fireDate: comps,
                    body: weeklyLine(weekday: slot.weekday, done: done, nextUp: nextUp,
                                      variant: weeklyVariantIndex(fire: fire, calendar: calendar)),
                    pose: slot.pose
                ))
            }
        }
        return reminders.sorted { dayKey($0.fireDate) < dayKey($1.fireDate) }
    }

    /// The weekly nudge once every lesson is done but a unit check is still
    /// open: the same sentence Home greets that student with
    /// (`HomeState.pathLine`), so the banner and the screen it opens on agree.
    static func checkLine(unit: String) -> String {
        "Unit \(unit)'s lessons are done. Ready for the check?"
    }

    /// Every lesson done, a unit check still open: one nudge a week (the
    /// Sunday slot, inside what the Reminders switch describes) for `weeks`
    /// weeks, naming the next check. No goal applies, since a check isn't a
    /// lesson. None once no check is open (`nextCheckUnit == nil`): the
    /// course is finished for good. Passing a check re-plans on the next
    /// foreground change, which names the next one or ends the nudges.
    static func checkPlan(
        now: Date,
        calendar: Calendar,
        week: WeekProgress,
        weeks: Int
    ) -> [PlannedReminder] {
        guard let unit = week.nextCheckUnit else { return [] }
        let slot = sundaySlot
        let startWeekday = calendar.component(.weekday, from: week.weekStart)
        let daysIn = (slot.weekday - startWeekday + 7) % 7
        return (0..<max(weeks, 0)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: 7 * offset + daysIn, to: week.weekStart),
                  let fire = calendar.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: day),
                  fire > now
            else { return nil }
            var comps = calendar.dateComponents([.year, .month, .day], from: fire)
            comps.hour = slot.hour
            comps.minute = slot.minute
            return PlannedReminder(id: weeklyIdPrefix + dayKey(comps), fireDate: comps,
                                   body: checkLine(unit: unit), pose: .thinking)
        }
    }

    // MARK: - Both families

    /// The daily reminder's inputs, present only while it's on and there's a
    /// live streak to defend.
    public struct DailySettings: Equatable, Sendable {
        public let hour: Int
        public let minute: Int
        public let streak: Int
        public let streakDay: Date
        public let chattedToday: Bool
        /// When the streak lapses on the server (`StreakStore.saveDeadline`),
        /// or nil when unknown.
        public let saveDeadline: Date?

        public init(hour: Int, minute: Int, streak: Int, streakDay: Date, chattedToday: Bool,
                    saveDeadline: Date? = nil) {
            self.hour = hour
            self.minute = minute
            self.streak = streak
            self.streakDay = streakDay
            self.chattedToday = chattedToday
            self.saveDeadline = saveDeadline
        }
    }

    /// Everything one re-plan adds: the daily plan (when `daily` is set) and
    /// the weekly nudges (when `week` is set, i.e. the weekly switch is on).
    /// A day that gets a weekly nudge drops its daily rotation slot, so it
    /// carries one notification, not two; a weekly nudge skipped because the
    /// goal is met leaves that day's daily slot alone. On the streak's last
    /// save day the defense line wins and that day's weekly nudge is dropped.
    ///
    /// `nextUp` names the student's next lesson: in the weekly nudges' copy,
    /// and as the daily rotation's subtitle. The defense line keeps its one
    /// message (a chat saves the streak). Nil keeps the generic copy.
    public static func schedule(
        now: Date,
        calendar: Calendar = .current,
        daily: DailySettings?,
        week: WeekProgress?,
        nextUp: NextUp? = nil
    ) -> [PlannedReminder] {
        let weekly = week.map { weeklyPlan(now: now, calendar: calendar, week: $0, nextUp: nextUp) } ?? []
        let quietDays = Set(weekly.map { dayKey($0.fireDate) })
        let dailyPlan = daily.map {
            plan(now: now, calendar: calendar, hour: $0.hour, minute: $0.minute,
                 streak: $0.streak, streakDay: $0.streakDay, chattedToday: $0.chattedToday,
                 saveDeadline: $0.saveDeadline, quietDays: quietDays, nextUp: nextUp)
        } ?? []
        // Only the defense line dozes (`.sleep`); no rotation line uses it.
        let defenseDays = Set(dailyPlan.filter { $0.pose == .sleep }.map { dayKey($0.fireDate) })
        return dailyPlan + weekly.filter { !defenseDays.contains(dayKey($0.fireDate)) }
    }

    /// "2026-07-06" for a fire date's day.
    static func dayKey(_ comps: DateComponents) -> String {
        String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    /// The Merc-voiced rotation, each line paired with the pose Merc strikes
    /// on the banner. Warm and inviting — no Duo-style guilt, and no
    /// lecturing about how students spend the rest of their time (AUD-44
    /// dropped a line about scrolling).
    static let dailyLines: [(body: String, pose: Pose)] = [
        ("Merc here! Got two minutes to think together today?", .wave),
        ("Curious about anything today? Merc loves a good question.", .thinking),
        ("Merc's been pondering something. Come ask him about it!", .thinking),
        ("Your learning path misses you. One small step today?", .happy),
        ("A question a day keeps your brain in play. Merc's waiting!", .celebrate),
        ("Merc says hi 👋 — swing by for a quick brain workout.", .wave),
    ]

    /// Defense pairs the urgency copy with a DOZING Merc — the streak is
    /// literally about to fall asleep.
    static func defenseLine(streak: Int) -> String {
        "Your \(streak)-day streak is on the line! A two-minute chat with Merc saves it."
    }

    /// The server keeps a streak through one missed day: a chat up to two
    /// days after the last one continues it (`diffDays <= 2` in
    /// `db.updateStreak`). One constant with `StreakStore`'s freshness, so a
    /// streak is never "fresh" on a day the plan has no reminder for, nor the
    /// other way round.
    static let streakGraceDays = StreakStore.streakGraceDays

    /// The last day (start of day, local) a chat still saves the streak
    /// confirmed on `streakDay`: `streakDay` + `streakGraceDays`, i.e. the
    /// day after the one missed day the server forgives.
    public static func lastSaveDay(streakDay: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(byAdding: .day, value: streakGraceDays, to: calendar.startOfDay(for: streakDay))
    }

    /// How many days, starting today, the daily reminders may cover: through
    /// the last day a chat still saves the streak confirmed on `streakDay`.
    /// 0 once that day has passed.
    /// Counted in local days, assuming they match the server's STREAK_TZ
    /// days; a streak expiry sent by the server is the real fix.
    public static func dailyHorizon(now: Date, streakDay: Date, calendar: Calendar = .current) -> Int {
        let today = calendar.startOfDay(for: now)
        guard let lastSaveDay = lastSaveDay(streakDay: streakDay, calendar: calendar),
              let days = calendar.dateComponents([.day], from: today, to: lastSaveDay).day
        else { return 0 }
        return max(days + 1, 0)
    }

    /// Build the daily plan.
    ///
    /// - Parameters:
    ///   - streak: the live, server-confirmed streak to defend, or `nil` when
    ///     there's nothing at risk (no streak, or the cache isn't fresh).
    ///   - streakDay: the day that streak was last confirmed on. The plan ends
    ///     with the last day a chat can still save it (`dailyHorizon`), so a
    ///     lapsed streak gets no more pings. The scheduler always passes it.
    ///     The defense line goes on that last save day's slot only: a chat on
    ///     day D keeps the streak through D+2, so on D+1 nothing is lost yet.
    ///     Without `streakDay` the last save day is unknown and no slot
    ///     defends.
    ///   - saveDeadline: the moment the streak lapses on the server, which
    ///     counts days in its own zone (`StreakStore.saveDeadline`). When the
    ///     last save day's slot fires at or after it (a late reminder west of
    ///     the server's zone, or a chat after local midnight east of it), "a
    ///     chat saves it" would be false by then, so the defense line moves to
    ///     the day before's slot when that one is still in time. Nil keeps
    ///     the local-day rule.
    ///   - chattedToday: today's slot is dropped when the user already chatted
    ///     (that day is saved — pinging them after the fact reads as noise).
    ///   - quietDays: days (`dayKey`, "2026-07-08") a weekly nudge already
    ///     covers; their rotation slots are dropped so the day gets one
    ///     notification, not two. The defense slot is never dropped.
    ///   - nextUp: the student's next lesson, named in each rotation slot's
    ///     subtitle (a tap opens it). The defense slot gets none.
    public static func plan(
        now: Date,
        calendar: Calendar = .current,
        hour: Int,
        minute: Int,
        streak: Int?,
        streakDay: Date? = nil,
        chattedToday: Bool,
        saveDeadline: Date? = nil,
        horizonDays: Int = 14,
        quietDays: Set<String> = [],
        nextUp: NextUp? = nil
    ) -> [PlannedReminder] {
        var reminders: [PlannedReminder] = []
        let days = streakDay.map {
            min(horizonDays, dailyHorizon(now: now, streakDay: $0, calendar: calendar))
        } ?? horizonDays

        // Every slot the window holds. Today's slot only exists if its time
        // hasn't passed and the user hasn't already saved the day.
        let fires: [Date] = (0..<max(days, 0)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
            else { return nil }
            if offset == 0, (fire <= now || chattedToday) { return nil }
            return fire
        }
        let defenseFire: Date? = streak == nil ? nil : streakDay.flatMap {
            defenseSlot(in: fires, streakDay: $0, saveDeadline: saveDeadline, calendar: calendar)
        }

        for fire in fires {
            var comps = calendar.dateComponents([.year, .month, .day], from: fire)
            comps.hour = hour
            comps.minute = minute
            let key = dayKey(comps)

            let body: String
            let pose: Pose
            var subtitle: String?
            if let streak, fire == defenseFire {
                body = defenseLine(streak: streak)
                pose = .sleep
            } else if quietDays.contains(key) {
                continue
            } else {
                let dayOfYear = calendar.ordinality(of: .day, in: .year, for: fire) ?? 0
                (body, pose) = dailyLines[dayOfYear % dailyLines.count]
                subtitle = nextUp?.subtitle
            }

            reminders.append(PlannedReminder(id: idPrefix + key, fireDate: comps, body: body, pose: pose,
                                             subtitle: subtitle))
        }
        return reminders
    }

    /// The slot that carries the defense line: the last save day's, or, when
    /// that one fires at or after `saveDeadline`, the day before's if it is
    /// still in time. Nil when neither qualifies (nothing true to say).
    static func defenseSlot(in fires: [Date], streakDay: Date, saveDeadline: Date?,
                            calendar: Calendar) -> Date? {
        guard let lastDay = lastSaveDay(streakDay: streakDay, calendar: calendar),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: lastDay)
        else { return nil }
        let inTime = { (fire: Date) in saveDeadline.map { fire < $0 } ?? true }
        if let last = fires.first(where: { calendar.isDate($0, inSameDayAs: lastDay) }), inTime(last) {
            return last
        }
        guard saveDeadline != nil else { return nil }
        return fires.first { calendar.isDate($0, inSameDayAs: dayBefore) && inTime($0) }
    }
}
