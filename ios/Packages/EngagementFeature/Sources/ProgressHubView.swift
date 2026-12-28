import SwiftUI
import DesignSystem
import PersistenceKit
import NetworkingKit

/// The engagement hub — streak and achievements in one sheet.
/// Presented from the chat header's streak chip. (Named `ProgressHubView` to
/// avoid clashing with SwiftUI's built-in `ProgressView`.)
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
    /// The learner's course, for the course row ("12 of 37 lessons" and the
    /// next milestone). Injected at the app's root; absent, no row.
    @Environment(\.courseProgressSource) private var courseSource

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
                VStack(spacing: BrandSpacing.xl) {
                    // Streak hero leads the profile.
                    StreakHeroView(streakStore: streakStore)

                    // Where the learner is in their course, and what's next.
                    // Hidden for a "Just chat" student with no lessons yet.
                    if let input = courseSource?.read(),
                       let summary = CourseProgressSummary.derive(input) {
                        CourseProgressRow(summary: summary)
                    }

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
                            ProgressCard(store: gamificationStore)
                            RecentCreditsView(store: gamificationStore)
                        }
                    }

                    // These two already render their own section header, so
                    // they're shown bare (wrapping them in section() would double
                    // the title).
                    AchievementsGalleryView(store: achievementStore)
                    RemindersSection(store: reminderStore, scheduler: scheduler,
                                     streakStore: streakStore, nextLessonId: nextLessonId,
                                     showsDailyDebate: showsDailyDebate,
                                     onDailyDebateEnabled: onDailyDebateEnabled)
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
