import CoreGraphics
import Foundation

/// The real places on the screen Merc moves between, in one coordinate space.
struct MercStageMap: Equatable, Sendable {
    /// The whole stage. Laurel flight uses its top.
    var bounds: CGRect
    /// What the host marked with `mercSpot(_:)`.
    var rects: [MercSpot: CGRect]
    /// His height where no slot sets one.
    var size: CGFloat
    /// A `MercPeek` draws him at the pill, so the stage doesn't.
    var peeksElsewhere = false
    /// Where he last stood at places that are no longer marked. Only for
    /// setting off from one (`MercPlaceMemory`).
    var gone: [MercSpot: Stand] = [:]

    /// Merc alone in his own frame, with nothing marked around him.
    static func inline(size: CGFloat) -> MercStageMap {
        let frame = CGRect(x: 0, y: 0, width: size * 160 / 180, height: size)
        return MercStageMap(bounds: frame.insetBy(dx: -size, dy: -size * 0.7), rects: [.home: frame], size: size)
    }

    struct Stand: Equatable, Sendable {
        var x: Double
        var y: Double
        var height: Double
    }

    /// On a card's top edge he is a little smaller, to need less room above it.
    static let onCardScale = 0.8

    /// The room above a card that he covers while he stands on it, for a
    /// stage of `size`: from the edge to his wing tips.
    static func headroom(size: CGFloat) -> CGFloat { (size * onCardScale).rounded(.up) }

    /// Where he stands for a spot, or nil when the host hasn't marked it.
    func marked(_ spot: MercSpot) -> Stand? {
        let h = Double(size), w = h * 160 / 180
        // His feet are 3/180 above the bottom of the art.
        let feet = h * 3 / 180
        func onEdge(x: Double, of card: CGRect) -> Stand {
            let k = Self.onCardScale
            return Stand(x: x, y: Double(card.minY) - (h / 2 - feet) * k, height: h * k)
        }
        func slot(_ spot: MercSpot) -> Stand? {
            rects[spot].map { Stand(x: Double($0.midX), y: Double($0.midY), height: Double($0.height)) }
        }
        switch spot {
        case .composer:
            return rects[.composer].map { Stand(x: Double($0.maxX) - w * 0.7, y: Double($0.minY) - h / 2 + feet, height: h) }
        case .besideCard:
            if let slot = slot(.besideCard) { return slot }
            return rects[.card].map { card in
                if Double(card.minX - bounds.minX) >= w {
                    return Stand(x: Double(card.minX) - w / 2, y: Double(card.minY) + h / 2, height: h)
                }
                return onEdge(x: Double(card.minX) + w * 0.6, of: card)
            }
        case .perch:
            if let edge = rects[.perch] ?? rects[.card] {
                return onEdge(x: Double(edge.maxX) - w * 0.8, of: edge)
            }
            return nil
        case .panel:
            return rects[.panel].map { panel in
                Stand(x: Double(panel.midX), y: Double(panel.midY), height: min(h * 1.3, Double(panel.height) * 0.9))
            }
        case .home, .pill, .retry:
            return slot(spot)
        case .card, .numbers, .skill:
            return nil
        }
    }

    /// Falls back to his home, so a missing mark never loses him.
    func stand(_ spot: MercSpot) -> Stand? { marked(spot) ?? marked(.home) }

    /// The place he is leaving, even if it has just gone from the screen.
    func left(_ spot: MercSpot) -> Stand? { marked(spot) ?? gone[spot] }
}

/// Remembers where he was standing. The panel, a card or the retry row often
/// goes in the same update that sends him away, and without this he would set
/// off from somewhere else. It keeps only the places the state still refers
/// to, so an old one can't come back.
final class MercPlaceMemory {
    private var stands: [MercSpot: MercStageMap.Stand] = [:]

    /// `map` with `gone` filled in.
    func recall(_ state: MercMotionState, _ map: MercStageMap) -> MercStageMap {
        var known: [MercSpot: MercStageMap.Stand] = [:]
        for spot in [state.place, state.current.from, state.previous?.place].compactMap({ $0 }) {
            known[spot] = map.marked(spot) ?? stands[spot]
        }
        stands = known
        var map = map
        map.gone = known.filter { map.marked($0.key) == nil }
        return map
    }
}

/// Merc in one frame.
struct MercFigure: Equatable, Sendable {
    /// The centre of the art, in stage points.
    var x: Double
    var y: Double
    var height: Double
    var opacity = 1.0
    /// Degrees about his middle, for the loops.
    var spin = 0.0
    var rig = MercRig.rest
    var face: MercState = .idle

    static func mix(_ a: MercFigure, _ b: MercFigure, _ u: Double) -> MercFigure {
        // A finished loop is upright, so it isn't unwound: the short way round.
        let turn = (a.spin - b.spin).remainder(dividingBy: 360)
        return MercFigure(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u,
                   height: a.height + (b.height - a.height) * u,
                   opacity: a.opacity + (b.opacity - a.opacity) * u,
                   spin: b.spin + turn * (1 - u),
                   rig: .mix(a.rig, b.rig, u), face: b.face)
    }
}

struct MercParticle: Equatable, Sendable {
    enum Shape: Sendable { case spark, feather }
    var shape: Shape
    var x: Double
    var y: Double
    /// Its longest side, in points.
    var size: Double
    var rotation = 0.0
    var opacity: Double
}

/// The gold ribbon behind him, from its faint end to where he is now. It is
/// drawn under Merc, so it comes out from behind him.
struct MercTrail: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        /// 1 where he is, 0 where he was 300 ms ago.
        var life: Double
    }
    var points: [Point] = []
}

/// Everything drawn in one frame.
struct MercFrame: Equatable, Sendable {
    var figure: MercFigure?
    var trail = MercTrail()
    var particles: [MercParticle] = []
    /// The checking lens: centre and radius.
    var lens: MercStageMap.Stand?
    var knot: Knot?

    struct Knot: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        /// 0 tied, 1 pulled straight.
        var pull: Double
        var opacity: Double
    }
}

/// Every move as a function of time: no state, no clock, no view. The same
/// inputs always give the same frame.
enum MercChoreography {
    /// The most particles any frame may hold.
    static let maxParticles = 24

    static func frame(_ state: MercMotionState, sway: MercSway, map: MercStageMap, now: TimeInterval,
                      reduceMotion: Bool, lowPower: Bool) -> MercFrame {
        var frame = MercFrame()
        let current = state.current
        // A `MercPeek` draws him at the pill; here he only fades from where
        // he was.
        let fadesOut = map.peeksElsewhere && current.move == .peek
        guard !fadesOut || (now < current.endsAt && current.from != .pill) else { return frame }
        guard var figure = fadesOut ? map.left(current.from).map(rest)
                : figure(current, stand: map.stand(state.place), sway: sway, map: map, now: now,
                         calm: state.isLongWait, still: reduceMotion) else { return frame }
        if fadesOut { figure.opacity = 1 - ease(current.progress(at: now)) }
        // The peek starts from below its edge, never from where he was.
        if let previous = state.previous, !reduceMotion, fadesOut || current.move != .peek,
           let left = Self.figure(previous.play, stand: map.left(previous.place) ?? map.stand(previous.place),
                                  sway: sway, map: map, now: previous.at, calm: state.isLongWait, still: false) {
            let u = ease((now - previous.at) / MercMotionState.blend)
            if previous.play.move == .peek, map.peeksElsewhere {
                figure.opacity *= u
            } else {
                figure = .mix(left, figure, u)
            }
        }
        // At rest he goes where his place goes, off the stage included.
        let body = CGRect(x: figure.x - figure.height / 2, y: figure.y - figure.height / 2,
                          width: figure.height, height: figure.height)
        guard state.reaction != nil || map.bounds.intersects(body) else { return frame }
        frame.figure = figure
        if fadesOut { return frame }

        if !reduceMotion, !lowPower {
            var particles: [MercParticle] = []
            if current.move == .thinking { particles += sparks(figure, elapsed: now - current.startedAt, calm: state.isLongWait) }
            // In a fixed order, so the cap always drops the same ones.
            for move in MercMove.allCases {
                if let play = state.companions[move], play.variant != .reduced {
                    particles += self.particles(play, map: map, now: now)
                    if let trail = trail(play, map: map, now: now) { frame.trail = trail }
                }
            }
            frame.particles = Array(particles.filter { $0.opacity > 0.01 }.prefix(maxParticles))
        }
        if state.phase == .checking, !reduceMotion { frame.lens = lens(figure, map: map, elapsed: now - state.ambient.startedAt) }
        frame.knot = knot(state, figure: figure, now: now)
        return frame
    }

    // MARK: Curves

    static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

    /// Smooth both ends.
    static func ease(_ u: Double) -> Double { let c = clamp(u); return c * c * (3 - 2 * c) }

    static func easeOut(_ u: Double) -> Double { let c = 1 - clamp(u); return 1 - c * c * c }

    /// Up and back down, 0 at both ends.
    static func bump(_ u: Double) -> Double { u <= 0 || u >= 1 ? 0 : sin(u * .pi) }

    /// 0 to 1 on a spring with damping 0.7. `response` is its natural period.
    static func spring(_ t: Double, response: Double) -> Double {
        guard t > 0 else { return 0 }
        let zeta = 0.7, omega = 2 * Double.pi / response
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let decay = exp(-zeta * omega * t)
        return 1 - decay * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// The same small number every time for the same `n`, 0 to 1.
    static func jitter(_ n: Int) -> Double {
        var v = UInt64(bitPattern: Int64(n)) &* 0x9E37_79B9_7F4A_7C15
        v ^= v >> 31
        v = v &* 0xBF58_476D_1CE4_E5B9
        v ^= v >> 29
        return Double(v % 10_000) / 10_000
    }

    /// When the blink in slot `k` starts: one per 5.5 s slot, up to 1.5 s in,
    /// so two are always 4 to 7 s apart.
    static func blinkStart(_ k: Int) -> TimeInterval { Double(k) * 5.5 + 1.5 * jitter(k) }

    static func eyeOpen(at now: TimeInterval) -> Double {
        let k = Int((now / 5.5).rounded(.down))
        return 1 - 0.88 * bump((now - blinkStart(k)) / 0.2)
    }

    /// Every third slot, one wing twitches.
    static func twitch(at now: TimeInterval) -> (left: Double, right: Double) {
        let k = Int((now / 5.5).rounded(.down))
        guard k % 3 == 1 else { return (0, 0) }
        let t = now - blinkStart(k) - 2
        guard t > 0, t < 0.45 else { return (0, 0) }
        let amount = 11 * exp(-t / 0.14) * abs(sin(t * 22))
        return k % 2 == 0 ? (amount, 0) : (0, amount)
    }

    // MARK: Merc

    private static func rest(_ stand: MercStageMap.Stand) -> MercFigure {
        MercFigure(x: stand.x, y: stand.y, height: stand.height)
    }

    /// `points` on screen, in the art's own units.
    private static func art(_ points: Double, _ figure: MercFigure) -> CGFloat {
        CGFloat(points * 180 / max(figure.height, 1))
    }

    static func figure(_ play: MercPlay, stand: MercStageMap.Stand?, sway: MercSway, map: MercStageMap,
                       now: TimeInterval, calm: Bool, still: Bool) -> MercFigure? {
        guard let stand else { return nil }
        if play.variant == .reduced || still { return reducedFigure(play, stand: stand, map: map, now: now) }

        // Every script is written in the full version's seconds.
        let elapsed = max(now - play.startedAt, 0)
        let short = play.variant == .short
        let t = play.duration > 0 ? elapsed * play.move.duration(.full) / play.duration : elapsed
        var f = rest(stand)

        switch play.move {
        case .hover, .knotPull, .seal, .weekWreath:
            hover(&f, elapsed: elapsed, now: now)

        case .thinking:
            // 7 beats a second, easing to a slow one after six.
            let slow = calm ? ease(elapsed - MercMotionState.longWait) : 0
            f.rig.wings = 13 * (0.5 - 0.5 * cos(elapsed * 2 * .pi * 7)) * (1 - slow) + 5 * (0.5 - 0.5 * cos(elapsed * 2 * .pi * 0.6)) * slow
            f.rig.lift = art(2 * ease(elapsed / 0.3) * (1 - slow), f)
            f.rig.gaze = CGSize(width: 1.6 * sin(elapsed * 1.3), height: -1.4)
            f.rig.shadowScale = 0.94
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .writing:
            let energy = sway.value(at: now)
            f.rig.tilt = 2.4 * sin(elapsed * 2 * .pi / play.move.duration(.full)) * energy
            f.rig.wings = 3 * energy
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .checking:
            f.rig.gaze = CGSize(width: 2.6 * lensSweep(elapsed), height: 1.4)
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .leanIn:
            let s = spring(elapsed, response: 0.3)
            let field = map.rects[.composer].map { Double($0.midX) } ?? (f.x + 1)
            f.rig.tilt = (field >= f.x ? 5 : -5) * s
            f.rig.wings = 12 * s
            f.rig.gaze = CGSize(width: field >= f.x ? 1.6 : -1.6, height: 1.6)
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .dash, .specialDelivery, .sideBySide, .stepAside, .hopDown, .perch, .flyIn:
            travel(&f, play, t: t, map: map, stand: stand)
            if play.move == .perch { lookAway(&f, t: t, now: now) }
            if play.move == .flyIn, !short { wave(&f, t: t - 0.66) }
            if play.move == .sideBySide || play.move == .specialDelivery {
                // His arm hands the card over while it is still opening.
                f.rig.rightArm = armReach * bump((t - 0.08) / 0.36)
            }

        case .handsBehindBack:
            // His arms stay at rest: turned in behind the toga, the right one
            // is left as a stub (ART_REQUESTS.md, 1).
            travel(&f, play, t: t, map: map, stand: stand)
            // Rocks on his heels while he waits.
            f.rig.tilt += 1.2 * sin(max(elapsed - play.duration, 0) * 2 * .pi / 4)
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .peek:
            // Up over the edge once, with nothing to settle.
            f.y += f.height * 0.5 * (1 - easeOut(t / 0.3))
            f.rig.shadowOpacity = 0
            f.rig.gaze = CGSize(width: 1.8 * ease((elapsed - 0.4) / 0.2), height: 0)
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .wingFlare:
            let hop = bump((t - 0.05) / 0.32)
            f.face = .happy
            f.rig.lift = art((short ? 5 : 8) * hop, f)
            f.rig.shadowScale = CGFloat(1 - 0.16 * hop)
            f.rig.wings = 26 * (t < 0.12 ? easeOut(t / 0.12) : 1 - spring(t - 0.12, response: 0.42))
            squash(&f, 0.06 * bump(t / 0.07) + 0.06 * bump((t - 0.37) / 0.16))

        case .headTilt:
            f.face = .thinking
            let back = 1 - ease((t - 0.44) / 0.16)
            f.rig.tilt = 6 * spring(t, response: 0.32) * back
            f.rig.lift = art(3 * bump((t - 0.04) / 0.22), f)
            if !short {
                // Then toward the next step.
                let point = bump((t - 0.24) / 0.36)
                f.rig.rightArm = armReach * point
                f.rig.gaze = CGSize(width: 2.4 * point, height: 1.8 * point)
            }

        case .tangledScroll:
            f.face = .thinking
            let s = spring(t, response: 0.3)
            f.rig.tilt = -5 * s
            f.rig.gaze = CGSize(width: 1.2 * s, height: -2.2 * s)
            f.rig.eyeOpen = CGFloat(eyeOpen(at: now))

        case .laurelFlight:
            let u = ease(t / 1.1)
            let route = LaurelRoute(from: stand, map: map)
            let p = route.point(u)
            f.x = p.x
            f.y = p.y
            f.face = .happy
            f.spin = 360 * route.turn(u)
            f.rig.wings = 16 + 10 * sin(elapsed * 2 * .pi * 6)
            f.rig.shadowOpacity = u <= 0 ? 1 : ease((u - 0.94) / 0.06) + (1 - ease(u / 0.06))
            f.rig.wings *= 1 - ease((t - 1.0) / 0.2)
            squash(&f, 0.06 * bump((t - 1.08) / 0.12))

        case .loop:
            let u = ease(t / 0.54)
            let radius = f.height * 0.3
            f.x += radius * sin(u * 2 * .pi)
            f.y -= radius * (1 - cos(u * 2 * .pi))
            f.spin = 360 * u
            f.rig.wings = 16 * bump(u)
            f.rig.shadowOpacity = 1 - bump(u)
            squash(&f, 0.06 * bump((t - 0.5) / 0.1))
        }
        return f
    }

    /// The designed still version of every move: a crossfade, a pose or
    /// nothing. Nothing here changes place, angle or scale over time.
    private static func reducedFigure(_ play: MercPlay, stand: MercStageMap.Stand, map: MercStageMap,
                                      now: TimeInterval) -> MercFigure {
        var f = rest(stand)
        let p = play.progress(at: now)
        switch play.move {
        case .thinking:
            let elapsed = max(now - play.startedAt, 0)
            f.opacity = 1 - 0.32 * (0.5 - 0.5 * cos(elapsed * 2 * .pi / play.duration))
        case .dash:
            f.opacity = 0.2 + 0.8 * p
        case .specialDelivery, .sideBySide, .stepAside, .hopDown, .perch, .handsBehindBack, .peek:
            // Out where he was, in where he is.
            if let from = map.left(play.from), from != stand {
                if p < 0.5 { f = rest(from) }
                f.opacity = abs(p - 0.5) * 2
            } else {
                f.opacity = 0.2 + 0.8 * p
            }
            if play.move == .perch, p >= 0.5 { f.rig.gaze = awayGaze }
        case .wingFlare, .laurelFlight:
            f.face = .happy
        case .tangledScroll:
            f.face = .thinking
        case .hover, .writing, .checking, .headTilt, .knotPull, .seal, .weekWreath, .flyIn, .leanIn, .loop:
            break
        }
        return f
    }

    private static func hover(_ f: inout MercFigure, elapsed: Double, now: TimeInterval) {
        let k = 0.5 - 0.5 * cos(elapsed * 2 * .pi / MercMove.hover.duration(.full))
        f.rig.lift = art(3 * k, f)
        f.rig.shadowScale = CGFloat(1 - 0.1 * k)
        f.rig.shadowOpacity = 1 - 0.25 * k
        f.rig.wings = 3 * k
        f.rig.eyeOpen = CGFloat(eyeOpen(at: now))
        let twitch = twitch(at: now)
        f.rig.wingLeft += twitch.left
        f.rig.wingRight += twitch.right
    }

    private static let awayGaze = CGSize(width: -3, height: -2)

    private static func lookAway(_ f: inout MercFigure, t: Double, now: TimeInterval) {
        let s = ease((t - 0.3) / 0.2)
        f.rig.gaze = CGSize(width: awayGaze.width * CGFloat(s), height: awayGaze.height * CGFloat(s))
        f.rig.tilt += -3 * s
        f.rig.eyeOpen = CGFloat(eyeOpen(at: now))
    }

    /// As far as the art's own wave swings the arm. Any further and it comes
    /// away from the toga.
    static let armReach = -22.0

    /// The art's own wave, twice.
    private static func wave(_ f: inout MercFigure, t: Double) {
        guard t > 0 else { return }
        f.face = .wave
        f.rig.rightArm = (-4 - 18 * sin(t * 2 * .pi * 4.5)) * ease(t / 0.08) * (1 - ease((t - 0.36) / 0.08))
    }

    /// Wider and shorter by `amount`, never past the limit.
    private static func squash(_ f: inout MercFigure, _ amount: Double) {
        let a = min(CGFloat(amount), MercRig.maxStretch - 0.02)
        f.rig.stretchY *= 1 - a
        f.rig.stretchX *= 1 + a * 0.7
    }

    // MARK: Travel

    /// When a travelling move is in the air, in the full version's seconds.
    static func flight(_ move: MercMove) -> (start: Double, end: Double) {
        switch move {
        case .dash: return (0.08, 0.33)
        // At the card while it is still opening.
        case .specialDelivery: return (0, 0.18)
        case .sideBySide: return (0, 0.2)
        case .stepAside: return (0, 0.2)
        case .hopDown: return (0.03, 0.27)
        case .perch: return (0.02, 0.32)
        case .handsBehindBack: return (0, 0.24)
        case .flyIn: return (0, 0.56)
        case .laurelFlight: return (0, 1.1)
        default: return (0, 0)
        }
    }

    /// Where he sets off from. A spot the host hasn't marked, or one he is
    /// already in, becomes a short hop from nearby.
    private static func origin(_ play: MercPlay, to stand: MercStageMap.Stand, map: MercStageMap) -> MercStageMap.Stand {
        var from = stand
        if play.move == .flyIn {
            from.x = Double(map.bounds.minX) - stand.height * 0.35
            from.y = max(Double(map.bounds.minY) + stand.height * 0.3, stand.y - stand.height * 1.6)
            return from
        }
        let left = map.left(play.from)
        if let left, abs(left.x - stand.x) + abs(left.y - stand.y) > 2 { return left }
        // Already there: he stays put, except to come down with the next card.
        if left != nil, play.from == play.to, play.move != .sideBySide { return stand }
        let h = stand.height
        switch play.move {
        case .dash: from.x += h * 0.45; from.y += h * 0.5
        case .specialDelivery: from.x += h * 0.35; from.y -= h * 0.35
        case .sideBySide: from.y -= h * 0.8
        case .perch: from.y += h * 0.35
        case .hopDown: from.y -= h * 0.35
        case .handsBehindBack: from.x -= h * 0.25
        case .stepAside: from.x += h * 0.25
        default: break
        }
        return from
    }

    /// His centre and height at `t`, for any move that travels.
    static func position(_ play: MercPlay, t: Double, map: MercStageMap, stand: MercStageMap.Stand) -> MercStageMap.Stand {
        let window = flight(play.move)
        let flown = (t - window.start) / max(window.end - window.start, 0.001)
        // He comes on stage already moving.
        let u = play.move == .flyIn ? easeOut(flown) : ease(flown)
        if play.move == .laurelFlight {
            let p = LaurelRoute(from: stand, map: map).point(ease(t / 1.1))
            return MercStageMap.Stand(x: p.x, y: p.y, height: stand.height)
        }
        let from = origin(play, to: stand, map: map)
        if play.move == .sideBySide {
            // Up and over, then straight down beside the card.
            let top = min(from.y, stand.y) - stand.height * 0.9
            let w = 1 - u
            return MercStageMap.Stand(x: w * w * from.x + (1 - w * w) * stand.x,
                                      y: w * w * from.y + 2 * w * u * top + u * u * stand.y,
                                      height: from.height + (stand.height - from.height) * u)
        }
        let dx = stand.x - from.x, dy = stand.y - from.y
        let distance = (dx * dx + dy * dy).squareRoot()
        // A shallow arc over the line, or a dip under it for a swoop.
        let arc: Double
        switch play.move {
        case .specialDelivery, .flyIn: arc = -min(distance * 0.16, stand.height * 0.6)
        case .hopDown, .stepAside: arc = max(min(distance * 0.3, stand.height * 0.4), 4)
        default: arc = min(distance * 0.16, stand.height * 0.8)
        }
        return MercStageMap.Stand(x: from.x + dx * u, y: from.y + dy * u - arc * 4 * u * (1 - u),
                                  height: from.height + (stand.height - from.height) * u)
    }

    private static func travel(_ f: inout MercFigure, _ play: MercPlay, t: Double, map: MercStageMap,
                               stand: MercStageMap.Stand) {
        let window = flight(play.move)
        let p = position(play, t: t, map: map, stand: stand)
        let from = position(play, t: 0, map: map, stand: stand)
        f.x = p.x
        f.y = p.y
        f.height = p.height
        let moved = abs(from.x - stand.x) + abs(from.y - stand.y) > 2
        guard moved else { return }
        let air = bump((t - window.start) / (window.end - window.start))
        if window.start > 0 { squash(&f, 0.08 * bump(t / (window.start * 1.4))) }
        f.rig.tilt = max(-1, min(1, (stand.x - from.x) / 40)) * 9 * air
        f.rig.stretchY *= CGFloat(1 + 0.05 * air)
        f.rig.stretchX *= CGFloat(1 - 0.04 * air)
        f.rig.wings = 20 * air + 4 * air * sin(t * 2 * .pi * 9)
        f.rig.shadowOpacity = 1 - ease(air * 2)
        // The landing.
        squash(&f, 0.07 * bump((t - window.end) / 0.12))
        // He appears at the composer; he doesn't jump there.
        if play.move == .dash { f.opacity = ease(t / 0.06) }
    }

    // MARK: Effects

    private static func particles(_ play: MercPlay, map: MercStageMap, now: TimeInterval) -> [MercParticle] {
        guard let stand = map.stand(play.to) else { return [] }
        let elapsed = max(now - play.startedAt, 0)
        let short = play.variant == .short
        switch play.move {
        case .dash, .flyIn:
            return trailSparks(play, elapsed: elapsed, count: short ? 4 : 7, map: map, stand: stand)
        case .wingFlare:
            return feathers(stand, elapsed: elapsed, count: short ? 6 : 8, life: play.duration)
        case .laurelFlight:
            return laurelFeathers(play, elapsed: elapsed, map: map, stand: stand)
        default:
            return []
        }
    }

    /// How long gold stays in the air after he has passed.
    static let trailLife = 0.3
    private static let trailSteps = 36

    /// Where the trail leaves him: low behind the toga.
    private static func trailPoint(_ play: MercPlay, t: Double, map: MercStageMap, stand: MercStageMap.Stand) -> (x: Double, y: Double) {
        let p = position(play, t: t, map: map, stand: stand)
        return (p.x, p.y + p.height * 0.2)
    }

    /// The path he flew in the last 300 ms, up to where he is now.
    private static func trail(_ play: MercPlay, map: MercStageMap, now: TimeInterval) -> MercTrail? {
        guard [.dash, .flyIn, .laurelFlight].contains(play.move), let stand = map.stand(play.to) else { return nil }
        let window = flight(play.move)
        // `scale` turns real seconds into the full version's.
        let scale = play.move.duration(.full) / play.duration
        let t = max(now - play.startedAt, 0) * scale
        let head = min(t, window.end)
        let tail = max(t - trailLife * scale, window.start)
        guard head - tail > 0.001 else { return nil }
        // A flight as long as its move has to be clear of gold when it ends.
        let last = play.move.duration(.full) + play.move.tail * scale
        let ending = 1 - ease((t - (last - 0.1)) / 0.1)
        let points = (0...trailSteps).map { i -> MercTrail.Point in
            let at = tail + (head - tail) * Double(i) / Double(trailSteps)
            let p = trailPoint(play, t: at, map: map, stand: stand)
            let life = clamp(1 - (t - at) / (trailLife * scale)) * ending
            // Always to a point at the far end, however short it still is.
            let taper = (Double(i) / Double(trailSteps)).squareRoot()
            return .init(x: p.x, y: p.y, width: stand.height * (0.01 + 0.13 * life * taper), life: life * (0.3 + 0.7 * taper))
        }
        return MercTrail(points: points)
    }

    /// A few sparks that come loose from the trail and drop.
    private static func trailSparks(_ play: MercPlay, elapsed: Double, count: Int, map: MercStageMap,
                                    stand: MercStageMap.Stand) -> [MercParticle] {
        let window = flight(play.move)
        let scale = play.move.duration(.full) / play.duration
        let h = stand.height
        let merc = trailPoint(play, t: min(elapsed * scale, window.end), map: map, stand: stand)
        return (0..<count).compactMap { i in
            let at = window.start + (window.end - window.start) * (Double(i) + 0.3 + 0.6 * jitter(i + 21)) / Double(count)
            let age = (elapsed - at / scale) / trailLife
            guard age > 0, age < 1 else { return nil }
            let p = trailPoint(play, t: at, map: map, stand: stand)
            let side = i % 2 == 0 ? 1.0 : -1.0
            let out = easeOut(age)
            let x = p.x + side * h * (0.06 + 0.16 * jitter(i + 31)) * out
            let y = p.y + side * h * 0.08 * out + h * 0.14 * age * age
            // Never across him.
            let clear = clamp(((x - merc.x) * (x - merc.x) + (y - merc.y) * (y - merc.y)).squareRoot() / (h * 0.3) - 1)
            return MercParticle(
                shape: .spark, x: x, y: y,
                size: h * (0.12 + 0.07 * jitter(i + 41)) * (1 - 0.5 * age),
                rotation: 50 * age * side,
                opacity: clear * ease(age / 0.2) * (1 - ease((age - 0.4) / 0.6))
            )
        }
    }

    private static func feathers(_ stand: MercStageMap.Stand, elapsed: Double, count: Int, life: Double) -> [MercParticle] {
        let h = stand.height
        return (0..<count).map { i in
            let side = i % 2 == 0 ? -1.0 : 1.0
            let spread = 0.35 + 0.65 * jitter(i + 11)
            let u = clamp((elapsed - 0.06) / max(life - 0.06, 0.01))
            let out = easeOut(u)
            return MercParticle(
                shape: .feather,
                x: stand.x + side * h * (0.26 + 0.5 * spread * out),
                y: stand.y - h * (0.34 + 0.2 * jitter(i + 3)) - h * 0.22 * out + h * 0.42 * u * u,
                size: h * (0.12 + 0.05 * jitter(i + 5)),
                rotation: side * (30 + 70 * u + 24 * sin(u * 5 + Double(i))),
                opacity: elapsed < 0.06 ? 0 : 1 - ease((u - 0.45) / 0.55)
            )
        }
    }

    /// Three sparks round the helmet, the near side brighter.
    private static func sparks(_ figure: MercFigure, elapsed: Double, calm: Bool) -> [MercParticle] {
        let slow = calm ? ease(elapsed - MercMotionState.longWait) : 0
        let h = figure.height
        return (0..<3).map { i in
            let a = elapsed * 2 * .pi / MercMove.thinking.duration(.full) + Double(i) * 2 * .pi / 3
            let near = 0.5 + 0.5 * sin(a)
            return MercParticle(
                shape: .spark,
                x: figure.x + h * 0.44 * cos(a),
                y: figure.y - h * 0.34 + h * 0.13 * sin(a),
                size: h * (0.1 + 0.07 * near),
                rotation: a * 40,
                opacity: ease(elapsed / 0.2) * (0.5 + 0.5 * near) * (1 - 0.6 * slow)
            )
        }
    }

    /// When the last feather is in its place, in the full version's seconds.
    /// The drawn laurel comes up under them only after that.
    static let laurelLands = 1.02

    /// Twelve feathers fall from the flight and become the laurel's leaves.
    private static func laurelFeathers(_ play: MercPlay, elapsed: Double, map: MercStageMap,
                                       stand: MercStageMap.Stand) -> [MercParticle] {
        let scale = play.move.duration(.full) / play.duration
        let t = elapsed * scale
        let leaves = map.rects[.skill].map { MercLaurel.leaves(around: $0) }
        let merc = position(play, t: t, map: map, stand: stand)
        return (0..<MercLaurel.leafCount).map { i in
            let left = 0.24 + 0.5 * Double(i) / Double(MercLaurel.leafCount - 1)
            let p = position(play, t: left, map: map, stand: stand)
            let u = ease((t - left) / (laurelLands - left))
            // Over the name to its side first, then down.
            let across = easeOut((t - left) / (laurelLands - left)), down = pow(u, 1.8)
            var target = (x: p.x, y: p.y + stand.height * 0.8, rotation: 0.0, size: stand.height * 0.1)
            if let leaf = leaves?[i] {
                target = (Double(leaf.x), Double(leaf.y), leaf.rotation, Double(leaf.size))
            }
            let x = p.x + (target.x - p.x) * across + 5 * sin(u * .pi * 2 + Double(i)) * u * (1 - u) * 2
            let y = p.y + (target.y - p.y) * down
            // Behind him until he has flown clear.
            let clear = clamp(((x - merc.x) * (x - merc.x) + (y - merc.y) * (y - merc.y)).squareRoot() / (merc.height * 0.4) - 0.6)
            return MercParticle(
                shape: .feather, x: x, y: y,
                size: stand.height * 0.13 + (target.size - stand.height * 0.13) * u,
                rotation: target.rotation - 140 * (1 - u),
                // With no name to settle on they fade as they fall.
                opacity: t < left ? 0 : clear * (leaves == nil ? 1 - u : 1)
            )
        }
    }

    /// -1 to 1 and back.
    private static func lensSweep(_ elapsed: Double) -> Double {
        -cos(elapsed * 2 * .pi / MercMove.checking.duration(.full))
    }

    private static func lens(_ figure: MercFigure, map: MercStageMap, elapsed: Double) -> MercStageMap.Stand {
        let area = map.rects[.numbers]
            ?? CGRect(x: figure.x + figure.height * 0.42, y: figure.y - figure.height * 0.12,
                      width: figure.height * 0.6, height: figure.height * 0.24)
        let radius = min(max(Double(area.height) * 0.5, 9), 20)
        let reach = max(Double(area.width) / 2 - radius, 0)
        return MercStageMap.Stand(x: Double(area.midX) + reach * lensSweep(elapsed), y: Double(area.midY), height: radius)
    }

    private static func knot(_ state: MercMotionState, figure: MercFigure, now: TimeInterval) -> MercFrame.Knot? {
        let width = figure.height * 0.52
        let x = figure.x, y = figure.y - figure.height * 0.76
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

/// Laurel flight's way: from his place up beside the skill's name, one loop,
/// and back. He never crosses the name he is there for.
struct LaurelRoute: Equatable, Sendable {
    /// A quadratic curve.
    private struct Leg: Equatable, Sendable {
        var a: CGPoint, c: CGPoint, b: CGPoint
        var length: Double { Double(hypot(c.x - a.x, c.y - a.y) + hypot(b.x - c.x, b.y - c.y) + hypot(b.x - a.x, b.y - a.y)) / 2 }
        func at(_ v: Double) -> (x: Double, y: Double) {
            let v = CGFloat(v), w = 1 - v
            return (Double(w * w * a.x + 2 * w * v * c.x + v * v * b.x), Double(w * w * a.y + 2 * w * v * c.y + v * v * b.y))
        }
    }

    private let out: [Leg]
    private let back: [Leg]
    private let gate: CGPoint
    private let radius: Double
    /// Where the loop starts and ends.
    private let loop: (start: Double, end: Double)

    static func == (a: LaurelRoute, b: LaurelRoute) -> Bool { a.out == b.out && a.back == b.back && a.radius == b.radius }

    init(from stand: MercStageMap.Stand, map: MercStageMap) {
        let b = map.bounds, h = CGFloat(stand.height)
        let home = CGPoint(x: stand.x, y: stand.y)
        // The name, grown so that his centre can't come close enough to touch.
        let halfW = h * 0.46, halfH = h * 0.52
        let name = map.rects[.skill]?.insetBy(dx: -halfW, dy: -halfH)
        let midX = min(max(name?.midX ?? b.midX, b.minX + h), max(b.maxX - h, b.minX + h))
        let leftX = b.minX + b.width * 0.12, rightX = b.maxX - b.width * 0.12

        var radius = h * 0.5
        var gate = CGPoint(x: midX, y: b.minY + h * 1.6)
        // The x he passes the name at, on the way up and on the way back.
        var sides: (up: CGFloat, down: CGFloat)?
        // The edge of the name he turns at.
        var edge = name?.minY ?? 0

        if let name {
            // Half of him may leave the screen's edge, no more.
            let canLeft = name.minX >= b.minX, canRight = name.maxX <= b.maxX
            let above = name.minY - (b.minY + h * 0.5)
            let isBelow = home.y > name.minY
            if above >= h * 0.6, !isBelow || canLeft || canRight {
                // Some of the room for the loop, the rest to turn in.
                radius = min(h * 0.45, above * 0.34)
                gate.y = name.minY - min(above - 2 * radius, h * 0.8)
                if isBelow {
                    let left = min(name.minX, (b.minX + name.minX) / 2 + halfW / 2), right = max(name.maxX, (b.maxX + name.maxX) / 2 - halfW / 2)
                    let nearLeft = canLeft && (!canRight || home.x <= name.midX)
                    let near = nearLeft ? left : right
                    // Round the far side only if he can come back under the name.
                    let far = canLeft && canRight && home.y >= name.maxY ? (nearLeft ? right : left) : near
                    sides = (near, far)
                }
            } else {
                // No room over it: he loops underneath.
                radius = h * 0.4
                gate.y = max(name.maxY + 2 * radius, min(home.y, b.maxY - h * 0.5))
                // Beside the name, he drops clear of it before he turns.
                if home.y < name.maxY {
                    sides = (home.x, home.x)
                    edge = name.maxY
                }
            }
        }

        func way(_ x: CGFloat) -> [Leg] {
            let corner = CGPoint(x: x, y: edge)
            return [Leg(a: home, c: CGPoint(x: x, y: home.y), b: corner), Leg(a: corner, c: CGPoint(x: x, y: gate.y), b: gate)]
        }
        func reversed(_ legs: [Leg]) -> [Leg] { legs.reversed().map { Leg(a: $0.b, c: $0.c, b: $0.a) } }
        if let sides {
            out = way(sides.up)
            back = reversed(way(sides.down))
        } else {
            out = [Leg(a: home, c: CGPoint(x: leftX, y: gate.y), b: gate)]
            back = [Leg(a: gate, c: CGPoint(x: rightX, y: gate.y), b: home)]
        }
        self.gate = gate
        self.radius = Double(radius)
        // The loop is the show: he takes it slower than the way there.
        let there = out.reduce(0) { $0 + $1.length }, home2 = back.reduce(0) { $0 + $1.length }
        let round = max(2 * .pi * Double(radius) * 1.5, (there + home2) * 0.45)
        let total = max(there + round + home2, 1)
        loop = (there / total, (there + round) / total)
    }

    /// How far round the loop he is, 0 to 1.
    func turn(_ u: Double) -> Double { MercChoreography.clamp((u - loop.start) / max(loop.end - loop.start, 0.001)) }

    func point(_ u: Double) -> (x: Double, y: Double) {
        if u < loop.start { return along(out, u / max(loop.start, 0.001)) }
        if u < loop.end {
            let a = turn(u) * 2 * .pi
            return (Double(gate.x) + radius * sin(a), Double(gate.y) - radius * (1 - cos(a)))
        }
        return along(back, (u - loop.end) / max(1 - loop.end, 0.001))
    }

    /// Along the legs at an even pace.
    private func along(_ legs: [Leg], _ u: Double) -> (x: Double, y: Double) {
        var left = MercChoreography.clamp(u) * legs.reduce(0) { $0 + $1.length }
        for leg in legs.dropLast() {
            if left <= leg.length { return leg.at(left / max(leg.length, 0.001)) }
            left -= leg.length
        }
        guard let last = legs.last else { return (Double(gate.x), Double(gate.y)) }
        return last.at(MercChoreography.clamp(left / max(last.length, 0.001)))
    }
}
