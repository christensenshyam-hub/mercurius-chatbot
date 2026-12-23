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
    private let onDone: () -> Void

    public init(
        streakStore: StreakStore,
        achievementStore: AchievementStore,
        reminderStore: ReminderStore,
        scheduler: NotificationScheduler,
        gamificationStore: GamificationStore? = nil,
        nextLessonId: String? = nil,
        certificates: CertificateCenter? = nil,
        onDone: @escaping () -> Void
    ) {
        self.streakStore = streakStore
        self.achievementStore = achievementStore
        self.reminderStore = reminderStore
        self.scheduler = scheduler
        self.gamificationStore = gamificationStore
        self.nextLessonId = nextLessonId
        self.certificates = certificates
        self.onDone = onDone
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: BrandSpacing.xl) {
                    // Streak hero leads the profile.
                    if streakStore.showsStreak { StreakHeroView(streakStore: streakStore) }
                    ProgressHubSections(
                        streakStore: streakStore, achievementStore: achievementStore, reminderStore: reminderStore,
                        scheduler: scheduler, gamificationStore: gamificationStore, nextLessonId: nextLessonId,
                        certificates: certificates)
                }
                .padding(BrandSpacing.lg)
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

    public init(
        streakStore: StreakStore,
        achievementStore: AchievementStore,
        reminderStore: ReminderStore,
        scheduler: NotificationScheduler,
        gamificationStore: GamificationStore? = nil,
        nextLessonId: String? = nil,
        certificates: CertificateCenter? = nil
    ) {
        self.streakStore = streakStore
        self.achievementStore = achievementStore
        self.reminderStore = reminderStore
        self.scheduler = scheduler
        self.gamificationStore = gamificationStore
        self.nextLessonId = nextLessonId
        self.certificates = certificates
    }

    public var body: some View {
        VStack(spacing: BrandSpacing.xl) {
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
            if !scheduler.isRetired {
                RemindersSection(store: reminderStore, scheduler: scheduler,
                                 streakStore: streakStore, nextLessonId: nextLessonId)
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
