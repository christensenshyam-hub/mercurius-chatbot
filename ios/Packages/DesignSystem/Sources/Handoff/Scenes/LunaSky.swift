import Foundation
import SwiftUI

/// What is in Luna's night: stars, the moon and its light, low clouds, and one
/// shooting star.
extension ToLuna {
    private typealias C = HandoffCurve

    static let moonlight = UInt32(0xFFE27A)
    static let cloud = (color: UInt32(0xA9B8FF), opacity: 0.1)

    /// The moon's own place: to the right, clear of Skip above it and of her
    /// ponytail below.
    static func moon(_ stage: HandoffStage) -> CGPoint {
        let s = stage.scale
        return CGPoint(x: min(Double(stage.ground.x) + 150 * s, Double(stage.room.maxX) - 78 * s),
                       y: max(Double(stage.room.minY) + 52 + 62 * s, Double(stage.ground.y) - stage.arriver - 34 * s))
    }

    /// All of it is only where the night is.
    static func sky(_ t: Double, _ stage: HandoffStage, _ flood: HandoffFrame.Flood, _ f: inout HandoffFrame) {
        guard case .circle(let middle, let radius) = flood.area else { return }
        let s = stage.scale, isWhole = radius >= stage.reach(from: middle)
        /// 0 where the night isn't, 1 a little inside its edge.
        func inside(_ p: CGPoint) -> Double { isWhole ? 1 : C.part(radius - hypot(p.x - middle.x, p.y - middle.y), 0, 14 * s) }
        func add(_ path: Path, _ color: UInt32, _ opacity: Double) {
            guard opacity > 0.003 else { return }
            let path = isWhole ? path : path.intersection(flood.area.path)
            // Nothing of it is left: then it has no place, not an empty one.
            guard path.boundingRect.minX.isFinite else { return }
            f.behind.append(.shape(path, color, opacity))
        }

        // Under Increase Contrast nothing lies over the words.
        for (i, cloud) in clouds(t, stage).enumerated() where !stage.increasedContrast {
            add(Path(ellipseIn: cloud), Self.cloud.color, Self.cloud.opacity * C.ramp(t, 4.56 + 0.08 * Double(i), 5.26 + 0.08 * Double(i)))
        }

        // None in among the words.
        let words = [stage.title, stage.line].map { block in block.boxes.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -22 * s, dy: -10 * s) }
        for (i, star) in stars(stage).enumerated() where !words.contains(where: { $0.contains(star.at) }) {
            // They come out one by one, and twinkle.
            let out = 4.31 + 0.02 * Double(i)
            let light = (0.35 + 0.55 * pow(sin(t * 1.7 + Double(i) * 1.7), 2)) * C.ramp(t, out, out + 0.4)
            f.behind.append(.star(star.at, star.radius * s * inside(star.at), turn: 0, 0xFFFFFF, light))
        }

        // One, across the sky behind her.
        let q = C.part(t, Beat.shoots, Beat.shoots + 0.5)
        if q > 0, q < 1 {
            let across = 420 * s, down = 150 * s, long = hypot(across, down)
            let x = Double(stage.ground.x) - 235 * s + across * q, y = Double(stage.room.minY) + 4 * s + down * q
            // One way along it, and half its width.
            let dx = across / long, dy = down / long, tail = 78 * s * sin(.pi * q), half = 1.6 * s
            let head = CGPoint(x: x, y: y)
            add(Path {
                $0.move(to: CGPoint(x: x - dx * tail, y: y - dy * tail))
                $0.addLine(to: CGPoint(x: x - dy * half, y: y + dx * half))
                $0.addLine(to: CGPoint(x: x + dy * half, y: y - dx * half))
                $0.closeSubpath()
            }, 0xFFFFFF, 0.85 * sin(.pi * q))
            f.behind.append(.star(head, 7 * s * sin(.pi * q), turn: 0.3, 0xFFFFFF, 1))
        }

        // The moon, out of the star it was.
        let big = C.spring(t - Beat.moon, beats: 1.2, drag: 7) * 2.35 * s
        guard big > 0.01 else { return }
        let u = C.ramp(t, Beat.rises, Beat.risen), star = high(stage), place = moon(stage)
        let at = CGPoint(x: C.mix(star.x, place.x, u), y: C.mix(star.y, place.y, u) - 10 * s * sin(.pi * u))
        func disc(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)) }
        let glow = 1 + 0.025 * sin(t * 1.5)
        add(disc(46 * big * glow), 0xFFE9A8, 0.1)
        add(disc(34 * big * glow), 0xFFE9A8, 0.14)
        let tilt = CGFloat((-18 + 3 * sin(t * 1.1)) * .pi / 180)
        add(crescent.applying(CGAffineTransform(translationX: at.x, y: at.y).rotated(by: tilt).scaledBy(x: big, y: big)), moonlight, 1)
    }

    /// The one on her band.
    private static let crescent = Path(cast: "M10 -24 C-25 -19 -14 23 16 13 C25 10 28 4 28 4 C23 28 -8 34 -22 14 C-37 -8 -13 -32 10 -24Z")

    /// Spread over whatever page there is, the same ones every time.
    static func stars(_ stage: HandoffStage) -> [(at: CGPoint, radius: Double)] {
        let w = Double(stage.size.width), h = Double(stage.size.height)
        // As thick on an iPad as on a phone.
        let count = min(Int(34 * (w * h) / (390 * 844) / max(stage.scale * stage.scale, 0.6)), 60)
        return (0..<count).map { i in
            let k = Double(i)
            return (CGPoint(x: (k * 0.754877 + 0.31).truncatingRemainder(dividingBy: 1) * w, y: (k * 0.569840 + 0.12).truncatingRemainder(dividingBy: 1) * h * 0.86), 2.4 + Double(i * 7 % 5) * 1.15)
        }
    }

    /// Low over the bottom of the page, drifting.
    static func clouds(_ t: Double, _ stage: HandoffStage) -> [CGRect] {
        let s = stage.scale, w = Double(stage.size.width), top = Double(stage.line.frame.minY), room = Double(stage.size.height) - top
        return (0..<5).map { i in
            let k = Double(i), rx = (118 + k * 11) * s * max(w / (390 * s), 1), ry = 34 * s
            let x = [0.1, 0.98, 0.16, 0.5, 1.02][i] * w + (t - 6) * (9 + 2 * k) * s * (i.isMultiple(of: 2) ? 1 : -1)
            let y = top + room * [0.02, 0.2, 0.36, 0.46, 0.74][i]
            return CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)
        }
    }
}
