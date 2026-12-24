import Foundation

/// Everything the app can tell Merc about. One case per real thing that
/// happened: he has no other way to move, so he can't act out work that isn't
/// happening. There is no event for a missed day, a wrong streak or leaving
/// the app, on purpose. (docs/r2-fixes/MOTION.md says which file sends each.)
public enum MercEvent: Equatable, Sendable {
    case messageSent
    /// The request is out and no text has arrived.
    case firstTokenWait
    /// Text arrived. `tick` is any number that grows with it.
    case streaming(tick: Int)
    case streamEnded
    /// The question card is validated and on the page. `onScreen` is false
    /// when it landed below the fold.
    case cardReady(onScreen: Bool)
    /// The card that was below the fold has been scrolled into view.
    case cardSeen
    /// A first answer, on a fresh problem, that was right.
    case firstTryCorrect
    /// Right, but not at the first go: a nod, and no celebration.
    case laterCorrect
    case wrongAnswer
    /// The question is over, however it ended. Its result comes after it.
    case cardClosed
    case errorShown
    /// The retry worked.
    case errorCleared
    case commitPromptShown
    /// The student committed, skipped or tapped anywhere.
    case committed
    case auditStarted
    /// The audit is over and what it found isn't known here yet.
    case auditEnded
    case auditPassed
    case auditFailed
    case yourTurnOpened
    case yourTurnSubmitted
    /// `skill` is the skill's id, never its name: it is stored for the day.
    case keptIt(skill: String)
    /// `count` is the number of study days this week, this one included.
    case studyDayEarned(count: Int)
    case notSure
    case onboardingShown
    /// The page for a finished lesson, unit or path is up.
    case milestoneReached
    case composerFocused(Bool)
    /// A long press on Merc in the empty state.
    case longPressed
    /// The app was opened again, or came back from the background, with him
    /// on the page. Dropped unless he is at rest: it is never made up later.
    case returned

    /// The event without its payload, for the transition table and the tests.
    public enum Kind: String, CaseIterable, Sendable {
        case messageSent, firstTokenWait, streaming, streamEnded, cardReady, cardSeen
        case firstTryCorrect, laterCorrect, wrongAnswer, cardClosed, errorShown, errorCleared
        case commitPromptShown, committed, auditStarted, auditEnded, auditPassed, auditFailed
        case yourTurnOpened, yourTurnSubmitted, keptIt, studyDayEarned, notSure
        case onboardingShown, milestoneReached, composerFocused, longPressed, returned
    }

    public var kind: Kind {
        switch self {
        case .messageSent: return .messageSent
        case .firstTokenWait: return .firstTokenWait
        case .streaming: return .streaming
        case .streamEnded: return .streamEnded
        case .cardReady: return .cardReady
        case .cardSeen: return .cardSeen
        case .firstTryCorrect: return .firstTryCorrect
        case .laterCorrect: return .laterCorrect
        case .wrongAnswer: return .wrongAnswer
        case .cardClosed: return .cardClosed
        case .errorShown: return .errorShown
        case .errorCleared: return .errorCleared
        case .commitPromptShown: return .commitPromptShown
        case .committed: return .committed
        case .auditStarted: return .auditStarted
        case .auditEnded: return .auditEnded
        case .auditPassed: return .auditPassed
        case .auditFailed: return .auditFailed
        case .yourTurnOpened: return .yourTurnOpened
        case .yourTurnSubmitted: return .yourTurnSubmitted
        case .keptIt: return .keptIt
        case .studyDayEarned: return .studyDayEarned
        case .notSure: return .notSure
        case .onboardingShown: return .onboardingShown
        case .milestoneReached: return .milestoneReached
        case .composerFocused: return .composerFocused
        case .longPressed: return .longPressed
        case .returned: return .returned
        }
    }
}

/// Which version of a move plays.
public enum MercVariant: String, CaseIterable, Sendable {
    /// The first time in a session.
    case full
    /// Every time after that.
    case short
    /// Under Reduce Motion: a crossfade, a still pose or nothing.
    case reduced
}

/// Every move in the spec's table (section 7), and the ends of the moves that
/// have two halves.
public enum MercMove: String, CaseIterable, Sendable {
    // Group 1
    case hover, dash, thinking, writing, specialDelivery, peek, wingFlare, headTilt, tangledScroll, knotPull
    // Group 2
    case handsBehindBack, stepAside, checking, seal, perch, hopDown, laurelFlight, weekWreath, sideBySide
    // Group 3
    case flyIn, leanIn, loop
    // Feedback without a celebration
    case nod
    /// Hello again: a fleck of Sol's light skims his wing.
    case glance

    public var group: Int {
        switch self {
        case .hover, .dash, .thinking, .writing, .specialDelivery, .peek, .wingFlare, .headTilt,
             .tangledScroll, .knotPull, .nod:
            return 1
        case .handsBehindBack, .stepAside, .checking, .seal, .perch, .hopDown, .laurelFlight,
             .weekWreath, .sideBySide:
            return 2
        case .flyIn, .leanIn, .loop, .glance:
            return 3
        }
    }

    public enum Kind: Sendable {
        /// Lasts as long as the real state it mirrors.
        case ambient
        /// An entrance, then held until its event ends it.
        case held
        /// Plays once.
        case reaction
        /// Drawn by a companion view (a card, a seal, a wreath), not by Merc.
        case companion
    }

    public var kind: Kind {
        switch self {
        case .hover, .thinking, .writing, .checking, .leanIn: return .ambient
        case .peek, .tangledScroll, .handsBehindBack, .perch: return .held
        case .knotPull, .seal, .weekWreath: return .companion
        case .dash, .specialDelivery, .wingFlare, .headTilt, .stepAside, .hopDown, .laurelFlight,
             .sideBySide, .flyIn, .loop, .nod, .glance:
            return .reaction
        }
    }

    /// He goes from one place to another.
    var travels: Bool {
        switch self {
        case .dash, .specialDelivery, .sideBySide, .stepAside, .hopDown, .perch, .handsBehindBack, .flyIn, .laurelFlight:
            return true
        default:
            return false
        }
    }

    /// The learning event this move celebrates, or nil when it isn't a
    /// celebration. Each celebration belongs to exactly one.
    public var celebrates: MercEvent.Kind? {
        switch self {
        case .wingFlare: return .firstTryCorrect
        case .laurelFlight: return .keptIt
        case .weekWreath: return .studyDayEarned
        default: return nil
        }
    }

    public var isCelebration: Bool { celebrates != nil }

    /// Any touch ends these at once, at their final state.
    var skipsOnTouch: Bool { isCelebration || self == .flyIn || self == .loop || self == .glance }

    /// Seconds. An ambient move's is its cycle; a held move's is its entrance.
    /// Reduced: 0 means a still pose or nothing at all.
    public func duration(_ variant: MercVariant) -> TimeInterval {
        let t = durations
        switch variant {
        case .full: return t.full
        case .short: return t.short
        case .reduced: return t.reduced
        }
    }

    private var durations: (full: TimeInterval, short: TimeInterval, reduced: TimeInterval) {
        switch self {
        case .hover: return (3, 3, 0)
        case .dash: return (0.45, 0.32, 0.2)
        case .thinking: return (1.6, 1.6, 0)
        case .writing: return (1.2, 1.2, 0)
        case .specialDelivery: return (0.55, 0.55, 0.2)
        case .peek: return (0.3, 0.2, 0.2)
        case .wingFlare: return (0.62, 0.5, 0.6)
        case .nod: return (0.6, 0.5, 0.6)
        case .headTilt: return (0.64, 0.5, 0.6)
        case .tangledScroll: return (0.3, 0.2, 0)
        case .knotPull: return (0.35, 0.25, 0.2)
        case .handsBehindBack: return (0.36, 0.3, 0.2)
        case .stepAside: return (0.32, 0.26, 0.2)
        case .checking: return (1.6, 1.6, 0)
        case .seal: return (0.25, 0.2, 0)
        case .perch: return (0.46, 0.46, 0.2)
        case .hopDown: return (0.38, 0.3, 0.2)
        case .laurelFlight: return (1.2, 0.8, 0.3)
        case .weekWreath: return (0.3, 0.2, 0)
        case .sideBySide: return (0.5, 0.42, 0.2)
        case .flyIn: return (0.98, 0.9, 0.2)
        case .leanIn: return (0.2, 0.2, 0)
        case .loop: return (0.6, 0.5, 0)
        case .glance: return (0.48, 0.48, 0)
        }
    }

    /// Extra seconds a move is kept after its time: the dash's trail takes
    /// 300 ms to fade behind him, and he is pleased with a new leaf a little
    /// longer than it takes to open.
    var tail: TimeInterval { self == .dash ? 0.18 : self == .weekWreath ? 0.6 : 0 }

    /// The row of the spec's table it belongs to.
    public var title: String {
        switch self {
        case .hover: return "Hover"
        case .dash: return "The Dash"
        case .thinking: return "Thinking"
        case .writing: return "Writing"
        case .specialDelivery: return "Special delivery"
        case .peek: return "Special delivery (peek)"
        case .wingFlare: return "Wing flare"
        case .headTilt: return "Head tilt"
        case .tangledScroll: return "Tangled scroll"
        case .knotPull: return "Tangled scroll (pulls straight)"
        case .handsBehindBack: return "Hands behind his back"
        case .stepAside: return "Hands behind his back (steps aside)"
        case .checking: return "Checking"
        case .seal: return "The Seal"
        case .perch: return "The Perch"
        case .hopDown: return "The Perch (hops down)"
        case .laurelFlight: return "Laurel flight"
        case .weekWreath: return "Week wreath"
        case .sideBySide: return "Side by side"
        case .flyIn: return "Fly-in"
        case .leanIn: return "Lean in"
        case .loop: return "Loop"
        case .nod: return "Nod"
        case .glance: return "Hello again"
        }
    }

    /// Which waits when two want the one waiting place: the higher rank, or
    /// the newer of two equals.
    var rank: Int {
        switch self {
        case .laurelFlight: return 3
        case .wingFlare, .nod: return 2
        case .specialDelivery, .sideBySide: return 1
        default: return 0
        }
    }
}

/// Merc's steady state: what is really going on, with any one-shot reaction
/// left out.
public enum MercPhase: String, CaseIterable, Sendable {
    case idle, leaning
    /// The three pipeline states.
    case waitingFirstToken, streaming, checking
    /// Held until something ends them.
    case tangled, guarding, perched, peeking

    public var isPipeline: Bool {
        self == .waitingFirstToken || self == .streaming || self == .checking
    }

    /// The allowed transitions. `MercMotionState` refuses an event that would
    /// make any other.
    ///
    /// The gaps are the point: text that has arrived can't go back to
    /// waiting; while the student is committing (`guarding`) or working on
    /// their own (`perched`), Merc doesn't wander off to another card.
    public static let allowed: [MercPhase: Set<MercPhase>] = [
        .idle: [.leaning, .waitingFirstToken, .streaming, .checking, .tangled, .guarding, .perched, .peeking],
        .leaning: [.idle, .waitingFirstToken, .streaming, .checking, .tangled, .guarding, .perched, .peeking],
        .waitingFirstToken: [.idle, .leaning, .streaming, .checking, .tangled, .guarding, .perched, .peeking],
        .streaming: [.idle, .leaning, .checking, .tangled, .guarding, .perched, .peeking],
        .checking: [.idle, .leaning, .waitingFirstToken, .streaming, .tangled, .guarding, .perched, .peeking],
        .tangled: [.idle, .leaning, .waitingFirstToken, .streaming, .checking, .guarding, .perched, .peeking],
        .guarding: [.idle, .leaning, .waitingFirstToken, .streaming, .checking, .tangled],
        .perched: [.idle, .leaning, .waitingFirstToken, .streaming, .checking, .tangled],
        .peeking: [.idle, .leaning, .waitingFirstToken, .streaming, .checking, .tangled, .guarding, .perched],
    ]

    public func canBecome(_ next: MercPhase) -> Bool {
        self == next || Self.allowed[self]?.contains(next) == true
    }

    /// What happens to a reaction asked for in this phase.
    enum Reactions: Sendable {
        case playNow, wait
    }

    /// Text on its way or arriving comes first, and so does the commit
    /// prompt: a reaction waits its turn. The dash is the exception, since it
    /// opens a new exchange.
    var reactions: Reactions {
        switch self {
        case .waitingFirstToken, .streaming, .guarding: return .wait
        case .idle, .leaning, .checking, .tangled, .perched, .peeking: return .playNow
        }
    }
}

/// Where Merc can be. The host marks the real places with `.mercSpot(_:)`;
/// `MercStageMap` works out the rest.
public enum MercSpot: String, CaseIterable, Sendable {
    /// The composer: a dash leaves from its top edge.
    case composer
    /// His place beside the current exchange (a clear slot of his size).
    case home
    /// The question card's bounds.
    case card
    /// An exact slot beside the card, when it has one.
    case besideCard
    /// The commit prompt's panel.
    case panel
    /// The slot next to the pill, at the bottom edge.
    case pill
    /// The slot beside the Try again button.
    case retry
    /// The numbers being audited.
    case numbers
    /// The skill name that a laurel settles around.
    case skill
    /// The top edge of the problem card.
    case perch
}
