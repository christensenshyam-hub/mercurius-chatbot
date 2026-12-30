import SwiftUI

/// **Mina** checks sources: teal, a top knot and a sprig of laurel, round gold
/// glasses, and a blue book with a gold star held against her side.
enum MinaArt {
    private static let ink: UInt = 0x11254B
    private typealias Pen = CastPen

    private static func gold(_ top: Double, _ bottom: Double) -> GraphicsContext.Shading {
        Pen.linear(0, top, 0, bottom, 0xFFF2A3, 0xFFC543, 0xD68522)
    }

    /// Everything that leans and breathes, worked out once so that a light
    /// can sit on the book or the glasses (`star`, `lens`).
    private struct Joints {
        let hand: Double
        /// The whole upper body, up and down, and the head on it.
        let rise: Double
        let glide: Double
        let head: Double
        let glasses: Double
        let book: Double

        init(_ pose: CastPose) {
            let t = pose.time
            hand = min(max(pose.gesture, 0), 1)
            rise = 1.25 * sin(t * 3) - 2 * hand + MinaArt.legs(pose).drop
            glide = 0.65 * sin(t * 3 - 0.4)
            head = (pose.tilt + 1.45 * sin(t * 2.2) - 3 * hand) * .pi / 180
            glasses = 3.2 * smooth(hand, 0.78, 1)
            book = -0.235 + sin(t * 2.4) * 0.02 - 0.07 * hand
        }
    }

    static func smooth(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = min(max((t - a) / (b - a), 0), 1)
        return u * u * (3 - 2 * u)
    }

    /// The gold star on her book, from her soles, for a body of `height`.
    static func star(_ pose: CastPose, height: Double) -> CGPoint {
        let j = Joints(pose), s = height / 280
        return CGPoint(x: s * (-29 + 4 * cos(j.book) - sin(j.book)),
                       y: s * (-84 + j.rise + 2 * j.hand + 4 * sin(j.book) + cos(j.book)))
    }

    /// The middle of the lens that glints, from her soles.
    static func lens(_ pose: CastPose, height: Double) -> CGPoint {
        let j = Joints(pose), s = height / 280, dx = -22.0, dy = 104 + 1.5 - j.glasses - 141
        return CGPoint(x: s * (dx * cos(j.head) - dy * sin(j.head)),
                       y: s * (-139 + j.rise + j.glide + dx * sin(j.head) + dy * cos(j.head)))
    }

    private static func legs(_ pose: CastPose) -> CastLegs { CastLegs(pose, crouch: 12, land: 18, spread: 13) }

    /// Her free hand, from her soles.
    static func hand(_ pose: CastPose, height: Double) -> CGPoint {
        let j = Joints(pose), s = height / 280, h = armJoints(pose, j).hand
        return CGPoint(x: s * h.x, y: s * (h.y - 280 + j.rise))
    }

    /// Her free arm. At the top of the reach the hand is on the frame of her
    /// glasses, wherever her head has taken it.
    private static func armJoints(_ pose: CastPose, _ j: Joints) -> (bend: CGPoint, hand: CGPoint) {
        let g = j.hand, dx = 43.0, dy = -37 - j.glasses, a = j.head
        func to(_ from: Double, _ to: Double) -> Double { from + (to - from) * g }
        var hand = CGPoint(x: to(34, dx * cos(a) - dy * sin(a)) + 16 * sin(.pi * g),
                           y: to(200, 141 + j.glide + dx * sin(a) + dy * cos(a)))
        var bend = CGPoint(x: 68 + 10 * g + 12, y: to(192, 166) - 5)
        func way(_ u: Double, _ b: CGPoint, _ h: CGPoint) {
            bend = CGPoint(x: along(bend.x, b.x, u), y: along(bend.y, b.y, u))
            hand = CGPoint(x: along(hand.x, h.x, u), y: along(hand.y, h.y, u))
        }
        way(abs(pose.air), CGPoint(x: 72, y: 178), CGPoint(x: 90, y: 168 - 16 * pose.air))
        way(pose.land, CGPoint(x: 72, y: 182), CGPoint(x: 96, y: 184))
        way(pose.point, CGPoint(x: 74, y: 178), CGPoint(x: 103, y: 163))
        way(max(-pose.reach, 0), CGPoint(x: 62, y: 192), CGPoint(x: 76, y: 222))
        way(max(pose.reach, 0), CGPoint(x: 78, y: 164), CGPoint(x: 91, y: 118))
        return (bend, hand)
    }

    /// Draws her with her soles at the pen's origin.
    static func draw(_ origin: CastPen, height: Double, pose: CastPose) {
        let j = Joints(pose), t = pose.time, legs = legs(pose)
        var pen = origin
        pen.scale(height / 280, height / 280)
        pen.move(0, -280)

        for s in [-1.0, 1.0] {
            let foot = legs.foot(s)
            legs.draw(pen, s, hip: CGPoint(x: s * 15, y: 229), ankle: CGPoint(x: s * 18, y: 271), 17,
                      Pen.linear(0, 232, 0, 271, 0x068999, 0x45DCB9))
            pen.saved {
                if foot != (0, 0, 0) {
                    $0.move(s * 18 + foot.x, 264 + foot.y)
                    $0.turn(foot.turn)
                    $0.move(-s * 18, -264)
                }
                $0.box(s * 21 - 15, 264, 30, 16, 8, Pen.linear(0, 264, 0, 280, 0x026879, 0x00AA97))
                $0.line(s * 18 - 7, 262, s * 18 + 7, 262, 4, Pen.color(0xFFD36A))
            }
        }
        pen.move(0, j.rise)
        robe(pen)
        pen.saved { head(&$0, j, pose, t) }

        // The arm round the book, the book, and the forearm over it.
        pen.curve(-32, 163, -63, 172, -52, 217, 20, Pen.linear(0, 161, 2, 222, 0x038F8E, 0x46DDBB))
        pen.saved { book(&$0, j) }
        pen.curve(-53, 199, -58, 222, -35, 214, 20, Pen.linear(-60, 203, -36, 215, 0x08AC9E, 0x49E8C5))
        pen.oval(-34, 214, 12, 11, Pen.color(0x50E6C8))

        let (bend, hand) = armJoints(pose, j)
        pen.curve(38, 166, bend.x, bend.y, hand.x, hand.y, 20, Pen.linear(42, 168, hand.x, hand.y, 0x079D98, 0x47DEC1))
        pen.oval(hand.x, hand.y, 11.5, 11.4, Pen.linear(hand.x, hand.y - 10, hand.x, hand.y + 11, 0x75F3D5, 0x32CFB9))
    }

    private static let robeShape = Path(cast: "M-34 163 Q-31 145 -7 144 Q28 143 34 168 L49 232 Q53 247 0 247 Q-54 247 -49 232Z")
    private static let pleats = Path(cast: "M-42 240 L-21 207 L-30 244Z M22 207 L31 243 L40 241Z M-3 246 L0 216 L6 246Z")
    private static let hem = Path(cast: "M-49 233 Q-9 249 49 234")
    private static let sash = Path(cast: "M-35 166 Q3 155 24 142 Q42 139 46 162 Q8 194 -39 198Z")
    private static let sashFold = Path(cast: "M-33 192 Q6 184 41 161")

    private static func robe(_ pen: CastPen) {
        pen.fill(robeShape, Pen.linear(-38, 163, 40, 240, 0xFFFEFA, 0xFCF8EA, 0xDBDEEF))
        pen.fill(pleats, Pen.color(0xCED2E4, 0.55))
        pen.stroke(hem, Pen.color(0xE2A246), 3.6)
        pen.fill(sash, Pen.linear(-22, 158, 0, 191, 0x66F4CB, 0x20C4A8, 0x069593))
        pen.stroke(sashFold, Pen.color(0x83EACF), 2.4)
        pen.box(-38, 194, 76, 8, 4, gold(194, 202))
        pen.box(-12, 119, 24, 40, 11, Pen.linear(0, 129, 0, 157, 0x066D7E, 0x4EE2C5))
        pen.oval(27, 155, 9, 9, gold(146, 165))
        pen.oval(27, 155, 4.7, 4.7, Pen.color(0x007C78))
    }

    private static let bunLight = Path(cast: "M-22 -6 Q-19 -17 -4 -18")
    private static let hairBack = Path(cast: "M-54 101C-77 24 19 9 46 53Q63 74 53 111 Q52 129 38 133 L-38 132 Q-55 125 -54 101Z")
    private static let faceShape = Path(cast: "M-49 79 Q-51 104 -46 116 C-34 154 35 153 46 115 Q52 92 47 74 L29 54 L-17 56 Z")
    private static let fringe = Path(cast: "M-49 102 Q-69 42 -3 39 Q57 29 50 99 Q41 97 35 87 Q22 76 16 61 Q-7 89 -39 83 Q-40 96 -49 102Z")
    private static let fringeLight = Path(cast: "M-39 75 Q-5 76 13 55 Q-8 70 -39 75Z")
    private static let stem = Path(cast: "M2 1 Q0 -29 -28 -43")
    private static let leaf = Path(cast: "M0 1 Q-12 -10 0 -23 Q11 -9 0 1Z")
    private static let leaves: [(Double, Double, Double)] = [
        (2, -3, 0.99), (0, -8, -0.58), (-3, -16, 0.54), (-6, -22, -0.89), (-11, -28, 0.17), (-16, -34, -1.33), (-22, -40, -0.39)
    ]
    private static let brow = Path(cast: "M-6 0 Q0 -3 6 0")
    private static let mouth = Path(cast: "M-10 -2 Q0 0 10 -2 Q8 11 0 11 Q-8 11 -10 -2Z")
    private static let tongue = Path(cast: "M-6 8 Q0 2 6 8 Q0 14 -6 8Z")

    private static func head(_ pen: inout CastPen, _ j: Joints, _ pose: CastPose, _ t: Double) {
        pen.move(0, 141 + j.glide)
        pen.turn(radians: j.head)
        pen.move(0, -141)
        pen.saved {
            $0.move(-10 + 1.9 * sin(t * 3 - 0.33), 26 + 1.2 * sin(t * 3 - 0.25))
            $0.oval(0, 0, 31, 25, Pen.linear(-18, -22, 11, 23, 0x079995, 0x05637A, 0x0E3E64), turned: -8)
            $0.stroke(bunLight, Pen.color(0x29B5AE), 4.6)
            $0.box(-16, 10, 42, 11, 5, gold(11, 21))
        }
        pen.fill(hairBack, Pen.linear(-3, 35, 0, 131, 0x087F85, 0x065B71, 0x093657))
        for s in [-1.0, 1.0] {
            pen.oval(s * 48, 110, 9, 11, Pen.color(0x20BFAE))
            pen.oval(s * 51, 122, 4.8, 6.1, gold(116, 128))
        }
        pen.fill(faceShape, Pen.linear(2, 69, 2, 143, 0x24AFA4, 0x67EACF, 0x2DD2B7))
        pen.fill(fringe, Pen.linear(-3, 36, -1, 100, 0x087F85, 0x046170, 0x0A465F))
        pen.fill(fringeLight, Pen.color(0x0C9192))
        pen.saved {
            $0.move(44, 80)
            $0.turn(radians: -0.13 + 0.035 * sin(t * 3.5))
            $0.stroke(stem, Pen.color(0xEFB33D), 3.8)
            for (x, y, angle) in leaves {
                $0.saved {
                    $0.move(x, y)
                    $0.turn(radians: angle)
                    $0.fill(leaf, gold(-22, 1))
                }
            }
        }
        face(pen, pose, hand: j.hand)
        pen.saved {
            $0.move(0, 1.5 - j.glasses)
            glasses($0)
            if pose.glint > 0.01 {
                $0.star(-35, 90.5, 14 * pose.glint, 0xFFDF87, turned: 0.18)
                $0.star(-35, 90.5, 9 * pose.glint, 0xFFFFFF, turned: 0.18)
            }
        }
    }

    private static func face(_ pen: CastPen, _ pose: CastPose, hand: Double) {
        for s in [-1.0, 1.0] {
            let x = 22 * s, eyeX = x + pose.lookX * 4.1, eyeY = 104 + pose.lookY * 3.1
            let h = 10.2 * (1 - pose.blink)
            pen.oval(x + 6 * s, 119, 6, 3.5, Pen.color(0xFFA695, 0.57))
            pen.saved {
                $0.move(x + pose.lookX * 2, 80 + s * 1.5 - hand)
                $0.turn(radians: s * 0.12)
                $0.stroke(brow, Pen.color(0x104964), 4.1)
            }
            if h > 1.9 {
                pen.box(eyeX - 6.4, eyeY - h, 12.8, 2 * h, min(6.4, h), Pen.color(ink))
                pen.line(eyeX + 4 * s, eyeY - h * 0.51, eyeX + 8.6 * s, eyeY - h * 0.87, 3.4, Pen.color(ink))
                pen.oval(eyeX + 1.6, eyeY - h * 0.42, 2.05, min(2.16, h * 0.44), Pen.color(0xFFFFFF))
            } else {
                pen.curve(eyeX - 6, eyeY + 1, eyeX, eyeY - 4, eyeX + 6, eyeY + 1, 3.8, Pen.color(ink))
            }
        }
        pen.saved {
            $0.move(1.8 * pose.lookX, 126)
            if pose.open > 0.08 {
                $0.scale(1, 0.22 + 0.78 * pose.open)
                $0.fill(mouth, Pen.color(ink))
                $0.fill(tongue, Pen.color(0xFF8F9F))
            } else {
                $0.curve(-7, -1, 0, 8 * pose.smile, 8, -1 - pose.smile, 3.8, Pen.color(ink))
            }
        }
    }

    private static let bridge: [(Double, Double)] = [(-49, -41), (-4, 4), (41, 49)]
    private static let lensLight = [-22.0, 22].map { Path(cast: "M\($0 - 12) 98 Q\($0 - 11) 94 \($0 - 6) 92") }

    private static func glasses(_ pen: CastPen) {
        for (l, r) in bridge {
            pen.line(l, 101, r, 101, 4.6, Pen.color(0x995B28))
            pen.line(l, 100, r, 100, 3.1, Pen.color(0xFFE790))
        }
        for (i, x) in [-22.0, 22].enumerated() {
            let ring = Path(ellipseIn: CGRect(x: x - 18.9, y: 104 - 18.9, width: 37.8, height: 37.8))
            pen.fill(ring, Pen.color(0xC8FAFA, 0.1))
            pen.stroke(ring, Pen.color(0x876239), 5.4)
            pen.stroke(ring, gold(85, 123), 3.9)
            pen.stroke(lensLight[i], Pen.color(0xEAFFF4, 0.525), 3)
        }
    }

    private static let ribbon = Path(cast: "M6 34 L6 47 L11 43 L16 47 L16 34 Z")

    private static func book(_ pen: inout CastPen, _ j: Joints) {
        pen.move(-29, 196 + 2 * j.hand)
        pen.turn(radians: j.book)
        pen.box(-30, -38, 60, 76, 6, Pen.color(0x253167))
        pen.box(-26, -35, 57, 67, 3, Pen.color(0xFFF1CA))
        pen.box(-30, -32, 60, 70, 6, Pen.linear(-31, -32, 21, 36, 0x4560B5, 0x243D8B, 0x212D67))
        pen.line(-22, -30, -22, 35, 3.3, Pen.color(0x5871BC))
        pen.stroke(Pen.box(-15, -25, 38, 55, 3), Pen.color(0xEDC564), 2)
        pen.star(4, 1, 14, 0xFFDC72)
        pen.fill(ribbon, Pen.color(0xFC926A))
    }
}
