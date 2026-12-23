import CoreGraphics
import Foundation

/// Every move as a function of time: no state, no clock, no view. The same
/// inputs always give the same frame. Sizes, timings and poses are
/// `MercSpec`'s; where he goes is `MercRoute`'s.
enum MercChoreography {
    /// The most particles any frame may hold.
    static let maxParticles = 24

    /// Everything one frame is made from.
    struct Scene {
        var state: MercMotionState
        var sway = MercSway()
        var map: MercStageMap
        var now: TimeInterval
        var reduceMotion = false
        var lowPower = false
        /// How he came into the current move (`MercPerformer`). Nil: from
        /// rest.
        var take: MercTake?
        /// The way each move took that still has something in the air.
        var routes: [Int: MercRoute] = [:]

        /// `play` in the seconds its script is written in: a short version is
        /// the full one, faster.
        func time(_ play: MercPlay) -> TimeInterval {
            let elapsed = max(now - play.startedAt, 0)
            return play.duration > 0 && play.move.kind != .ambient ? elapsed * play.move.duration(.full) / play.duration : elapsed
        }
    }

    static func frame(_ state: MercMotionState, sway: MercSway = MercSway(), map: MercStageMap, now: TimeInterval,
                      reduceMotion: Bool, lowPower: Bool, take: MercTake? = nil) -> MercFrame {
        frame(Scene(state: state, sway: sway, map: map, now: now, reduceMotion: reduceMotion, lowPower: lowPower, take: take))
    }

    static func frame(_ scene: Scene) -> MercFrame {
        var frame = MercFrame()
        let state = scene.state, map = scene.map
        guard !state.isOffstage, var figure = figure(scene) else { return frame }
        // The feather tips are where the root was a moment ago.
        if !scene.reduceMotion {
            var before = scene
            before.now -= MercSpec.wingLag
            if let was = self.figure(before)?.rig {
                figure.rig.tipLeft = clamp(was.wingLeft - figure.rig.wingLeft, 26)
                figure.rig.tipRight = clamp(was.wingRight - figure.rig.wingRight, 26)
            }
        }
        // At rest he goes where his place goes, off the stage included.
        guard state.reaction != nil || map.seen.intersects(figure.body) else { return frame }
        frame.figure = figure
        if fadesOut(scene) { return frame }

        if !scene.reduceMotion, !scene.lowPower {
            var particles: [MercParticle] = []
            // In a fixed order, so the cap always drops the same ones.
            for move in MercMove.allCases {
                if let play = state.companions[move], play.variant != .reduced {
                    particles += self.particles(play, scene).map { move == .laurelFlight ? $0 : clear($0, of: map.keepClear) }
                    if let trail = trail(play, scene) { frame.trail = trail }
                }
            }
            frame.particles = Array(particles.filter { $0.opacity > 0.01 }.prefix(maxParticles))
        }
        if state.phase == .checking, !scene.reduceMotion {
            frame.lens = lens(figure, map: map, elapsed: scene.now - state.ambient.startedAt)
        }
        frame.knot = knot(state, figure: figure, now: scene.now)
        return frame
    }

    /// A `MercPeek` draws him at the pill; the stage only fades him from
    /// where he was.
    static func fadesOut(_ scene: Scene) -> Bool {
        scene.map.peeksElsewhere && scene.state.current.move == .peek
    }

    // MARK: Curves

    static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
    static func clamp(_ v: Double, _ limit: Double) -> Double { min(max(v, -limit), limit) }

    /// Smooth both ends.
    static func ease(_ u: Double) -> Double { let c = clamp(u); return c * c * (3 - 2 * c) }

    static func easeOut(_ u: Double) -> Double { let c = 1 - clamp(u); return 1 - c * c * c }

    /// Up and back down, 0 at both ends.
    static func bump(_ u: Double) -> Double { u <= 0 || u >= 1 ? 0 : sin(u * .pi) }

    /// Up between `a` and `b`, down between `c` and `d`.
    static func bell(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        ease((t - a) / (b - a)) * (1 - ease((t - c) / (d - c)))
    }

    /// 0 to 1 on a spring. `response` is its natural period.
    static func spring(_ t: Double, response: Double, damping zeta: Double = 0.7) -> Double {
        guard t > 0 else { return 0 }
        let omega = 2 * Double.pi / response
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let decay = exp(-zeta * omega * t)
        return 1 - decay * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// A change of size: one spring, over once, still after `MercSpec.resize`.
    static func resize(_ t: Double) -> Double {
        let u = t / MercSpec.resize
        if u >= 1 { return 1 }
        // The last bit is taken out by the end, so nothing creeps.
        let s = spring(t, response: MercSpec.resize * 1.25, damping: 0.78)
        return s + (1 - s) * ease((u - 0.8) / 0.2)
    }

    /// The same small number every time for the same `n`, 0 to 1.
    static func jitter(_ n: Int) -> Double {
        var v = UInt64(bitPattern: Int64(n)) &* 0x9E37_79B9_7F4A_7C15
        v ^= v >> 31
        v = v &* 0xBF58_476D_1CE4_E5B9
        v ^= v >> 29
        return Double(v % 10_000) / 10_000
    }

    // MARK: Signs of life

    /// When the blink in slot `k` starts: one per 5.5 s slot, up to 1.5 s in,
    /// so two are always 4 to 7 s apart.
    static func blinkStart(_ k: Int) -> TimeInterval { Double(k) * 5.5 + 1.5 * jitter(k) }

    static func eyeOpen(at now: TimeInterval) -> Double {
        let k = Int((now / 5.5).rounded(.down))
        return 1 - 0.88 * bump((now - blinkStart(k)) / 0.2)
    }

    /// Where his attention is, -1 to 1 each way, and how far his head has
    /// followed his eyes there. It moves once in each 4.4 s slot, 1.6 to 7 s
    /// apart, and is home every other time.
    static func attention(at now: TimeInterval) -> (eyes: CGSize, head: CGSize) {
        let slot = 4.4
        let k = Int((now / slot).rounded(.down))
        func place(_ k: Int) -> CGSize {
            guard k % 2 != 0 else { return .zero }
            let a = jitter(k &+ 77)
            return CGSize(width: a < 0.5 ? -1 : 1, height: jitter(k &+ 131) * 1.4 - 0.7)
        }
        let t = now - Double(k) * slot - 2.8 * jitter(k &+ 11)
        let from = place(k - 1), to = place(k)
        func at(_ u: Double) -> CGSize {
            CGSize(width: from.width + (to.width - from.width) * u, height: from.height + (to.height - from.height) * u)
        }
        return (at(easeOut(t / 0.14)), at(ease((t - 0.07) / 0.4)))
    }

    /// Breathing, over planted feet: 1 in, 0 out.
    private static func breath(_ elapsed: Double) -> Double { 0.5 - 0.5 * cos(elapsed * 2 * .pi / MercMove.hover.duration(.full)) }

    /// Every pose held for more than a moment breathes, blinks and looks
    /// about a little. `wander` is how much of its attention strays.
    private static func live(_ rig: inout MercRig, elapsed: Double, now: TimeInterval, wander: Double) {
        let k = breath(elapsed)
        rig.crouch -= 1.4 * k
        rig.wingLeft += 2.5 * k
        rig.wingRight += 2.5 * k
        rig.leftArm.upper += 1.5 * k
        rig.rightArm.upper += 1.5 * k
        let a = attention(at: now)
        // The first look about waits until the pose has been read.
        let w = wander * ease((elapsed - 1.2) / 0.5)
        rig.gaze.width += 2.4 * a.eyes.width * w
        rig.gaze.height += 1.6 * a.eyes.height * w
        rig.look.width += 2.6 * a.head.width * w
        rig.look.height += 1.2 * a.head.height * w
        rig.head += 3 * Double(a.head.width) * w
        rig.eyeOpen *= CGFloat(eyeOpen(at: now))
    }

    /// Both wings open and close once, the second a beat after the first.
    private static func click(_ rig: inout MercRig, _ t: Double, by degrees: Double) {
        func perk(_ t: Double) -> Double { t < 0.09 ? easeOut(t / 0.09) : 1 - spring(t - 0.09, response: 0.34) }
        rig.wingLeft += degrees * (t > 0 ? perk(t) : 0)
        rig.wingRight += degrees * (t > MercSpec.click ? perk(t - MercSpec.click) : 0)
    }

    // MARK: How he stands

    /// How big he is during a move, before the room is taken into account.
    static func role(_ move: MercMove, _ state: MercMotionState, _ map: MercStageMap) -> MercRole {
        switch move {
        case .dash, .thinking, .tangledScroll: return .thinking
        // Nothing on a card is written by him standing smaller.
        case .writing: return state.place == .besideCard ? .asking : .writing
        case .stepAside: return .writing
        case .hover, .leanIn, .loop, .knotPull, .seal, .weekWreath: return state.place == .home && map.fits[.home] != .waiting ? .writing : .asking
        case .specialDelivery, .sideBySide, .headTilt, .handsBehindBack, .perch, .hopDown, .peek, .checking: return .asking
        // He keeps the size he has.
        case .glance: return restingRole(at: state.place, map)
        case .wingFlare, .nod: return .correct
        case .laurelFlight: return .milestone
        case .flyIn: return .onboarding
        }
    }

    /// How big he was, standing about at a place.
    static func restingRole(at spot: MercSpot, _ map: MercStageMap) -> MercRole {
        spot == .home && map.fits[.home] != .waiting ? .writing : .asking
    }

    /// The move under any reaction: what he settles into.
    private static func resting(_ state: MercMotionState) -> MercPlay {
        if let pose = state.pose, state.phase == .guarding || !state.phase.isPipeline { return pose }
        return state.ambient
    }

    /// The pose a state holds, with nothing of how he got there.
    static func still(_ move: MercMove, _ state: MercMotionState) -> MercRig {
        switch move {
        case .thinking: return MercSpec.Pose.thinking
        case .writing: return MercSpec.Pose.writing
        case .checking: return MercSpec.Pose.checking
        case .leanIn: return MercSpec.Pose.leaning
        case .handsBehindBack: return MercSpec.Pose.guarding
        case .perch: return MercSpec.Pose.perched
        case .tangledScroll: return MercSpec.Pose.tangled
        case .headTilt: return MercSpec.Pose.helping
        case .wingFlare, .nod, .laurelFlight: return MercSpec.Pose.proud
        default:
            if state.isPleased { return MercSpec.Pose.pleased }
            return state.place == .besideCard && state.isCardOpen ? MercSpec.Pose.asking : MercSpec.Pose.listening
        }
    }

    private static func held(_ play: MercPlay, _ scene: Scene) -> MercRig {
        let state = scene.state, now = scene.now
        let elapsed = max(now - play.startedAt, 0)
        var rig = still(play.move, state)
        switch play.move {
        case .thinking:
            live(&rig, elapsed: elapsed, now: now, wander: 0)
            // After a few seconds he turns the question over: a quiet look
            // the other way and back, never the same wait twice.
            let turned = pondering(elapsed)
            rig.gaze.width -= 5 * turned.eyes
            rig.look.width -= 5 * turned.head
            rig.head += 5 * Double(turned.head)

        case .writing:
            live(&rig, elapsed: elapsed, now: now, wander: 0)
            // One perk as the words start. After that only the hand follows
            // the text, and holds still when it stalls.
            click(&rig, elapsed, by: 20)
            let energy = scene.sway.value(at: now)
            rig.rightArm.fore += 3 * sin(elapsed * 2 * .pi / play.move.duration(.full)) * energy
            rig.wings += 2 * energy

        case .checking:
            live(&rig, elapsed: elapsed, now: now, wander: 0)
            let sweep = lensSweep(elapsed)
            rig.gaze.width += 1.6 * sweep
            rig.look.width += 1 * sweep
            rig.rightArm.fore += 5 * Double(sweep)

        case .leanIn, .perch, .tangledScroll:
            live(&rig, elapsed: elapsed, now: now, wander: 0.15)

        case .peek:
            live(&rig, elapsed: elapsed, now: now, wander: 0)
            rig.gaze.width += 2.2 * ease((elapsed - 0.4) / 0.2)
            rig.look.width += 2 * ease((elapsed - 0.45) / 0.3)
            rig.shadowOpacity = 0

        default:
            live(&rig, elapsed: elapsed, now: now, wander: 0.45)
        }
        // A week's leaf opens round him: pleased, and back.
        if let wreath = state.companions[.weekWreath], wreath.variant != .reduced {
            let t = now - wreath.startedAt
            let k = MercRig.Progress(t, over: 0.24)
            // Over just as the wreath's time is, in the short version too.
            let back = ease((wreath.endsAt + MercMove.weekWreath.tail - now) / 0.28)
            rig = .mix(rig, .mix(rig, MercSpec.Pose.proud, k), back)
            click(&rig, t - 0.05, by: 24)
        }
        return rig
    }

    /// 0 looking up at the question, 1 looking the other way.
    private static func pondering(_ elapsed: Double) -> (eyes: CGFloat, head: CGFloat) {
        guard elapsed > 3 else { return (0, 0) }
        let slot = 3.4, k = Int(((elapsed - 3) / slot).rounded(.down))
        let t = elapsed - 3 - Double(k) * slot - 1.2 * jitter(k &+ 5)
        let from = k % 2 == 0 ? 0.0 : 1.0, to = 1 - from
        return (CGFloat(from + (to - from) * easeOut(t / 0.18)), CGFloat(from + (to - from) * ease((t - 0.08) / 0.45)))
    }

    /// Everything that decides how he rests at a place.
    struct Stance: Equatable {
        var play: Int
        var isCardOpen: Bool
        var isPleased: Bool

        init(_ state: MercMotionState) {
            play = resting(state).id
            isCardOpen = state.isCardOpen
            isPleased = state.isPleased
        }
    }

    /// He, standing at `place` in the pose the state holds.
    static func settled(_ scene: Scene) -> MercFigure? {
        guard let stand = scene.map.stand(scene.state.place) else { return nil }
        let play = resting(scene.state)
        let rest = MercFigure(x: stand.x, feet: stand.feet, height: stand.height(role(play.move, scene.state, scene.map)), rig: held(play, scene))
        // The wait can begin while he is still in the air, and a card can
        // close under a pose: from the one to the other, never at once.
        guard !scene.reduceMotion, var from = scene.take?.under?.from, let at = scene.take?.under?.at else { return rest }
        from.x = rest.x
        from.feet = rest.feet
        return .mix(from, rest, scene.now - at, over: MercSpec.blend(into: play.move))
    }

    // MARK: Merc

    static func figure(_ scene: Scene) -> MercFigure? {
        let state = scene.state, map = scene.map, play = state.current
        let leaving = scene.take?.leaving(on: map)
        if fadesOut(scene) {
            guard scene.now < play.endsAt, play.from != .pill, let from = map.left(play.from) else { return nil }
            var f = leaving ?? MercFigure(x: from.x, feet: from.feet, height: from.height(restingRole(at: play.from, map)), rig: MercSpec.Pose.listening)
            f.opacity *= 1 - ease(play.progress(at: scene.now))
            return f
        }
        guard let rest = settled(scene) else { return nil }
        // A still move that is over leaves him to today's setting.
        if scene.reduceMotion || (play.variant == .reduced && scene.now < play.endsAt) { return reduced(play, rest: rest, scene) }

        if let take = scene.take, take.isRising {
            return handOver(play, t: scene.now - take.at, from: nil, rest: play.move.travels ? rest : act(play, rest: rest, scene))
        }
        if let take = scene.take, take.isMoved, let leaving {
            return handOver(play, t: scene.now - take.at, from: leaving, rest: play.move.travels ? rest : act(play, rest: rest, scene))
        }
        if play.move.travels, scene.take?.isLate != true {
            return travel(play, t: scene.time(play), rest: rest, scene)
        }
        var f = act(play, rest: rest, scene)
        if let leaving, let take = scene.take {
            // Between the end of a check and its result there is a moment with
            // neither: he waits as he is, and doesn't ask the old question.
            let isBetween = play.move == .hover && state.place == .besideCard && state.isCardOpen
            f = .mix(leaving, f, scene.now - (isBetween ? max(take.at, play.startedAt + 0.25) : take.at),
                     over: MercSpec.blend(into: play.move))
        }
        return f
    }

    /// The moves he makes where he stands.
    private static func act(_ play: MercPlay, rest: MercFigure, _ scene: Scene) -> MercFigure {
        let t = scene.time(play)
        var f = rest
        switch play.move {
        case .wingFlare, .nod:
            // Up to his full height, a nod, and back down.
            let k = MercRig.Progress(t, over: 0.2)
            let back = ease((t - 0.42) / 0.18)
            f.rig = .mix(.mix(rest.rig, MercSpec.Pose.proud, k), rest.rig, back)
            // Once he is as big as he gets: under the growing it was lost.
            let nod = bump((t - 0.2) / 0.22)
            f.rig.look.height += 2 * nod
            f.rig.headShift.height += 6 * nod
            f.rig.head *= 1 - nod
            if scene.state.isPleased {
                // A finished lesson: both arms up, once.
                f.rig = .mix(f.rig, MercSpec.Pose.cheering, ease(t / 0.16) * (1 - ease((t - 0.36) / 0.24)))
                click(&f.rig, t - 0.1, by: 30)
            } else {
                // One wing, and after help a wink with it.
                f.rig.wingRight += 26 * bump((t - 0.08) / 0.42)
                if play.move == .nod { f.rig.wink = CGFloat(ease((t - 0.2) / 0.07) * (1 - ease((t - 0.38) / 0.09))) }
            }
            f.height = grown(rest, to: .correct, scene, resize(t) * (1 - back))

        case .headTilt:
            f.rig = .mix(rest.rig, MercSpec.Pose.helping, MercRig.Progress(t, over: 0.26))
            // The hand curls in and opens down toward the hint.
            f.rig.rightArm.fore += 35 * bump(t / 0.24)

        case .glance:
            // Up at the light on his wing, a blink and a nod, and he is as he
            // was before the light has gone.
            let up = bell(t, 0, 0.15, 0.17, 0.38), nod = bell(t, 0.15, 0.237, 0.26, 0.425)
            f.rig.gaze.width += 2.6 * up
            f.rig.gaze.height -= 2.2 * up
            f.rig.look.width += 1.5 * ease((t - 0.05) / 0.12) * up
            f.rig.look.height += 1.6 * nod
            f.rig.headShift.height += 3 * nod
            f.rig.head += 5 * nod
            f.rig.crouch += 1.2 * nod
            f.rig.wingRight += 13 * up
            f.rig.wingLeft += 2.5 * nod
            f.rig.eyeOpen *= 1 - 0.88 * bell(t, 0.148, 0.222, 0.242, 0.314)
            f.rig.smile += (1 - f.rig.smile) * bell(t, 0.082, 0.23, 0.29, 0.477)

        case .laurelFlight:
            let k = MercRig.Progress(t, over: 0.24)
            let back = ease((t - 0.94) / 0.24)
            f.rig = .mix(.mix(rest.rig, MercSpec.Pose.proud, k), rest.rig, back)
            click(&f.rig, t - 0.12, by: 30)
            if let name = scene.map.rects[.skill] {
                let away = CGSize(width: clamp((name.midX - rest.x) / 80, 1), height: clamp((name.midY - rest.y) / 80, 1))
                f.rig.look.width += 3.5 * away.width * CGFloat(k.head * (1 - back))
                f.rig.look.height += 3 * away.height * CGFloat(k.head * (1 - back))
            }
            f.height = grown(rest, to: .milestone, scene, resize(t) * (1 - back))

        case .peek:
            // Up over the edge once, with nothing to settle.
            f.feet += f.visible * 0.55 * (1 - easeOut(t / 0.3))

        case .loop:
            let u = ease((t - 0.06) / 0.46)
            f.rig = .mix(rest.rig, MercSpec.Pose.flying(1), bump(u))
            f.rig.crouch += 5 * bump(t / 0.1) + 5 * bump((t - 0.5) / 0.1)
            f.feet -= f.height * 0.42 * bump(u)
            f.spin = 360 * u
            f.rig.shadowOpacity = 1 - bump(u)

        default:
            break
        }
        return f
    }

    /// His height on the way to a bigger part, as far as the room allows.
    private static func grown(_ rest: MercFigure, to role: MercRole, _ scene: Scene, _ u: Double) -> Double {
        guard let stand = scene.map.stand(scene.state.place) else { return rest.height }
        return rest.height + (max(stand.height(role), rest.height) - rest.height) * u
    }

    /// The still version of every move: the same poses and sizes, at once or
    /// in one short fade. Nothing here turns, springs or loops.
    private static func reduced(_ play: MercPlay, rest: MercFigure, _ scene: Scene) -> MercFigure {
        var f = rest
        let state = scene.state
        f.rig = still(resting(state).move, state)
        guard let stand = scene.map.stand(state.place) else { return f }
        let p = play.progress(at: scene.now)
        switch play.move {
        case .wingFlare, .nod, .headTilt, .laurelFlight:
            if state.reaction?.id == play.id {
                f.rig = still(play.move, state)
                f.height = max(stand.height(role(play.move, state, scene.map)), rest.height)
            }
        case .dash, .flyIn:
            f.opacity = ease(p)
        case .specialDelivery, .sideBySide, .stepAside, .hopDown, .perch, .handsBehindBack, .peek:
            // Out where he was, in where he is.
            if let from = scene.map.left(play.from), from != stand {
                if p < 0.5 { f.x = from.x; f.feet = from.feet; f.height = from.height(restingRole(at: play.from, scene.map)) }
                f.opacity = abs(p - 0.5) * 2
            }
        default:
            break
        }
        return f
    }

    // MARK: Travel

    /// How he gets from where he was to where he belongs now.
    private static func travel(_ play: MercPlay, t: Double, rest: MercFigure, _ scene: Scene) -> MercFigure {
        let route = scene.take?.route ?? MercRoute.plan(play, scene)
        switch route.way {
        case .stay:
            // No clear sky: the leaves draw themselves while he watches.
            return play.move == .laurelFlight ? act(play, rest: rest, scene) : hop(play, t: t, rest: rest, scene)
        // The place he leaves may be scrolling: he goes with it.
        case .local: return handOver(play, t: t, from: scene.take?.leaving(on: scene.map), rest: rest)
        case .fly: return play.move == .laurelFlight ? laurel(play, t: t, route: route, rest: rest, scene)
            : fly(play, t: t, route: route, rest: rest, scene)
        }
    }

    /// Already there: a small dip and he is in the new pose.
    private static func hop(_ play: MercPlay, t: Double, rest: MercFigure, _ scene: Scene) -> MercFigure {
        let trip = MercSpec.trip(play.move)
        var goal = rest
        if play.move == .sideBySide {
            // "I'm not sure": down to them first, then the next question.
            goal.rig = .mix(MercSpec.Pose.helping, rest.rig, MercRig.Progress(t - trip.brake, over: 0.24))
        }
        var f = scene.take?.leaving(on: scene.map).map { .mix($0, goal, t, over: trip.brake) } ?? goal
        f.rig.crouch += 4 * bump(t / trip.brake)
        click(&f.rig, t - trip.push, by: 16)
        return f
    }

    /// The way is blocked. He settles into the badge he leaves behind, and
    /// rises a few points out of the head of the card. `from` is nil when he
    /// wasn't on the page before: then he only rises.
    private static func handOver(_ play: MercPlay, t: Double, from: MercFigure?, rest: MercFigure) -> MercFigure {
        let out = from == nil ? 0 : 0.12
        if t < out, let from {
            var f = from
            let side = rest.x >= from.x ? 1.0 : -1.0
            let u = ease(t / out)
            f.rig.gaze = CGSize(width: 1.8 * side, height: rest.feet > from.feet ? 3 : -2.6)
            f.rig.look.height += CGFloat(rest.feet > from.feet ? 3 : -3) * CGFloat(u)
            f.height += (Double(MercSpec.artHeight(.history)) - f.height) * u
            f.opacity *= 1 - ease((t - 0.03) / (out - 0.03))
            return f
        }
        let s = t - out, still = max(MercSpec.trip(play.move).still - out, 0.24)
        var low = rest
        low.rig = MercSpec.Pose.listening
        low.rig.crouch = 9
        low.rig.wings = -6
        low.rig.gaze = rest.rig.gaze
        low.height = rest.height * 0.86
        low.feet = rest.feet + 2
        var f = MercFigure.mix(low, rest, s, over: still)
        f.opacity = ease(s / 0.035)
        click(&f.rig, s - 0.04, by: 22)
        return f
    }

    /// One flight, in `MercSpec.trip`'s keys: he sights the place and dips,
    /// pushes off with his wings back and his feet trailing, opens them to
    /// brake, and lands on planted feet with his knees giving.
    private static func fly(_ play: MercPlay, t: Double, route: MercRoute, rest: MercFigure, _ scene: Scene) -> MercFigure {
        let trip = MercSpec.trip(play.move)
        let from = route.from
        let side = route.side
        let p = route.progress(t)
        let point = route.point(p, to: rest)
        var f = rest
        f.x = point.x
        f.feet = point.feet
        // He is his new size by the time he lands: nothing grows afterwards.
        f.height = from.height + (rest.height - from.height) * ease((t - trip.push) / (trip.land - trip.push))

        var ready = from.rig
        ready.gaze = CGSize(width: 2.6 * side, height: rest.feet > from.feet + 6 ? 2.6 : rest.feet < from.feet - 6 ? -2.6 : 0)
        ready.look = CGSize(width: 3.5 * side, height: 0)
        ready.wings = -8
        let dip = trip.push > 0 ? MercRig.Progress(t, over: trip.push) : .init(all: 1)

        var braking = MercSpec.Pose.flying(side)
        braking.wings = 26
        braking.leftLeg = 16 * side
        braking.rightLeg = 22 * side
        braking.head = 4 * side
        braking.leftArm = MercArm(shoulder: CGPoint(x: 105, y: 102), upper: 58, fore: 74, depth: .behind)
        braking.rightArm = braking.leftArm

        var rig = MercRig.mix(from.rig, ready, dip)
        rig.crouch += 6 * bump(t / max(trip.push * 1.25, 0.001))
        rig = .mix(rig, MercSpec.Pose.flying(side), ease((t - trip.push) / 0.07))
        // One and a half beats on the way.
        rig.wings += 16 * sin((t - trip.push) / max(trip.brake - trip.push, 0.01) * 3 * .pi) * bump((t - trip.push) / (trip.brake - trip.push))
        rig = .mix(rig, braking, ease((t - trip.brake + 0.02) / (trip.land - trip.brake)))
        let arrival = play.move == .flyIn && !scene.state.isPleased ? greeting(t - trip.still, rest: rest.rig, scene) : rest.rig
        rig = .mix(rig, arrival, MercRig.Progress(t - trip.land + 0.02, over: trip.still - trip.land + 0.08))
        // His legs are under him when the soles touch.
        let down = 1 - ease((t - trip.land + 0.06) / 0.06)
        rig.leftLeg *= down
        rig.rightLeg *= down
        rig.crouch += 6 * bump((t - trip.land) / (trip.still - trip.land))
        // His shadow waits for his feet.
        let air = ease((t - trip.push) / 0.05) * (1 - ease((t - trip.land + 0.04) / 0.05))
        rig.shadowOpacity = 1 - air
        f.rig = rig
        // Into the turn, then back against it to stop, and upright to land.
        let glide = ease((t - trip.push) / 0.08) * (1 - ease((t - trip.brake + 0.05) / 0.07))
        let brake = bump((t - trip.brake + 0.03) / (trip.land - trip.brake + 0.03))
        f.spin = side * (15 * glide - 7 * brake) * route.bank
        // He comes out from behind the composer; he doesn't appear on it.
        if play.move == .dash { f.opacity = ease(t / 0.06) }
        if play.move == .flyIn { f.opacity = ease(t / 0.05) }
        return f
    }

    /// Hello, once: he meets the student's eyes, smiles, waves from the wrist
    /// and lets the arm down. `t` counts from when he has landed.
    private static func greeting(_ t: Double, rest: MercRig, _ scene: Scene) -> MercRig {
        let up = MercRig.Progress(t + 0.1, over: 0.2)
        var rig = MercRig.mix(rest, MercSpec.Pose.waving, up)
        // One small wave: out, in and out again, the hand a touch behind. Less
        // far in, where his wing is.
        let wave = ease(t / 0.08) * (1 - ease((t - 0.28) / 0.1))
        let arm = sin(t / 0.34 * 3 * .pi), hand = sin((t - 0.035) / 0.34 * 3 * .pi)
        rig.rightArm.fore -= (arm > 0 ? 13 : 8) * arm * wave
        rig.rightArm.wrist -= (hand > 0 ? 20 : 12) * hand * wave
        click(&rig, t, by: 14)
        return .mix(rig, rest, MercRig.Progress(t - 0.32, over: 0.2))
    }

    /// Up over the skill's name, round it in one smooth bank, and home.
    private static func laurel(_ play: MercPlay, t: Double, route: MercRoute, rest: MercFigure, _ scene: Scene) -> MercFigure {
        guard let path = route.laurel else {
            // No name on the page to fly round: where he stands, and from the
            // size and pose he has.
            let f = act(play, rest: rest, scene)
            guard let take = scene.take, let leaving = take.leaving(on: scene.map) else { return f }
            return .mix(leaving, f, scene.now - take.at, over: MercSpec.blend(into: play.move))
        }
        let end = MercRoute.window(play.move).end
        let u = ease(t / end)
        var f = rest
        // The route is of his middle.
        let middle = path.point(u)
        // From the size he has, to the flight's, and back once he is down.
        let start = scene.take?.last?.height ?? rest.height
        f.height = start + (route.height - start) * resize(t)
        f.height += (rest.height - f.height) * resize(t - end)
        f.x = middle.x
        f.feet = middle.y + route.height * (Double(MercSpec.solesShare) - 0.5)
        if t >= end { f.x = rest.x; f.feet = rest.feet }
        // He leans the way he is going, round the bank and home.
        let heading = path.heading(u)
        let air = ease(t / 0.08) * (1 - ease((t - end + 0.08) / 0.08))
        f.spin = 18 * heading * air
        var flying = MercRig.mix(MercSpec.Pose.flying(-1), MercSpec.Pose.flying(1), (heading + 1) / 2)
        flying.happy = 1
        flying.smile = 1
        flying.wings += 10 * sin(t * 2 * .pi * 5)
        f.rig = .mix(rest.rig, flying, air)
        f.rig.shadowOpacity = 1 - air
        f.rig.crouch += 6 * bump((t - end) / 0.12)
        return f
    }

    // MARK: Effects

    /// Decoration never lies over what the student reads: it fades out as it
    /// comes near.
    private static func clear(_ particle: MercParticle, of areas: [CGRect]) -> MercParticle {
        var p = particle
        for area in areas {
            let dx = max(area.minX - p.x, p.x - area.maxX, 0), dy = max(area.minY - p.y, p.y - area.maxY, 0)
            p.opacity *= clamp((hypot(dx, dy) - p.size / 2) / 6)
        }
        return p
    }

    private static func particles(_ play: MercPlay, _ scene: Scene) -> [MercParticle] {
        guard let rest = settled(scene) else { return [] }
        let elapsed = max(scene.now - play.startedAt, 0)
        let short = play.variant == .short
        switch play.move {
        case .dash, .flyIn:
            return trailSparks(play, elapsed: elapsed, count: short ? 4 : 7, rest: rest, scene)
        case .wingFlare:
            return feathers(figure(scene) ?? rest, elapsed: elapsed, count: short ? 6 : 8, life: play.duration)
        case .glance:
            return [fleck(figure(scene) ?? rest, t: elapsed)].compactMap { $0 }
        case .laurelFlight:
            return laurelFeathers(play, elapsed: elapsed, rest: rest, scene)
        default:
            return []
        }
    }

    /// How long gold stays in the air after he has passed.
    static let trailLife = 0.3
    private static let trailSteps = 36

    /// Where the trail leaves him: low behind the toga.
    private static func trailPoint(_ play: MercPlay, t: Double, route: MercRoute, rest: MercFigure) -> (x: Double, y: Double) {
        if let path = route.laurel {
            let p = path.point(ease(t / MercRoute.window(play.move).end))
            return (p.x, p.y + route.height * 0.2)
        }
        let p = route.point(route.progress(t), to: rest)
        return (p.x, p.feet - rest.height * 0.28)
    }

    /// The path he flew in the last 300 ms, up to where he is now.
    private static func trail(_ play: MercPlay, _ scene: Scene) -> MercTrail? {
        guard [.dash, .flyIn, .laurelFlight].contains(play.move), let rest = settled(scene) else { return nil }
        let route = scene.route(of: play)
        guard route.way == .fly else { return nil }
        let window = MercRoute.window(play.move)
        // `scale` turns real seconds into the full version's.
        let scale = play.move.duration(.full) / play.duration
        let t = max(scene.now - play.startedAt, 0) * scale
        let head = min(t, window.end)
        let tail = max(t - trailLife * scale, window.start)
        guard head - tail > 0.001 else { return nil }
        // A flight as long as its move has to be clear of gold when it ends.
        let last = play.move.duration(.full) + play.move.tail * scale
        let ending = 1 - ease((t - (last - 0.1)) / 0.1)
        let points = (0...trailSteps).map { i -> MercTrail.Point in
            let at = tail + (head - tail) * Double(i) / Double(trailSteps)
            let p = trailPoint(play, t: at, route: route, rest: rest)
            let life = clamp(1 - (t - at) / (trailLife * scale)) * ending
            // Always to a point at the far end, however short it still is.
            let taper = (Double(i) / Double(trailSteps)).squareRoot()
            return .init(x: p.x, y: p.y, width: rest.height * (0.01 + 0.13 * life * taper), life: life * (0.3 + 0.7 * taper))
        }
        return MercTrail(points: points)
    }

    /// A few sparks that come loose from the trail and drop.
    private static func trailSparks(_ play: MercPlay, elapsed: Double, count: Int, rest: MercFigure, _ scene: Scene) -> [MercParticle] {
        let route = scene.route(of: play)
        guard route.way == .fly else { return [] }
        let window = MercRoute.window(play.move)
        let scale = play.move.duration(.full) / play.duration
        let h = rest.height
        let merc = trailPoint(play, t: min(elapsed * scale, window.end), route: route, rest: rest)
        return (0..<count).compactMap { i in
            let at = window.start + (window.end - window.start) * (Double(i) + 0.3 + 0.6 * jitter(i + 21)) / Double(count)
            let age = (elapsed - at / scale) / trailLife
            guard age > 0, age < 1 else { return nil }
            let p = trailPoint(play, t: at, route: route, rest: rest)
            let side = i % 2 == 0 ? 1.0 : -1.0
            let out = easeOut(age)
            let x = p.x + side * h * (0.06 + 0.16 * jitter(i + 31)) * out
            let y = p.y + side * h * 0.08 * out + h * 0.14 * age * age
            // Never across him.
            let apart = clamp(((x - merc.x) * (x - merc.x) + (y - merc.y) * (y - merc.y)).squareRoot() / (h * 0.3) - 1)
            return MercParticle(
                shape: .spark, x: x, y: y,
                size: h * (0.1 + 0.06 * jitter(i + 41)) * (1 - 0.5 * age),
                rotation: 50 * age * side,
                opacity: apart * ease(age / 0.2) * (1 - ease((age - 0.4) / 0.6))
            )
        }
    }

    private static func feathers(_ figure: MercFigure, elapsed: Double, count: Int, life: Double) -> [MercParticle] {
        let h = figure.height
        return (0..<count).map { i in
            let side = i % 2 == 0 ? -1.0 : 1.0
            let spread = 0.35 + 0.65 * jitter(i + 11)
            let u = clamp((elapsed - 0.1) / max(life - 0.1, 0.01))
            let out = easeOut(u)
            return MercParticle(
                shape: .feather,
                x: figure.x + side * h * (0.26 + 0.42 * spread * out),
                y: figure.y - h * (0.3 + 0.16 * jitter(i + 3)) - h * 0.14 * out + h * 0.4 * u * u,
                size: h * (0.1 + 0.04 * jitter(i + 5)),
                rotation: side * (30 + 70 * u + 24 * sin(u * 5 + Double(i))),
                opacity: elapsed < 0.1 ? 0 : 1 - ease((u - 0.45) / 0.55)
            )
        }
    }

    /// The fleck of Sol's light, over one wing and gone.
    private static func fleck(_ figure: MercFigure, t: Double) -> MercParticle? {
        let level = bell(t, 0, 0.091, 0.172, 0.439), u = clamp(t / 0.255), w = 1 - u
        guard level > 0.01 else { return nil }
        // In the reference's units: 280 to his height, from the top of him.
        let k = figure.visible / 280
        func at(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
            w * w * w * a + 3 * w * w * u * b + 3 * w * u * u * c + u * u * u * d
        }
        return MercParticle(shape: .light, x: figure.x + k * at(42, 61, 82, 112),
                            y: figure.feet - figure.visible + k * at(22, -8, -17, 12),
                            size: 13 * max(k, 0.3) * level, opacity: 1)
    }

    /// When the last feather is in its place, in the full version's seconds.
    /// The drawn laurel comes up under them only after that.
    static let laurelLands = 1.02

    /// Twelve feathers become the laurel's leaves: they fall from his flight,
    /// or, where he stays put, draw in round the name from the bottom up.
    private static func laurelFeathers(_ play: MercPlay, elapsed: Double, rest: MercFigure, _ scene: Scene) -> [MercParticle] {
        let scale = play.move.duration(.full) / play.duration
        let t = elapsed * scale
        let route = scene.route(of: play)
        let name = scene.map.rects[.skill]
        let leaves = name.map { MercLaurel.leaves(around: $0) }
        let h = rest.height
        guard route.way == .fly, let path = route.laurel else {
            guard let name, let leaves else { return [] }
            return leaves.enumerated().map { i, leaf in
                let up = Double(i % (MercLaurel.leafCount / 2)) / Double(MercLaurel.leafCount / 2 - 1)
                let start = 0.14 + 0.5 * up
                let u = clamp((t - start) / (laurelLands - 0.5 - 0.06))
                let s = easeOut(u)
                // From just outside its place, turning in.
                let side = leaf.x < name.midX ? -1.0 : 1.0
                return MercParticle(shape: .feather, x: Double(leaf.x) + side * 9 * (1 - s), y: Double(leaf.y) + 7 * (1 - s),
                                    size: Double(leaf.size) * (0.5 + 0.5 * s), rotation: leaf.rotation + side * 60 * (1 - s),
                                    opacity: ease(u / 0.35))
            }
        }
        func merc(_ t: Double) -> (x: Double, y: Double) { path.point(ease(t / MercRoute.window(play.move).end)) }
        let here = merc(t)
        return (0..<MercLaurel.leafCount).map { i in
            let left = 0.24 + 0.5 * Double(i) / Double(MercLaurel.leafCount - 1)
            let p = merc(left)
            let u = ease((t - left) / (laurelLands - left))
            // Over the name to its side first, then down.
            let across = easeOut((t - left) / (laurelLands - left)), down = pow(u, 1.8)
            var target = (x: p.x, y: p.y + h * 0.8, rotation: 0.0, size: h * 0.1)
            if let leaf = leaves?[i] {
                target = (Double(leaf.x), Double(leaf.y), leaf.rotation, Double(leaf.size))
            }
            let x = p.x + (target.x - p.x) * across + 5 * sin(u * .pi * 2 + Double(i)) * u * (1 - u) * 2
            let y = p.y + (target.y - p.y) * down
            // Behind him until he has flown clear.
            let clear = clamp(((x - here.x) * (x - here.x) + (y - here.y) * (y - here.y)).squareRoot() / (h * 0.4) - 0.6)
            return MercParticle(
                shape: .feather, x: x, y: y,
                size: h * 0.13 + (target.size - h * 0.13) * u,
                rotation: target.rotation - 140 * (1 - u),
                // With no name to settle on they fade as they fall.
                opacity: t < left ? 0 : clear * (leaves == nil ? 1 - u : 1)
            )
        }
    }

    /// -1 to 1 and back.
    private static func lensSweep(_ elapsed: Double) -> CGFloat {
        CGFloat(-cos(elapsed * 2 * .pi / MercMove.checking.duration(.full)))
    }

    private static func lens(_ figure: MercFigure, map: MercStageMap, elapsed: Double) -> MercFrame.Lens {
        let area = map.rects[.numbers]
            ?? CGRect(x: figure.x + figure.height * 0.42, y: figure.y - figure.height * 0.12,
                      width: figure.height * 0.6, height: figure.height * 0.24)
        let radius = min(max(Double(area.height) * 0.5, 9), 20)
        let reach = max(Double(area.width) / 2 - radius, 0)
        return MercFrame.Lens(x: Double(area.midX) + reach * Double(lensSweep(elapsed)), y: Double(area.midY), radius: radius)
    }

    private static func knot(_ state: MercMotionState, figure: MercFigure, now: TimeInterval) -> MercFrame.Knot? {
        let width = figure.height * 0.46
        let x = figure.x, y = figure.feet - figure.height * 1.17
        if let play = state.companions[.knotPull] {
            let p = play.progress(at: now)
            // Reduced: the knot fades where it is.
            if play.variant == .reduced { return .init(x: x, y: y, width: width, pull: 0, opacity: 1 - p) }
            return .init(x: x, y: y, width: width, pull: ease(p / 0.7), opacity: 1 - ease((p - 0.7) / 0.3))
        }
        guard let pose = state.pose, pose.move == .tangledScroll else { return nil }
        let shown = pose.variant == .reduced ? 1 : ease((now - pose.startedAt) / 0.16)
        return .init(x: x, y: y, width: width, pull: 0, opacity: shown)
    }
}

private extension MercChoreography.Scene {
    /// The route a companion's particles follow: the one he took.
    func route(of play: MercPlay) -> MercRoute {
        if let take, take.id == play.id, let route = take.route { return route }
        return routes[play.id] ?? MercRoute.plan(play, self)
    }
}
