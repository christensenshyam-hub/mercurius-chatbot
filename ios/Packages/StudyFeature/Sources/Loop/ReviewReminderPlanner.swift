import Foundation

/// A time of day the student picked.
public struct ReminderTime: Codable, Equatable, Hashable, Sendable {
    public let hour: Int
    public let minute: Int

    /// Out-of-range values are pulled into the day.
    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    init(minuteOfDay: Int) { self.init(hour: minuteOfDay / 60, minute: minuteOfDay % 60) }

    var minuteOfDay: Int { hour * 60 + minute }
}

/// When a reminder may never go off: 9 pm to 7 am on any day, and 8 am to
/// 3 pm on a school day. 7:00 and 15:00 are allowed; 8:00 and 21:00 are not.
/// Every Monday to Friday is a school day: the app doesn't know holidays, and
/// a quiet holiday costs less than a phone going off in class.
public enum QuietHours {
    static let morning = 7 * 60
    static let schoolStarts = 8 * 60
    static let schoolEnds = 15 * 60
    static let night = 21 * 60

    public static func isAllowed(_ time: ReminderTime, schoolDay: Bool) -> Bool {
        let minute = time.minuteOfDay
        guard minute >= morning, minute < night else { return false }
        return !(schoolDay && minute >= schoolStarts && minute < schoolEnds)
    }

    /// `time`, or the nearest allowed time of day (around midnight too: 1 am
    /// is nearer to 8:59 pm than to 7 am). A tie goes to the later time.
    public static func nearest(to time: ReminderTime, schoolDay: Bool) -> ReminderTime {
        if isAllowed(time, schoolDay: schoolDay) { return time }
        func distance(_ other: ReminderTime) -> Int {
            let apart = abs(other.minuteOfDay - time.minuteOfDay)
            return min(apart, 24 * 60 - apart)
        }
        let allowed = (0..<24 * 60).map(ReminderTime.init(minuteOfDay:)).filter { isAllowed($0, schoolDay: schoolDay) }
        return allowed.reversed().min { distance($0) < distance($1) } ?? ReminderTime(hour: 15, minute: 0)
    }
}

/// One local notification, before it becomes a request. It can't be made for
/// a quiet time: the initializer returns nil.
///
/// Schedule it with a calendar trigger on `fireDate(in:)`, which has no time
/// zone on purpose: it then goes off at this wall-clock time wherever the
/// phone is, so neither DST nor travel can move it into a quiet window.
public struct ReviewReminder: Equatable, Sendable {
    public static let idPrefix = "mercurius.review."

    public let day: StudyDay
    public let time: ReminderTime

    public init?(day: StudyDay, time: ReminderTime) {
        guard QuietHours.isAllowed(time, schoolDay: !day.isWeekend) else { return nil }
        self.day = day
        self.time = time
    }

    /// One per day, so planning again replaces and never adds a second.
    public var id: String { Self.idPrefix + day.description }

    /// The parts as `calendar` writes them, era included. A trigger reads its
    /// parts in the device's own calendar, so pass that one: 2027 is no year
    /// to come in the Buddhist or Japanese calendar. Don't set `calendar` on
    /// the parts instead: it brings a time zone, and after a flight the
    /// trigger would still go off on the old zone's clock.
    public func fireDate(in calendar: Calendar) -> DateComponents {
        var parts = calendar.dateComponents([.era, .year, .month, .day], from: day.start(in: calendar))
        parts.hour = time.hour
        parts.minute = time.minute
        return parts
    }

    /// The same words every time. No subject or skill (a lock screen is
    /// public), no count, no days left, nothing about what wasn't done.
    public var title: String { LoopCopy.reminderTitle }
    public var body: String { LoopCopy.reminderBody }
}

/// What this device has already reminded about, so a second alert on one day
/// or a second reminder of one review can't be planned. Save it beside the
/// switch and the time, on the device only (skill ids and days, no names), and
/// remove it with "Delete my data".
public struct ReviewReminderLog: Codable, Equatable, Sendable {
    /// The day of the last reminder that went off.
    public private(set) var lastFired: StudyDay?
    /// The due day of the latest review reminded about, by skill. A review
    /// due later is a new one.
    private var reminded: [UUID: StudyDay] = [:]
    /// Handed to the system and not known to have gone off.
    private var pending: [Pending] = []

    private struct Pending: Codable, Equatable, Sendable {
        let day: StudyDay
        let time: ReminderTime
        /// The moment in the zone it was planned in.
        let moment: Date
        /// The reviews ready that day: due day by skill.
        var reviews: [UUID: StudyDay]
    }

    public init() {}

    func hasReminded(_ entry: ReviewQueue.Entry) -> Bool {
        reminded[entry.skillId].map { entry.due <= $0 } ?? false
    }

    /// Moves reminders whose time has passed from pending to gone off. The
    /// app isn't told when one goes off, so a time that has passed either
    /// where it was planned or where the phone is now counts as gone off:
    /// after a flight that can cost a reminder, never add one.
    fileprivate mutating func settle(now: Date, calendar: Calendar) {
        let today = StudyDay(now, calendar: calendar)
        let minuteNow = calendar.minuteOfDay(now)
        for reminder in pending where reminder.moment <= now || reminder.day < today
            || (reminder.day == today && reminder.time.minuteOfDay <= minuteNow) {
            lastFired = max(lastFired ?? reminder.day, reminder.day)
            reminded.merge(reminder.reviews) { max($0, $1) }
        }
        pending = []
        // Travel moves a date by one day at most. Further ahead, the clock was
        // wrong, and must not silence reminders until then.
        if let last = lastFired, today.days(to: last) > 1 { lastFired = today }
        reminded = reminded.filter { today.days(to: $0.value) <= 1 }
    }

    fileprivate mutating func add(_ reminder: ReviewReminder, reviews: [ReviewQueue.Entry], calendar: Calendar) {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let moment = local.date(from: reminder.fireDate(in: local)) ?? reminder.day.start(in: calendar)
        pending.append(Pending(day: reminder.day, time: reminder.time, moment: moment, reviews: [:]))
        cover(reviews, on: reminder.day)
    }

    /// The reminder on `day` stands for these reviews too.
    fileprivate mutating func cover(_ reviews: [ReviewQueue.Entry], on day: StudyDay) {
        guard let index = pending.firstIndex(where: { $0.day == day }) else { return }
        for review in reviews { pending[index].reviews[review.skillId] = review.due }
    }
}

/// Plans the reminders the student asked for (R2 fixes, section 9 item 2).
/// Local only, at most one a day, on days with a review. A review gets one
/// reminder; leaving it undone doesn't bring another.
///
/// Plan again on launch, after an answer, and when a date, the time or the
/// switch changes: remove every pending request under
/// `ReviewReminder.idPrefix`, schedule the ones returned, and save `log`.
/// Both rules depend on the saved log.
///
/// `EngagementFeature.ReminderPlanner` is separate and knows nothing of quiet
/// hours. The app stops its streak and lesson nudges when this is on
/// (`NotificationScheduler.isRetired`). Its Daily Debate reminder has its own
/// switch and time, isn't stopped and can fall on the same day; to avoid
/// that, pass its days as `taken`.
public enum ReviewReminderPlanner {
    /// How far ahead one plan reaches.
    public static let horizonDays = 60
    /// iOS keeps 64 pending notifications for the whole app.
    public static let limit = 30

    public static func plan(queue: ReviewQueue, time chosen: ReminderTime, isOn: Bool, log: inout ReviewReminderLog,
                            taken: Set<StudyDay> = [], now: Date, calendar: Calendar) -> [ReviewReminder] {
        log.settle(now: now, calendar: calendar)
        guard isOn else { return [] }
        let today = StudyDay(now, calendar: calendar)
        let minuteNow = calendar.minuteOfDay(now)
        // The first day that can still have one.
        var first = time(chosen, on: today).minuteOfDay > minuteNow ? today : today.adding(1)
        if let last = log.lastFired { first = max(first, last.adding(1)) }
        // With a test date, each planned day is a review of its own: one left
        // undone on day 2 doesn't cost the reminder on day 5.
        var ahead: [StudyDay: [ReviewQueue.Entry]] = [:]
        for planned in queue.days {
            ahead[planned.day, default: []] += planned.entries
            for entry in planned.entries {
                for day in entry.later { ahead[max(day, planned.day), default: []].append(entry.due(on: day)) }
            }
        }
        var reminders: [ReviewReminder] = []
        for (planned, entries) in ahead.sorted(by: { $0.key < $1.key }) {
            let reviews = entries.filter { !log.hasReminded($0) }
            // A review whose time has gone today waits, so the next day will do.
            let day = max(planned, first)
            guard today.days(to: day) <= horizonDays else { break }
            guard !reviews.isEmpty, !taken.contains(day) else { continue }
            if reminders.last?.day == day {
                log.cover(reviews, on: day)
                continue
            }
            guard reminders.count < limit else { break }
            guard let reminder = ReviewReminder(day: day, time: time(chosen, on: day)) else { continue }
            reminders.append(reminder)
            log.add(reminder, reviews: reviews, calendar: calendar)
        }
        return reminders
    }

    /// The time it goes off on `day`: the student's, moved if that is quiet.
    public static func time(_ chosen: ReminderTime, on day: StudyDay) -> ReminderTime {
        QuietHours.nearest(to: chosen, schoolDay: !day.isWeekend)
    }
}

private extension Calendar {
    func minuteOfDay(_ date: Date) -> Int {
        let clock = dateComponents([.hour, .minute], from: date)
        return (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
    }
}
