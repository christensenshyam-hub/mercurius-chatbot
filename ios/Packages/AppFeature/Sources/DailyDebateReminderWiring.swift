import Foundation
import PersistenceKit
import DailyDebateFeature
import EngagementFeature

/// Where a `mercurius://daily-debate` link (a tapped Daily Debate reminder's
/// target) goes, decided the same way on Home and in the shell.
enum DailyDebateLinkRoute: Equatable {
    /// Hold it: the gate is up, the game hasn't loaded yet, or a lesson or
    /// unit check fills the screen (the link doesn't pull the student out).
    case wait
    /// The server says the game is off: forget the link.
    case drop
    /// Open today's debate now.
    case open

    /// - Parameters:
    ///   - visible: `DailyDebateCenter.isVisible` (the card would show).
    ///   - answered: the center has a `/today` answer this process, so a
    ///     hidden game really is off rather than still loading.
    ///   - covered: a lesson or unit check is on screen.
    static func resolve(gateShowing: Bool, visible: Bool, answered: Bool, covered: Bool) -> DailyDebateLinkRoute {
        if gateShowing { return .wait }
        if visible { return covered ? .wait : .open }
        return answered ? .drop : .wait
    }
}

extension AppEntryView {
    /// The Daily Debate reminder's planner inputs: nil (none planned, pending
    /// ones cleared) while the student hasn't turned it on or the game is
    /// off; today's slot skipped once there is nothing left to play today.
    static func debateReminderSettings(enabled: Bool, hour: Int, minute: Int,
                                       day: DailyDebateReminderDay) -> ReminderPlanner.DebateSettings? {
        guard enabled else { return nil }
        switch day {
        case .off: return nil
        case .open: return ReminderPlanner.DebateSettings(hour: hour, minute: minute, skipToday: false)
        case .skipToday: return ReminderPlanner.DebateSettings(hour: hour, minute: minute, skipToday: true)
        }
    }

    /// The result screen's reminder ask, wired to the app's reminders: the
    /// same permission path and re-plan as every other reminder switch.
    @MainActor
    static func dailyDebateReminderHooks(
        reminderStore: ReminderStore,
        scheduler: NotificationScheduler,
        streakStore: StreakStore,
        nextLessonId: @escaping @MainActor () -> String?
    ) -> DailyDebateReminderHooks {
        DailyDebateReminderHooks(
            isOn: { reminderStore.debateEnabled },
            isDenied: { await ReminderCardStore.notificationPermission() == .denied },
            initialTime: {
                DailyDebateReminderTime(hour: reminderStore.debateHour, minute: reminderStore.debateMinute)
            },
            enable: { time in
                await ReminderEnabler.enableDailyDebate(
                    hour: time.hour, minute: time.minute,
                    store: reminderStore, scheduler: scheduler,
                    streakStore: streakStore, nextLessonId: nextLessonId()
                )
            }
        )
    }
}
