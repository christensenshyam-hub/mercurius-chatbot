import SwiftUI
import DesignSystem
import PersistenceKit
#if os(iOS)
import UIKit
#endif

/// Reminder controls for the Progress hub and onboarding: the weekly nudges,
/// the daily streak reminder (+ its time) and, while the game is on, the
/// Daily Debate reminder (+ its own time, through the same picker). Each switch turns on only its
/// own reminder, through `ReminderEnabler`, which asks for notification
/// permission on enable.
///
/// `plain` is the first-run "Your path" form (review 2026-10-22): one switch
/// in plain words for the weekly nudges, "Remind me to practice", and no
/// streak switch, since it sits next to the Basics choice and Basics has no
/// streak. The daily streak reminder stays in the Progress hub.
/// Self-contained in EngagementFeature so it doesn't pull SettingsFeature
/// into the dependency.
public struct RemindersSection: View {
    private let store: ReminderStore
    private let scheduler: NotificationScheduler
    /// Feeds the streak-defense layer: on the streak's last save day (the
    /// day after a missed day), that day's reminder becomes "your N-day
    /// streak is on the line".
    /// Optional so previews/tests without a streak store still work.
    private let streakStore: StreakStore?
    /// The lesson a tapped reminder opens; `nil` opens the app as usual.
    private let nextLessonId: String?
    /// One plain weekly switch, no streak switch (onboarding).
    private let plain: Bool
    /// The weekly nudges and the streak reminder; false once review reminders
    /// took over (`NotificationScheduler.isRetired`).
    private let offersLessonReminders: Bool
    /// The Daily Debate reminder's switch and time: only while the game is
    /// on (the host knows; hidden while the feature is off).
    private let showsDailyDebate: Bool
    /// The Daily Debate switch was turned on here (permission granted): the
    /// host tallies the opt-in and marks the result screen's ask answered.
    private let onDailyDebateEnabled: (@MainActor () -> Void)?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.brandLook) private var look
    /// Whether iOS currently lets Mercurius post notifications. A switch only
    /// reads ON when its preference is set AND delivery is possible — a
    /// student who turned notifications off in iOS Settings must not see an
    /// ON switch that delivers nothing.
    @State private var authorized = false
    /// A switch was just turned on and permission came back refused.
    @State private var permissionDenied = false
    /// iOS reports notifications as denied for Mercurius. It never asks
    /// again after a "Don't Allow", so the way back is the Settings app.
    @State private var systemDenied = false
    /// Switches whose permission request is in flight. They stay ON meanwhile
    /// (the request can sit under the system alert for as long as the user
    /// deliberates) instead of visibly snapping back to OFF, which reads as
    /// "the tap didn't take" and invites re-taps.
    @State private var pending: Set<ReminderEnabler.Kind> = []

    public init(
        store: ReminderStore,
        scheduler: NotificationScheduler,
        streakStore: StreakStore? = nil,
        nextLessonId: String? = nil,
        plain: Bool = false,
        offersLessonReminders: Bool = true,
        showsDailyDebate: Bool = false,
        onDailyDebateEnabled: (@MainActor () -> Void)? = nil
    ) {
        self.store = store
        self.scheduler = scheduler
        self.streakStore = streakStore
        self.nextLessonId = nextLessonId
        self.plain = plain
        self.offersLessonReminders = offersLessonReminders
        self.showsDailyDebate = showsDailyDebate
        self.onDailyDebateEnabled = onDailyDebateEnabled
    }

    /// The words on the switches.
    enum Copy {
        static let weeklyTitle = "Weekly nudges (Wed & Sun)"
        #if os(macOS)
        static let weeklyDetail = "Sunday at 6 PM and Wednesday at 7 PM. None once you've done two lessons that week."
        #else
        static let weeklyDetail = "Wednesday 7 PM and Sunday 6 PM. None after two lessons that week."
        #endif
        static let dailyTitle = "Daily streak reminder"
        static let dailyDetail = "Only while you have a streak going."
        static let plainTitle = "Remind me to practice"
        static let plainDetail = "Twice a week: Sunday at 6 PM and Wednesday at 7 PM."
        static let debateTitle = "Daily Debate reminder"
        static let debateDetail = "Once a day at your time. None on days you've already played."
        static let debateTimeLabel = "Debate time"
        /// The streak picker's spoken name once a second picker sits below
        /// it (its visible label stays "Time").
        static let streakTimeSpoken = "Streak reminder time"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text("Reminders")
                .font(BrandFont.subheading)
                .foregroundStyle(BrandColor.text)

            if plain {
                toggle(.weekly, title: Copy.plainTitle, detail: Copy.plainDetail)
            } else if offersLessonReminders {
                toggle(.weekly, title: Copy.weeklyTitle, detail: Copy.weeklyDetail)

                if offersDaily { toggle(.daily, title: Copy.dailyTitle, detail: Copy.dailyDetail) }
            }

            if offersDaily && store.enabled && authorized {
                timePicker("Time", selection: Binding(get: { timeAsDate() }, set: { setTime($0) }))
                    .accessibilityLabel(showsDailyDebate ? Copy.streakTimeSpoken : "Time")
            }

            if !plain && showsDailyDebate {
                toggle(.dailyDebate, title: Copy.debateTitle, detail: Copy.debateDetail)

                if store.debateEnabled && authorized {
                    timePicker(Copy.debateTimeLabel,
                               selection: Binding(get: { debateTimeAsDate() }, set: { setDebateTime($0) }))
                }
            }

            if Self.showsSettingsHelp(enableRefused: permissionDenied, systemDenied: systemDenied,
                                      reminderWanted: reminderWanted) {
                settingsHelp
            }
        }
        .padding(BrandSpacing.lg)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        // On white the card is the page's colour. Clear at night and on the Mac.
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(BrandColor.accentEdge(0, isControl: false), lineWidth: 1))
        .task { await refreshAuthorization() }
        // Coming back from the iOS Settings app may have changed permission.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshAuthorization() }
            }
        }
    }

    private var radius: CGFloat { look == .white ? BrandRadius.card : BrandRadius.lg }

    /// Where to turn notifications back on, in the platform's words.
    static var permissionDeniedNote: String {
        #if os(macOS)
        "Notifications are off for Mercurius. Turn them on in System Settings ▸ Notifications to get reminders."
        #else
        "Notifications are off for Mercurius. Turn them on in the iOS Settings app to get reminders."
        #endif
    }

    /// Whether to show the "notifications are off" note and its Settings
    /// button: a switch was just turned on and permission was refused, or a
    /// reminder is wanted while iOS has notifications off for Mercurius
    /// (retention audit finding 17: a "Don't Allow" is never asked again).
    static func showsSettingsHelp(enableRefused: Bool, systemDenied: Bool, reminderWanted: Bool) -> Bool {
        enableRefused || (systemDenied && reminderWanted)
    }

    /// The Settings button's words.
    static var openSettingsTitle: String {
        #if os(macOS)
        "Open System Settings"
        #else
        "Open Settings"
        #endif
    }

    /// The Settings button's VoiceOver hint. The Mac link opens the
    /// Notifications pane, not Mercurius's own entry in it.
    static var openSettingsHint: String {
        #if os(macOS)
        "Opens Notifications in System Settings."
        #else
        "Opens notification settings for Mercurius."
        #endif
    }

    /// Where the Settings button goes: Mercurius's own notification settings
    /// on iOS, the Notifications pane of System Settings on the Mac.
    @MainActor
    static var notificationSettingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openNotificationSettingsURLString)
        #elseif os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #else
        nil
        #endif
    }

    /// A reminder this form offers is switched on in the app's preferences.
    private var reminderWanted: Bool {
        (offersLessonReminders && store.weeklyEnabled) || (offersDaily && store.enabled)
            || (!plain && showsDailyDebate && store.debateEnabled)
    }

    /// The one time picker every reminder's time uses.
    private func timePicker(_ label: String, selection: Binding<Date>) -> some View {
        DatePicker(label, selection: selection, displayedComponents: .hourAndMinute)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.text)
    }

    /// The daily streak reminder: not in the plain form, nor with study
    /// days, which have no streak to remind anyone of.
    private var offersDaily: Bool {
        offersLessonReminders && Self.offersDaily(plain: plain, showsStreak: streakStore?.showsStreak ?? true)
    }

    static func offersDaily(plain: Bool, showsStreak: Bool) -> Bool { !plain && showsStreak }

    private var settingsHelp: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Text(Self.permissionDeniedNote)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let url = Self.notificationSettingsURL {
                Button(Self.openSettingsTitle) { openURL(url) }
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accent)
                    .buttonStyle(.borderless)
                    .accessibilityHint(Self.openSettingsHint)
            }
        }
    }

    private func toggle(_ kind: ReminderEnabler.Kind, title: String, detail: String) -> some View {
        Toggle(isOn: Binding(get: { isOn(kind) }, set: { setOn(kind, $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                Text(detail)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
        }
        .tint(BrandColor.accent)
        .brandSwitch()
    }

    private func isOn(_ kind: ReminderEnabler.Kind) -> Bool {
        pending.contains(kind) || (preference(kind) && authorized)
    }

    private func preference(_ kind: ReminderEnabler.Kind) -> Bool {
        switch kind {
        case .weekly: return store.weeklyEnabled
        case .daily: return store.enabled
        case .dailyDebate: return store.debateEnabled
        }
    }

    private func setOn(_ kind: ReminderEnabler.Kind, _ on: Bool) {
        guard on else {
            pending.remove(kind)
            permissionDenied = false
            switch kind {
            case .weekly: store.weeklyEnabled = false
            case .daily: store.enabled = false
            case .dailyDebate: store.debateEnabled = false
            }
            refreshSchedule()
            return
        }
        // Re-entry guard: a second flip while this switch's permission
        // request is in flight must not spawn a parallel request.
        guard !pending.contains(kind) else { return }
        pending.insert(kind)
        Task {
            let granted = await ReminderEnabler.enable(
                kind, store: store, scheduler: scheduler,
                streakStore: streakStore, nextLessonId: nextLessonId
            )
            authorized = granted
            permissionDenied = !granted
            if granted, kind == .dailyDebate { onDailyDebateEnabled?() }
            systemDenied = await scheduler.notificationsDenied()
            pending.remove(kind)
        }
    }

    private func setTime(_ date: Date) {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        store.hour = comps.hour ?? 18
        store.minute = comps.minute ?? 0
        if store.enabled {
            refreshSchedule()
        }
    }

    private func setDebateTime(_ date: Date) {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        store.debateHour = comps.hour ?? ReminderStore.defaultDebateHour
        store.debateMinute = comps.minute ?? 0
        if store.debateEnabled {
            refreshSchedule()
        }
    }

    private func debateTimeAsDate() -> Date {
        Calendar.current.date(bySettingHour: store.debateHour, minute: store.debateMinute, second: 0, of: Date())
            ?? Date()
    }

    private func refreshSchedule() {
        ReminderEnabler.refresh(store: store, scheduler: scheduler,
                                streakStore: streakStore, nextLessonId: nextLessonId)
    }

    private func refreshAuthorization() async {
        authorized = await scheduler.notificationsAuthorized()
        systemDenied = await scheduler.notificationsDenied()
        if authorized { permissionDenied = false }
    }

    private func timeAsDate() -> Date {
        Calendar.current.date(bySettingHour: store.hour, minute: store.minute, second: 0, of: Date()) ?? Date()
    }
}

/// The previous name, kept so existing hosts compile; the section now also
/// carries the weekly nudges.
@available(*, deprecated, renamed: "RemindersSection")
public typealias DailyReminderSection = RemindersSection
