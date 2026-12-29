import Foundation

/// Who stands on a `mercStage`, and since when.
public struct CastTurn: Equatable, Sendable {
    public internal(set) var member: CastMember = .merc
    /// Who it was before; nil if nobody saw them change.
    var previous: CastMember?
    var at: TimeInterval = -.infinity
    /// They came in with their own gesture.
    var acts = false
}

/// A helper in Merc's place on the stage. The same places, sizes and events
/// that move Merc set where they stand and what they do. They don't fly: they
/// go out in one place and come in at the next.
final class CastStage {
    private let actor = CastActor()
    private var place: (stand: Stand, since: TimeInterval)?
    private var isShown = false

    /// A spot, and the message it belongs to: a send moves "home" to the new
    /// reply, which is another place (Merc has his dash for it).
    private struct Stand: Equatable {
        var spot: MercSpot
        var dash: Int?
    }
    private var dash: Int?

    /// One leaves, then the other comes.
    static func leaving(_ t: TimeInterval) -> Double { 1 - MercChoreography.ease(t / 0.12) }
    static func arriving(_ t: TimeInterval) -> Double { MercChoreography.ease((t - 0.08) / 0.16) }

    static func cue(_ state: MercMotionState) -> CastCue {
        switch state.reaction?.move {
        case .wingFlare, .nod: return .pleased
        case .headTilt: return .kind
        default: break
        }
        switch state.phase {
        case .waitingFirstToken, .checking: return .working
        case .streaming: return .speaking
        default: return .ready
        }
    }

    /// Changes `frame`, which has Merc in it, to who is really there.
    /// `isPaused`: no frame follows this one, so nobody is on their way.
    func apply(_ turn: CastTurn, to frame: inout MercFrame, _ scene: MercChoreography.Scene, isPaused: Bool = false) {
        let since = scene.now - turn.at, isStill = scene.reduceMotion || isPaused
        if let play = scene.state.reaction, play.move == .dash { dash = play.id }
        let stand = Stand(spot: scene.state.place, dash: dash)
        if turn.member == .merc {
            guard let old = turn.previous, !isStill else { return isShown = false }
            if Self.arriving(since) < 1 { frame.figure?.opacity *= Self.arriving(since) }
            // Only from where they stood: not out of a place they never had.
            if isShown, Self.leaving(since) > 0, place?.stand == stand {
                frame.cast = figure(old, .ready, scene).map { [faded($0, Self.leaving(since))] } ?? []
            } else {
                isShown = false
                place = nil
            }
            return
        }
        frame.particles = []
        frame.trail = MercTrail()
        frame.lens = nil
        let out = turn.previous == nil || isStill ? 0 : Self.leaving(since)
        if turn.previous == .merc, out > 0 { frame.figure?.opacity *= out } else { frame.figure = nil }
        guard !scene.state.isOffstage, !MercChoreography.fadesOut(scene) else { return }
        let state = scene.state
        if place?.stand != stand {
            // The first place needs no entrance of its own.
            place = (stand, place == nil ? -.infinity : scene.now)
        }
        var cue = Self.cue(state)
        if cue == .ready, turn.acts, since < CastActing.actLength { cue = .act }
        guard var f = figure(turn.member, cue, scene) else { return }
        if !isStill {
            if turn.previous != nil { f.opacity *= Self.arriving(since) }
            f.opacity *= MercChoreography.ease((scene.now - (place?.since ?? -.infinity)) / 0.18)
        }
        isShown = true
        frame.cast = [f]
    }

    private func faded(_ figure: CastFigure, _ opacity: Double) -> CastFigure {
        var f = figure
        f.opacity *= opacity
        return f
    }

    private func figure(_ member: CastMember, _ cue: CastCue, _ scene: MercChoreography.Scene) -> CastFigure? {
        guard let stand = scene.map.stand(scene.state.place) else { return nil }
        let art = stand.height(MercChoreography.role(scene.state.current.move, scene.state, scene.map), of: member)
        let goal = Double(MercSpec.visibleHeight(art: art))
        let f = CastFigure(member: member, x: stand.x, feet: stand.feet,
                           height: stand.isFilled ? goal : actor.height(goal, now: scene.now, isStill: scene.reduceMotion),
                           moment: actor.moment(member, cue, now: scene.now, isStill: scene.reduceMotion))
        let body = MercFigure.body(x: f.x, feet: f.feet, visible: f.height)
        return scene.map.seen.intersects(body) ? f : nil
    }
}
