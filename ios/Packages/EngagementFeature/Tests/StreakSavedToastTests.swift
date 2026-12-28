import Testing
import Foundation
import PersistenceKit
@testable import EngagementFeature

/// The day's streak save: the toast's words, how long the toasts stay, the
/// once-per-toast announcement, and the Progress hero once today is saved.
struct StreakSavedToastTests {

    @Test("Toast copy: Day 1 starts the streak, later days are saved")
    func toastCopy() {
        #expect(StreakSavedToastView.text(days: 1) == "Day 1 · your streak starts today")
        #expect(StreakSavedToastView.text(days: 2) == "Day 2 · today's saved")
        #expect(StreakSavedToastView.text(days: 14) == "Day 14 · today's saved")
        #expect(StreakSavedToastView.spokenText(days: 1) == "Day 1, your streak starts today")
        #expect(StreakSavedToastView.spokenText(days: 9) == "Day 9, today's saved")
    }

    @Test("No pressure and no broken-streak wording")
    func calmCopy() {
        for days in [1, 2, 7, 30] {
            let text = StreakSavedToastView.text(days: days).lowercased()
            for word in ["lose", "lost", "broke", "keep it alive", "don't", "!"] {
                #expect(!text.contains(word))
            }
        }
    }

    @Test("Toasts stay 3.2 s (2.5 s for the streak), 8 s under VoiceOver")
    func displayDurations() {
        #expect(AchievementToastPresenter.displayDuration(voiceOver: false) == .milliseconds(3_200))
        #expect(AchievementToastPresenter.displayDuration(voiceOver: true) == .seconds(8))
        #expect(AchievementToastPresenter.streakDisplayDuration(voiceOver: false) == .milliseconds(2_500))
        #expect(AchievementToastPresenter.streakDisplayDuration(voiceOver: true) == .seconds(8))
    }

    @Test("Each toast is claimed once, however many layers present it")
    @MainActor
    func claimOnce() {
        let id = "achievement.test-\(UUID().uuidString)"
        let other = "streak.\(UUID().uuidString)"
        // The shell's presenter and a cover's presenter both see the toast.
        #expect(AchievementToastPresenter.claimOnce(id))
        #expect(!AchievementToastPresenter.claimOnce(id))
        #expect(AchievementToastPresenter.claimOnce(other))
        #expect(!AchievementToastPresenter.claimOnce(other))
    }

    @Test("The save goes before a queued achievement, never over one on screen")
    func toastOrder() throws {
        let first = try #require(AchievementCatalog.achievement(id: AchievementCatalog.firstConversation))
        let bump = StreakBump(days: 1)
        typealias P = AchievementToastPresenter
        // Queued (not yet shown) achievement: the save reads first.
        #expect(P.toast(bump: bump, earned: first, onScreenAchievementId: nil) == .streak(bump))
        // The first chat's badge is already up when the reply's save lands: it stays.
        #expect(P.toast(bump: bump, earned: first, onScreenAchievementId: first.id) == .achievement(first))
        // A stale on-screen id doesn't hold back the save.
        #expect(P.toast(bump: bump, earned: first, onScreenAchievementId: "other") == .streak(bump))
        #expect(P.toast(bump: nil, earned: first, onScreenAchievementId: nil) == .achievement(first))
        #expect(P.toast(bump: bump, earned: nil, onScreenAchievementId: nil) == .streak(bump))
        #expect(P.toast(bump: nil, earned: nil, onScreenAchievementId: first.id) == nil)
    }

    @Test("Streak toasts show outside UI tests")
    func showsOutsideUITests() {
        #expect(AchievementToastPresenter.showsStreakToasts
                == !ProcessInfo.processInfo.arguments.contains("-UITests"))
    }

    @Test("Progress hero: once today is saved it stops asking")
    func heroSavedToday() {
        #expect(StreakDisplay(count: 1, savedToday: true).heroMessage == "Today's saved. See you tomorrow.")
        #expect(StreakDisplay(count: 6, savedToday: true).heroMessage == "Today's saved. See you tomorrow.")
        // Not yet saved today: as before.
        #expect(StreakDisplay(count: 1, savedToday: false).heroMessage
                == "You're on the board. Come back tomorrow to keep it going.")
        #expect(StreakDisplay(count: 6).heroMessage == "Keep it alive — one conversation a day.")
        // No streak: the invitation, whatever the flag says.
        #expect(StreakDisplay(count: 0, savedToday: true).heroMessage == StreakDisplay.startMessage)
    }
}
