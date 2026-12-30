import SwiftUI
import DesignSystem
import PersistenceKit
import NetworkingKit

/// The engagement hub — streak and achievements in one sheet.
/// Presented from the chat header's streak chip. (Named `ProgressHubView` to
/// avoid clashing with SwiftUI's built-in `ProgressView`.) Where the student
/// has a Progress tab with study days, that tab is the one screen and holds
/// `ProgressHubSections`.
public struct ProgressHubView: View {
    private let streakStore: StreakStore
    private let achievementStore: AchievementStore
    private let reminderStore: ReminderStore
    private let scheduler: NotificationScheduler
    /// Standby gamification (quiet progress). Optional + defaults to nil so
    /// existing callers are unaffected; the Progress card renders only when a
    /// store is passed AND it reports `enabled` (server flag on). Off by default.
    private let gamificationStore: GamificationStore?
    /// The lesson a tapped reminder opens (see `RemindersSection`).
    private let nextLessonId: String?
    /// The certificates (the Certificates row). Optional so a host without
    /// them shows the hub as before.
    private let certificates: CertificateCenter?
    /// The Daily Debate reminder's switch in Reminders (only while the game
    /// is on).
    private let showsDailyDebate: Bool
    /// The Daily Debate switch was turned on in Reminders.
    private let onDailyDebateEnabled: (@MainActor () -> Void)?
    private let onDone: () -> Void
    @Environment(\.brandLook) private var look

    public init(
        streakStore: StreakStore,
        achievementStore: AchievementStore,
        reminderStore: ReminderStore,
        scheduler: NotificationScheduler,
        gamificationStore: GamificationStore? = nil,
        nextLessonId: String? = nil,
        certificates: CertificateCenter? = nil,
        showsDailyDebate: Bool = false,
        onDailyDebateEnabled: (@MainActor () -> Void)? = nil,
        onDone: @escaping () -> Void
    ) {
        self.streakStore = streakStore
        self.achievementStore = achievementStore
        self.reminderStore = reminderStore
        self.scheduler = scheduler
        self.gamificationStore = gamificationStore
        self.nextLessonId = nextLessonId
        self.certificates = certificates
        self.showsDailyDebate = showsDailyDebate
        self.onDailyDebateEnabled = onDailyDebateEnabled
        self.onDone = onDone
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: look == .white ? 28 : BrandSpacing.xl) {
                    // Streak hero leads the profile.
                    if streakStore.showsStreak { StreakHeroView(streakStore: streakStore) }
                    ProgressHubSections(
                        streakStore: streakStore, achievementStore: achievementStore, reminderStore: reminderStore,
                        scheduler: scheduler, gamificationStore: gamificationStore, nextLessonId: nextLessonId,
                        certificates: certificates,
                        showsDailyDebate: showsDailyDebate, onDailyDebateEnabled: onDailyDebateEnabled)
                }
                .padding(BrandSpacing.lg)
                .whitePageColumn()
            }
            .background(BrandColor.background.ignoresSafeArea())
            .navigationTitle("Progress")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                        .font(BrandFont.roundedBodyEmphasized)
                        .foregroundStyle(BrandColor.accentText)
                }
            }
        }
    }
}

/// Everything in the hub under the streak: certificates, XP when it is on,
/// achievements and reminders. It needs a `NavigationStack` around it (the
/// certificates push).
public struct ProgressHubSections: View {
    private let streakStore: StreakStore
    private let achievementStore: AchievementStore
    private let reminderStore: ReminderStore
    private let scheduler: NotificationScheduler
    private let gamificationStore: GamificationStore?
    private let nextLessonId: String?
    private let certificates: CertificateCenter?
    /// The Daily Debate reminder (see `ProgressHubView`).
    private let showsDailyDebate: Bool
    private let onDailyDebateEnabled: (@MainActor () -> Void)?
    @Environment(\.brandLook) private var look

    public init(
        streakStore: StreakStore,
        achievementStore: AchievementStore,
        reminderStore: ReminderStore,
        scheduler: NotificationScheduler,
        gamificationStore: GamificationStore? = nil,
        nextLessonId: String? = nil,
        certificates: CertificateCenter? = nil,
        showsDailyDebate: Bool = false,
        onDailyDebateEnabled: (@MainActor () -> Void)? = nil
    ) {
        self.streakStore = streakStore
        self.achievementStore = achievementStore
        self.reminderStore = reminderStore
        self.scheduler = scheduler
        self.gamificationStore = gamificationStore
        self.nextLessonId = nextLessonId
        self.certificates = certificates
        self.showsDailyDebate = showsDailyDebate
        self.onDailyDebateEnabled = onDailyDebateEnabled
    }

    public var body: some View {
        VStack(spacing: look == .white ? 28 : BrandSpacing.xl) {
            // Earned and not-yet-earned certificates, with what's
            // left (a push to the list).
            if let certificates, !certificates.kinds.isEmpty {
                CertificatesHubRow(center: certificates)
            }

            // XP / level surface — present only when explicitly enabled
            // (client + server flags). Off by default, so the profile
            // shows streak + achievements with no holes.
            if let gamificationStore, gamificationStore.enabled {
                section("Your XP") {
                    ProgressCard(store: gamificationStore, showsStreak: streakStore.showsStreak)
                    RecentCreditsView(store: gamificationStore)
                }
            }

            // These two already render their own section header, so
            // they're shown bare (wrapping them in section() would double
            // the title).
            if achievementStore.gallery != .empty { AchievementsGalleryView(store: achievementStore) }
            // The Daily Debate reminder stays when the lesson and streak ones
            // are retired: whoever turned it on must be able to turn it off.
            if !scheduler.isRetired || showsDailyDebate {
                RemindersSection(store: reminderStore, scheduler: scheduler,
                                 streakStore: streakStore, nextLessonId: nextLessonId,
                                 offersLessonReminders: !scheduler.isRetired,
                                 showsDailyDebate: showsDailyDebate,
                                 onDailyDebateEnabled: onDailyDebateEnabled)
            }
        }
    }

    /// A titled group — a rounded section header above its content, the
    /// Duolingo-profile rhythm. Reuses the existing sub-views unchanged.
    @ViewBuilder
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(title)
                .font(BrandFont.roundedHeadline)
                .foregroundStyle(BrandColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            content()
        }
    }
}

#if DEBUG && os(iOS)
/// The hub's cards, for the app's own tests (`WhiteStudyTests`).
@MainActor
enum EngagementSamples {
    private static var defaults: UserDefaults { UserDefaults(suiteName: "samples.\(UUID().uuidString)")! }

    static func badges(earned: Bool) -> some View {
        let store = AchievementStore(defaults: defaults)
        if earned { store.gallery.current.forEach { store.award($0.id) } }
        return AchievementsGalleryView(store: store)
    }

    static var hub: some View {
        ScrollView {
            VStack(spacing: 28) {
                StreakHeroView(streakStore: StreakStore(defaults: defaults))
                ProgressCard(store: .preview())
                RecentCreditsView(store: .preview())
                badges(earned: false)
                CertificateReadyCard(kind: .basics, name: "Ada Lovelace", onOpen: {}, onDeepDive: {})
            }
            .padding(BrandSpacing.lg)
        }
        .background(BrandColor.background)
    }
}
#endif
