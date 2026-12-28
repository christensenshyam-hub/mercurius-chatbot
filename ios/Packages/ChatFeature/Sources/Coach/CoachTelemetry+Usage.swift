import Foundation
import NetworkingKit

/// The chat's, practice's and Study's way to the content-free usage events
/// (docs/r2-fixes/EVENTS.md). `CoachTelemetry` itself still sends nothing:
/// AppFeature's `UsageEventReporter` listens here and decides.
extension CoachTelemetry {
    /// Count `event`; with `once`, only the first time for that key.
    public func report(_ event: UsageEvent, once key: String? = nil) {
        if let key, !isFirst("usage|\(event.name.rawValue)|\(key)") { return }
        onUsage?(event)
    }

    /// The local events that are a usage event too. Everything they carry
    /// beyond this is dropped.
    nonisolated static func usage(for event: CoachTelemetryEvent, _ fields: [String: String]) -> UsageEvent? {
        switch event {
        case .newQuestion:
            let input: UsageEvent.QuestionInput = fields["photo"] == "yes" ? .photo : .typed
            // "socratic" is the guided chat without coaching (the Mac).
            return .questionSent(input: input, mode: fields["mode"].flatMap(UsageEvent.Mode.init) ?? .guide)
        case .cardDisplayed:
            return .cardShown
        case .eligibleAnswer:
            return fields["card"] == "shown" ? nil : .cardFailed
        case .commitShown:
            return .commit(.shown)
        case .commitTapped:
            return fields["commit"].flatMap(CommitPrompt.Choice.init).map { .commit(.init($0)) }
        case .commitAbandoned:
            return .commit(.abandoned)
        default:
            return nil
        }
    }
}

extension UsageEvent.Commit {
    init(_ choice: CommitPrompt.Choice) {
        switch choice {
        case .haveAnswer: self = .haveAnswer
        case .quickGuess: self = .quickGuess
        case .noIdea: self = .noIdea
        }
    }
}

extension UsageEvent.CardResult {
    /// What the student's FIRST reply to a card was. For a tap the server says
    /// it (`coach_state.pick`). For typed words, and an older server, it is
    /// read from the state the reply left the card in (`decideFollowup`,
    /// lib/coach/frames.js): one more question after a miss, closed with an
    /// offer after a right answer, explained when they asked for that. Later
    /// replies aren't counted. Nil when Merc took the card back, answered it
    /// for the student, or closed it without judging the answer.
    ///
    /// Without a pick, nil too on a card with no `skill`: the offer is what
    /// tells a right answer from an unjudged one, and the server makes none
    /// without a skill, so only the misses would be counted.
    init?(choiceId: String?, skill: CoachSkill?, state: CoachStateEvent) {
        guard state.turn <= 1, !state.invalidated, state.resolution?.by != .merc else { return nil }
        if let pick = state.pick {
            switch pick.result {
            case .correct: self = .right
            case .incorrect: self = .wrong
            case .unsure: self = .notSure
            }
            return
        }
        guard skill != nil else { return nil }
        if choiceId == CoachChoice.unsureId || state.status == .explained {
            self = .notSure
        } else if state.status == .open {
            self = .wrong
        } else if state.practiceOffer != nil {
            self = .right
        } else {
            return nil
        }
    }
}
