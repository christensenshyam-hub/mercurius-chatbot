import SwiftUI
import DesignSystem
import PersistenceKit

/// Transient "Achievement unlocked" banner.
public struct AchievementToastView: View {
    let achievement: Achievement

    public init(achievement: Achievement) {
        self.achievement = achievement
    }

    public var body: some View {
        HStack(spacing: BrandSpacing.md) {
            Image(systemName: achievement.symbol)
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(BrandColor.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Achievement unlocked")
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                Text(achievement.title)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.text)
            }
            Spacer()
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .strokeBorder(BrandColor.border, lineWidth: 1)
        )
        // No shadow on the iPhone (dark only; Night casts none in dark). The
        // Mac keeps its own.
        #if os(macOS)
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        #endif
        .padding(.horizontal, BrandSpacing.lg)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Achievement unlocked: \(achievement.title)")
    }
}

/// Transient "today's saved" banner: the first chat or lesson turn of a
/// server day confirmed the streak. Same card as the achievement toast,
/// with the flame. Calm on purpose — it names the day, never a threat.
public struct StreakSavedToastView: View {
    let days: Int

    public init(days: Int) {
        self.days = days
    }

    /// "Day 1 · your streak starts today", "Day N · today's saved".
    static func text(days: Int) -> String {
        days <= 1 ? "Day 1 · your streak starts today" : "Day \(days) · today's saved"
    }

    /// What VoiceOver says (a comma where the card shows a dot).
    static func spokenText(days: Int) -> String {
        days <= 1 ? "Day 1, your streak starts today" : "Day \(days), today's saved"
    }

    public var body: some View {
        HStack(spacing: BrandSpacing.md) {
            Image(systemName: "flame.fill")
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(BrandColor.streakFlame, in: Circle())
            Text(Self.text(days: days))
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.text)
            Spacer()
        }
        .padding(BrandSpacing.md)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .strokeBorder(BrandColor.border, lineWidth: 1)
        )
        #if os(macOS)
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        #endif
        .padding(.horizontal, BrandSpacing.lg)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spokenText(days: days))
    }
}

/// Watches `AchievementStore.lastEarned` and shows the toast at the top of the
/// screen, auto-dismissing after a few seconds. Attach at the app shell AND at
/// the root of each full-screen cover — a sheet/cover renders above the shell's
/// overlay, so awards fired while one is up need a presenter in that layer too.
/// Multiple attachments are safe: `clearLastEarned(_:)` is head-guarded, so
/// duplicate clears for the same achievement can't swallow the next queued one.
///
/// It also shows the day's streak save (`StreakStore.pendingBump`, read from
/// the environment; none there, as in previews and tests, means no streak
/// toast), before any queued achievement — a save to a milestone awards its
/// badge in the same turn, and the save reads first (but never over an
/// achievement already on screen: `toast(bump:earned:onScreenAchievementId:)`).
/// Each toast is announced
/// to VoiceOver and plays the success haptic once, however many layers
/// present it (`claimOnce`).
public struct AchievementToastPresenter: ViewModifier {
    private let store: AchievementStore
    @Environment(StreakStore.self) private var streakStore: StreakStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    /// Bumped when this layer claims a toast, to play its haptic.
    @State private var successHaptics = 0
    /// The achievement this layer is showing, so a save that arrives
    /// meanwhile waits for it instead of replacing it.
    @State private var onScreenAchievementId: String?

    public init(store: AchievementStore) {
        self.store = store
    }

    /// The save to show, if any. UI tests never see it: a toast that comes
    /// and goes on its own timer would cover what they tap.
    private var bump: StreakBump? {
        Self.showsStreakToasts ? streakStore?.pendingBump : nil
    }

    public func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            switch Self.toast(bump: bump, earned: store.lastEarned, onScreenAchievementId: onScreenAchievementId) {
            case .streak(let bump):
                StreakSavedToastView(days: bump.days)
                    .padding(.top, BrandSpacing.sm)
                    .transition(transition)
                    .task(id: bump.id) {
                        celebrate(id: "streak.\(bump.id.uuidString)",
                                  announcement: StreakSavedToastView.spokenText(days: bump.days))
                        try? await Task.sleep(for: Self.streakDisplayDuration(voiceOver: voiceOverEnabled))
                        streakStore?.clearBump(bump)
                    }
            case .achievement(let earned):
                AchievementToastView(achievement: earned)
                    .padding(.top, BrandSpacing.sm)
                    .transition(transition)
                    .task(id: earned.id) {
                        onScreenAchievementId = earned.id
                        celebrate(id: "achievement.\(earned.id)",
                                  announcement: "Achievement unlocked: \(earned.title)")
                        try? await Task.sleep(for: Self.displayDuration(voiceOver: voiceOverEnabled))
                        store.clearLastEarned(earned)
                        if onScreenAchievementId == earned.id { onScreenAchievementId = nil }
                    }
            case nil:
                EmptyView()
            }
        }
        .haptic(.success, trigger: successHaptics)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: store.lastEarned)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: bump)
    }

    /// Which toast a layer shows.
    enum Toast: Equatable {
        case streak(StreakBump)
        case achievement(Achievement)
    }

    /// The day's save goes before a QUEUED achievement, but never cuts off
    /// one already on screen (the first chat's "First conversation" toast
    /// is still up when the reply's save arrives): replacing it would cancel
    /// its timer, which clears it at once, and cut off its announcement.
    static func toast(bump: StreakBump?, earned: Achievement?, onScreenAchievementId: String?) -> Toast? {
        if let earned, earned.id == onScreenAchievementId { return .achievement(earned) }
        if let bump { return .streak(bump) }
        return earned.map(Toast.achievement)
    }

    /// Opacity only under Reduce Motion.
    private var transition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    /// Announce and buzz once per toast, from whichever layer gets there first.
    @MainActor
    private func celebrate(id: String, announcement: String) {
        guard Self.claimOnce(id) else { return }
        successHaptics += 1
        AccessibilityNotification.Announcement(announcement).post()
    }

    /// How long an achievement toast stays: long enough to read, and long
    /// enough for VoiceOver to finish the announcement and let it be found.
    static func displayDuration(voiceOver: Bool) -> Duration {
        voiceOver ? .seconds(8) : .milliseconds(3_200)
    }

    /// The streak toast is one short line, so it goes sooner — except under
    /// VoiceOver, where it stays as long as an achievement's.
    static func streakDisplayDuration(voiceOver: Bool) -> Duration {
        voiceOver ? displayDuration(voiceOver: true) : .milliseconds(2_500)
    }

    /// Toast ids already announced (and buzzed) in this process. The
    /// presenter is attached at up to four layers at once; each sees the
    /// same toast, only the first to claim it speaks.
    @MainActor private static var claimedIds: Set<String> = []

    /// True the first time `id` is claimed, false after.
    @MainActor
    static func claimOnce(_ id: String) -> Bool {
        claimedIds.insert(id).inserted
    }

    /// No streak toasts under `-UITests` (honoured in DEBUG builds only, as
    /// the app's other test hooks are).
    static let showsStreakToasts: Bool = {
        #if DEBUG
        !ProcessInfo.processInfo.arguments.contains("-UITests")
        #else
        true
        #endif
    }()
}

public extension View {
    /// Present achievement-unlocked toasts driven by the shared store.
    func achievementToasts(_ store: AchievementStore) -> some View {
        modifier(AchievementToastPresenter(store: store))
    }
}
