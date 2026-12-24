import SwiftUI
import DesignSystem
import PersistenceKit

/// Achievements earned on a screen with no thread to put them in (a unit
/// check, the lesson player): an `EarnedRow` below the content for a few
/// seconds, the content making room for it. Chats and lessons show theirs in
/// the thread (`MessageListView`).
struct EarnedInset: ViewModifier {
    let store: AchievementStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let duration = Duration.seconds(5)

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let earned = store.lastEarned {
                    EarnedRow(title: earned.title, symbol: earned.symbol, detail: earned.effortDetail)
                        .padding(.horizontal, BrandSpacing.lg)
                        .padding(.vertical, BrandSpacing.sm)
                        .background(BrandColor.background)
                        .transition(.opacity)
                        .task(id: earned.id) {
                            AccessibilityNotification.Announcement("Achievement unlocked: \(earned.title)").post()
                            try? await Task.sleep(for: Self.duration)
                            guard !Task.isCancelled else { return }
                            store.clearLastEarned(earned)
                        }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: store.lastEarned)
    }
}

public extension View {
    func earnedInset(_ store: AchievementStore) -> some View {
        modifier(EarnedInset(store: store))
    }
}
