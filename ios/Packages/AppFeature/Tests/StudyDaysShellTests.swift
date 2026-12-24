import Foundation
import Testing
@testable import AppFeature
import CurriculumFeature
import EngagementFeature
import NetworkingKit
import PersistenceKit
import SettingsFeature
@testable import StudyFeature

/// R2 fixes, section 8 items 3 to 6, as the app wires them: study days in
/// place of the streak everywhere, and today's screens with the flag off.
@Suite("Study days in the shell")
@MainActor
struct StudyDaysShellTests {
    private func stores(_ overrides: [R2Flag: Bool] = [:]) -> (StreakStore, AchievementStore) {
        let streaks = StreakStore(defaults: freshDefaults("studydays.streak"))
        let achievements = AchievementStore(defaults: freshDefaults("studydays.achievements"))
        AppEnvironment.apply(R2Flags(overrides), to: streaks, achievements)
        return (streaks, achievements)
    }

    @Test("Every flag of section 8 is on by default")
    func defaults() {
        let flags = AppEnvironment(environment: .local, chatStore: nil).r2Flags
        for flag in [R2Flag.commitFirst, .yourTurnDefault, .effortRewards, .studyDays] { #expect(flags.isOn(flag)) }
    }

    @Test("With study days the server's streak is kept but shown, warned about and rewarded nowhere")
    func noStreak() {
        let (streaks, achievements) = stores()
        streaks.update(streak: 7)
        #expect(streaks.current == 7, "shipped clients and a rollback still have it")
        #expect(streaks.displayed == 0)
        #expect(!streaks.isCurrentAlive)
        #expect(!streaks.isCurrentFresh)
        #expect(streaks.endedStreak() == nil)
        for id in AchievementCatalog.streakMilestones(for: 7) { #expect(!achievements.award(id)) }
        let atRisk = AppShellView.streakEndsTonight(
            streak: streaks.displayed, isFresh: streaks.isCurrentAlive, confirmedToday: false,
            streakDay: streaks.lastConfirmedDay)
        #expect(!atRisk)
    }

    @Test("Flag off: the streak and its achievements are as before")
    func flagOff() {
        let (streaks, achievements) = stores([.studyDays: false, .effortRewards: false])
        streaks.update(streak: 7)
        #expect(streaks.displayed == 7)
        #expect(streaks.isCurrentAlive)
        #expect(achievements.award(AchievementCatalog.streak3))
        #expect(achievements.award(AchievementCatalog.firstConversation))
    }

    @Test("What practice over the chat earned is a row there; a clear takes the waiting row, and a message count has none")
    func rows() {
        let (_, achievements) = stores()
        #expect(!achievements.award(AchievementCatalog.firstConversation))
        #expect(!achievements.award("deep_diver"))
        #expect(achievements.pendingToasts.isEmpty)
        let earned = EffortAchievement(kind: .keptSkill, skillId: UUID(), at: Date(timeIntervalSince1970: 0), days: 8)
        EffortRows.update(achievements, justEarned: [earned], isShown: false)
        #expect(achievements.pendingToasts.isEmpty, "earned away from the chat: on Progress only")
        EffortRows.update(achievements, justEarned: [earned], isShown: true)
        EffortRows.update(achievements, justEarned: [earned], isShown: true)
        #expect(achievements.pendingToasts.map(\.effortDetail) == ["You still had this after 8 days."])
        #expect(achievements.earnedCount == 0, "the learning loop keeps it")
        EffortRows.update(achievements, justEarned: [], isShown: true)
        #expect(achievements.pendingToasts.isEmpty)
    }

    @Test("Home says the study days under the week's lessons, on the Deep dive only")
    func home() {
        let progress = CurriculumProgressStore(preferences: InMemoryPreferenceStore())
        let line = "2 study days this week. Your goal is 3."
        let deep = HomeState.build(streak: 0, progress: progress, studyDaysLine: line)
        #expect(deep.studyDaysLine == line)
        #expect(!deep.greeting(hour: 9).lowercased().contains("streak"))
        #expect(HomeState.build(streak: 0, progress: progress, track: .basics, studyDaysLine: line).studyDaysLine == nil)
    }

    @Test("Delete my data empties the study days and their goal")
    func erase() {
        let env = AppEnvironment(environment: .local, chatStore: InMemoryChatStore())
        env.studyLoop.setGoal(6)
        #expect(env.studyBank.loop === env.studyLoop)
        env.localDataEraser.erase()
        #expect(env.studyLoop.isEmpty)
        #expect(env.studyLoop.goal == StudyDays.defaultGoal)
    }
}
