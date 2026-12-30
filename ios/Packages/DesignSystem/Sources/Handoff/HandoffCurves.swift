import CoreGraphics
import Foundation

/// How things move in a handoff. Every curve is a function of the time alone,
/// so any moment can be drawn, tested or gone back to.
enum HandoffCurve {
    typealias Shape = @Sendable (Double) -> Double

    // MARK: From 0 to 1

    /// How far `t` is from `a` to `b`, 0 before and 1 after.
    static func part(_ t: Double, _ a: Double, _ b: Double) -> Double { b > a ? min(max((t - a) / (b - a), 0), 1) : (t < a ? 0 : 1) }

    /// Slow at both ends.
    static let smooth: Shape = { u in u * u * (3 - 2 * u) }
    /// Off at once, then a soft stop.
    static let out: Shape = { u in 1 - (1 - u) * (1 - u) * (1 - u) }
    /// Slow to leave, fastest at the end: something let go.
    static let into: Shape = { u in u * u * u }
    /// Like `into`, but only a little: a fall that has already begun.
    static let fall: Shape = { u in u * (0.6 + 0.4 * u) }
    static let straight: Shape = { u in u }

    /// `smooth` from `a` to `b`.
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { smooth(part(t, a, b)) }

    /// Up from `a` to `b`, down again from `c` to `d`.
    static func pulse(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        ramp(t, a, b) * (1 - ramp(t, c, d))
    }

    /// Half a turn: 0 at `a` and `b`, 1 in the middle. The way up and down of
    /// a jump.
    static func arc(_ t: Double, _ a: Double, _ b: Double) -> Double { sin(.pi * part(t, a, b)) }

    static func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
    static func mix(_ a: CGPoint, _ b: CGPoint, _ u: Double) -> CGPoint { CGPoint(x: mix(a.x, b.x, u), y: mix(a.y, b.y, u)) }

    // MARK: With a life of their own

    /// A spring let go at 0, on its way to 1: past it once or twice, and
    /// there. `beats` a second; `drag` is how soon it is still.
    static func spring(_ t: Double, beats: Double = 2.4, drag: Double = 11) -> Double {
        t <= 0 ? 0 : 1 - exp(-drag * t) * cos(beats * 2 * .pi * t)
    }

    /// What is left moving after a knock at 0, from 0 and back to it.
    static func wobble(_ t: Double, _ size: Double, beats: Double = 3, drag: Double = 8) -> Double {
        t <= 0 ? 0 : size * exp(-drag * t) * sin(beats * 2 * .pi * t)
    }

    // MARK: Keys

    struct Key: Sendable {
        var at: Double
        var value: Double
        /// How it gets here from the key before.
        var by: Shape

        init(_ at: Double, _ value: Double, _ by: @escaping Shape = HandoffCurve.smooth) {
            self.at = at
            self.value = value
            self.by = by
        }
    }

    /// From key to key; still before the first and after the last.
    static func keys(_ t: Double, _ keys: Key...) -> Double {
        guard let first = keys.first else { return 0 }
        if t <= first.at { return first.value }
        for i in keys.indices.dropFirst() where t < keys[i].at {
            return mix(keys[i - 1].value, keys[i].value, keys[i].by(part(t, keys[i - 1].at, keys[i].at)))
        }
        return keys[keys.count - 1].value
    }

    // MARK: Faces

    /// 1 is shut. Down in 0.07 seconds, up in 0.11.
    static func blink(_ t: Double, at beats: Double...) -> Double {
        beats.map { pulse(t, $0 - 0.07, $0 - 0.005, $0 + 0.02, $0 + 0.12) }.max() ?? 0
    }

    /// Every few seconds from `start` on, never quite evenly, for as long as
    /// somebody stands there.
    static func blinks(_ t: Double, from start: Double, every gap: Double = 3.3) -> Double {
        guard t > start - 0.1 else { return 0 }
        let i = ((t - start) / gap).rounded()
        return blink(t, at: start + i * gap + (i > 0 ? 0.6 * sin(i * 2.1) : 0))
    }

    /// A mouth saying words that begin at `starts`: open on each, nearly shut
    /// between two, and shut after the last.
    static func talk(_ t: Double, _ starts: [Double]) -> Double {
        var open = 0.0
        for (i, at) in starts.enumerated() where t > at - 0.05 && t < at + 0.3 {
            // No two words open it alike.
            let size = 0.62 + 0.38 * abs(sin(Double(i) * 2.4 + 1))
            open = max(open, size * pulse(t, at - 0.04, at + 0.035, at + 0.06, at + 0.17))
            // A second syllable, smaller.
            open = max(open, 0.55 * size * pulse(t, at + 0.1, at + 0.15, at + 0.17, at + 0.28))
        }
        return open
    }
}
