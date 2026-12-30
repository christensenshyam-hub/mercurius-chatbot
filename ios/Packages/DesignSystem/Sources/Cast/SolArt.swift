import SwiftUI

/// **Sol** gives hints: the four-pointed gold spark from the opening, with a
/// face, and two motes that go round him.
enum SolArt {
    private static let ink: UInt = 0x512047
    private typealias Pen = CastPen

    /// How far he sways by himself, in degrees.
    private static func sway(_ pose: CastPose) -> Double { pose.tilt + 3.8 * sin(pose.time * 2.44) }

    /// The tip of his left point, from his middle, for a star of `height`.
    static func tip(_ pose: CastPose, height: Double) -> CGPoint {
        let a = sway(pose) * .pi / 180
        return CGPoint(x: -height * 0.449 * cos(a), y: -height * 0.449 * sin(a))
    }

    /// Draws him with his middle at the pen's origin. `glow` 0 leaves out the
    /// light around him. `isOnWhite`: his motes are a deeper gold, or they are
    /// lost on the page.
    static func draw(_ origin: CastPen, height: Double, pose: CastPose, glow: Double = 1, isOnWhite: Bool = false) {
        let t = pose.time
        var pen = origin
        pen.turn(sway(pose))
        pen.scale(height / 180, height / 180)
        pen.glow(0, 4, 143, 143, 0xFF9E31, 0.36 * glow)
        pen.glow(0, 2, 102, 102, 0xFFBD41, 0.48 * glow)

        pen.fill(outline, Pen.linear(0, -85, -12, 91, 0xFFFCB9, 0xFFDC45, 0xFF991A, 0xF17426))
        pen.fill(front, Pen.radial(-5, -27, 92, 0xFFF69D, 0xFFDD49, 0xFFAF21))
        pen.fill(light, Pen.color(0xFFFFCD, 0.6))
        pen.saved {
            $0.move(pose.lookX * 5, pose.lookY * 4)
            face($0, pose)
        }

        let w = 0.82 + 0.13 * cos(3.8 * t) + pose.gesture * 0.25
        pen.star(62 + 3 * sin(2.5 * t), -59 + 7 * sin(1.91 * t), 14 * w, isOnWhite ? 0xFFC93C : 0xFFEC83, turned: 0.1)
        pen.star(-61 + 3 * cos(3 * t), 49 + 6 * sin(2.31 * t), 9 * w, isOnWhite ? 0xFFC93C : 0xFFF6C2, turned: -0.08)
    }

    private static let outline = Path(cast: "M -8 -81 Q 0 -99 8 -81 L 22 -53 Q 29 -32 57 -23 L 82 -12 Q 99 -4 85 6 L 57 19 Q 29 31 21 52 L 8 81 Q 1 97 -8 81 L -23 50 Q -31 30 -55 20 L -83 7 Q -100 -3 -82 -12 L -54 -23 Q -32 -31 -23 -50 Z")
    private static let front = Path(cast: "M-82 -3 Q -58 -9 -36 -24 Q-20 -36 -13 -56 L-4 -79 Q0 -89 5 -78 L18 -49 Q25 -26 50 -18 L77 -8 Q89 -3 76 3 L48 17 Q26 27 14 52 Q 0 80 -20 47 Q-29 26 -58 15 L-81 4 Q-87 0 -82 -3Z")
    private static let light = Path(cast: "M-74 -7 Q-26 -22 -16 -47 Q-19 -21 -45 -11 Q-72 -2 -74 -7")

    private static func face(_ pen: CastPen, _ pose: CastPose) {
        for s in [-1.0, 1.0] {
            let x = s * 18, h = (1 - pose.blink) * (1 - pose.joy) * 10
            if h > 1.4 {
                pen.box(x - 6, -4 - h, 12, h * 2, min(h, 6), Pen.color(ink))
                pen.oval(x + 1.3, -4 - h * 0.39, 2.14, min(2.14, h * 0.36), Pen.color(0xFFFEFA))
            } else {
                pen.curve(x - 6, -4, x, -6 - 7 * pose.joy, x + 6, -4, 4.2, Pen.color(ink))
            }
            pen.oval(x * 1.59, 6, 7, 4, Pen.color(0xFF7B40, 0.737))
        }
        if pose.open > 0.08 {
            let low = 13 + 13 * pose.open
            let mouth = Path {
                $0.move(to: CGPoint(x: -10, y: 10))
                $0.addQuadCurve(to: CGPoint(x: 10, y: 10), control: CGPoint(x: 0, y: 12))
                $0.addCurve(to: CGPoint(x: -10, y: 10), control1: CGPoint(x: 9, y: low), control2: CGPoint(x: -9, y: low))
            }
            pen.fill(mouth, Pen.color(ink))
            pen.stroke(mouth, Pen.color(ink), 2)
            if pose.open > 0.45 { pen.oval(0, 13 + 7 * pose.open, 4.5, 2.8, Pen.color(0xFF92AA)) }
        } else {
            pen.curve(-7, 11, 0, 18, 7, 11, 4, Pen.color(ink))
        }
    }
}
