import Foundation

/// What is thrown: gathered over the hand, let go, and on its way with a tail,
/// from the colour of the one who throws to the colour of the one who comes.
struct HandoffSpark {
    let host: HandoffLeaver
    let stage: HandoffStage
    let to: UInt32
    /// How far it is on its way, for how long it has been.
    var pace: HandoffCurve.Shape = HandoffCurve.straight
    /// Where it is, `u` of its way from the hand.
    let way: (_ hand: CGPoint, _ u: Double) -> CGPoint

    private typealias C = HandoffCurve

    static func color(_ host: CastMember) -> UInt32 {
        switch host {
        case .merc: return 0x8E6BFF
        case .mars: return 0xFF5238
        case .luna: return 0x6C8CFF
        case .mina: return 0x2FC2AC
        case .sol: return 0xFFC83D
        }
    }

    /// Luna's is over her palm, where her own star is.
    private static func held(_ figure: HandoffFrame.Figure) -> CGPoint { figure.member == .luna ? figure.prop : figure.hand }

    func place(_ t: Double) -> CGPoint {
        guard t > host.lets else { return Self.held(host.figure(t, stage)) }
        return way(Self.held(host.figure(host.lets, stage)), pace(C.part(t, host.lets, host.gone)))
    }

    /// `ends`: it is gone from here on. `fades`: it grows small and faint for
    /// this long before that. `becomes`: the colour of what comes in its place.
    func draw(_ t: Double, until ends: Double, fades: Double = 0, becomes: UInt32? = nil, _ f: inout HandoffFrame) {
        let gathers = host.gathers, lets = host.lets
        guard t > gathers + 0.02, t < ends else { return }
        let s = stage.scale, thrown = Self.blend(Self.color(stage.script.from), to, C.part(t, lets, host.gone))
        let color = becomes.map { Self.blend(thrown, $0, C.part(t, ends - fades - 0.04, ends - fades + 0.04)) } ?? thrown
        let p = place(t), grown = C.spring(t - gathers - 0.04, beats: 2.4, drag: 9)
        if t < lets {
            // What it is made of runs into his hand.
            if stage.hasParticles {
                let mote = Self.blend(Self.color(stage.script.from), 0xFFFFFF, 0.33)
                for i in 0..<9 {
                    let v = ((t - gathers) / 0.33 + Double(i) / 9).truncatingRemainder(dividingBy: 1), a = Double(i) * 2.4 + t * 2.5
                    let away = (1 - v) * 46 * s
                    f.inFront.append(.star(CGPoint(x: p.x + cos(a) * away, y: p.y + sin(a) * away), 6 * v * s, turn: t * 3.5 + Double(i) * 0.7, mote,
                                           v * C.part(t, gathers + 0.02, gathers + 0.17) * (1 - C.part(t, lets - 0.05, lets))))
                }
            }
            f.inFront.append(.glow(p, 44 * grown * s, Self.blend(Self.color(stage.script.from), 0xFFFFFF, 0.33), 0.5))
        } else {
            // Where it has just been.
            for i in stride(from: 14, through: 1, by: -1) {
                let before = t - Double(i) * 0.0115
                guard before > lets else { continue }
                let q = place(before), k = Double(i)
                f.inFront.append(.star(CGPoint(x: q.x + sin(k * 9) * 5 * s, y: q.y + cos(k * 7) * 5 * s), (20 - k * 1.25) * s, turn: k * 0.52 + t * 4.4, color, 0.6 - k * 0.038))
            }
        }
        let left = 1 - C.ramp(t, ends - fades, ends)
        f.inFront.append(.star(p, (t < lets ? 24 * grown + 1.6 * sin(t * 25) : 26 * left) * s, turn: t * (t < lets ? 2.9 : 15.7), color, left))
    }

    static func blend(_ a: UInt32, _ b: UInt32, _ u: Double) -> UInt32 {
        func part(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * min(max(u, 0), 1)).rounded()) << shift
        }
        return part(16) | part(8) | part(0)
    }
}

extension HandoffFrame {
    private typealias C = HandoffCurve

    /// What a landing throws up, `l` seconds after it: a ring along the floor,
    /// dust to both sides, and sparks that fall again. `force` is how hard.
    mutating func lands(_ l: Double, _ stage: HandoffStage, ring: UInt32, dust: UInt32, sparks: (UInt32, UInt32), force: Double = 1) {
        guard l > 0, l < 0.92 else { return }
        let s = stage.scale * force, x = Double(stage.ground.x), y = Double(stage.ground.y)
        let u = C.out(C.part(l, 0, 0.62))
        behind.append(.ring(CGPoint(x: x, y: y), CGSize(width: (40 + u * 250) * s, height: (10 + u * 52) * s), width: 10 * (1 - u) * s, ring, 1 - u))
        guard stage.hasParticles else { return }
        for i in 0..<12 {
            let side = i.isMultiple(of: 2) ? -1.0 : 1, k = Double(i), v = C.out(C.part(l, 0, 0.52 + k * 0.025))
            let r = (9 + Double(i * 5 % 9)) * sin(.pi * min(1, 0.25 + v * 0.75)) * s
            behind.append(.disc(CGPoint(x: x + side * (34 + v * (60 + k * 13)) * s, y: y - (3 + v * (6 + Double(i * 11 % 34))) * s), r, dust, (1 - C.part(l, 0.12, 0.64)) * 0.85))
        }
        for i in 0..<18 {
            let k = Double(i), a = -Double.pi * (0.06 + 0.88 * k / 17), speed = 300 + Double(i * 97 % 260)
            let p = CGPoint(x: x + cos(a) * (74 + speed * l * 1.05) * s, y: y + (-10 + sin(a) * (20 + speed * l * 1.6) + 620 * l * l) * s)
            // Behind them: in front they lay over the face that looks up.
            behind.append(.star(p, (8 + Double(i * 5 % 9)) * (1 - C.part(l, 0.35, 0.86)) * s, turn: l * 7 + k * 0.5, i.isMultiple(of: 3) ? sparks.0 : sparks.1, 1))
        }
    }

    /// The last of the colour jumps off the place where the flood has closed,
    /// `radius` from its middle, `u` of its way.
    mutating func closes(_ u: Double, at c: CGPoint, radius: Double, _ stage: HandoffStage, _ colors: (UInt32, UInt32), isBehind: Bool = false) {
        guard u > 0, u < 1, stage.hasParticles else { return }
        let s = stage.scale
        var marks: [Mark] = []
        for i in 0..<10 {
            let a = Double(i) * 0.628 + 0.3, r = radius + C.out(u) * 48 * s
            marks.append(.star(CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r), (i.isMultiple(of: 2) ? 8 : 5.5) * (1 - u) * s, turn: Double(i) * 0.35 + u, i.isMultiple(of: 2) ? colors.0 : colors.1, 1 - u * u))
        }
        if isBehind { behind += marks } else { inFront += marks }
    }
}

extension HandoffCurve {
    /// How much of a flood is left on its way home: slow to go, and gone with
    /// a snap.
    static func drain(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = part(t, a, b)
        return 1 - u * u * (0.35 + 0.65 * u)
    }
}
