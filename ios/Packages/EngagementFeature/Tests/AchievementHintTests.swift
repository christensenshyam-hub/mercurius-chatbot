import Testing
import PersistenceKit
@testable import EngagementFeature

/// Retention audit 2026-12-16, finding 22: how to earn a locked achievement
/// is shown on the badge, not only read by VoiceOver.
@Suite("Achievement earn hints")
struct AchievementHintTests {
    @Test("Every achievement says how to earn it, short and in the imperative")
    func everyBadgeHasAHint() {
        for achievement in AchievementCatalog.all {
            #expect(!achievement.howToEarn.isEmpty, "\(achievement.id)")
            #expect(achievement.howToEarn != achievement.detail, "\(achievement.id) repeats its past-tense detail")
            #expect(achievement.howToEarn.hasSuffix("."), "\(achievement.id)")
            #expect(achievement.howToEarn.count <= 40, "\(achievement.id) is too long for a badge: \(achievement.howToEarn)")
        }
        #expect(AchievementCatalog.achievement(id: AchievementCatalog.streak3)?.howToEarn == "Reach a 3-day streak.")
    }

    @Test("VoiceOver reads how to earn a locked badge and what an earned one was for")
    func labels() throws {
        let streak = try #require(AchievementCatalog.achievement(id: AchievementCatalog.streak7))
        #expect(AchievementsGalleryView.accessibilityLabel(streak, earned: false)
                == "Weekly Scholar. Locked. Reach a 7-day streak.")
        #expect(AchievementsGalleryView.accessibilityLabel(streak, earned: true)
                == "Weekly Scholar. Earned. Reached a 7-day learning streak.")
    }

    @Test("An achievement made without a hint falls back to its detail")
    func fallback() {
        let custom = Achievement(id: "x", title: "X", detail: "Did a thing.", symbol: "star")
        #expect(custom.howToEarn == "Did a thing.")
    }
}
