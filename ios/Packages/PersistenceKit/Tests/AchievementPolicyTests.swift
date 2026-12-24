import Foundation
import Testing
@testable import PersistenceKit

@Suite("Achievement policy (effort rewards)")
struct AchievementPolicyTests {
    @Test("With effort rewards on, message counts, modes, streaks, chat quizzes and unit tests earn nothing")
    func olderOnesRetired() {
        let named = ["first_conversation", "deep_diver", "debater", "explorer", "streak_3", "streak_7", "streak_14",
                     "quiz_master", "unit_master"]
        #expect(Set(named).isSubset(of: AchievementCatalog.all.map(\.id)))
        for id in AchievementCatalog.all.map(\.id) {
            #expect(!AchievementPolicy.canEarn(id, effortRewards: true), "\(id)")
            #expect(AchievementPolicy.canEarn(id, effortRewards: false), "\(id)")
        }
        #expect(!AchievementPolicy.canEarn("made_up", effortRewards: false))
    }

    @Test("A retired one already earned stays under Earlier; one never earned is not shown")
    func earlier() {
        let earned: Set<String> = ["first_conversation", "streak_3", "quiz_master"]
        let gallery = AchievementPolicy.gallery(earned: earned, effortRewards: true)
        #expect(gallery.current.isEmpty)
        #expect(Set(gallery.earlier.map(\.id)) == earned)
        #expect(gallery.earlier == AchievementCatalog.all.filter { earned.contains($0.id) }, "in catalog order")
    }

    @Test("Flag off: the gallery is the old one")
    func flagOff() {
        let gallery = AchievementPolicy.gallery(earned: ["deep_diver"], effortRewards: false)
        #expect(gallery.current == AchievementCatalog.all)
        #expect(gallery.earlier.isEmpty)
    }

    @MainActor
    @Test("The store refuses a retired one, whoever asks; with the flags off it awards as before")
    func storeAwards() {
        let name = "achievementpolicy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AchievementStore(defaults: defaults)
        store.effortRewards = true
        store.studyDays = true
        for achievement in AchievementCatalog.all { #expect(!store.award(achievement.id)) }
        #expect(store.gallery == .empty)
        #expect(store.lastEarned == nil)
        store.effortRewards = false
        #expect(!store.award(AchievementCatalog.streak3), "study days have no run of days")
        #expect(!store.gallery.current.contains { $0.id == AchievementCatalog.streak3 })
        store.studyDays = false
        #expect(store.award(AchievementCatalog.streak3))
        #expect(store.award(AchievementCatalog.deepDiver))
        store.effortRewards = true
        #expect(Set(store.gallery.earlier.map(\.id)) == [AchievementCatalog.streak3, AchievementCatalog.deepDiver])
    }

    @MainActor
    @Test("The store still loads every achievement a student earned before")
    func storeKeepsThem() {
        let name = "achievementpolicy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["first_conversation", "deep_diver"], forKey: "engagement.achievements.earned")
        #expect(AchievementStore(defaults: defaults).earned == ["first_conversation", "deep_diver"])
    }
}
