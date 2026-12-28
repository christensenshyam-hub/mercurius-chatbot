import Foundation
import Observation

/// Tracks which achievements the student has earned. Client-side only (mirrors
/// the web widget's localStorage model) — there's no server endpoint for these.
///
/// `award(_:)` is idempotent and returns `true` **only on first earn**, which the
/// UI uses to decide whether to pop the "Achievement unlocked" toast. `@Observable`
/// so the gallery updates live; `UserDefaults`-backed (injectable for tests).
@MainActor
@Observable
public final class AchievementStore {
    /// The set of earned achievement ids.
    public private(set) var earned: Set<String>

    /// Newly earned achievements whose toast hasn't shown yet, oldest first.
    /// A single "last earned" slot would lose toasts when two achievements land
    /// in the same tick (e.g. streak 3 + streak 7 newly awarded together after
    /// a reinstall) — the queue shows each in turn instead.
    public private(set) var pendingToasts: [Achievement] = []

    /// The achievement whose toast should show now (head of the queue). The
    /// presenter observes this and calls `clearLastEarned(_:)` after showing it,
    /// which reveals the next queued achievement, if any.
    public var lastEarned: Achievement? { pendingToasts.first }

    /// `R2Flag.effortRewards`: the older achievements can't be earned any
    /// more (`AchievementPolicy`). Here, so no caller can forget to ask.
    @ObservationIgnored public var effortRewards = false
    /// `R2Flag.studyDays`: nor can the ones for a streak.
    @ObservationIgnored public var studyDays = false

    /// What the Progress screen shows of these.
    public var gallery: AchievementPolicy.Gallery {
        AchievementPolicy.gallery(earned: earned, effortRewards: effortRewards, studyDays: studyDays)
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key = "engagement.achievements.earned"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Ids of badges since retired from the catalog stay in older installs'
        // defaults; counting them would let the gallery read "10 / 9".
        self.earned = Set(defaults.stringArray(forKey: key) ?? [])
            .filter { AchievementCatalog.achievement(id: $0) != nil }
    }

    /// Earn an achievement. Returns `true` only if it was newly earned (so the
    /// caller can show a one-time toast); `false` if already held or unknown id.
    @discardableResult
    public func award(_ id: String) -> Bool {
        guard AchievementPolicy.canEarn(id, effortRewards: effortRewards, studyDays: studyDays),
              let achievement = AchievementCatalog.achievement(id: id) else { return false }
        guard !earned.contains(id) else { return false }
        earned.insert(id)
        defaults.set(Array(earned), forKey: key)
        pendingToasts.append(achievement)
        return true
    }

    /// Show an effort achievement the way the others are shown. The learning
    /// loop keeps it; here it only waits for its row.
    public func show(_ achievement: Achievement) {
        guard achievement.effortDetail != nil, !pendingToasts.contains(where: { $0.id == achievement.id }) else { return }
        pendingToasts.append(achievement)
    }

    /// The learning loop was cleared: nothing of it waits to be shown.
    public func hideEffort() {
        guard pendingToasts.contains(where: { $0.effortDetail != nil }) else { return }
        pendingToasts.removeAll { $0.effortDetail != nil }
    }

    /// Dequeue `achievement`'s toast once it has shown. Head-guarded: the
    /// presenter is attached to more than one presentation layer (shell +
    /// full-screen covers), so a duplicate clear for the same achievement must
    /// be a no-op rather than also swallowing the next queued toast.
    public func clearLastEarned(_ achievement: Achievement) {
        guard pendingToasts.first?.id == achievement.id else { return }
        pendingToasts.removeFirst()
    }

    /// The thread's rows were seen and the chat has moved on: they go
    /// together.
    public func clearEarned(ids: Set<String>) {
        guard pendingToasts.contains(where: { ids.contains($0.id) }) else { return }
        pendingToasts.removeAll { ids.contains($0.id) }
    }

    public func has(_ id: String) -> Bool { earned.contains(id) }

    public var earnedCount: Int { earned.count }

    /// Clear all earned achievements (used by "Start Over").
    public func reset() {
        earned = []
        pendingToasts = []
        defaults.removeObject(forKey: key)
    }
}
