import Foundation
import NetworkingKit
import DesignSystem

/// Every line Daily Debate's screens say that the server doesn't. The
/// server's own copy (resting, the privacy and under-13 notices, crisis,
/// the round limit, the coaching lines) is shown verbatim, never rewritten.
enum DailyDebateCopy {
    static let name = "Daily Debate"
    /// The Curriculum header's spelled-out entry on Basics (a toolbar shows
    /// a Label's icon alone).
    static let entryShort = "Debate"
    static let entryHint = "Opens today's debate"

    static func numbered(_ number: Int) -> String { "Daily Debate #\(number)" }
    static func rematchLabel(of original: Int?) -> String {
        original.map { "Rematch of #\($0)" } ?? "Rematch"
    }

    // Home card
    static let play = "Play"
    static let resume = "Resume"
    static func finish(_ number: Int) -> String { "Finish #\(number)" }
    static func playToday(_ number: Int) -> String { "Play #\(number)" }
    static let finishEarlierDetail = "You left this one unfinished. Starting today's debate closes it."
    static let resultHint = "Opens your result"
    static func eyebrow(_ number: Int, rematch: Bool) -> String {
        rematch ? "\(numbered(number)) · Rematch" : numbered(number)
    }
    static let loading = "Loading today's debate…"
    static let loadFailed = "Couldn't load today's debate."
    static let tryAgain = "Try again"
    static let restarting = "Merc's back in a moment."
    static let offline = "You're offline. Reconnect to play."
    static let comeBackTomorrow = "Come back tomorrow for the next debate."
    static let restingFallback = "Merc's resting, back soon."

    /// Who argues the other side: Mars, where he is on the screen. The Mac
    /// still draws Merc.
    #if os(iOS)
    static let opponent = CastMember.mars.name
    #else
    static let opponent = CastMember.merc.name
    #endif

    // Picking a side
    static let pickSidePrompt = "Which side are you on?"
    static let pickSideDetail = "\(opponent) argues the other side. Five rounds, one try, about four minutes."
    static func sideButton(_ side: DailyDebateSide) -> String { side == .for ? "For" : "Against" }
    static func sideHint(_ side: DailyDebateSide) -> String {
        side == .for ? "Argue for the motion. \(opponent) argues against it."
            : "Argue against the motion. \(opponent) argues for it."
    }
    static func sidesLine(student: DailyDebateSide) -> String {
        "You: \(sideButton(student)) · \(opponent): \(sideButton(student.other))"
    }

    // Rounds
    static func roundLabel(_ round: Int) -> String { "Round \(round) of \(DailyDebateRules.rounds)" }
    static let composerPlaceholder = "Make your point…"
    static let composerHint = "One or two sentences. Answer \(opponent)'s last point."
    static let send = "Send"
    static let sendHint = "Sends your argument. \(opponent) scores it and argues back."
    static let thinking = "\(opponent) is thinking…"
    static let slow = "Still thinking. On a slow connection this can take a little while. Your argument is safe."
    static let seeScore = "See your score"
    static let retry = "Retry"
    static let dismiss = "Dismiss"
    static func counter(_ used: Int, of limit: Int) -> String { "\(used)/\(limit)" }
    static func counterSpoken(_ used: Int, of limit: Int) -> String { "\(used) of \(limit) characters" }
    /// VoiceOver, when a round's tile lands.
    static func roundScoredAnnouncement(round: Int, tile: String, reason: String, finished: Bool) -> String {
        var line = "\(roundLabel(round)): \(tile). \(reason)"
        if finished { line += " \(debateFinished)" }
        return line
    }
    static let debateFinished = "Debate finished. See your score."
    static let youSpeaker = "You"

    // Result
    static let didWell = "What you did well"
    static let tryTomorrow = "Try tomorrow"
    static func score(_ score: Int) -> String { "\(score)/100" }
    static func scoreSpoken(_ score: Int) -> String { "Score \(score) out of 100" }
    static func streak(_ days: Int) -> String { days == 1 ? "1 day streak" : "\(days) day streak" }
    static let nextDebate = "Next debate in"
    static let nextDebateSoon = "Next debate at midnight"
    static let share = "Share"
    static let copy = "Copy"
    static let copied = "Copied"
    static let stats = "Stats"
    static let readDebate = "Read the debate again"
    static let backToResult = "Back to your score"
    static let close = "Close"
    static let crisisClose = "Back to the debate"

    // Reporting a line of Merc's (the chat's words)
    static let report = "Report response"
    static func reportAction(_ reason: ReportReason) -> String { "\(report): \(reason.title)" }
    static let reported = "Reported"
    static let reportThanks = "Thanks. We'll review this response."
    static let reportNotSent = "Couldn't send report"
    static let reportUnavailable = "Reporting isn't available right now."
    static let reportFailed = "Couldn't send report. Try again."
    static let ok = "OK"

    // Mac (Today's card, the game in the detail column)
    static let macResultHelp = "See your result"
    /// The card's buttons' tooltips, by what each opens.
    static let macOpenTodayHelp = "Open today's debate"
    static func macFinishHelp(_ number: Int) -> String { "Finish Daily Debate #\(number)" }
    static func macPlayTodayHelp(_ number: Int) -> String { "Play Daily Debate #\(number) instead" }
    static let macRetryHelp = "Load today's debate again (⌘5)"
    static let macDone = "Done"
    /// The way back's tooltip: Escape takes it too, unless a round is on its
    /// way to Merc.
    static func macDoneHelp(escapeLeaves: Bool) -> String {
        escapeLeaves ? "Done: back to Today (Esc)" : "Done: back to Today"
    }
    static let macDoneSpoken = "Done. Back to Today."
    static let macComposerKeys = "Return sends. Option-Return starts a new line."
    static let macSideKeys = "Use the arrow keys to pick a side, then press Return."

    // Stats
    static let statsTitle = "Daily Debate stats"
    static let played = "Played"
    static let average = "Average"
    static let currentStreak = "Streak"
    static let bestStreak = "Best streak"
    static let tileMix = "Tile mix"
    /// "Green, strong: 3 rounds".
    static func tileMixSpoken(_ tile: DailyDebateTile, count: Int) -> String {
        let name = DebateTilePalette.spokenName(tile.kind)
        let spoken = name.prefix(1).uppercased() + name.dropFirst()
        return "\(spoken): \(count == 1 ? "1 round" : "\(count) rounds")"
    }
    static let statsFootnote = "Daily Debate keeps its own streak, separate from your learning streak."

    static func tileName(_ tile: DailyDebateTile) -> String {
        switch tile {
        case .green: "Green"
        case .yellow: "Yellow"
        case .gray: "Gray"
        }
    }
}

extension DailyDebateTile {
    /// The design system's fixed-colour tile.
    var kind: DebateTileKind {
        switch self {
        case .green: .green
        case .yellow: .yellow
        case .gray: .gray
        }
    }
}

extension Array where Element == DailyDebateTile {
    var kinds: [DebateTileKind] { map(\.kind) }
}
