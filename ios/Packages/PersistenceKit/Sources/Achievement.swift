import Foundation

/// A single earnable badge. Purely descriptive metadata — whether it's *earned*
/// lives in `AchievementStore`. `symbol` is an SF Symbol name.
public struct Achievement: Identifiable, Equatable, Sendable, Hashable {
    public let id: String
    public let title: String
    /// What it was earned for, in the past tense ("Reached a 3-day
    /// learning streak.").
    public let detail: String
    /// How to earn it, shown under a locked badge ("Reach a 3-day streak.").
    public let howToEarn: String
    public let symbol: String

    public init(id: String, title: String, detail: String, howToEarn: String? = nil, symbol: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.howToEarn = howToEarn ?? detail
        self.symbol = symbol
    }

    /// The ids of the effort achievements (`EffortAchievement` in
    /// StudyFeature) start with this. They are not in the catalog.
    public static let effortPrefix = "effort."

    /// What an effort achievement says happened. Nil for the older ones.
    public var effortDetail: String? { id.hasPrefix(Self.effortPrefix) ? detail : nil }
}

/// The fixed catalog of achievements + the stable string ids used to award them.
/// Ids are referenced from the award call sites (ChatViewModel, QuizViewModel,
/// CurriculumFeature) so there's a single source of truth and no stringly-typed
/// drift. Mirrors (a subset of) the web widget's badge set.
public enum AchievementCatalog {
    public static let firstConversation = "first_conversation"
    public static let debater = "debater"
    public static let quizMaster = "quiz_master"
    public static let explorer = "explorer"
    public static let unitMaster = "unit_master"
    public static let deepDiver = "deep_diver"
    public static let streak3 = "streak_3"
    public static let streak7 = "streak_7"
    public static let streak14 = "streak_14"

    /// Display order = catalog order.
    public static let all: [Achievement] = [
        Achievement(id: firstConversation, title: "First Steps",
                    detail: "Started your first conversation with Mercurius.",
                    howToEarn: "Start a chat with Merc.", symbol: "bubble.left.fill"),
        Achievement(id: debater, title: "Debater",
                    detail: "Stepped into Debate Mode and argued your side.",
                    howToEarn: "Argue your side in Debate mode.", symbol: "person.2.fill"),
        Achievement(id: quizMaster, title: "Quiz Master",
                    detail: "Scored 3 or more on a comprehension quiz.",
                    howToEarn: "Score 3 or more on a quiz.", symbol: "checkmark.seal.fill"),
        Achievement(id: explorer, title: "Explorer",
                    detail: "Started a structured curriculum lesson.",
                    howToEarn: "Start a lesson.", symbol: "map.fill"),
        Achievement(id: unitMaster, title: "Unit Master",
                    detail: "Passed a cumulative unit test — quiz and written defense.",
                    howToEarn: "Pass a unit test.", symbol: "rosette"),
        Achievement(id: deepDiver, title: "Deep Diver",
                    detail: "Sent 20 messages in a single conversation.",
                    howToEarn: "Send 20 messages in one chat.", symbol: "arrow.down.circle.fill"),
        Achievement(id: streak3, title: "On a Roll",
                    detail: "Reached a 3-day learning streak.",
                    howToEarn: "Reach a 3-day streak.", symbol: "flame.fill"),
        Achievement(id: streak7, title: "Weekly Scholar",
                    detail: "Reached a 7-day learning streak.",
                    howToEarn: "Reach a 7-day streak.", symbol: "flame.fill"),
        Achievement(id: streak14, title: "Committed",
                    detail: "Reached a 14-day learning streak.",
                    howToEarn: "Reach a 14-day streak.", symbol: "flame.fill"),
    ]

    /// Look up the metadata for an id (nil if unknown).
    public static func achievement(id: String) -> Achievement? {
        all.first { $0.id == id }
    }

    /// The streak-milestone ids earned at or below `streak`. Awarding is
    /// idempotent (the store de-dupes), so it's safe to call every chat.
    public static func streakMilestones(for streak: Int) -> [String] {
        var ids: [String] = []
        if streak >= 3 { ids.append(streak3) }
        if streak >= 7 { ids.append(streak7) }
        if streak >= 14 { ids.append(streak14) }
        return ids
    }
}
