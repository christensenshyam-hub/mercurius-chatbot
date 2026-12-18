import Foundation
import PersistenceKit
#if os(iOS) || os(macOS)
import UserNotifications
#endif

/// Thin wrapper over `UNUserNotificationCenter` for the learning reminders,
/// on the iPhone and the Mac alike (the same plan, the same notifications).
/// In a process with no app bundle — the SPM test host that `swift test`
/// runs on a Mac — there is no notification center (`center` is nil), so
/// permission is never granted and nothing is scheduled.
///
/// The planning (which days, which Merc line, streak defense, the weekly
/// nudges) lives in the pure `ReminderPlanner`; this type only requests
/// permission and applies a plan to the notification center. It never sets
/// the center's delegate — that's `NotificationRouter`, installed by the app.
@MainActor
public final class NotificationScheduler {
    public init() {}

    /// Whether a tapped DAILY reminder opens the next lesson, read at every
    /// re-plan. The daily family is a chat invitation ("Curious about
    /// anything today?", "A two-minute chat with Merc saves it") and a
    /// streak is earned by chatting, so a student who never started the path
    /// ("Just chat") must not be dropped into Lesson 1 by it: the composition
    /// root answers false for them and the banner just opens the app. The
    /// weekly nudges always keep the lesson link (their copy is about
    /// lessons). Unset → true.
    public var dailyOpensLesson: (@MainActor () -> Bool)?

    /// This week's lessons against the weekly goal, read at every re-plan so
    /// the weekly nudges skip a week whose goal is met (AUD-36). Set by the
    /// composition root, which can see the curriculum; until it is, a week
    /// counts as nothing done.
    public var weekProgress: (@MainActor () -> ReminderPlanner.WeekProgress?)?

    /// The student's next lesson, read at every re-plan so the reminders name
    /// it ("Next up: Lesson 2.3 — How models learn"). Set by the composition
    /// root from Home's next-stop logic; nil (or unset) keeps the generic
    /// copy. Only named when it is the lesson a tap opens (`nextLessonId`).
    public var nextUp: (@MainActor () -> ReminderPlanner.NextUp?)?

    /// The pre-plan era's repeating-reminder id — cleared on every refresh so
    /// upgrading users don't get the old static notification alongside the
    /// planned ones.
    private let legacyReminderId = "mercurius.daily.reminder"

    #if os(iOS) || os(macOS)
    /// The notification center, or nil where there can't be one: on the Mac,
    /// `UNUserNotificationCenter.current()` traps outside an app bundle (the
    /// `swift test` host). Always the center on iOS.
    public nonisolated static var center: UNUserNotificationCenter? {
        #if os(macOS)
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        #endif
        return UNUserNotificationCenter.current()
    }

    /// The last queued center operation. Each refresh/cancel is a
    /// remove-then-add across several awaits; chaining them keeps a quick
    /// off → on toggle from interleaving into a stale schedule.
    private var lastOperation: Task<Void, Never>?

    /// Ask for notification permission. Returns whether it was granted.
    public func requestPermission() async -> Bool {
        guard let center = Self.center else { return false }
        // This launch asked about reminders: no review prompt on it too
        // (`ReviewPromptPolicy`).
        ReviewPromptLaunch.noteReminderAsk()
        let granted = try? await center.requestAuthorization(options: [.alert, .sound])
        return granted ?? false
    }

    /// Whether the system currently lets Mercurius post notifications.
    public func notificationsAuthorized() async -> Bool {
        guard let center = Self.center else { return false }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    /// Whether the student has said no to notifications (or turned them off
    /// in Settings). iOS never shows its permission alert again after that,
    /// so the only way back is the Settings app.
    public func notificationsDenied() async -> Bool {
        guard let center = Self.center else { return false }
        return await center.notificationSettings().authorizationStatus == .denied
    }

    /// Re-plan every reminder from the current state. Safe to call often
    /// (launch, foreground, streak change, settings change): all Mercurius
    /// reminders are cleared, then re-added. No-ops without authorization —
    /// an unauthorized add is silently dropped by the system anyway, so this
    /// just keeps intent clear.
    ///
    /// - Parameters:
    ///   - enabled: the daily streak reminder preference. Daily reminders are
    ///     only scheduled while there's a live `streak` to protect, and only
    ///     through the last day a chat can still save it.
    ///   - streakDay: the day `streak` was last confirmed on.
    ///   - saveDeadline: when `streak` lapses on the server
    ///     (`StreakStore.saveDeadline`); keeps the defense line in time.
    ///   - weeklyEnabled: the weekly nudges (Sunday + Wednesday), skipped in a
    ///     week whose goal `weekProgress` reports as met.
    ///   - nextLessonId: when given, a tapped reminder opens that lesson —
    ///     every weekly nudge, and the daily ones while `dailyOpensLesson`
    ///     allows (`tapLessonId`).
    public func refresh(
        enabled: Bool,
        hour: Int,
        minute: Int,
        streak: Int?,
        streakDay: Date?,
        saveDeadline: Date? = nil,
        chattedToday: Bool,
        weeklyEnabled: Bool,
        nextLessonId: String? = nil
    ) {
        var daily: ReminderPlanner.DailySettings?
        if enabled, let streak, let streakDay {
            daily = ReminderPlanner.DailySettings(hour: hour, minute: minute, streak: streak,
                                                  streakDay: streakDay, chattedToday: chattedToday,
                                                  saveDeadline: saveDeadline)
        }
        let named = Self.namedNextUp(nextUp?(), nextLessonId: nextLessonId)
        // Delivered reminders first: a fired one whose claim stopped being
        // true (a saved streak "on the line", a met week, a "Next up"
        // lesson already done) leaves now.
        sweepDelivered(DeliveredReminderSweep.State(
            now: Date(), streak: streak, streakDay: streakDay, saveDeadline: saveDeadline,
            chattedToday: chattedToday, week: weekProgress?()
        ).checkingNextUp(named?.name))
        let week = weeklyEnabled
            ? (weekProgress?() ?? ReminderPlanner.WeekProgress.unknown(now: Date()))
            : nil
        apply(daily: daily, week: week, nextUp: named, nextLessonId: nextLessonId)
    }

    /// Clear and re-add the daily family (`daily == nil` → none planned) and
    /// the weekly family (`week == nil` → none planned).
    private func apply(
        daily: ReminderPlanner.DailySettings?,
        week: ReminderPlanner.WeekProgress?,
        nextUp: ReminderPlanner.NextUp?,
        nextLessonId: String?
    ) {
        guard let center = Self.center else { return }
        let dailyOpensLesson = self.dailyOpensLesson?() ?? true
        enqueue { [legacyReminderId] in
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                .filter(Self.isPlannedReminder)
            center.removePendingNotificationRequests(withIdentifiers: pending + [legacyReminderId])

            let planned = ReminderPlanner.schedule(now: Date(), daily: daily, week: week, nextUp: nextUp)
            guard !planned.isEmpty, await self.notificationsAuthorized() else { return }

            // Render each pose tile once per refresh; every request needs its
            // OWN file on disk because the system MOVES attachment files into
            // its store when the request is added.
            var tiles: [ReminderPlanner.Pose: Data] = [:]
            for reminder in planned {
                // Every reminder is a dated one-off; re-planning keeps the
                // window ahead of the student.
                let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fireDate, repeats: false)
                // A failed add (system limit, etc.) just drops that reminder —
                // the next refresh re-plans it.
                try? await center.add(
                    UNNotificationRequest(
                        identifier: reminder.id,
                        content: self.content(
                            for: reminder, tiles: &tiles,
                            lessonId: Self.tapLessonId(family: Self.family(ofReminderId: reminder.id),
                                                       nextLessonId: nextLessonId,
                                                       dailyOpensLesson: dailyOpensLesson)
                        ),
                        trigger: trigger
                    )
                )
            }
        }
    }

    private static func isPlannedReminder(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlanner.idPrefix) || id.hasPrefix(ReminderPlanner.weeklyIdPrefix)
    }

    /// Remove the delivered Mercurius reminders that are no longer true
    /// (`DeliveredReminderSweep`), queued with the other center operations.
    /// `state == nil` clears only reminders from before today.
    private func sweepDelivered(_ state: DeliveredReminderSweep.State?) {
        guard let center = Self.center else { return }
        enqueue {
            _ = await DeliveredReminderSweep.clear(from: center, now: Date(), state: state)
        }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = lastOperation
        lastOperation = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    /// Build the notification content: title, Merc-voiced body, the lesson
    /// link (`lessonId`, already chosen by `tapLessonId`; nil → a tap just
    /// opens the app), and the rendered Merc pose tile as an image attachment
    /// (banner + expanded view). Attachment failures degrade to a text-only
    /// notification.
    private func content(
        for reminder: ReminderPlanner.PlannedReminder,
        tiles: inout [ReminderPlanner.Pose: Data],
        lessonId: String?
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Mercurius"
        content.body = reminder.body
        if let subtitle = reminder.subtitle { content.subtitle = subtitle }
        content.sound = .default
        if let lessonId {
            content.userInfo = [LessonDeepLink.userInfoKey: LessonDeepLink.urlString(forLesson: lessonId)]
        }

        let data: Data?
        if let cached = tiles[reminder.pose] {
            data = cached
        } else {
            data = MercNotificationArt.pngData(for: reminder.pose)
            tiles[reminder.pose] = data ?? Data()
        }
        if let data, !data.isEmpty {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("merc-notif-\(UUID().uuidString).png")
            if (try? data.write(to: url)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "merc", url: url) {
                content.attachments = [attachment]
            }
        }
        return content
    }

    #if DEBUG
    /// DEBUG-only (`-NotifPreview`): schedule one of each banner flavor a few
    /// seconds out so the artwork + copy can be seen without waiting for the
    /// real reminder time. Uses the exact same content-building path.
    ///
    /// Foreground banners come from `NotificationRouter` (the app installs it
    /// as the center's delegate at launch), so this never touches the
    /// delegate. With `nextLessonId`, tapping a banner exercises the lesson
    /// link end to end, under the same daily/weekly rule as the real plan
    /// (`dailyOpensLesson` false → the two daily flavors carry no link).
    public func scheduleDemo(nextLessonId: String? = nil, dailyOpensLesson: Bool = true) {
        Task {
            guard let center = Self.center else { return }
            // Full authorization so the banners actually interrupt (provisional
            // delivers quietly, with no foreground banner). One "Allow" tap on
            // the dialog; timers below start once it's granted.
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            var tiles: [ReminderPlanner.Pose: Data] = [:]
            let wednesday = ReminderPlanner.wednesdaySlot
            let flavors: [(TimeInterval, String, ReminderPlanner.Pose, ReminderFamily)] = [
                (4, ReminderPlanner.defenseLine(streak: 2), .sleep, .daily),
                (10, ReminderPlanner.weeklyLine(weekday: wednesday.weekday, done: 0), wednesday.pose, .weekly),
                (16, ReminderPlanner.dailyLines[4].body, ReminderPlanner.dailyLines[4].pose, .daily),
            ]
            for (delay, body, pose, family) in flavors {
                let reminder = ReminderPlanner.PlannedReminder(
                    id: "mercurius.demo.\(pose.rawValue)",
                    fireDate: DateComponents(), body: body, pose: pose
                )
                let content = content(
                    for: reminder, tiles: &tiles,
                    lessonId: Self.tapLessonId(family: family, nextLessonId: nextLessonId,
                                               dailyOpensLesson: dailyOpensLesson)
                )
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                try? await center.add(UNNotificationRequest(
                    identifier: reminder.id, content: content, trigger: trigger))
            }
        }
    }
    #endif

    /// Cancel every scheduled Mercurius reminder, daily and weekly. Delivered
    /// ones from before today go too: nothing re-plans while reminders are
    /// off, so nothing else would clear them.
    public func cancel() {
        sweepDelivered(nil)
        guard let center = Self.center else { return }
        enqueue { [legacyReminderId] in
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                .filter(Self.isPlannedReminder)
            center.removePendingNotificationRequests(withIdentifiers: pending + [legacyReminderId])
        }
    }

    #else
    public func requestPermission() async -> Bool { false }
    public func notificationsAuthorized() async -> Bool { false }
    public func notificationsDenied() async -> Bool { false }
    public func refresh(
        enabled: Bool,
        hour: Int,
        minute: Int,
        streak: Int?,
        streakDay: Date?,
        saveDeadline: Date? = nil,
        chattedToday: Bool,
        weeklyEnabled: Bool,
        nextLessonId: String? = nil
    ) {}
    public func cancel() {}
    #if DEBUG
    public func scheduleDemo(nextLessonId: String? = nil, dailyOpensLesson: Bool = true) {}
    #endif
    #endif
}

extension NotificationScheduler {
    /// The next lesson the reminders may name: only the one a tap opens, so
    /// the copy and the destination never disagree. Nil without a lesson
    /// link, or when the two differ.
    nonisolated static func namedNextUp(_ nextUp: ReminderPlanner.NextUp?,
                                        nextLessonId: String?) -> ReminderPlanner.NextUp? {
        guard let nextUp, let nextLessonId, nextUp.lessonId == nextLessonId,
              !nextUp.name.isEmpty
        else { return nil }
        return nextUp
    }
}
