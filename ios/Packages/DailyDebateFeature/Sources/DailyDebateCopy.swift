import Foundation
import NetworkingKit
import DesignSystem

/// Every line Daily Debate's screens say that the server doesn't: the
/// website's words (its `marketing/debate.js`), so the two read the same. The
/// server's own copy (resting, the privacy and under-13 notices, crisis,
/// the round limit, the coaching lines) is shown verbatim, never rewritten.
enum DailyDebateCopy {
    static let name = "Daily Debate"
    /// The Curriculum header's spelled-out entry on Basics (a toolbar shows
    /// a Label's icon alone).
    static let entryShort = "Debate"
    static let entryHint = "Opens today's debate"

    static func numbered(_ number: Int) -> String { "Daily Debate #\(number)" }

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
    static let restarting = "Mars is back in a moment."
    static let offline = "You're offline. Reconnect to play."
    static let comeBackTomorrow = "Come back tomorrow for the next debate."
    static let restingFallback = "Mars is resting, back soon."

    /// Who argues the other side.
    static let opponent = CastMember.mars.name

    // The line under the title, before a debate
    static let introNumbered = "Five rounds against \(opponent)."
    static let intro = "One topic a day. Five rounds against \(opponent)."
    static func introLine(_ puzzle: DailyDebatePuzzle?) -> String {
        guard let puzzle else { return intro }
        guard puzzle.rematch, let original = puzzle.rematchOf else { return introNumbered }
        return "Rematch of #\(original)"
    }
    static let loadingSlow = "Still loading. Your connection might be slow."

    // Picking a side
    static let topicEyebrow = "Today's topic"
    static func rematchEyebrow(of original: Int?) -> String {
        original.map { "Rematch of \(numbered($0))" } ?? topicEyebrow
    }
    static let pickSidePrompt = "Pick your side. \(opponent) argues the other one."
    static let pickSideDetail = "One try a day: once you start, your side is locked in."
    static func sideButton(_ side: DailyDebateSide) -> String { side == .for ? "For" : "Against" }
    static func sideMeaning(_ side: DailyDebateSide) -> String { side == .for ? "I agree" : "I disagree" }
    static func sideHint(_ side: DailyDebateSide) -> String {
        side == .for ? "Argue for the motion. \(opponent) argues against it."
            : "Argue against the motion. \(opponent) argues for it."
    }
    static func sidePicked(_ side: DailyDebateSide) -> String {
        "You picked \(sideButton(side)). \(opponent) argues \(sideButton(side.other))."
    }
    static func sidesLine(student: DailyDebateSide) -> String {
        "You: \(sideButton(student)) · \(opponent): \(sideButton(student.other))"
    }
    static let start = "Start the debate"
    static let starting = "Starting…"

    // An earlier debate, left open
    /// A title that ends its own sentence needs no second full stop.
    static func unfinished(_ number: Int, title: String?) -> String {
        guard let title else { return "You didn't finish \(numbered(number))." }
        let ends = title.last.map { ".?!".contains($0) } ?? false
        return "You didn't finish \(numbered(number)): “\(title)”\(ends ? "" : ".")"
    }
    static let startingClosesIt = "Starting today's debate closes it."

    // Rounds
    static func roundLabel(_ round: Int) -> String { "Round \(round) of \(DailyDebateRules.rounds)" }
    static func composerLabel(_ round: Int) -> String { "\(roundLabel(round)): your argument" }
    static let composerHint = "One or two sentences works best."
    static let send = "Send argument"
    static let sendHint = "\(opponent) scores it and argues back."
    static let thinking = "\(opponent) is thinking."
    static let slow = "Still thinking. Your connection might be slow."
    static let seeResult = "See your result"
    static let earlierRounds = "Earlier rounds"
    static let expanded = "Expanded"
    static let collapsed = "Collapsed"
    static func roundRow(_ round: Int) -> String { "Round \(round)" }
    static func verdict(_ round: Int, _ tile: DailyDebateTile) -> String { "Round \(round): \(tileName(tile))." }
    static func counter(_ used: Int, of limit: Int) -> String { "\(used)/\(limit)" }
    static func counterSpoken(_ used: Int, of limit: Int) -> String { "\(used) of \(limit) characters" }
    /// The last 40 characters: the counter turns gold.
    static func isNearLimit(_ used: Int, of limit: Int) -> Bool { used >= limit - 40 }
    /// What VoiceOver says as the limit comes near, going from `old`
    /// characters to `new`: at 50 left, at 20 left and at the limit.
    static func limitAnnouncement(from old: Int, to new: Int, of limit: Int) -> String? {
        func mark(_ used: Int) -> Int { [limit - 50, limit - 20, limit].filter { used >= $0 }.count }
        guard mark(new) > mark(old) else { return nil }
        return new >= limit ? "Character limit reached." : "\(limit - new) characters left."
    }
    /// VoiceOver, when a round's tile lands.
    static func roundScoredAnnouncement(round: Int, tile: String, reason: String, finished: Bool) -> String {
        var line = "\(roundLabel(round)): \(tile). \(reason)"
        if finished { line += " \(debateFinished)" }
        return line
    }
    static let debateFinished = "Debate finished. See your result."
    static let youSpeaker = "You"

    /// Why a round didn't go through. The draft is always kept, and Send is
    /// the retry. `fallback`: the failure's own message, for the ones with
    /// better advice than ours (busy, a school's filter, a certificate).
    static func roundError(_ failure: DailyDebateFailure?, fallback: String) -> String {
        switch failure {
        case .transport(.offline):
            "You're offline. Your argument is still here: send it again when you're back online."
        case .transport(.timeout):
            "\(opponent) didn't answer in time. Your argument is still here: send it again."
        case .transport(.connectionLost):
            "Couldn't reach \(opponent). Your argument is still here: check your connection and send it again."
        case .inFlight:
            "\(opponent) is still answering that round."
        case .restarting, .invalidRequest, .transport(.server), .transport(.decoding),
             .transport(.invalidModelOutput), .transport(.unknown):
            "\(opponent) couldn't answer that one. Your argument is still here: try sending it again."
        default:
            fallback
        }
    }

    /// Why the debate didn't start. The side is kept, and Start is the retry.
    static func startError(_ failure: DailyDebateFailure?, fallback: String) -> String {
        switch failure {
        case .transport(.offline): "You're offline. Connect, then press Start again."
        case .transport(.timeout), .transport(.connectionLost):
            "Couldn't reach \(opponent). Check your connection and try again."
        case .transport(.server), .transport(.decoding), .transport(.invalidModelOutput), .transport(.unknown):
            "Something went wrong. Try again."
        default: fallback
        }
    }

    // Notes: every "not now"
    static let restingTitle = "Daily Debate is resting"
    static let fullTitle = "Full for today"
    static let restartingTitle = "Mercurius is restarting"
    static let restartingWords = "This takes a few seconds. Trying again for you…"
    static let tomorrowTitle = "Come back tomorrow"
    static let tomorrowWords = "There's nothing to play here today. A new debate starts at midnight."
    static let notStartedTitle = "Daily Debate starts soon"
    static let notStartedWords = "The first debate isn't open yet."
    static let opensIn = "Opens in"
    static let loadFailedTitle = "Couldn't load today's debate"
    static let loadFailedWords = "Daily Debate might be taking a break. Try again in a moment."
    static let offlineTitle = "You're offline"
    static let offlineWords = "Connect to the internet, then try again."

    // Result
    static let didWell = "You did well"
    static let tryTomorrow = "Try tomorrow"
    static func score(_ score: Int) -> String { "\(score)/100" }
    static let scoreOf = "/100"
    static func scoreSpoken(_ score: Int) -> String { "Score \(score) out of 100" }
    /// The share text's streak.
    static func streak(_ days: Int) -> String { days == 1 ? "1 day streak" : "\(days) day streak" }
    static func debateStreak(_ days: Int) -> String {
        days > 0 ? "\(days) day debate streak" : "Your debate streak starts with your next one."
    }
    static let nextDebate = "Next debate in"
    static let nextDebateSoon = "Next debate at midnight"
    static let playTodays = "Play today's debate"
    static let share = "Share result"
    static let copy = "Copy result"
    static let copied = "Copied. Paste it anywhere."
    static let shareImage = "Share image"
    static let shareImageFailed = "Couldn't make the image. Copy the result instead."
    static func shareImageTitle(number: Int, score: Int) -> String {
        "\(numbered(number)) result, \(score) out of 100, with \(opponent) cheering"
    }
    static let stats = "Your stats"
    static let readDebate = "Read your debate"
    static let close = "Close"
    static let crisisClose = "Back to the debate"

    // Reporting a line of Mars's (the chat's words)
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
    /// way to Mars.
    static func macDoneHelp(escapeLeaves: Bool) -> String {
        escapeLeaves ? "Done: back to Today (Esc)" : "Done: back to Today"
    }
    static let macDoneSpoken = "Done. Back to Today."
    static let macComposerKeys = "Return sends. Option-Return starts a new line."
    static let macSideKeys = "Use the arrow keys to pick a side, then press Return to start."

    // Stats
    static let statsTitle = "Daily Debate stats"
    static let statsButton = "Stats"
    static let played = "Played"
    static let average = "Average score"
    static let currentStreak = "Current streak"
    static let bestStreak = "Best streak"
    static let tileMix = "Tiles"
    static func tileMixLine(_ mix: DailyDebateStats.Distribution) -> String {
        "\(mix.green) green, \(mix.yellow) yellow, \(mix.gray) gray"
    }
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
