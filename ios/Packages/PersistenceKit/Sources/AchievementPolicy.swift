import Foundation

/// Which of the older achievements can still be earned when effort rewards
/// are on (R2 fixes, section 8 item 3), and where the rest are shown.
///
/// None can. What counts now is a problem answered alone, a due review done
/// or a skill kept after seven days (`EffortAchievement` in StudyFeature). A
/// message count, an opened mode, a started lesson or a streak shows none of
/// these. Nor do the quiz (as many new ones as you like, on the open chat) or
/// the unit test (it can be retaken). A unit's own mastered mark and the
/// certificate don't depend on these badges and stay.
///
/// Nothing earned is taken away. A retired achievement the student already
/// has stays in a quiet "Earlier" list; one they don't have is not shown at
/// all, so nobody sees a badge that can't be earned.
public enum AchievementPolicy {
    public static let keptIds: Set<String> = []

    /// Those for a run of days. With study days there is no such run, so
    /// these stop even while the other older ones go on.
    static let streakIds: Set<String> = [AchievementCatalog.streak3, AchievementCatalog.streak7,
                                         AchievementCatalog.streak14]

    public static let earlierTitle = "Earlier"

    /// `AchievementStore.award` asks this.
    public static func canEarn(_ id: String, effortRewards: Bool, studyDays: Bool = false) -> Bool {
        guard AchievementCatalog.achievement(id: id) != nil else { return false }
        if studyDays, streakIds.contains(id) { return false }
        return !effortRewards || keptIds.contains(id)
    }

    public struct Gallery: Equatable, Sendable {
        /// Earned or still to earn, in catalog order.
        public let current: [Achievement]
        /// Retired ones the student already earned, in catalog order.
        public let earlier: [Achievement]

        public static let empty = Gallery(current: [], earlier: [])
    }

    public static func gallery(earned: Set<String>, effortRewards: Bool, studyDays: Bool = false) -> Gallery {
        func canEarn(_ achievement: Achievement) -> Bool {
            self.canEarn(achievement.id, effortRewards: effortRewards, studyDays: studyDays)
        }
        let current = AchievementCatalog.all.filter(canEarn)
        let earlier = AchievementCatalog.all.filter { !canEarn($0) && earned.contains($0.id) }
        return Gallery(current: current, earlier: earlier)
    }
}
