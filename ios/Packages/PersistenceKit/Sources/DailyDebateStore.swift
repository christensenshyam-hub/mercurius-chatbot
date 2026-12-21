import Foundation
import Observation
import NetworkingKit

/// The device's copy of Daily Debate: the last `/today` answer (so the Home
/// card can show the last state offline, with Play off) and the unsent
/// draft of the round being written (so a force-quit loses no typing).
///
/// The server is always the truth: nothing here decides a tile, a score, a
/// streak or which puzzle is live. "Delete my data" calls `reset()`.
/// `UserDefaults`-backed (injectable for tests and the UI-test suites).
@MainActor
@Observable
public final class DailyDebateStore {
    /// The last `/today` answer that said the feature is on.
    public private(set) var cachedToday: DailyDebateToday?
    /// When it was saved (wall clock; only says how old the copy is).
    public private(set) var cachedAt: Date?

    /// The result screen's reminder ask has been answered ("Remind me", "Not
    /// now", or iOS said no): it isn't asked again. "Delete my data" clears
    /// it, so a fresh start is asked again after its first debate.
    public var reminderOfferAnswered: Bool {
        didSet { defaults.set(reminderOfferAnswered, forKey: Key.reminderOfferAnswered) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Drafts per "puzzle.round", e.g. "14.3".
    @ObservationIgnored private var drafts: [String: String]

    enum Key {
        static let today = "dailyDebate.today"
        static let cachedAt = "dailyDebate.cachedAt"
        static let drafts = "dailyDebate.drafts"
        static let reminderOfferAnswered = "dailyDebate.reminderOfferAnswered"
        static let all = [today, cachedAt, drafts, reminderOfferAnswered]
    }

    /// Drafts older than this many puzzles behind the newest are dropped.
    static let draftWindow = 2

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Key.today),
           let today = try? JSONDecoder().decode(DailyDebateToday.self, from: data) {
            cachedToday = today
        } else {
            cachedToday = nil
        }
        cachedAt = defaults.object(forKey: Key.cachedAt) as? Date
        drafts = (defaults.dictionary(forKey: Key.drafts) as? [String: String]) ?? [:]
        reminderOfferAnswered = defaults.bool(forKey: Key.reminderOfferAnswered)
    }

    /// Keep `today` as the last known state. A "switched off" answer clears
    /// the copy instead, so an offline card never shows a feature the
    /// server has turned off.
    public func save(_ today: DailyDebateToday, now: Date = Date()) {
        guard today.enabled else {
            clearCache()
            return
        }
        guard let data = try? JSONEncoder().encode(today) else { return }
        cachedToday = today
        cachedAt = now
        defaults.set(data, forKey: Key.today)
        defaults.set(now, forKey: Key.cachedAt)
    }

    // MARK: - Drafts

    public func draft(puzzle: Int, round: Int) -> String {
        drafts[Self.draftKey(puzzle, round)] ?? ""
    }

    /// Keep the unsent text of one round. Empty text removes it. Drafts of
    /// puzzles well behind this one go, so the dictionary stays tiny.
    public func setDraft(_ text: String, puzzle: Int, round: Int) {
        let key = Self.draftKey(puzzle, round)
        if text.isEmpty {
            drafts.removeValue(forKey: key)
        } else {
            drafts[key] = text
        }
        drafts = drafts.filter { entry in
            guard let number = Int(entry.key.split(separator: ".").first ?? "") else { return false }
            return number > puzzle - Self.draftWindow
        }
        defaults.set(drafts, forKey: Key.drafts)
    }

    public func clearDraft(puzzle: Int, round: Int) {
        setDraft("", puzzle: puzzle, round: round)
    }

    static func draftKey(_ puzzle: Int, _ round: Int) -> String { "\(puzzle).\(round)" }

    // MARK: - Under 13

    /// Under 13 found mid-debate (founder decision D9): forget what the
    /// device holds of that debate's messages, as the server deletes them.
    /// Every draft of the puzzle goes, and the cached attempt keeps its
    /// tiles (no text) with an empty transcript, as `/today` now answers.
    public func forgetTranscript(puzzle: Int) {
        drafts = drafts.filter { !$0.key.hasPrefix("\(puzzle).") }
        defaults.set(drafts, forKey: Key.drafts)
        guard var today = cachedToday, var attempt = today.attempt, attempt.puzzleNumber == puzzle,
              !attempt.rounds.isEmpty else { return }
        attempt.rounds = []
        today.attempt = attempt
        save(today, now: cachedAt ?? Date())
    }

    // MARK: - Reset

    /// "Delete my data": forget the cached state, every draft and the
    /// answer to the reminder ask.
    public func reset() {
        clearCache()
        drafts = [:]
        defaults.removeObject(forKey: Key.drafts)
        reminderOfferAnswered = false
        defaults.removeObject(forKey: Key.reminderOfferAnswered)
    }

    private func clearCache() {
        cachedToday = nil
        cachedAt = nil
        defaults.removeObject(forKey: Key.today)
        defaults.removeObject(forKey: Key.cachedAt)
    }
}
