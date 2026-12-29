import Foundation

/// One host's way in. A pure function: the same moment on the same stage is
/// always the same frame. Each host has a file here and nothing outside it.
protocol HandoffScene {
    static var timing: HandoffTiming { get }
    static func full(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame
    /// Moments of the full scene that draw much for the first time.
    static var loudest: [Double] { get }

    static var shortLength: Double { get }
    static func short(_ moment: HandoffMoment, _ stage: HandoffStage) -> HandoffFrame
}

extension HandoffScene {
    static var loudest: [Double] { [] }
    static var shortLength: Double { HandoffShort.length }
}

// MARK: - What the scenes share

/// When each word of a line is said.
struct HandoffSpeech: Equatable, Sendable {
    let starts: [Double]
    /// The first word of the last sentence, where there is more than one.
    let turn: Double?

    /// A word every `step` seconds, and a breath before a new sentence.
    init(_ lettering: HandoffLettering, from start: Double, step: Double = 0.125, breath: Double = 0.16) {
        var t = start, starts: [Double] = [], turn: Double?
        for piece in lettering.pieces {
            if piece.startsSentence { t += breath; turn = t }
            starts.append(t)
            t += step
        }
        self.starts = starts
        self.turn = turn
    }

    var end: Double { (starts.last ?? 0) + 0.3 }
}

extension HandoffFrame.Piece {
    private typealias C = HandoffCurve

    /// A word that is said at `start` comes up into its place.
    static func said(_ t: Double, at start: Double, from y: Double = 18, scale: Double = 0.7) -> Self {
        let u = C.spring(t - start, beats: 2.4, drag: 11)
        return Self(opacity: C.part(t, start, start + 0.07), y: (1 - u) * y, scale: C.mix(scale, 1, u))
    }

    /// A letter of the title bounces in, tipped one way or the other.
    static func bounced(_ t: Double, at start: Double, _ i: Int) -> Self {
        let u = C.spring(t - start, beats: 2.6, drag: 10)
        return Self(opacity: C.part(t, start, start + 0.05), y: (1 - u) * 46, scale: C.mix(1.5, 1, u), turn: (1 - u) * (i.isMultiple(of: 2) ? -10 : 10))
    }

    /// On its way out from `start`, `y` further and gone.
    func leaving(_ t: Double, at start: Double, for length: Double = 0.18, y: Double) -> Self {
        let u = C.into(C.part(t, start, start + length))
        guard u > 0 else { return self }
        var p = self
        p.opacity *= 1 - u
        p.y += y * u
        return p
    }
}

extension HandoffCurve {
    /// How tall somebody is, as a share of themselves, from the moment their
    /// feet touch the floor: whatever they still had from the air, pressed
    /// down by `depth`, up past it, and still.
    static func landing(_ t: Double, from air: Double = 1.06, depth: Double, beats: Double = 2.7, drag: Double = 8) -> Double {
        t <= 0 ? air : 1 + (air - 1) * exp(-28 * t) - wobble(t, depth, beats: beats, drag: drag)
    }
}

/// A jump from one place to another: down on the knees, off, over, and a
/// landing with weight. The seats at both ends are exact.
struct HandoffLeap: Equatable, Sendable {
    /// He starts to give, leaves the floor, and is down.
    var dips: Double
    var leaves: Double
    var lands: Double
    /// How far over the straight way he goes, on the kit's phone. Less where
    /// his head would go under the bars (`arc(from:to:on:)`).
    var arc: Double
    var lean: Double
    var depth = 0.3

    private typealias C = HandoffCurve

    func air(_ t: Double) -> Double { C.part(t, leaves, lands) }
    func isInAir(_ t: Double) -> Bool { t > leaves && t < lands }

    /// `figure` at `a` before, at `b` after.
    func move(_ figure: inout HandoffFrame.Figure, _ t: Double, from a: HandoffFrame.Figure, to b: HandoffFrame.Figure, on stage: HandoffStage) {
        let u = air(t), way = way(u, a, b)
        figure.x = C.mix(a.x, b.x, across(u))
        figure.feet = way.feet - arc(from: a, to: b, on: stage) * sin(.pi * u)
        figure.height = way.height
        figure.turn += lean * sin(.pi * u)
        figure.stretch(tall(t))
    }

    private func across(_ u: Double) -> Double { C.mix(u, C.smooth(u), 0.55) }

    /// Without the arc.
    private func way(_ u: Double, _ a: HandoffFrame.Figure, _ b: HandoffFrame.Figure) -> (feet: Double, height: Double) {
        // Nearer to us as soon as he is off, further away only as he lands.
        let nearer = b.height > a.height ? C.mix(C.out(u), C.smooth(u), 0.35) : C.smooth(u)
        return (C.mix(a.feet, b.feet, across(u)), C.mix(a.height, b.height, nearer))
    }

    private func tall(_ t: Double) -> Double {
        let push = lands - leaves
        return t < lands
            ? C.keys(t, .init(dips, 1), .init(leaves - 0.02, 0.74), .init(leaves + 0.2 * push, 1.2, C.out), .init(lands - 0.12 * push, 1.05), .init(lands, 1.06))
            : C.landing(t - lands, depth: depth)
    }

    /// He grows on the way, so from a place high on the page a whole arc would
    /// take his head behind the bars, or off the top of a small screen.
    func arc(from a: HandoffFrame.Figure, to b: HandoffFrame.Figure, on stage: HandoffStage) -> Double {
        // Merc's wings beat a little over his cap.
        let top = Double(stage.room.minY) + 8, over = a.member == .merc ? 1.08 : 1.02, steps = 24
        return (1..<steps).reduce(arc * stage.scale) { least, i in
            let u = Double(i) / Double(steps), way = way(u, a, b)
            return min(least, max(way.feet - way.height * tall(C.mix(leaves, lands, u)) * over - top, 0) / sin(.pi * u))
        }
    }

    /// The knees, from 0 to 1: before the jump and after it.
    func knees(_ t: Double) -> Double {
        C.pulse(t, dips, leaves - 0.02, leaves, leaves + 0.07) + C.pulse(t, lands - 0.02, lands + 0.05, lands + 0.09, lands + 0.36)
    }

    /// Up is -1, down is 1, 0 on the floor: which way cape and hair trail.
    func trail(_ t: Double) -> Double {
        let u = air(t)
        guard u > 0 else { return 0 }
        return t < lands ? -cos(.pi * u) * C.part(u, 0, 0.1) : 1 - C.ramp(t, lands, lands + 0.16)
    }
}

extension HandoffStage {
    /// Whoever leaves, before the scene: on their seat, or under the screen.
    var leaverStart: HandoffFrame.Figure {
        if let seat = seats.from { return .init(script.from, on: seat) }
        return .init(script.from, x: ground.x, feet: size.height + leaver * 1.2, height: leaver)
    }

    var leaverStand: HandoffFrame.Figure { .init(script.from, x: ground.x, feet: ground.y, height: leaver) }
    var arriverStand: HandoffFrame.Figure { .init(script.to, x: ground.x, feet: ground.y, height: arriver) }
}

/// The end of every full scene, from the button on: the words drop away, the
/// host hops to their place on the page, and the page shows through.
enum HandoffExit {
    static let length = 1.0
    private typealias C = HandoffCurve
    static let leap = HandoffLeap(dips: 0, leaves: 0.15, lands: 0.61, arc: 50, lean: -11, depth: 0.26)

    static func apply(_ e: Double, _ frame: inout HandoffFrame, _ stage: HandoffStage) {
        for i in frame.title.indices { frame.title[i] = frame.title[i].leaving(e, at: 0.02 + Double(i) * 0.009, y: 20) }
        for i in frame.line.indices { frame.line[i] = frame.line[i].leaving(e, at: 0.04, y: 14) }
        frame.button = frame.button.leaving(e, at: 0.03, for: 0.2, y: 60)
        frame.page *= 1 - C.ramp(e, 0.12, 0.42)
        guard var host = frame.arriver else { return }
        guard let seat = stage.seats.to else {
            // No place on the page: they go with the scene.
            let gone = C.ramp(e, 0.1, 0.4)
            host.opacity *= 1 - gone
            frame.arriver = gone < 1 ? host : nil
            frame.arriverShadow?.opacity *= 1 - gone
            return
        }
        // What is still moving from before dies out under the hop.
        let before = host, rest = C.ramp(e, 0, 0.2)
        host.turn *= 1 - rest
        leap.move(&host, e, from: before, to: .init(host.member, on: seat), on: stage)
        let own = C.mix(before.scaleY, 1, rest)
        // Nothing is left of the landing when the page takes over.
        let last = C.ramp(e, length - 0.2, length - 0.01)
        host.stretch(C.mix(host.scaleY * own, 1, last))
        let knees = leap.knees(e), trail = leap.trail(e)
        host.pose.crouch = max(host.pose.crouch, knees)
        host.pose.air = trail
        host.pose.gesture *= 1 - C.ramp(e, 0, 0.3)
        host.pose.open = max(host.pose.open * (1 - rest), 0.75 * C.pulse(e, 0.12, 0.2, 0.6, 0.78))
        host.rig.crouch += 10 * knees
        frame.arriver = host
        if var shadow = frame.arriverShadow {
            let lift = C.arc(e, leap.leaves, leap.lands)
            shadow.x = host.x
            shadow.y = C.mix(shadow.y, Double(seat.maxY), leap.air(e))
            shadow.width = host.height * 0.45 * (1 - 0.35 * lift)
            // The page has its own, or none.
            shadow.opacity *= (1 - 0.6 * lift) * (1 - C.ramp(e, 0.45, 0.8))
            frame.arriverShadow = shadow
        }
    }
}
