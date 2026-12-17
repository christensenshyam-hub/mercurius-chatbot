import Testing
import SwiftUI
import PersistenceKit
@testable import EngagementFeature

/// PR #107 simulator check: the gallery's grid at accessibility sizes and
/// the locked badge's hint line.
@Suite("Achievements gallery layout")
struct AchievementsGalleryLayoutTests {
    @Test("Standard sizes keep the adaptive grid; accessibility sizes use two columns, then one")
    func columns() {
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            #expect(AchievementsGalleryView.columnCount(for: size) == nil, "\(size)")
        }
        #expect(AchievementsGalleryView.columnCount(for: .accessibility1) == 2)
        #expect(AchievementsGalleryView.columnCount(for: .accessibility2) == 2)
        for size in [DynamicTypeSize.accessibility3, .accessibility4, .accessibility5] {
            #expect(AchievementsGalleryView.columnCount(for: size) == 1, "\(size)")
        }
    }

    @Test("A drawn hint never breaks at a hyphen; the spoken one keeps the plain copy")
    func nonBreakingHyphens() throws {
        let streak = try #require(AchievementCatalog.achievement(id: AchievementCatalog.streak3))
        let drawn = AchievementsGalleryView.displayHint(streak.howToEarn)
        #expect(drawn == "Reach a 3\u{2011}day streak.")
        #expect(!drawn.contains("-"))
        for achievement in AchievementCatalog.all {
            #expect(!AchievementsGalleryView.displayHint(achievement.howToEarn).contains("-"), "\(achievement.id)")
        }
        #expect(AchievementsGalleryView.accessibilityLabel(streak, earned: false)
                == "On a Roll. Locked. Reach a 3-day streak.")
    }

    @Test("Only a locked badge's disc is dimmed, and still visibly")
    func lockedDisc() {
        #expect(AchievementsGalleryView.lockedDiscOpacity > 0.3)
        #expect(AchievementsGalleryView.lockedDiscOpacity < 0.8)
    }
}
