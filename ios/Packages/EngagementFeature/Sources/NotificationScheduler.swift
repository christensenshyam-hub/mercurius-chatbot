import Foundation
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
    /// Review reminders took over (`AppEnvironment.retiresOlderReminders`):
    /// this schedules no streak or weekly reminder, asks for none, and every
    /// re-plan clears what an earlier version left pending. The Daily Debate
    /// reminder, which the student turned on for the game, isn't part of that. The stored preferences stay, for a flag turned off again.
    /// It follows the server's answer first switch, so a rollback brings the older ones back.
    public var isRetired: Bool

    public init(isRetired: Bool = false) { self.isRetired = isRetired }

    /// This week's lessons against the weekly goal, read at every re-plan so
    /// the weekly nudges skip a week whose goal is met (AUD-36). Set by the
    /// composition root, which can see the curriculum; until it is, a week
    /// counts as nothing done.
    public var weekProgress: (@MainActor () -> ReminderPlanner.WeekProgress?)?

    /// The pre-plan era's repeating-reminder id — cleared on every refresh so
    /// upgrading users don't get the old static notification alongside the
    /// planned ones.
    private let legacyReminderId = "mercurius.daily.reminder"

    /// The Daily Debate family's instruction, read at every re-plan:
    /// `.plan(nil)` while that reminder is off or the feature is off (nothing
    /// planned, pending ones cleared), `.unchanged` while the game hasn't
    /// loaded yet this launch. Set by the composition root, which can see the
    /// game; until it is, the family is left as it is.
    public var dailyDebate: (@MainActor () -> ReminderPlanner.DebateUpdate)?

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

    /// Ask for notification permission. Returns whether it was granted. Never
    /// asked for a retired reminder; the Daily Debate one isn't retired.
    public func requestPermission(forDailyDebate: Bool = false) async -> Bool {
        guard Self.mayAsk(isRetired: isRetired, forDailyDebate: forDailyDebate), let center = Self.center else { return false }
        let granted = try? await center.requestAuthorization(options: [.alert, .sound])
        return granted ?? false
    }

    nonisolated static func mayAsk(isRetired: Bool, forDailyDebate: Bool) -> Bool { !isRetired || forDailyDebate }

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
    ///   - nextLessonId: when given, every reminder opens that lesson on tap.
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
        // The Daily Debate family, in its own pass (its own prefix), once the
        // app has wired it (before that there is nothing to plan or clear).
        if let dailyDebate, case .plan(let settings) = dailyDebate() { applyDailyDebate(settings) }
        var daily: ReminderPlanner.DailySettings?
        if enabled, let streak, let streakDay {
            daily = ReminderPlanner.DailySettings(hour: hour, minute: minute, streak: streak,
                                                  streakDay: streakDay, chattedToday: chattedToday,
                                                  saveDeadline: saveDeadline)
        }
        let week = weeklyEnabled
            ? (weekProgress?() ?? ReminderPlanner.WeekProgress.unknown(now: Date()))
            : nil
        apply(daily: daily, week: week, nextLessonId: nextLessonId)
    }

    /// Clear and re-add the daily family (`daily == nil` → none planned) and
    /// the weekly family (`week == nil` → none planned).
    private func apply(
        daily: ReminderPlanner.DailySettings?,
        week: ReminderPlanner.WeekProgress?,
        nextLessonId: String?
    ) {
        guard let center = Self.center else { return }
        enqueue { [legacyReminderId] in
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                .filter(Self.isPlannedReminder)
            center.removePendingNotificationRequests(withIdentifiers: pending + [legacyReminderId])

            let planned = self.plan(now: Date(), daily: daily, week: week)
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
                        content: self.content(for: reminder, tiles: &tiles, nextLessonId: nextLessonId),
                        trigger: trigger
                    )
                )
            }
        }
    }

    /// What a re-plan adds: nothing once retired.
    func plan(now: Date, daily: ReminderPlanner.DailySettings?,
              week: ReminderPlanner.WeekProgress?) -> [ReminderPlanner.PlannedReminder] {
        isRetired ? [] : ReminderPlanner.schedule(now: now, daily: daily, week: week)
    }

    private static func isPlannedReminder(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlanner.idPrefix) || id.hasPrefix(ReminderPlanner.weeklyIdPrefix)
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = lastOperation
        lastOperation = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private static func isDebateReminder(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlanner.debateIdPrefix)
    }

    /// Clear and re-add the Daily Debate family (`settings == nil` → none
    /// planned), on its own: the streak and weekly families are untouched.
    /// Each one opens the game on tap (`DailyDebateDeepLink`). Delivered ones
    /// that are no longer true leave Notification Center.
    private func applyDailyDebate(_ settings: ReminderPlanner.DebateSettings?) {
        guard let center = Self.center else { return }
        enqueue {
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                .filter(Self.isDebateReminder)
            center.removePendingNotificationRequests(withIdentifiers: pending)
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            let stale = ReminderPlanner.staleDeliveredDebateIds(delivered, now: Date(), settings: settings)
            if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }

            let planned = ReminderPlanner.debatePlan(now: Date(), settings: settings)
            guard !planned.isEmpty, await self.notificationsAuthorized() else { return }
            var tiles: [ReminderPlanner.Pose: Data] = [:]
            for reminder in planned {
                let content = self.content(for: reminder, tiles: &tiles, nextLessonId: nil)
                content.userInfo = [LessonDeepLink.userInfoKey: DailyDebateDeepLink.urlString]
                let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.fireDate, repeats: false)
                try? await center.add(
                    UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
                )
            }
        }
    }

    /// Build the notification content: title, Merc-voiced body, the lesson
    /// link, and the rendered pose tile (Merc's, or Mars's for a debate) as an image attachment (banner +
    /// expanded view). Attachment failures degrade to a text-only notification.
    private func content(
        for reminder: ReminderPlanner.PlannedReminder,
        tiles: inout [ReminderPlanner.Pose: Data],
        nextLessonId: String?
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Mercurius"
        content.body = reminder.body
        content.sound = .default
        if let nextLessonId {
            content.userInfo = [LessonDeepLink.userInfoKey: LessonDeepLink.urlString(forLesson: nextLessonId)]
        }

        let data: Data?
        if let cached = tiles[reminder.pose] {
            data = cached
        } else {
            data = MercNotificationArt.pngData(for: reminder.pose, of: MercNotificationArt.host(ofReminder: reminder.id))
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
    /// link end to end.
    public func scheduleDemo(nextLessonId: String? = nil) {
        Task {
            guard let center = Self.center else { return }
            // Full authorization so the banners actually interrupt (provisional
            // delivers quietly, with no foreground banner). One "Allow" tap on
            // the dialog; timers below start once it's granted.
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            var tiles: [ReminderPlanner.Pose: Data] = [:]
            let wednesday = ReminderPlanner.wednesdaySlot
            let flavors: [(TimeInterval, String, ReminderPlanner.Pose)] = [
                (4, ReminderPlanner.defenseLine(streak: 2), .sleep),
                (10, ReminderPlanner.weeklyLine(weekday: wednesday.weekday, done: 0), wednesday.pose),
                (16, ReminderPlanner.dailyLines[4].body, ReminderPlanner.dailyLines[4].pose),
            ]
            for (delay, body, pose) in flavors {
                let reminder = ReminderPlanner.PlannedReminder(
                    id: "mercurius.demo.\(pose.rawValue)",
                    fireDate: DateComponents(), body: body, pose: pose
                )
                let content = content(for: reminder, tiles: &tiles, nextLessonId: nextLessonId)
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                try? await center.add(UNNotificationRequest(
                    identifier: reminder.id, content: content, trigger: trigger))
            }
        }
    }
    #endif

    /// Cancel every scheduled Mercurius reminder, daily and weekly.
    public func cancel() {
        guard let center = Self.center else { return }
        enqueue { [legacyReminderId] in
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                // The Daily Debate family goes too.
                .filter { Self.isPlannedReminder($0) || Self.isDebateReminder($0) }
            center.removePendingNotificationRequests(withIdentifiers: pending + [legacyReminderId])
            // And a debate reminder already in Notification Center: after the
            // under-13 stop or withdrawn consent it would open nothing.
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
                .filter(Self.isDebateReminder)
            if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
        }
    }

    #else
    public func requestPermission(forDailyDebate: Bool = false) async -> Bool { false }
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
    public func scheduleDemo(nextLessonId: String? = nil) {}
    #endif
    #endif
}
