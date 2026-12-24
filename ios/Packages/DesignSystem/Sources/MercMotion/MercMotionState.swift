import Foundation

/// One move being played.
public struct MercPlay: Equatable, Sendable, Identifiable {
    public let id: Int
    public let move: MercMove
    public let variant: MercVariant
    /// On `MercClock`.
    public let startedAt: TimeInterval
    /// For a move that travels.
    public var from: MercSpot = .home
    public var to: MercSpot = .home
    /// The skill id behind a laurel. Never logged.
    public var skill: String?
    /// The week's study days behind a wreath leaf.
    public var count: Int?

    public var duration: TimeInterval { move.duration(variant) }
    public var endsAt: TimeInterval { startedAt + duration }

    /// 0 at the start, 1 from the end on.
    public func progress(at now: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        return min(max((now - startedAt) / duration, 0), 1)
    }
}

/// What the reducer needs to know about the world. Injected, so the tests
/// have no clock, no settings and no storage.
public struct MercContext {
    public var now: TimeInterval
    public var reduceMotion: Bool
    /// Whether the full version of a move has played this session.
    public var hasPlayed: (MercMove) -> Bool
    /// Whether this skill has had its laurel today.
    public var laurelFlown: (String) -> Bool

    public init(now: TimeInterval, reduceMotion: Bool = false,
                hasPlayed: @escaping (MercMove) -> Bool = { _ in false },
                laurelFlown: @escaping (String) -> Bool = { _ in false }) {
        self.now = now
        self.reduceMotion = reduceMotion
        self.hasPlayed = hasPlayed
        self.laurelFlown = laurelFlown
    }

    func variant(for move: MercMove) -> MercVariant {
        if reduceMotion { return .reduced }
        // What mirrors a real state has no "already seen" version.
        if move.kind == .ambient { return .full }
        return hasPlayed(move) ? .short : .full
    }
}

/// Merc's state machine as a value: events and the clock in, plays out. It
/// draws nothing and starts no timer.
///
/// - What is really happening (`phase`) comes from the pipeline and always
///   shows. Text arriving ends a reaction there and then.
/// - One reaction plays at a time, and at most one waits (`pending`). One
///   that has waited longer than `pendingLifetime` is dropped: late praise
///   would be about something else.
/// - The card, the seal, the wreath and the laurel are drawn by companion
///   views from `companions`. No play there means "already in place", so
///   content never depends on a move having run.
public struct MercMotionState: Equatable, Sendable {
    static let pendingLifetime: TimeInterval = 4
    static let longWait: TimeInterval = 6
    static let loopInterval: TimeInterval = 10

    enum Text: Sendable { case none, waiting, streaming }

    struct Pending: Equatable, Sendable {
        var move: MercMove
        var askedAt: TimeInterval
        var skill: String?
    }

    public private(set) var phase: MercPhase = .idle
    /// The one reaction playing.
    public private(set) var reaction: MercPlay?
    /// The one reaction waiting.
    private(set) var pending: Pending?
    /// A pose held until its event ends it (perch, knot, commit prompt, peek).
    public private(set) var pose: MercPlay?
    private(set) var ambient: MercPlay
    /// Every one-shot still running, for the companion views and the
    /// particles. An entry leaves when it ends.
    public private(set) var companions: [MercMove: MercPlay] = [:]
    /// Where he rests, or is on his way to.
    public private(set) var place: MercSpot = .home
    /// The newest card still waits for its answer.
    public private(set) var isCardOpen = false
    /// On a finished lesson's page: he stays pleased after his celebration.
    public private(set) var isPleased = false
    /// Not on yet: he waits off the page for his entrance, so its first frame
    /// is the first anyone sees.
    public private(set) var isOffstage: Bool
    /// Six seconds without a first token.
    public private(set) var isLongWait = false

    private var text: Text = .none
    private var auditRunning = false
    private var composerFocused = false
    private var poseSettled = true
    private var lastLoopAt: TimeInterval?
    private var nextID = 1

    public init(now: TimeInterval = 0, reduceMotion: Bool = false, isOffstage: Bool = false, isAtOpenCard: Bool = false) {
        self.isOffstage = isOffstage
        if isAtOpenCard {
            place = .besideCard
            isCardOpen = true
        }
        ambient = MercPlay(id: 0, move: .hover, variant: reduceMotion ? .reduced : .full, startedAt: now)
    }

    /// The move Merc himself is showing.
    public var current: MercPlay {
        if let reaction { return reaction }
        if let pose, phase == .guarding || !phase.isPipeline { return pose }
        return ambient
    }

    /// The plays an event or the clock started, in order.
    public struct Outcome: Equatable, Sendable {
        public var started: [MercPlay] = []
        /// The transition table said no; nothing changed.
        public var refused = false
    }

    // MARK: Events

    public mutating func apply(_ event: MercEvent, _ context: MercContext) -> Outcome {
        var outcome = advance(context)
        let before = self
        var started: [MercPlay] = []
        // Anything that happens brings him on.
        isOffstage = false

        switch event {
        case .messageSent:
            text = .none
            isCardOpen = false
            endPose()
            companions = [:]
            dropPending(context)
            place = .home
            // Sending is a touch: it ends whatever was playing.
            reaction = nil
            begin(.dash, from: .composer, context, &started)

        case .firstTokenWait:
            // Text that has arrived can't go back to waiting.
            guard text != .streaming else {
                outcome.refused = true
                return outcome
            }
            text = .waiting
            isLongWait = false
            // A tap while he is still on his way with the card: straight to
            // the answer. The card finishes unfolding on its own.
            if reaction?.move == .specialDelivery || reaction?.move == .sideBySide { cutReaction() }

        case .streaming:
            text = .streaming
            cutReaction()
            if pose?.move == .tangledScroll { untie(context, &started) }

        case .streamEnded:
            text = .none
            // A retry that ended some other way (Stop, a daily limit) took its
            // Try again row with it: no knot outlives the error it was for.
            if pose?.move == .tangledScroll {
                endPose()
                place = .home
            }

        case .cardReady(let onScreen):
            // The card unfolds now, whatever Merc is doing.
            isCardOpen = true
            if onScreen {
                request(.specialDelivery, context, &started)
                companion(.specialDelivery, context, &started)
            } else {
                companion(.specialDelivery, context, &started)
                hold(.peek, at: .pill, context, &started)
            }

        case .cardSeen:
            guard pose?.move == .peek else { break }
            endPose()
            place = .besideCard

        case .firstTryCorrect:
            request(.wingFlare, context, &started)

        case .laterCorrect:
            request(.nod, context, &started)

        case .wrongAnswer:
            request(.headTilt, context, &started)

        case .cardClosed:
            isCardOpen = false

        case .notSure:
            isCardOpen = true
            request(.sideBySide, context, &started)
            companion(.sideBySide, context, &started)

        case .errorShown:
            text = .none
            auditRunning = false
            dropPending(context)
            cutReaction()
            hold(.tangledScroll, at: .retry, context, &started)

        case .errorCleared:
            guard pose?.move == .tangledScroll else { break }
            untie(context, &started)

        case .commitPromptShown:
            hold(.handsBehindBack, at: .panel, context, &started)

        case .committed:
            guard pose?.move == .handsBehindBack else { break }
            endPose()
            reaction = nil
            place = .home
            begin(.stepAside, from: .panel, context, &started)

        case .auditStarted:
            auditRunning = true

        case .auditPassed:
            auditRunning = false
            companion(.seal, context, &started)

        case .auditFailed, .auditEnded:
            auditRunning = false

        case .yourTurnOpened:
            hold(.perch, at: .perch, context, &started)

        case .yourTurnSubmitted:
            guard pose?.move == .perch else { break }
            endPose()
            reaction = nil
            place = .besideCard
            begin(.hopDown, from: .perch, context, &started)

        case .keptIt(let skill):
            guard !context.laurelFlown(skill) else { break }
            request(.laurelFlight, skill: skill, context, &started)

        case .studyDayEarned(let count):
            companion(.weekWreath, count: count, context, &started)

        case .onboardingShown:
            if phase == .idle, reaction == nil { begin(.flyIn, from: .home, context, &started) }

        case .milestoneReached:
            isPleased = true
            if before.isOffstage, reaction == nil { begin(.flyIn, from: .home, context, &started) }
            request(.wingFlare, context, &started)

        case .composerFocused(let focused):
            composerFocused = focused

        case .longPressed:
            let rested = lastLoopAt.map { context.now - $0 >= Self.loopInterval } ?? true
            if phase == .idle, reaction == nil, rested {
                lastLoopAt = context.now
                begin(.loop, from: place, context, &started)
            }

        case .returned:
            guard before.canGreet, !context.reduceMotion else {
                self = before
                outcome.refused = true
                return outcome
            }
            begin(.glance, from: place, context, &started)
        }

        // The phase alone decides whether a waiting reaction may start.
        phase = derivedPhase
        startPending(context, &started)

        guard before.phase.canBecome(phase), !refusesPose(from: before, event) else {
            self = before
            outcome.refused = true
            return outcome
        }
        settle(from: before, context, &started)
        outcome.started += started
        return outcome
    }

    /// Any touch ends a celebration at its final state, and one still waiting
    /// is dropped. The pose and the pipeline are left alone.
    /// Returns whether it ended anything.
    @discardableResult
    public mutating func touch(_ context: MercContext) -> Bool {
        let before = self
        if let play = reaction, play.move.skipsOnTouch {
            reaction = nil
        }
        companions = companions.filter { !$0.key.skipsOnTouch }
        if pending?.move.skipsOnTouch == true { pending = nil }
        guard self != before else { return false }
        var ignored: [MercPlay] = []
        settle(from: before, context, &ignored)
        return true
    }

    // MARK: The clock

    /// Ends what has run its time and starts the reaction that was waiting.
    public mutating func advance(_ context: MercContext) -> Outcome {
        let before = self
        let now = context.now
        var started: [MercPlay] = []

        companions = companions.filter { $0.value.endsAt + $0.key.tail > now }
        if let pose, pose.endsAt <= now { poseSettled = true }
        if text == .waiting, phase == .waitingFirstToken, now - ambient.startedAt >= Self.longWait { isLongWait = true }
        if let play = reaction, play.endsAt <= now { reaction = nil }
        startPending(context, &started)
        settle(from: before, context, &started)
        return Outcome(started: started)
    }

    /// When `advance` next has something to do, or nil when nothing is
    /// outstanding and no timer may be left running.
    public func nextDeadline(after now: TimeInterval) -> TimeInterval? {
        var times = companions.map { $0.value.endsAt + $0.key.tail }
        if let reaction { times.append(reaction.endsAt) }
        if let pending { times.append(pending.askedAt + Self.pendingLifetime) }
        if let pose, !poseSettled { times.append(pose.endsAt) }
        if text == .waiting, phase == .waitingFirstToken, !isLongWait { times.append(ambient.startedAt + Self.longWait) }
        return times.min().map { max($0, now) }
    }

    /// Whether `MercView` has anything to animate. Under Reduce Motion a
    /// still Merc needs no frames at all.
    public func needsFrames(reduceMotion: Bool) -> Bool {
        if isOffstage { return false }
        if reaction != nil || !companions.isEmpty || !poseSettled { return true }
        return !reduceMotion
    }

    /// Whether this skill's laurel is on its way but hasn't set off. The badge
    /// shows no laurel until then, so it never comes, goes and comes back.
    public func laurelWaits(for skill: String) -> Bool {
        pending?.move == .laurelFlight && pending?.skill == skill
    }

    /// Nothing is going on, and nothing is about to.
    public var isAtRest: Bool {
        phase == .idle && place == .home && reaction == nil && pending == nil && pose == nil && companions.isEmpty && !isOffstage
    }

    /// Free for a short hello: at rest, or beside a card that is done with.
    /// An open question is still his work.
    var canGreet: Bool {
        phase == .idle && (place == .home || (place == .besideCard && !isCardOpen)) && !composerFocused
            && reaction == nil && pending == nil && pose == nil && companions.isEmpty && !isOffstage
    }

    // MARK: Pieces

    private var derivedPhase: MercPhase {
        if pose?.move == .handsBehindBack { return .guarding }
        switch text {
        case .streaming: return .streaming
        case .waiting: return .waitingFirstToken
        case .none: break
        }
        if auditRunning { return .checking }
        switch pose?.move {
        case .tangledScroll: return .tangled
        case .perch: return .perched
        case .peek: return .peeking
        default: break
        }
        return composerFocused && place == .home ? .leaning : .idle
    }

    /// A pose event during text waits underneath it, so the phase alone can't
    /// show that the table forbids it. Check pose against pose.
    private func refusesPose(from before: MercMotionState, _ event: MercEvent) -> Bool {
        guard let old = before.pose?.move.heldPhase, let new = pose?.move.heldPhase else { return false }
        return !old.canBecome(new)
    }

    private mutating func make(_ move: MercMove, from: MercSpot, skill: String? = nil, count: Int? = nil,
                               _ context: MercContext) -> MercPlay {
        defer { nextID += 1 }
        return MercPlay(id: nextID, move: move, variant: context.variant(for: move), startedAt: context.now,
                        from: from, to: place, skill: skill, count: count)
    }

    private mutating func begin(_ move: MercMove, from: MercSpot, skill: String? = nil, waited: Bool = false,
                                _ context: MercContext, _ started: inout [MercPlay]) {
        let play = make(move, from: from, skill: skill, context)
        reaction = play
        // A card that had to wait for Merc has already unfolded on its own.
        if !(waited && (move == .specialDelivery || move == .sideBySide)) { companions[move] = play }
        started.append(play)
    }

    private mutating func companion(_ move: MercMove, count: Int? = nil,
                                    _ context: MercContext, _ started: inout [MercPlay]) {
        // Already there when Merc's own half of the move started now.
        guard companions[move]?.startedAt != context.now else { return }
        let play = make(move, from: place, count: count, context)
        companions[move] = play
        started.append(play)
    }

    private mutating func hold(_ move: MercMove, at spot: MercSpot,
                               _ context: MercContext, _ started: inout [MercPlay]) {
        cutReaction()
        let from = place
        place = spot
        let play = make(move, from: from, context)
        pose = play
        poseSettled = play.duration <= 0
        started.append(play)
    }

    private mutating func endPose() {
        pose = nil
        poseSettled = true
    }

    private mutating func untie(_ context: MercContext, _ started: inout [MercPlay]) {
        endPose()
        place = .home
        companion(.knotPull, context, &started)
    }

    /// Ends the reaction with nothing in its place. What the student reads or
    /// taps (the card, the answer behind the panel) finishes its own move.
    private mutating func cutReaction() {
        guard let play = reaction else { return }
        reaction = nil
        switch play.move {
        case .specialDelivery, .sideBySide, .stepAside: break
        default: companions[play.move] = nil
        }
    }

    /// Plays it now, or lets it wait behind what is happening.
    private mutating func request(_ move: MercMove, skill: String? = nil,
                                  _ context: MercContext, _ started: inout [MercPlay]) {
        if reaction == nil, derivedPhase.reactions == .playNow {
            start(move, skill: skill, waited: false, context, &started)
        } else if move.rank >= (pending?.move.rank ?? -1) {
            dropPending(context)
            pending = Pending(move: move, askedAt: context.now, skill: skill)
        }
    }

    /// Gives up on the one that waits. A laurel then fades in without its
    /// flight: the skill is kept either way. It isn't reported as started, so
    /// the day's flight isn't used up.
    private mutating func dropPending(_ context: MercContext) {
        guard let old = pending else { return }
        pending = nil
        guard old.move == .laurelFlight else { return }
        var still = context
        still.reduceMotion = true
        companions[.laurelFlight] = make(.laurelFlight, from: place, skill: old.skill, still)
    }

    private mutating func startPending(_ context: MercContext, _ started: inout [MercPlay]) {
        guard let next = pending else { return }
        if context.now - next.askedAt > Self.pendingLifetime {
            dropPending(context)
            return
        }
        guard reaction == nil, derivedPhase.reactions == .playNow else { return }
        if let skill = next.skill, context.laurelFlown(skill) {
            dropPending(context)
            return
        }
        pending = nil
        start(next.move, skill: next.skill, waited: true, context, &started)
    }

    private mutating func start(_ move: MercMove, skill: String?, waited: Bool,
                                _ context: MercContext, _ started: inout [MercPlay]) {
        let from = place
        if move == .specialDelivery || move == .sideBySide {
            if pose?.move == .peek { endPose() }
            // On his perch he stays: he isn't helping with this one.
            if pose == nil { place = .besideCard }
        }
        begin(move, from: from, skill: skill, waited: waited, context, &started)
    }

    /// After any change: the phase and its ambient move.
    private mutating func settle(from before: MercMotionState, _ context: MercContext, _ started: inout [MercPlay]) {
        phase = derivedPhase
        let move = phase.ambientMove
        if ambient.move != move {
            ambient = make(move, from: place, context)
            isLongWait = false
            if !phase.isHeld { started.append(ambient) }
        } else if phase == .waitingFirstToken, before.phase != phase {
            isLongWait = false
        }
    }
}

private extension MercPhase {
    var ambientMove: MercMove {
        switch self {
        case .waitingFirstToken: return .thinking
        case .streaming: return .writing
        case .checking: return .checking
        case .leaning: return .leanIn
        case .idle, .tangled, .guarding, .perched, .peeking: return .hover
        }
    }

    var isHeld: Bool {
        switch self {
        case .tangled, .guarding, .perched, .peeking: return true
        default: return false
        }
    }
}

private extension MercMove {
    var heldPhase: MercPhase? {
        switch self {
        case .peek: return .peeking
        case .tangledScroll: return .tangled
        case .handsBehindBack: return .guarding
        case .perch: return .perched
        default: return nil
        }
    }
}
