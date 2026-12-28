import PersistenceKit
import StudyFeature
import SwiftUI

/// An effort achievement earned in practice over the chat is a row at the end
/// of that chat, where the older ones are. One earned anywhere else is on
/// Progress only: it has nothing to do with whatever chat comes next.
struct EffortRows: ViewModifier {
    let loop: StudyLoopStore
    let achievements: AchievementStore
    /// The chat is the open tab, and effort rewards are on.
    let isShown: Bool

    func body(content: Content) -> some View {
        content.onChange(of: loop.justEarned) { _, new in
            Self.update(achievements, justEarned: new, isShown: isShown)
        }
    }

    static func update(_ achievements: AchievementStore, justEarned: [EffortAchievement], isShown: Bool) {
        // "Clear saved topics" and "Delete my data" take a waiting row too.
        if justEarned.isEmpty { return achievements.hideEffort() }
        guard isShown else { return }
        for earned in justEarned { achievements.show(earned.row) }
    }
}
