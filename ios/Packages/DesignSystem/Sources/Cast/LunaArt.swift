import SwiftUI

/// **Luna** talks an open question through: a crescent moon on her band, a
/// long ponytail with stars in it, a pale gown, and a star over her hand.
/// Her art and her poses are the design's own (LunaKit, "LunaView").
enum LunaArt {
    private static let ink: UInt = 0x211A57
    private typealias Pen = CastPen

    private static func down(_ top: Double, _ bottom: Double, _ a: UInt, _ b: UInt, _ c: UInt) -> GraphicsContext.Shading {
        Pen.linear(-6, top, 8, bottom, a, b, c)
    }

    private static func gold(_ top: Double, _ bottom: Double) -> GraphicsContext.Shading {
        down(top, bottom, 0xFFF5AA, 0xFFD052, 0xE88725)
    }

    private static func legs(_ pose: CastPose) -> CastLegs { CastLegs(pose, crouch: 10, land: 14, spread: 8) }

    private static func rise(_ pose: CastPose) -> Double { pose.bob - 2 * pose.gesture + legs(pose).drop }

    /// Her open hand, from her soles.
    static func hand(_ pose: CastPose, height: Double) -> CGPoint {
        let s = height / 280, h = armJoints(pose).hand
        return CGPoint(x: s * (h.x + 4), y: s * (h.y - 280 + rise(pose)))
    }

    /// The middle of the star over it.
    static func star(_ pose: CastPose, height: Double) -> CGPoint {
        var p = hand(pose, height: height)
        p.y += height / 280 * starLift(pose)
        return p
    }

    private static func starLift(_ pose: CastPose) -> Double { -31 + pose.gesture + 3.2 * min(1, pose.bob / 1.55) }

    /// Draws her with her soles at the pen's origin. Her middle is a little
    /// to the right of the drawing's: her hand and its star reach out left.
    /// `isOnWhite`: the pale stars are gold, or they are lost on the page.
    static func draw(_ origin: CastPen, height: Double, pose: CastPose, isOnWhite: Bool = false) {
        let g = pose.gesture, legs = legs(pose)
        var pen = origin
        pen.scale(height / 280, height / 280)
        pen.move(4, -280)

        pen.saved {
            $0.move(0, legs.drop)
            ponytail(&$0, pose)
        }
        feet(pen, legs)
        pen.move(0, rise(pose))
        gown(pen, pose)
        pen.saved {
            $0.move(0, 140)
            $0.turn(pose.tilt - 2 + 1.8 * pose.sway - 4 * g)
            $0.move(0, -140)
            head($0, pose)
        }
        arms(pen, pose, isOnWhite: isOnWhite)
    }

    private static func ponytail(_ pen: inout CastPen, _ pose: CastPose) {
        pen.move(20, 54)
        // Out behind her on the way down, close on the way up.
        pen.turn(pose.hair - 2.3 - 40 * max(pose.air, 0) + 8 * max(-pose.air, 0))
        pen.fill(hair, down(-20, 149, 0x676FF5, 0x2D369F, 0x7762EE))
        pen.fill(hairLight, Pen.color(0x979AFF))
        let stars: [(Double, Double, Double)] = [(37, 32, 4.3), (30, 59, 3.2), (19, 94, 5), (21, 121, 3.7), (32, 136, 2.4)]
        for (x, y, r) in stars {
            pen.star(x, y, r, 0xD8D3FF, turned: 0.09 * pose.time)
        }
    }

    private static func feet(_ pen: CastPen, _ legs: CastLegs) {
        for s in [-1.0, 1.0] {
            let foot = legs.foot(s)
            legs.draw(pen, s, hip: CGPoint(x: 14 * s, y: 229), ankle: CGPoint(x: 15 * s, y: 268), 17.8, Pen.color(0x727CF4))
            pen.saved {
                if foot != (0, 0, 0) {
                    $0.move(15 * s + foot.x, 262 + foot.y)
                    $0.turn(foot.turn)
                    $0.move(-15 * s, -262)
                }
                $0.fill(round(18 * s - 15, 264, 30, 16, 8), Pen.linear(0, 264, 0, 280, 0xFFF4A3, 0xF4BB3A, 0xDB8735))
                $0.line(14 * s - 8, 260, 14 * s + 8, 260, 4.2, Pen.color(0xFFCF68))
            }
        }
    }

    private static func gown(_ pen: CastPen, _ pose: CastPose) {
        pen.fill(skirt, down(143, 257, 0xF9FAFF, 0xD3CDFF, 0xAC9DF9))
        pen.fill(folds, Pen.color(0x847AE9, 90.0 / 255))
        pen.stroke(hem, Pen.color(0xFFFACC), 4.3)
        pen.fill(round(-34, 188, 68, 8, 4), gold(188, 196))
        pen.fill(sash, down(144, 184, 0x8F8DFF, 0x5954CB, 0x422E98))
        pen.oval(-22, 157, 10, 10, gold(147, 166))
        pen.star(-22, 157, 7, 0x5847B2)
        pen.fill(round(-11, 122, 22, 32, 10), Pen.color(0x717DF2))
    }

    private static func head(_ pen: CastPen, _ pose: CastPose) {
        pen.oval(0, 84, 57, 58, down(35, 156, 0x484CDA, 0x222F96, 0x372267))
        for s in [-1.0, 1.0] {
            pen.oval(s * 48, 106, 8, 9, Pen.color(0x97B9FF))
            pen.line(s * 50, 113, s * 50, 121, 3, Pen.color(0xFFDD84))
            pen.oval(s * 50, 124, 4, 6, Pen.color(0xFFECA6))
        }
        pen.oval(0, 95, 49, 48, down(54, 140, 0x6C72EE, 0x9ED4FF, 0x7797FF))
        pen.fill(fringe, down(29, 98, 0x697BF4, 0x363CA4, 0x262684))
        pen.fill(fringeLight, Pen.color(0x7D85F6))
        pen.stroke(band, Pen.color(0xFFE079), 4.5)
        pen.saved {
            $0.move(-7, 28)
            $0.turn(-18)
            $0.fill(moon, gold(-23, 22))
            $0.star(8, -4, 8.5, 0xFFFACA, turned: 0.3)
        }
        pen.oval(21, 47, 3.4, 3.4, Pen.color(0xFFFBEA))
        pen.oval(34, 49, 3.4, 3.4, Pen.color(0xFFFBEA))
        pen.oval(46, 54, 3.4, 3.4, Pen.color(0xFFFBEA))
        pen.saved { face(&$0, pose) }
    }

    private static func face(_ pen: inout CastPen, _ pose: CastPose) {
        let ink = Pen.color(ink), h = 10.7 * (1 - pose.blink)
        pen.move(pose.lookX * 4, 105 + 3 * pose.lookY)
        for s in [-1.0, 1.0] {
            let x = 20 * s
            pen.oval(x + 7 * s, 11, 6.2, 3.45, Pen.color(0xE595DD, 159.0 / 255))
            pen.saved {
                $0.move(x, -17 + s * 1.1 - 2 * pose.gesture)
                $0.turn(s * 5)
                $0.stroke(eyebrow, ink, 3.75)
            }
            if h > 1.8 {
                pen.fill(round(x - 6.5, -h, 13, 2 * h, min(h, 6.5)), ink)
                pen.line(x + s * 4, -h * 0.45, x + s * 8.8, -h * 0.87, 3.3, ink)
                pen.oval(x + 1.75, -h * 0.42, 2.14, min(h * 0.35, 2.16), Pen.color(0xFFFFFF))
            } else {
                pen.curve(x - 6.5, 1, x, -5, x + 6.5, 1, 3.9, ink)
            }
        }
        pen.move(-2 * pose.lookX, 19)
        if pose.open > 0.1 {
            pen.scale(1, 0.35 + pose.open * 0.68)
            pen.fill(mouth, ink)
            pen.fill(tongue, Pen.color(0xFC899D))
        } else {
            pen.curve(-7, 0, 0, 5.7, 8, -1.1, 3.8, ink)
        }
    }

    /// Her arm with the star, and the one that rests on her belt.
    private static func armJoints(_ pose: CastPose) -> (bend: CGPoint, hand: CGPoint, restBend: CGPoint, rest: CGPoint) {
        let g = pose.gesture
        var hand = CGPoint(x: -64 - 8 * g, y: 201 - 29 * g), bend = CGPoint(x: -47, y: 203 - 2 * g)
        var rest = CGPoint(x: 25, y: 194), restBend = CGPoint(x: 66, y: 202)
        func to(_ u: Double, _ p: inout CGPoint, _ x: Double, _ y: Double) {
            p = CGPoint(x: along(p.x, x, u), y: along(p.y, y, u))
        }
        let floats = max(abs(pose.air), pose.land)
        to(floats, &restBend, 58, 178)
        to(floats, &rest, 80, 180 - 10 * pose.air)
        to(floats, &bend, -58, 184)
        to(floats, &hand, -82, 172)
        to(pose.point, &bend, -66, 176)
        to(pose.point, &hand, -96, 162)
        to(max(-pose.reach, 0), &bend, -58, 196)
        to(max(-pose.reach, 0), &hand, -72, 220)
        to(max(pose.reach, 0), &bend, -72, 160)
        to(max(pose.reach, 0), &hand, -82, 116)
        return (bend, hand, restBend, rest)
    }

    private static func arms(_ pen: CastPen, _ pose: CastPose, isOnWhite: Bool) {
        let g = pose.gesture, sky = Pen.linear(-6, 153, 8, 210, 0x626AEF, 0x96CBFF), j = armJoints(pose)
        pen.curve(34, 162, j.restBend.x, j.restBend.y, j.rest.x, j.rest.y, 19, sky)
        pen.oval(j.rest.x - 2, j.rest.y, 10.5, 10.4, Pen.color(0x9DCCFF))
        let x = j.hand.x, y = j.hand.y
        pen.curve(-35, 162, j.bend.x, j.bend.y, x, y, 19, sky)
        pen.oval(x, y, 12.4, 9.6, Pen.color(0xA6D8FF), turned: -12)
        let starY = y + starLift(pose), spin = 0.2 * pose.sway + 0.88 * g, held = pose.held
        guard held > 0.01 else { return }
        pen.glow(x, starY, 29 * held, 29 * held, 0xFFD56C, 0.62)
        pen.star(x, starY, (14 + 6 * g) * held, isOnWhite ? 0xFFC93C : 0xFFDC6A, turned: spin)
        pen.star(x, starY, (8 + 3 * g + 5 * pose.glint) * held, 0xFFFFDA, turned: spin)
        pen.star(x - 13, starY - 17, (3.5 + g + 4 * pose.glint) * held, isOnWhite ? 0xFFC93C : 0xFFFBE3, turned: 0.2)
    }

    /// Her corners are the design's: `CastPen.box` rounds differently.
    private static func round(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
    }

    private static let eyebrow = Path(cast: "M-6.5 0 Q0 -3 7 0")
    private static let mouth = Path(cast: "M-10 -2 Q0 0 10 -2 Q8 11 0 11 Q-8 11 -10 -2Z")
    private static let tongue = Path(cast: "M-6 8 Q0 2 6 8 Q0 14 -6 8Z")
    private static let hair = Path(cast: "M-16 26 C-4 -39 58 -21 49 38 C41 83 15 99 46 148 C-2 164 -24 120 -12 91 Q-5 59 -16 26Z")
    private static let hairLight = Path(cast: "M27 -12 Q50 -3 41 45 Q43 11 27 -12")
    private static let skirt = Path(cast: "M-34 163 Q-30 141 -3 143 Q31 140 35 161 L31 193 Q34 221 55 243 Q18 267 -55 243 Q-35 211 -32 190Z")
    private static let folds = Path(cast: "M-31 193 L-16 196 L-33 248 L-43 245Z M6 196 L18 254 L31 252 L15 196Z")
    private static let hem = Path(cast: "M-51 238 Q1 261 50 238")
    private static let sash = Path(cast: "M-40 164 Q-46 137 -25 141 Q-6 155 35 163 L32 185 Q1 182 -40 164Z")
    private static let fringe = Path(cast: "M-50 101 Q-67 43 -14 31 Q35 16 52 66 L49 97 Q35 87 28 58 Q3 93 -50 89Z")
    private static let fringeLight = Path(cast: "M-44 78 Q-22 78 -3 57 Q-18 78 -44 78")
    private static let band = Path(cast: "M-48 61 Q-8 49 44 55")
    private static let moon = Path(cast: "M10 -24 C-25 -19 -14 23 16 13 C25 10 28 4 28 4 C23 28 -8 34 -22 14 C-37 -8 -13 -32 10 -24Z")
}
