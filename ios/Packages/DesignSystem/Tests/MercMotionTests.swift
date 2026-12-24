import Foundation
import Testing
@testable import DesignSystem

// MARK: - Helpers

/// One event of every kind.
private func sample(_ kind: MercEvent.Kind) -> MercEvent {
    switch kind {
    case .messageSent: return .messageSent
    case .firstTokenWait: return .firstTokenWait
    case .streaming: return .streaming(tick: 1)
    case .streamEnded: return .streamEnded
    case .cardReady: return .cardReady(onScreen: true)
    case .cardSeen: return .cardSeen
    case .firstTryCorrect: return .firstTryCorrect
    case .laterCorrect: return .laterCorrect
    case .cardClosed: return .cardClosed
    case .wrongAnswer: return .wrongAnswer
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
    case .keptIt: return .keptIt(skill: "s1")
    case .studyDayEarned: return .studyDayEarned(count: 3)
    case .notSure: return .notSure
    case .onboardingShown: return .onboardingShown
    case .milestoneReached: return .milestoneReached
    case .composerFocused: return .composerFocused(true)
    case .longPressed: return .longPressed
    }
}

/// The events that make each move play from rest.
private func recipe(_ move: MercMove) -> [MercEvent] {
    switch move {
    case .hover: return [.firstTokenWait, .streamEnded]
    case .dash: return [.messageSent]
    case .thinking: return [.firstTokenWait]
    case .writing: return [.streaming(tick: 1)]
    case .specialDelivery: return [.cardReady(onScreen: true)]
    case .peek: return [.cardReady(onScreen: false)]
    case .wingFlare: return [.firstTryCorrect]
    case .headTilt: return [.wrongAnswer]
    case .nod: return [.laterCorrect]
    case .tangledScroll: return [.errorShown]
    case .knotPull: return [.errorShown, .errorCleared]
    case .handsBehindBack: return [.commitPromptShown]
    case .stepAside: return [.commitPromptShown, .committed]
    case .checking: return [.auditStarted]
    case .seal: return [.auditStarted, .auditPassed]
    case .perch: return [.yourTurnOpened]
    case .hopDown: return [.yourTurnOpened, .yourTurnSubmitted]
    case .laurelFlight: return [.keptIt(skill: "s1")]
    case .weekWreath: return [.studyDayEarned(count: 1)]
    case .sideBySide: return [.notSure]
    case .flyIn: return [.onboardingShown]
    case .leanIn: return [.composerFocused(true)]
    case .loop: return [.longPressed]
    }
}

/// A state with a clock the test moves.
private struct Rig {
    var state: MercMotionState
    var now: TimeInterval = 1000
    var reduceMotion = false
    var played: Set<MercMove> = []
    var flown: Set<String> = []
    var plays: [MercPlay] = []

    init(reduceMotion: Bool = false) {
        self.reduceMotion = reduceMotion
        state = MercMotionState(now: 1000, reduceMotion: reduceMotion)
    }

    var context: MercContext {
        let played = played, flown = flown
        return MercContext(now: now, reduceMotion: reduceMotion,
                           hasPlayed: { played.contains($0) }, laurelFlown: { flown.contains($0) })
    }

    private mutating func keep(_ outcome: MercMotionState.Outcome) {
        for play in outcome.started {
            plays.append(play)
            if play.variant == .full { played.insert(play.move) }
            if let skill = play.skill { flown.insert(skill) }
        }
    }

    @discardableResult
    mutating func send(_ event: MercEvent) -> MercMotionState.Outcome {
        let outcome = state.apply(event, context)
        keep(outcome)
        return outcome
    }

    /// Runs the clock on, stopping at each deadline as `MercMotion` does.
    mutating func wait(_ seconds: TimeInterval) {
        let end = now + seconds
        while let deadline = state.nextDeadline(after: now), deadline + 0.002 < end {
            now = max(deadline + 0.002, now + 0.0001)
            keep(state.advance(context))
        }
        now = end
        keep(state.advance(context))
    }

    var moves: [MercMove] { plays.map(\.move) }
}

// MARK: - The state machine

@Suite("Merc's transitions")
struct MercTransitionTests {
    @Test("Every phase has a row, and none lists itself")
    func complete() {
        #expect(Set(MercPhase.allowed.keys) == Set(MercPhase.allCases))
        for (phase, next) in MercPhase.allowed { #expect(!next.contains(phase)) }
    }

    @Test("What the table forbids")
    func forbidden() {
        let gaps: Set<[MercPhase]> = [
            [.streaming, .waitingFirstToken],
            [.guarding, .perched], [.guarding, .peeking],
            [.perched, .guarding], [.perched, .peeking],
        ]
        var found: Set<[MercPhase]> = []
        for a in MercPhase.allCases {
            for b in MercPhase.allCases where !a.canBecome(b) { found.insert([a, b]) }
        }
        #expect(found == gaps)
    }

    @Test("Long runs of events only ever make allowed transitions")
    func walks() {
        var generator = SplitMix(seed: 42)
        for reduceMotion in [false, true] {
            var rig = Rig(reduceMotion: reduceMotion)
            for _ in 0..<6000 {
                let before = rig.state.phase
                if generator.next() % 4 == 0 {
                    rig.wait(Double(generator.next() % 900) / 1000)
                    #expect(before.canBecome(rig.state.phase))
                    continue
                }
                let kind = MercEvent.Kind.allCases[Int(generator.next() % UInt64(MercEvent.Kind.allCases.count))]
                var event = sample(kind)
                if kind == .cardReady { event = .cardReady(onScreen: generator.next() % 2 == 0) }
                if kind == .composerFocused { event = .composerFocused(generator.next() % 2 == 0) }
                let outcome = rig.send(event)
                #expect(before.canBecome(rig.state.phase))
                if outcome.refused { #expect(rig.state.phase == before) }
            }
        }
    }

    @Test("The pipeline is never refused, whatever Merc is doing")
    func pipelineAlwaysApplies() {
        for move in MercMove.allCases {
            var rig = Rig()
            for event in recipe(move) { rig.send(event) }
            for event: MercEvent in [.streaming(tick: 1), .streamEnded, .errorShown] {
                #expect(rig.send(event).refused == false)
            }
        }
    }

    @Test("Text that has arrived can't go back to waiting")
    func noUnarriving() {
        var rig = Rig()
        rig.send(.streaming(tick: 1))
        #expect(rig.send(.firstTokenWait).refused)
        #expect(rig.state.phase == .streaming)
    }

    @Test("A commit prompt isn't left for another card")
    func guarding() {
        var rig = Rig()
        rig.send(.commitPromptShown)
        #expect(rig.send(.yourTurnOpened).refused)
        #expect(rig.send(.cardReady(onScreen: false)).refused)
        #expect(rig.state.phase == .guarding)
        // The answer may load underneath; he stays in front of it.
        rig.send(.streaming(tick: 1))
        #expect(rig.state.phase == .guarding)
        rig.send(.committed)
        #expect(rig.state.phase == .streaming)
    }

    /// The chat and its list each say what the commit tap did, and SwiftUI
    /// doesn't promise which goes first: iOS 18 and iOS 26 differ.
    @Test("The commit tap plays the same, whichever view reports it first", arguments: [true, false])
    func commitTapInEitherOrder(_ onScreen: Bool) {
        let chat: [MercEvent] = [.committed, .streamEnded]
        let list: [MercEvent] = [.committed, .cardReady(onScreen: onScreen)]
        func moves(_ events: [MercEvent]) -> [MercMove] {
            var rig = Rig()
            rig.send(.commitPromptShown)
            rig.wait(1)
            return events.flatMap { event -> [MercMove] in
                let outcome = rig.send(event)
                #expect(!outcome.refused, "\(event)")
                return outcome.started.map(\.move)
            }
        }
        #expect(moves(chat + list) == moves(list + chat))
        #expect(moves(list + chat).first == .stepAside)
    }

    @Test("The knot stays through a retry and goes when text arrives")
    func knot() {
        var rig = Rig()
        rig.send(.errorShown)
        #expect(rig.state.phase == .tangled)
        rig.send(.firstTokenWait)
        #expect(rig.state.phase == .waitingFirstToken)
        #expect(rig.state.pose?.move == .tangledScroll)
        rig.send(.streaming(tick: 1))
        #expect(rig.state.pose == nil)
        #expect(rig.state.companions[.knotPull] != nil)
        #expect(rig.state.phase == .streaming)
    }

    @Test("The knot goes when a retry ends another way: Stop, or a daily limit")
    func knotAfterStop() {
        var rig = Rig()
        rig.send(.errorShown)
        rig.send(.firstTokenWait)
        rig.send(.streamEnded)
        #expect(rig.state.pose == nil)
        #expect(rig.state.companions[.knotPull] == nil)
        #expect(rig.state.phase == .idle)
        #expect(rig.state.place == .home)
    }
}

@Suite("Merc's one waiting reaction")
struct MercQueueTests {
    @Test("At most one waits, the higher rank or the newer")
    func one() {
        var rig = Rig()
        rig.send(.wrongAnswer)
        rig.send(.firstTryCorrect)
        #expect(rig.state.pending?.move == .wingFlare)
        rig.send(.wrongAnswer)                         // lower rank: dropped
        #expect(rig.state.pending?.move == .wingFlare)
        rig.send(.keptIt(skill: "s1"))                 // higher: takes the place
        #expect(rig.state.pending?.move == .laurelFlight)
        rig.wait(3)
        #expect(rig.moves.filter { $0.kind == .reaction } == [.headTilt, .laurelFlight])
        #expect(rig.state.reaction == nil)
        #expect(rig.state.pending == nil)
    }

    @Test("A reaction asked for during text plays when it ends")
    func waitsForText() {
        var rig = Rig()
        rig.send(.streaming(tick: 1))
        rig.send(.wrongAnswer)
        #expect(rig.state.reaction == nil)
        rig.wait(1)
        rig.send(.streamEnded)
        #expect(rig.state.reaction?.move == .headTilt)
    }

    @Test("One that waited too long is dropped")
    func stale() {
        var rig = Rig()
        rig.send(.streaming(tick: 1))
        rig.send(.firstTryCorrect)
        rig.wait(MercMotionState.pendingLifetime + 0.1)
        rig.send(.streamEnded)
        #expect(rig.state.reaction == nil)
        #expect(!rig.moves.contains(.wingFlare))
    }
}

@Suite("Text beats a reaction")
struct MercPrecedenceTests {
    @Test("Text arriving ends any reaction at once", arguments: MercMove.allCases.filter { $0.kind == .reaction })
    func cuts(_ move: MercMove) {
        var rig = Rig()
        for event in recipe(move) { rig.send(event) }
        #expect(rig.state.reaction?.move == move)
        rig.now += 0.05
        rig.send(.streaming(tick: 1))
        #expect(rig.state.reaction == nil)
        #expect(rig.state.current.move == .writing)
    }

    @Test("The first token doesn't wait for the dash")
    func dashThenText() {
        var rig = Rig()
        rig.send(.messageSent)
        rig.send(.firstTokenWait)
        #expect(rig.state.phase == .waitingFirstToken)
        #expect(rig.state.current.move == .dash)
        rig.wait(0.46)
        #expect(rig.state.current.move == .thinking)
        rig.send(.streaming(tick: 1))
        #expect(rig.state.current.move == .writing)
    }

    @Test("Writing stops the moment the stream ends")
    func stops() {
        var rig = Rig()
        rig.send(.streaming(tick: 1))
        rig.send(.streamEnded)
        #expect(rig.state.current.move == .hover)
    }

    @Test("Text doesn't cut short what the student reads or taps")
    func contentFinishes() {
        var rig = Rig()
        rig.send(.cardReady(onScreen: true))
        rig.send(.streaming(tick: 1))
        #expect(rig.state.companions[.specialDelivery] != nil)
        rig.wait(1)
        #expect(rig.state.companions.isEmpty)
    }

    @Test("A card unfolds at once even when Merc is busy, and only once")
    func cardNeverWaits() {
        var rig = Rig()
        rig.send(.wrongAnswer)
        rig.send(.cardReady(onScreen: true))
        #expect(rig.state.companions[.specialDelivery]?.startedAt == rig.now)
        rig.wait(MercMove.headTilt.duration(.full) + 0.02)
        #expect(rig.state.reaction?.move == .specialDelivery)
        #expect(rig.state.companions[.specialDelivery] == nil)
    }

    @Test("Six seconds without text is a long wait")
    func longWait() {
        var rig = Rig()
        rig.send(.firstTokenWait)
        rig.wait(5.9)
        #expect(!rig.state.isLongWait)
        rig.wait(0.2)
        #expect(rig.state.isLongWait)
        rig.send(.streaming(tick: 1))
        #expect(!rig.state.isLongWait)
    }
}

@Suite("Merc's celebrations")
struct MercCelebrationTests {
    @Test("Each belongs to one learning event, and nothing else is one")
    func mapping() {
        let celebrations = MercMove.allCases.filter(\.isCelebration)
        #expect(Set(celebrations) == [.wingFlare, .laurelFlight, .weekWreath])
        #expect(Set(celebrations.compactMap(\.celebrates)).count == celebrations.count)
    }

    @Test("From any phase, only its own event starts one", arguments: MercEvent.Kind.allCases)
    func onlyItsEvent(_ kind: MercEvent.Kind) {
        for move in MercMove.allCases {
            var rig = Rig()
            for event in recipe(move) { rig.send(event) }
            rig.wait(2)
            rig.plays = []
            rig.flown = []
            rig.send(sample(kind))
            rig.wait(2)
            for play in rig.plays where play.move.isCelebration {
                // A finished lesson's page opens his wings too; nothing else may.
                #expect(play.move.celebrates == kind || (kind == .milestoneReached && play.move == .wingFlare))
            }
        }
    }

    @Test("Never for a wrong answer, an error, a failed check or giving up on one")
    func never() {
        for event: MercEvent in [.wrongAnswer, .errorShown, .auditFailed, .notSure, .streamEnded, .laterCorrect, .cardClosed, .composerFocused(false)] {
            var rig = Rig()
            rig.send(event)
            rig.wait(3)
            #expect(rig.plays.filter { $0.move.isCelebration }.isEmpty)
        }
    }

    @Test("A failed check gets no motion at all")
    func failedAudit() {
        var rig = Rig()
        rig.send(.auditStarted)
        rig.plays = []
        rig.send(.auditFailed)
        rig.wait(2)
        #expect(rig.moves == [.hover])
    }

    @Test("There is no event for a missed day or for leaving")
    func vocabulary() {
        let names = MercEvent.Kind.allCases.map { $0.rawValue.lowercased() }
        for word in ["miss", "leave", "left", "lost", "quit", "background", "streak", "away"] {
            #expect(!names.contains { $0.contains(word) })
        }
    }

    @Test("A touch ends one at its final state")
    func touch() {
        for event: MercEvent in [.firstTryCorrect, .keptIt(skill: "s1"), .studyDayEarned(count: 2)] {
            var rig = Rig()
            rig.send(event)
            rig.now += 0.1
            let ended = rig.state.touch(rig.context)
            #expect(ended)
            #expect(rig.state.reaction == nil)
            #expect(rig.state.companions.isEmpty)
        }
    }

    @Test("A touch drops one that is waiting, and leaves the rest alone")
    func touchWaiting() {
        var rig = Rig()
        rig.send(.wrongAnswer)
        rig.send(.firstTryCorrect)
        rig.state.touch(rig.context)
        #expect(rig.state.pending == nil)
        #expect(rig.state.reaction?.move == .headTilt)

        var delivery = Rig()
        delivery.send(.cardReady(onScreen: true))
        let ended = delivery.state.touch(delivery.context)
        #expect(!ended)
        #expect(delivery.state.companions[.specialDelivery] != nil)
    }
}

@Suite("Full, short and reduced")
struct MercVariantTests {
    @Test("Full the first time, short after", arguments: MercMove.allCases.filter { $0.kind != .ambient })
    func fades(_ move: MercMove) {
        var rig = Rig()
        for _ in 0..<2 {
            rig.flown = []
            for event in recipe(move) { rig.send(event) }
            // Past the loop's ten seconds, and back to rest.
            rig.wait(11)
            for event: MercEvent in [.errorCleared, .committed, .yourTurnSubmitted, .cardSeen] { rig.send(event) }
            rig.wait(3)
        }
        let variants = rig.plays.filter { $0.move == move }.map(\.variant)
        #expect(variants == [.full, .short])
        #expect(move.duration(.short) < move.duration(.full))
    }

    @Test("Under Reduce Motion every move is its reduced version", arguments: MercMove.allCases)
    func reduced(_ move: MercMove) {
        var rig = Rig(reduceMotion: true)
        for event in recipe(move) { rig.send(event) }
        rig.wait(2)
        #expect(rig.moves.contains(move))
        #expect(rig.plays.allSatisfy { $0.variant == .reduced })
    }

    @Test("The laurel flies once per skill per day")
    func laurelOnce() {
        var rig = Rig()
        rig.send(.keptIt(skill: "a")); rig.wait(2)
        rig.send(.keptIt(skill: "a")); rig.wait(2)
        rig.send(.keptIt(skill: "b")); rig.wait(2)
        #expect(rig.plays.filter { $0.move == .laurelFlight }.map(\.skill) == ["a", "b"])
    }

    @Test("Loop at most every ten seconds")
    func loop() {
        var rig = Rig()
        rig.send(.longPressed)
        rig.wait(9)
        rig.send(.longPressed)
        #expect(rig.moves.filter { $0 == .loop }.count == 1)
        rig.wait(1.1)
        rig.send(.longPressed)
        #expect(rig.moves.filter { $0 == .loop }.count == 2)
    }

    @Test("The spec's timings")
    func timings() {
        #expect(MercMove.dash.duration(.full) == 0.45)
        #expect(MercMove.wingFlare.duration(.full) < 0.7)
        #expect(MercMove.seal.duration(.full) == 0.25)
        #expect(MercMove.weekWreath.duration(.full) == 0.3)
        #expect(MercMove.loop.duration(.full) == 0.6)
        for move in MercMove.allCases where move.kind == .reaction && move != .laurelFlight && move != .flyIn {
            #expect(move.duration(.full) <= 0.65)
        }
        #expect(MercMove.laurelFlight.duration(.full) == 1.2)
        #expect(FrostedCommit.clearing == 0.2)
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - The drawing

@Suite("Merc's choreography")
struct MercChoreographyTests {
    private static let stage = MercStageMap(
        bounds: CGRect(x: 0, y: 0, width: 375, height: 560),
        rects: [
            .home: CGRect(x: 14, y: 200, width: 39, height: 44), .composer: CGRect(x: 14, y: 510, width: 347, height: 40),
            .card: CGRect(x: 14, y: 300, width: 347, height: 180), .panel: CGRect(x: 60, y: 190, width: 300, height: 90),
            .numbers: CGRect(x: 80, y: 260, width: 160, height: 24), .skill: CGRect(x: 90, y: 90, width: 180, height: 44),
            .retry: CGRect(x: 14, y: 220, width: 39, height: 44),
        ])

    private func each(_ move: MercMove, reduceMotion: Bool = false, lowPower: Bool = false, short: Bool = false,
                      map: MercStageMap = stage, _ check: (MercFrame, TimeInterval) -> Void) {
        var rig = Rig(reduceMotion: reduceMotion)
        if short { rig.played = Set(MercMove.allCases) }
        for event in recipe(move) { rig.send(event) }
        let start = rig.now, performer = MercPerformer()
        while rig.now < start + 2.5 {
            var sway = MercSway()
            sway.feed(tick: 1, at: rig.now)
            check(performer.frame(rig.state, sway: sway, map: map, now: rig.now,
                                  reduceMotion: reduceMotion, lowPower: lowPower), rig.now - start)
            rig.wait(1.0 / 60)
        }
    }

    @Test("Never more than 24 particles, always finite", arguments: MercMove.allCases)
    func particles(_ move: MercMove) {
        for short in [false, true] {
            each(move, short: short) { frame, _ in
                #expect(frame.particles.count <= 24)
                let finite = frame.particles.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.size.isFinite && $0.opacity <= 1 }
                #expect(finite)
            }
        }
    }

    @Test("The cap holds with several moves' particles at once")
    func cap() {
        var rig = Rig()
        rig.send(.firstTryCorrect)
        rig.wait(0.66)
        rig.send(.keptIt(skill: "s1"))
        rig.now += 0.6
        rig.send(.messageSent)
        rig.now += 0.3
        rig.send(.firstTokenWait)
        rig.wait(0.16)
        let frame = MercChoreography.frame(rig.state, sway: MercSway(), map: Self.stage, now: rig.now,
                                           reduceMotion: false, lowPower: false)
        #expect(frame.particles.count <= MercChoreography.maxParticles)
        #expect(MercChoreography.maxParticles == 24)
    }

    @Test("6 to 10 feathers on a first-try correct answer")
    func feathers() {
        for short in [false, true] {
            var most = 0
            each(.wingFlare, short: short) { frame, _ in most = max(most, frame.particles.filter { $0.shape == .feather }.count) }
            #expect((6...10).contains(most))
        }
    }

    @Test("Low Power drops every particle and keeps Merc", arguments: MercMove.allCases)
    func lowPower(_ move: MercMove) {
        each(move, lowPower: true) { frame, _ in
            #expect(frame.particles.isEmpty && frame.trail.points.isEmpty)
            #expect(frame.figure != nil)
        }
    }

    @Test("Squash and stretch stay under 10 percent", arguments: MercMove.allCases)
    func stretch(_ move: MercMove) {
        each(move) { frame, _ in
            guard let rig = frame.figure?.rig else { return }
            #expect(abs(rig.stretchX - 1) < 0.1)
            #expect(abs(rig.stretchY - 1) < 0.1)
        }
    }

    @Test("Reduced moves hold the same poses and sizes: no particles, lens, travel or turning", arguments: MercMove.allCases)
    func reduced(_ move: MercMove) {
        typealias Pose = MercSpec.Pose
        let stills = [Pose.listening, Pose.thinking, Pose.writing, Pose.asking, Pose.helping, Pose.proud, Pose.guarding,
                      Pose.perched, Pose.checking, Pose.leaning, Pose.tangled]
        var stands: Set<[Double]> = []
        each(move, reduceMotion: true) { frame, _ in
            #expect(frame.particles.isEmpty && frame.trail.points.isEmpty)
            #expect(frame.lens == nil)
            #expect((frame.knot?.pull ?? 0) == 0)
            guard let figure = frame.figure else { return }
            stands.insert([figure.x, figure.feet])
            #expect(figure.spin == 0)
            // One of the held stills, whole: never part way between two.
            #expect(stills.contains(figure.rig))
        }
        // Where he was and where he is, never in between.
        #expect(stands.count <= 3)
    }

    @Test("Under Reduce Motion he settles in his resting pose and asks for no more frames")
    func stillDrawing() {
        var rig = Rig(reduceMotion: true)
        rig.send(.messageSent)
        rig.wait(1)
        #expect(!rig.state.needsFrames(reduceMotion: true))
        let frame = MercChoreography.frame(rig.state, sway: MercSway(), map: Self.stage, now: rig.now,
                                           reduceMotion: true, lowPower: false)
        #expect(frame.figure?.rig == MercSpec.Pose.listening)
        #expect(frame.figure?.opacity == 1)
    }

    @Test("Standing, his feet never move and his size never changes",
          arguments: [MercMove.hover, .thinking, .writing, .checking, .leanIn])
    func planted(_ move: MercMove) {
        var feet: Set<Double> = [], places: Set<Double> = [], heights: Set<Double> = []
        each(move) { frame, t in
            guard t > 0.5, let figure = frame.figure else { return }
            feet.insert(figure.feet)
            places.insert(figure.x)
            heights.insert(figure.height)
            #expect(figure.rig.lift == 0 && figure.spin == 0 && figure.rig.leftLeg == 0 && figure.rig.rightLeg == 0)
        }
        #expect(feet.count == 1 && places.count == 1 && heights.count == 1)
    }

    @Test("Blinks are 4 to 7 seconds apart and always finish")
    func blinks() {
        for k in 0..<2000 {
            let gap = MercChoreography.blinkStart(k + 1) - MercChoreography.blinkStart(k)
            #expect(gap >= 4 && gap <= 7)
        }
        #expect(MercChoreography.eyeOpen(at: MercChoreography.blinkStart(9) + 0.1) < 0.2)
        #expect(MercChoreography.eyeOpen(at: MercChoreography.blinkStart(9) + 0.25) == 1)
    }

    @Test("The dash leaves the composer and lands at his place")
    func dash() throws {
        let performer = MercPerformer()
        var rig = Rig()
        rig.send(.messageSent)
        func figure() -> MercFigure? {
            performer.frame(rig.state, map: Self.stage, now: rig.now, reduceMotion: false, lowPower: false).figure
        }
        let start = try #require(figure())
        #expect(abs(start.feet - 510) < 1)
        // Nothing of him shows on the composer before he moves.
        #expect(start.opacity == 0)
        rig.now += 0.449
        let end = try #require(figure())
        #expect(abs(end.x - 33.5) < 0.5)
        #expect(abs(end.feet - 244) < 0.5)
    }

    @Test("A cut-off move blends out: no jump between two frames")
    func noJumps() throws {
        for cut in [0.05, 0.15, 0.3, 0.42] {
            let performer = MercPerformer()
            var rig = Rig()
            func figure() -> MercFigure? {
                performer.frame(rig.state, map: Self.stage, now: rig.now, reduceMotion: false, lowPower: false).figure
            }
            _ = figure()
            rig.send(.cardReady(onScreen: true))
            for _ in 0..<Int(cut * 120) { _ = figure(); rig.wait(1.0 / 120) }
            let before = try #require(figure())
            rig.send(.streaming(tick: 1))
            let after = try #require(figure())
            #expect(abs(before.x - after.x) < 0.01 && abs(before.feet - after.feet) < 0.01)
            #expect(abs(before.height - after.height) < 0.01 && abs(before.spin - after.spin) < 0.01)
        }
    }

    @Test("Sway follows the text and stops when it stalls")
    func sway() {
        var sway = MercSway()
        for i in 0..<10 { sway.feed(tick: i + 1, at: Double(i) * 0.05) }
        #expect(sway.value(at: 0.45) > 0.6)
        #expect(sway.value(at: 1.45) < 0.03)
        // The same count again isn't new text.
        sway.feed(tick: 10, at: 1.45)
        #expect(sway.value(at: 1.45) < 0.03)
        sway.stop()
        #expect(sway.value(at: 1.5) == 0)
    }

    @Test("With nothing marked he still has a place, and a missing home hides him")
    func missingPlaces() {
        for move in MercMove.allCases {
            each(move, map: .inline(size: 60)) { frame, _ in #expect(frame.figure != nil) }
        }
        let empty = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 300, height: 300), rects: [:])
        each(.wingFlare, map: empty) { frame, _ in #expect(frame == MercFrame(bottom: frame.bottom)) }
    }
}

// MARK: - On a real page

@Suite("Merc among what is on the page")
struct MercPageTests {
    private static let home = CGRect(x: 14, y: 250, width: 36, height: 60)
    private static let panel = CGRect(x: 66, y: 240, width: 44, height: 64)
    private static let card = CGRect(x: 14, y: 400, width: 347, height: 130)
    private static let slot = CGRect(x: 26, y: 348, width: 44, height: 82)
    private static let composer = CGRect(x: 14, y: 510, width: 347, height: 40)

    private func map(_ rects: [MercSpot: CGRect], height: CGFloat = 560, keepClear: [CGRect] = []) -> MercStageMap {
        MercStageMap(bounds: CGRect(x: 0, y: 0, width: 375, height: height), rects: rects, keepClear: keepClear,
                     peeksElsewhere: rects[.pill] != nil)
    }

    private func draw(_ rig: Rig, _ map: MercStageMap, _ performer: MercPerformer = MercPerformer()) -> MercFrame {
        performer.frame(rig.state, map: map, now: rig.now, reduceMotion: rig.reduceMotion, lowPower: false)
    }

    /// Every frame of `seconds`, at 120 a second.
    private func play(_ rig: inout Rig, _ map: MercStageMap, _ performer: MercPerformer, _ seconds: Double) -> [MercFigure] {
        (0..<Int(seconds * 120)).compactMap { _ in
            defer { rig.wait(1.0 / 120) }
            return draw(rig, map, performer).figure
        }
    }

    @Test("Stepping aside starts at the panel, though the panel has gone", arguments: [false, true])
    func stepsAside(_ still: Bool) throws {
        let covered = map([.home: Self.home, .panel: Self.panel]), open = map([.home: Self.home])
        let performer = MercPerformer()
        var rig = Rig(reduceMotion: still)
        rig.send(.commitPromptShown)
        rig.wait(1)
        let before = try #require(draw(rig, covered, performer).figure)
        #expect(abs(before.x - Double(Self.panel.midX)) < 0.5)
        rig.send(.committed)
        var last = before
        while rig.state.reaction != nil {
            let now = try #require(draw(rig, open, performer).figure)
            // Moving, never jumping; reduced, he may only change place unseen.
            if still {
                #expect(now.x == last.x || (now.opacity < 0.2 && last.opacity < 0.2))
            } else {
                #expect(abs(now.x - last.x) < 12)
            }
            last = now
            rig.wait(1.0 / 120)
        }
        #expect(abs(last.x - Double(Self.home.midX)) < 1)
    }

    @Test("A place that has gone is forgotten once he has left it")
    func forgets() throws {
        let performer = MercPerformer()
        var rig = Rig()
        rig.send(.commitPromptShown)
        rig.wait(1)
        _ = draw(rig, map([.home: Self.home, .panel: Self.panel]), performer)
        rig.send(.committed)
        let open = map([.home: Self.home])
        _ = play(&rig, open, performer, 1)
        let there = try #require(draw(rig, open, performer).figure)
        // The next move sets off from where he stands, not from the old panel.
        rig.send(.wrongAnswer)
        let next = try #require(draw(rig, open, performer).figure)
        #expect(abs(next.x - there.x) < 0.01 && abs(next.feet - there.feet) < 0.01)
    }

    @Test("The peek comes up once", arguments: [false, true])
    func peek(_ short: Bool) throws {
        var rig = Rig()
        if short { rig.played = [.peek] }
        rig.wait(2)
        rig.send(.cardReady(onScreen: false))
        // `MercPeek`'s own map: one slot that is both places.
        let slot = CGRect(x: 0, y: 0, width: 46, height: 52)
        let own = MercStageMap(bounds: slot, rects: [.home: slot, .pill: slot], fits: [.home: .fill, .pill: .fill])
        let performer = MercPerformer()
        let first = try #require(draw(rig, own, performer).figure)
        let ground = Double(slot.height * MercSpec.solesShare)
        #expect(first.feet - ground > 20)
        var last = first.feet
        for _ in 0..<60 {
            rig.wait(1.0 / 120)
            let feet = try #require(draw(rig, own, performer).figure).feet
            #expect(feet <= last + 0.001)
            last = feet
        }
        #expect(abs(last - ground) < 0.01)
    }

    @Test("On the stage he fades from where he was as he goes to peek", arguments: [false, true])
    func leavesToPeek(_ still: Bool) {
        let page = map([.home: Self.home, .pill: CGRect(x: 200, y: 500, width: 46, height: 32)])
        var rig = Rig(reduceMotion: still)
        rig.send(.cardReady(onScreen: false))
        var last = 1.0
        let performer = MercPerformer()
        for _ in 0..<40 {
            let figure = draw(rig, page, performer).figure
            if let figure { #expect(abs(figure.x - Double(Self.home.midX)) < 1) }
            #expect((figure?.opacity ?? 0) <= last)
            last = figure?.opacity ?? 0
            rig.wait(1.0 / 120)
        }
        #expect(last == 0)
    }

    @Test("Special delivery: a dip, off in a curve, wings open to brake, and both feet down by 350 ms")
    func delivery() throws {
        let page = map([.home: Self.home, .besideCard: Self.slot, .card: Self.card])
        let performer = MercPerformer()
        var rig = Rig()
        rig.wait(1)
        let from = try #require(draw(rig, page, performer).figure)
        rig.send(.cardReady(onScreen: true))
        let figures = play(&rig, page, performer, 0.6)
        func at(_ t: Double) -> MercFigure { figures[Int(t * 120)] }
        // 0–80: he sights the card and dips, feet still down.
        #expect(abs(at(0.06).x - from.x) < 0.5 && abs(at(0.06).feet - from.feet) < 0.5)
        #expect(at(0.05).rig.crouch > from.rig.crouch + 3)
        #expect(at(0.07).rig.gaze.height > 1)
        // 80–270: wings back and feet trailing.
        #expect(at(0.18).rig.wings > 20 && at(0.18).rig.leftLeg != 0)
        #expect(at(0.18).rig.shadowOpacity < 0.1)
        // From 350 on nothing moves his feet.
        for figure in figures[Int(0.352 * 120)...] {
            #expect(abs(figure.feet - Double(Self.slot.maxY)) < 0.5 && abs(figure.x - Double(Self.slot.midX)) < 0.5)
        }
        // His knees give, and by 460 he is still and in the asking pose.
        #expect(at(0.4).rig.crouch > 2)
        #expect(abs(at(0.5).rig.rightArm.upper - MercSpec.Pose.asking.rightArm.upper) < 3)
    }

    @Test("He reaches the size of the question on the way: nothing grows after he lands")
    func grownByLanding() throws {
        let page = map([.home: Self.home, .besideCard: Self.slot, .card: Self.card])
        let performer = MercPerformer()
        var rig = Rig()
        rig.wait(1)
        _ = draw(rig, page, performer)
        rig.send(.cardReady(onScreen: true))
        let figures = play(&rig, page, performer, 1)
        for figure in figures[Int(0.36 * 120)...] { #expect(abs(figure.visible - 60) < 0.01) }
    }

    @Test("With text in the way he goes out in one place and in at the other, and crosses none of it")
    func local() throws {
        let text = CGRect(x: 14, y: 312, width: 347, height: 34), body = CGRect(x: 14, y: 432, width: 347, height: 98)
        let page = map([.home: Self.home, .besideCard: Self.slot, .card: Self.card], keepClear: [text, body])
        let performer = MercPerformer()
        var rig = Rig()
        rig.wait(1)
        let from = try #require(draw(rig, page, performer).figure)
        rig.send(.cardReady(onScreen: true))
        var seen = 0
        for figure in play(&rig, page, performer, 0.6) where figure.opacity > 0.02 {
            let atHome = abs(figure.x - from.x) < 0.5 && abs(figure.feet - from.feet) < 0.5
            let atCard = abs(figure.x - Double(Self.slot.midX)) < 0.5 && abs(figure.feet - Double(Self.slot.maxY)) < 9
            #expect(atHome || atCard)
            if atCard { seen += 1 }
        }
        #expect(seen > 30)
    }

    @Test("Whatever way he takes, none of him flies over a marked area")
    func neverOver() {
        var generator = SplitMix(seed: 7)
        var flown = 0
        for _ in 0..<150 {
            func n(_ range: ClosedRange<Int>) -> CGFloat {
                CGFloat(range.lowerBound + Int(generator.next() % UInt64(range.count)))
            }
            let slot = CGRect(x: n(14...300), y: n(200...380), width: 44, height: 82)
            let ends = [Self.home, slot].map { MercFigure.body(x: $0.midX, feet: $0.maxY, visible: 62) }
            let areas = (0..<3).map { _ in CGRect(x: n(0...250), y: n(0...460), width: n(40...200), height: n(20...90)) }
                .filter { area in !ends.contains { $0.intersects(area) } }
            let page = map([.home: Self.home, .besideCard: slot], keepClear: areas)
            let performer = MercPerformer()
            var rig = Rig()
            rig.wait(1)
            _ = draw(rig, page, performer)
            rig.send(.cardReady(onScreen: true))
            for figure in play(&rig, page, performer, 0.5) where figure.opacity > 0.02 {
                if figure.rig.shadowOpacity < 0.1 { flown += 1 }
                let hit = areas.contains { $0.insetBy(dx: 3, dy: 3).intersects(figure.body) }
                #expect(!hit)
            }
        }
        #expect(flown > 500)
    }

    @Test("Between the end of a check and its result he goes on thinking, and never shrinks on the card")
    func betweenCheckAndResult() throws {
        let page = map([.home: Self.home, .besideCard: Self.slot, .card: Self.card])
        let performer = MercPerformer()
        var rig = Rig()
        rig.send(.cardReady(onScreen: true))
        _ = play(&rig, page, performer, 1.5)
        rig.send(.firstTokenWait)
        let thinking = try #require(play(&rig, page, performer, 1.2).last)
        rig.send(.streamEnded)
        for figure in play(&rig, page, performer, 0.2) {
            #expect(abs(figure.rig.rightArm.fore - thinking.rig.rightArm.fore) < 12)
            #expect(figure.height > thinking.height - 1)
        }
        // No result after all: back to asking.
        let after = try #require(play(&rig, page, performer, 0.8).last)
        #expect(abs(after.rig.rightArm.fore - MercSpec.Pose.asking.rightArm.fore) < 12)
    }

    @Test("Whatever interrupts him, he never jumps: only out of sight does he change place")
    func continuous() {
        let page = map([.home: Self.home, .besideCard: Self.slot, .card: Self.card, .composer: Self.composer,
                        .panel: Self.panel, .retry: CGRect(x: 60, y: 250, width: 36, height: 60)])
        for seed in 1...6 as ClosedRange<UInt64> {
            var generator = SplitMix(seed: seed)
            let performer = MercPerformer()
            var rig = Rig()
            var last: MercFigure?, before = ""
            for step in 0..<6000 {
                if step % 9 == 0, generator.next() % 3 == 0 {
                    rig.send(sample(MercEvent.Kind.allCases[Int(generator.next() % UInt64(MercEvent.Kind.allCases.count))]))
                }
                let figure = draw(rig, page, performer).figure
                if let a = last, let b = figure, a.opacity > 0.12, b.opacity > 0.12 {
                    let what = "seed \(seed), step \(step): \(before) to \(rig.state.current.move) at \(rig.state.place)"
                    #expect(hypot(a.x - b.x, a.feet - b.feet) < 32, "\(what)")
                    #expect(abs(a.height - b.height) < 6, "\(what)")
                }
                last = figure
                before = "\(rig.state.current.move) at \(rig.state.place)"
                rig.wait(1.0 / 120)
            }
        }
    }

    @Test("A list that scrolls under a flight takes him along")
    func scrolls() throws {
        let performer = MercPerformer()
        var rig = Rig()
        func page(_ dy: CGFloat) -> MercStageMap {
            map([.home: Self.home.offsetBy(dx: 0, dy: dy), .besideCard: Self.slot.offsetBy(dx: 0, dy: dy)])
        }
        rig.wait(1)
        _ = draw(rig, page(0), performer)
        rig.send(.cardReady(onScreen: true))
        var last: MercFigure?
        for i in 0..<72 {
            let figure = try #require(draw(rig, page(-CGFloat(i)), performer).figure)
            if let last { #expect(hypot(figure.x - last.x, figure.feet - last.feet) < 20) }
            last = figure
            rig.wait(1.0 / 120)
        }
        #expect(abs((last?.feet ?? 0) - Double(Self.slot.maxY - 71)) < 0.5)
    }

    @Test("An answer tapped before he lands goes straight to the wait, from where he is in the air")
    func tappedEarly() throws {
        let page = map([.home: Self.home, .besideCard: Self.slot, .card: Self.card])
        let performer = MercPerformer()
        var rig = Rig()
        rig.wait(1)
        _ = draw(rig, page, performer)
        rig.send(.cardReady(onScreen: true))
        _ = play(&rig, page, performer, 0.2)
        let before = try #require(draw(rig, page, performer).figure)
        rig.send(.firstTokenWait)
        #expect(rig.state.reaction == nil && rig.state.current.move == .thinking)
        // The card he was bringing finishes unfolding on its own.
        #expect(rig.state.companions[.specialDelivery] != nil)
        let after = try #require(draw(rig, page, performer).figure)
        #expect(hypot(before.x - after.x, before.feet - after.feet) < 0.01)
        let end = try #require(play(&rig, page, performer, 0.5).last)
        #expect(abs(end.feet - Double(Self.slot.maxY)) < 0.01)
        #expect(end.rig.rightArm.depth == .overFace)
    }

    @Test("A card keeps all the room he stands in")
    func headroom() throws {
        for spot in [MercSpot.besideCard, .perch] {
            let stand = try #require(map([.home: Self.home, .card: Self.card]).marked(spot))
            #expect(stand.feet == Double(Self.card.minY))
            #expect(CGFloat(stand.room) * (1 + MercSpec.reachAbove) <= MercSpec.headroom)
        }
        #expect(MercHeadroom.room(spaceAbove: 0) == MercSpec.headroom)
        #expect(MercHeadroom.room(spaceAbove: 10) == MercSpec.headroom - 10)
        #expect(MercHeadroom.room(spaceAbove: .infinity) == 0)
    }

    @Test("The trail runs from a point to where he is, and is gone 300 ms after him")
    func trail() throws {
        let page = map([.home: Self.home, .composer: Self.composer])
        let performer = MercPerformer()
        var rig = Rig()
        rig.send(.messageSent)
        _ = draw(rig, page, performer)
        rig.now += 0.25
        let frame = draw(rig, page, performer)
        let points = frame.trail.points
        let figure = try #require(frame.figure)
        let head = try #require(points.last)
        #expect(abs(head.x - figure.x) < 0.5 && figure.body.contains(CGPoint(x: head.x, y: head.y)))
        #expect(zip(points, points.dropFirst()).allSatisfy { $0.width < $1.width && $0.life < $1.life })
        #expect((points.first?.width ?? 9) < 1)
        rig.wait(0.33 + 0.3 - 0.25)
        #expect(draw(rig, page, performer).trail.points.allSatisfy { $0.life < 0.01 })
    }

    @Test("Special delivery leaves no trail behind it")
    func noTrail() {
        let page = map([.home: Self.home, .besideCard: Self.slot])
        let performer = MercPerformer()
        var rig = Rig()
        rig.send(.cardReady(onScreen: true))
        for _ in 0..<60 {
            let frame = draw(rig, page, performer)
            #expect(frame.trail.points.isEmpty && frame.particles.isEmpty)
            rig.wait(1.0 / 120)
        }
    }

    @Test("The knot goes over and under three times, and pulls out straight")
    func knot() {
        #expect(MercShapes.overs(MercShapes.knotLine(pull: 0)).count == 3)
        let straight = MercShapes.knotLine(pull: 1)
        #expect(MercShapes.overs(straight).isEmpty)
        #expect(straight.allSatisfy { abs($0.y - 0.5) < 0.001 })
    }
}

// MARK: - The laurel

@Suite("Laurel flight")
struct MercLaurelTests {
    /// What the badge draws the laurel at.
    private func shown(_ rig: Rig) -> Double {
        if rig.state.laurelWaits(for: "s1") { return 0 }
        let play = rig.state.companions[.laurelFlight]
        return LaurelBadge<Never>.opacity(play, play.map { rig.now - $0.startedAt } ?? 0)
    }

    /// Runs on for `seconds` and returns the laurel's opacity each frame.
    private func watch(_ rig: inout Rig, _ seconds: Double) -> [Double] {
        var seen = [shown(rig)]
        for _ in 0..<Int(seconds * 120) {
            rig.wait(1.0 / 120)
            seen.append(shown(rig))
        }
        return seen
    }

    private func onlyRises(_ seen: [Double]) -> Bool { zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 } }

    @Test("Behind another reaction it comes once and stays")
    func afterWingFlare() {
        var rig = Rig()
        rig.send(.firstTryCorrect)
        rig.send(.keptIt(skill: "s1"))
        let seen = watch(&rig, 3)
        #expect(rig.moves == [.wingFlare, .laurelFlight])
        #expect(seen.first == 0 && seen.last == 1)
        #expect(onlyRises(seen))
    }

    @Test("Text that goes on too long costs the flight, not the laurel")
    func dropped() {
        var rig = Rig()
        rig.send(.streaming(tick: 1))
        rig.send(.keptIt(skill: "s1"))
        let seen = watch(&rig, 5)
        #expect(!rig.moves.contains(.laurelFlight))
        #expect(rig.flown.isEmpty)
        #expect(seen.last == 1 && onlyRises(seen))
        // It fades in; it doesn't pop.
        #expect(seen.contains { $0 > 0.2 && $0 < 0.8 })
    }

    @Test("A new message, an error or a touch while it waits leaves it in place")
    func interrupted() {
        for event in [MercEvent.messageSent, .errorShown] {
            var rig = Rig()
            rig.send(.firstTryCorrect)
            rig.send(.keptIt(skill: "s1"))
            rig.send(event)
            let seen = watch(&rig, 1)
            #expect(seen.last == 1 && onlyRises(seen))
        }
        var rig = Rig()
        rig.send(.firstTryCorrect)
        rig.send(.keptIt(skill: "s1"))
        rig.state.touch(rig.context)
        #expect(shown(rig) == 1)
    }

    @Test("The drawn laurel comes up only once the feathers are in place", arguments: [MercVariant.full, .short])
    func landing(_ variant: MercVariant) {
        let name = CGRect(x: 92, y: 120, width: 190, height: 50)
        let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 375, height: 560),
                               rects: [.home: CGRect(x: 14, y: 250, width: 44, height: 50), .skill: name])
        var rig = Rig()
        if variant == .short { rig.played = [.laurelFlight] }
        rig.send(.keptIt(skill: "s1"))
        let leaves = MercLaurel.leaves(around: name)
        for opacity in watch(&rig, 0) { #expect(opacity == 0) }
        while rig.state.reaction != nil {
            if shown(rig) > 0 {
                let frame = MercChoreography.frame(rig.state, sway: MercSway(), map: map, now: rig.now,
                                                   reduceMotion: false, lowPower: false)
                let landed = zip(frame.particles, leaves).allSatisfy {
                    abs($0.x - Double($1.x)) < 0.5 && abs($0.y - Double($1.y)) < 0.5
                }
                #expect(frame.particles.count == MercLaurel.leafCount && landed)
            }
            rig.wait(1.0 / 120)
        }
        #expect(shown(rig) == 1)
    }

    @Test("He never crosses the name or anything marked, wherever it and he are: with no way round he stays")
    func clearOfTheName() throws {
        let names = [
            CGRect(x: 92, y: 104, width: 190, height: 50), CGRect(x: 92, y: 20, width: 190, height: 50),
            CGRect(x: 14, y: 220, width: 200, height: 44), CGRect(x: 160, y: 220, width: 201, height: 44),
            CGRect(x: 8, y: 300, width: 359, height: 50), CGRect(x: 92, y: 470, width: 190, height: 50),
        ]
        let homes = [CGPoint(x: 36, y: 60), CGPoint(x: 36, y: 440), CGPoint(x: 330, y: 440), CGPoint(x: 187, y: 440)]
        var flown = 0
        for size in [44.0, 60.0] {
            for name in names {
                for home in homes {
                    let box = CGRect(x: home.x - 22, y: home.y - size, width: 44, height: size)
                    guard !box.intersects(name) else { continue }
                    let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 375, height: 560),
                                           rects: [.home: box, .skill: name], keepClear: [name])
                    var rig = Rig()
                    rig.send(.keptIt(skill: "s1"))
                    let route = MercRoute.plan(try #require(rig.plays.last), .init(state: rig.state, map: map, now: rig.now))
                    guard route.way == .fly, let path = route.laurel else {
                        #expect(route.way == .stay)
                        continue
                    }
                    flown += 1
                    let h = route.height
                    let crosses = (0...200).contains { i in
                        let p = path.point(Double(i) / 200)
                        return CGRect(x: p.x - h * 0.4, y: p.y - h * 0.48, width: h * 0.8, height: h * 0.96)
                            .intersects(name.insetBy(dx: 2, dy: 2))
                    }
                    #expect(!crosses, "name \(name), home \(home), size \(size)")
                    let start = path.point(0), end = path.point(1)
                    #expect(abs(start.x - end.x) + abs(start.y - end.y) < 0.1)
                    #expect(abs(start.x - home.x) < 0.1)
                }
            }
        }
        // It isn't only ever staying put.
        #expect(flown >= 5)
    }

    @Test("Where he can't fly, the leaves draw in round the name and he keeps his place")
    func staysPut() throws {
        let name = CGRect(x: 92, y: 120, width: 190, height: 50)
        let map = MercStageMap(bounds: CGRect(x: 0, y: 0, width: 375, height: 560),
                               rects: [.home: CGRect(x: 14, y: 250, width: 44, height: 46), .skill: name],
                               keepClear: [CGRect(x: 0, y: 60, width: 375, height: 180)])
        let performer = MercPerformer()
        var rig = Rig()
        rig.send(.keptIt(skill: "s1"))
        var leaves = 0
        while rig.state.reaction != nil {
            let frame = performer.frame(rig.state, map: map, now: rig.now, reduceMotion: false, lowPower: false)
            let figure = try #require(frame.figure)
            #expect(abs(figure.x - 36) < 0.01 && abs(figure.feet - 296) < 0.01)
            #expect(frame.trail.points.isEmpty)
            leaves = max(leaves, frame.particles.count)
            rig.wait(1.0 / 60)
        }
        #expect(leaves == MercLaurel.leafCount)
    }
}

// MARK: - The companions

@Suite("What Merc delivers")
struct MercCompanionTests {
    private func play(_ move: MercMove, _ variant: MercVariant = .full) -> MercPlay {
        MercPlay(id: 1, move: move, variant: variant, startedAt: 0)
    }

    @Test("A card can be tapped from its first frame", arguments: MercVariant.allCases)
    func hittable(_ variant: MercVariant) {
        for move in [MercMove.specialDelivery, .sideBySide] {
            let first = MercCardDelivery.look(play(move, variant), 0)
            // SwiftUI gives no touches to a view at zero opacity.
            #expect(first.opacity >= 0.3)
            #expect(first.scale >= 0.96)
            let last = MercCardDelivery.look(play(move, variant), move.duration(variant))
            #expect(last.opacity == 1)
            #expect(abs(last.scale - 1) < 0.002)
        }
        #expect(MercCardDelivery.look(nil, 0).opacity == 1)
    }

    @Test("Options arrive 60 ms apart and all make it")
    func options() {
        let delivery = play(.specialDelivery)
        for i in 0..<4 {
            let start = Double(i) * 0.06
            #expect(MercOptionArrival.arrival(delivery, start, index: i) == 0)
            #expect(MercOptionArrival.arrival(delivery, start + 0.08, index: i) > 0)
        }
        for variant in [MercVariant.full, .short] {
            let p = play(.specialDelivery, variant)
            for i in 0..<9 { #expect(MercOptionArrival.arrival(p, p.duration, index: i) == 1) }
        }
        #expect(MercOptionArrival.arrival(play(.specialDelivery, .reduced), 0, index: 3) == 1)
    }

    @Test("The answer is sharp 200 ms after the tap")
    func frost() {
        #expect(FrostedCommit.frost(play(.stepAside), 0) == 1)
        #expect(FrostedCommit.frost(play(.stepAside), 0.2) == 0)
        #expect(FrostedCommit.frost(nil, 0) == 0)
    }

    @Test("The seal stamps from 1.15 and the reduced one doesn't move")
    func seal() {
        #expect(abs(CheckedSeal.look(play(.seal), 0).x - 1.15) < 0.001)
        #expect(abs(CheckedSeal.look(play(.seal), 0.25).y - 1) < 0.001)
        #expect(CheckedSeal.look(play(.seal, .reduced), 0).x == 1)
    }

    @Test("The wreath has one leaf per study day and only grows")
    func wreath() {
        for days in 0...7 { #expect(WeekWreath.grown(days: days, nil, 0) == Double(days)) }
        var last = 0.0
        for step in 0...10 {
            let grown = WeekWreath.grown(days: 3, play(.weekWreath), Double(step) * 0.015)
            #expect(grown >= last && grown > 2)
            last = grown
        }
        // A new week: a sprig, with no play and nothing to lose.
        #expect(WeekWreath.grown(days: 0, play(.weekWreath), 0.1) == 0)
        #expect(Set((0..<7).map { WeekWreath.angle($0) }).count == 7)
    }

    @Test("The knot pulls straight, or fades where it is when reduced")
    func knot() {
        #expect(KnotView.look(isTied: true, nil, 0).pull == 0)
        #expect(KnotView.look(isTied: false, play(.knotPull), 0.35).opacity == 0)
        #expect(KnotView.look(isTied: false, play(.knotPull, .reduced), 0.1).pull == 0)
        #expect(KnotView.look(isTied: false, nil, 0).opacity == 0)
    }
}

// MARK: - MercMotion

@MainActor
private final class Bench {
    var now: TimeInterval = 500
    var still = false
    var saver = false
    var day = "2026-1-5"
    var hapticsOn = true
    var haptics: [MercHaptic] = []
    let session = MercSession()
    let laurels = MercLaurelMemory()

    func motion() -> MercMotion {
        MercMotion(
            clock: MercClock(now: { self.now },
                             sleep: { _ in try await Task.sleep(for: .seconds(3600)) }),
            conditions: MercConditions(reduceMotion: { self.still }, lowPower: { self.saver }),
            session: session, laurels: laurels,
            haptics: MercHaptics(isEnabled: { self.hapticsOn }, play: { self.haptics.append($0) }),
            today: { self.day }
        )
    }
}

@MainActor
@Suite("MercMotion")
struct MercMotionTests {
    @Test("Haptics on send, first-try correct and Kept it, and nothing else")
    func haptics() {
        let bench = Bench()
        let motion = bench.motion()
        for kind in MercEvent.Kind.allCases { motion.send(sample(kind)) }
        #expect(bench.haptics == [.sent, .firstTryCorrect, .keptIt])
        bench.hapticsOn = false
        motion.send(.messageSent)
        #expect(bench.haptics.count == 3)
    }

    @Test("The session's first full version counts for every chat")
    func session() {
        let bench = Bench()
        bench.motion().send(.firstTryCorrect)
        let second = bench.motion()
        second.send(.firstTryCorrect)
        #expect(second.state.reaction?.variant == .short)
    }

    @Test("The laurel flies again tomorrow")
    func laurelTomorrow() {
        let bench = Bench()
        let motion = bench.motion()
        func flies() -> Bool {
            motion.send(.keptIt(skill: "s"))
            let flew = motion.state.reaction?.move == .laurelFlight
            motion.touch()
            return flew
        }
        #expect(flies())
        #expect(!flies())
        bench.day = "2026-1-6"
        #expect(flies())
    }

    @Test("The laurel store keeps today only and can be erased")
    func laurelStore() throws {
        let name = "merc-laurel-tests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let store = MercLaurelDefaults(defaults)
        store.recordFlight("a", on: "d1")
        #expect(store.hasFlown("a", on: "d1"))
        #expect(!store.hasFlown("a", on: "d2"))
        store.recordFlight("b", on: "d2")
        #expect(!store.hasFlown("a", on: "d1"))
        store.erase()
        #expect(defaults.object(forKey: MercLaurelDefaults.key) == nil)
        defaults.removePersistentDomain(forName: name)
    }

    @Test("Reduce Motion turned on mid-session applies to the next event")
    func reduceMotionLater() {
        let bench = Bench()
        let motion = bench.motion()
        bench.still = true
        motion.send(.messageSent)
        #expect(motion.reduceMotion)
        #expect(motion.state.reaction?.variant == .reduced)
    }

    @Test("At rest no timer is left, and under Reduce Motion no frames")
    func atRest() {
        let bench = Bench()
        bench.still = true
        let motion = bench.motion()
        #expect(!motion.hasTimer)
        #expect(!motion.drawsFrames)
        motion.send(.messageSent)
        #expect(motion.hasTimer)
        #expect(motion.drawsFrames)
        bench.now += 2
        motion.touch()
        motion.setActive(false)
        motion.setActive(true)
        #expect(!motion.hasTimer)
        #expect(!motion.drawsFrames)
    }

    @Test("In the background everything stops, and a finished move isn't replayed")
    func background() {
        let bench = Bench()
        let motion = bench.motion()
        motion.send(.firstTryCorrect)
        motion.setActive(false)
        #expect(!motion.hasTimer)
        #expect(!motion.drawsFrames)
        let plays = motion.log
        bench.now += 60
        motion.setActive(true)
        #expect(motion.state.reaction == nil)
        #expect(motion.log == plays)
    }

    @Test("Scrolled away he stops drawing")
    func hidden() {
        let motion = Bench().motion()
        #expect(motion.drawsFrames)
        motion.setVisible(false)
        #expect(!motion.drawsFrames)
    }

    @Test("Under a sheet he stops drawing, whatever the scroll view says meanwhile")
    func covered() {
        let motion = Bench().motion()
        motion.setCovered(true)
        motion.setVisible(false)
        motion.setVisible(true)
        #expect(!motion.drawsFrames)
        motion.setCovered(false)
        #expect(motion.drawsFrames)
    }

    @Test("A token mid-stream changes nothing the screen observes")
    func tokensAreQuiet() {
        let motion = Bench().motion()
        motion.send(.streaming(tick: 1))
        let state = motion.state
        for i in 2..<50 { motion.send(.streaming(tick: i)) }
        #expect(motion.state == state)
        #expect(motion.log.filter { $0 == "writing:full" }.count == 1)
    }

    @Test("The log names moves and variants only")
    func log() {
        let motion = Bench().motion()
        motion.send(.keptIt(skill: "photosynthesis"))
        #expect(motion.log == ["laurelFlight:full"])
    }

    @Test("The live clock ends a reaction by itself")
    func liveClock() async throws {
        let bench = Bench()
        let motion = MercMotion(
            conditions: MercConditions(reduceMotion: { false }, lowPower: { false }),
            session: bench.session, laurels: bench.laurels, haptics: .silent)
        motion.send(.wrongAnswer)
        #expect(motion.state.reaction != nil)
        for _ in 0..<100 where motion.hasTimer { try await Task.sleep(for: .milliseconds(50)) }
        #expect(motion.state.reaction == nil)
        #expect(!motion.hasTimer)
    }
}
