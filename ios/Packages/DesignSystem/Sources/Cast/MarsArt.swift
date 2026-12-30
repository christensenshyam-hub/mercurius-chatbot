import SwiftUI

/// **Mars** argues the other side: a crested gold helmet, a red cape, and a
/// round shield with a lightning bolt.
enum MarsArt {
    private static let ink: UInt = 0x36183E
    private typealias Pen = CastPen

    private static func gold(_ top: Double, _ bottom: Double) -> GraphicsContext.Shading {
        Pen.linear(-7, top, 8, bottom, 0xFFF3A4, 0xFFC047, 0xED8626)
    }

    private static func legs(_ pose: CastPose) -> CastLegs { CastLegs(pose, crouch: 13, land: 25, spread: 21) }

    /// His body over his legs. The cape hangs from it.
    private static func rise(_ pose: CastPose) -> Double {
        1.15 * sin(3.77 * pose.time - 0.25) - 2.5 * pose.gesture + legs(pose).drop
    }

    /// The middle of his shield, from his soles, for a body of `height`.
    static func shield(_ pose: CastPose, height: Double) -> CGPoint {
        let f = pose.time * 3.77, s = height / 280
        let wide = 15 * pose.land + 7 * abs(pose.air)
        return CGPoint(x: s * (53 + 1.5 * sin(f - 0.45) - 31 * pose.guarding + wide),
                       y: s * (-85 + rise(pose) + 2.2 * sin(f - 0.95) - 6 * pose.gesture - 21 * pose.guarding
                               - 9 * pose.land - 16 * pose.air))
    }

    /// Its radius, in the design's units: it swells with the glint.
    static func shieldRadius(_ pose: CastPose) -> Double { 37 * swell(pose) }
    private static func swell(_ pose: CastPose) -> Double { 1 + 0.2 * pose.glint }

    /// His open hand, from his soles.
    static func hand(_ pose: CastPose, height: Double) -> CGPoint {
        let s = height / 280, h = armJoints(pose).hand
        return CGPoint(x: s * h.x, y: s * (h.y - 280 + rise(pose)))
    }

    /// Draws him with his soles at the pen's origin.
    static func draw(_ origin: CastPen, height: Double, pose: CastPose) {
        let g = pose.gesture, t = pose.time, f = t * 3.77, legs = legs(pose)
        var pen = origin
        pen.scale(height / 280, height / 280)
        pen.move(0, -280)

        pen.saved {
            $0.move(24, 158)
            $0.turn(-3 + 3 * sin(f - 0.7) - g * 7 + pose.hair)
            $0.move(-24, -158)
            $0.fill(cape(pose, drop: legs.drop), Pen.linear(3, 167, 12, 254, 0xDE2350, 0x96204C, 0xFB3652))
        }
        for s in [-1.0, 1.0] {
            pen.saved {
                $0.scale(s, 1)
                // Written as the leg on the right, and mirrored.
                let foot = legs.foot(s)
                legs.draw($0, s, hip: CGPoint(x: 16, y: 230), ankle: CGPoint(x: 23, y: 266), 19,
                          Pen.linear(12, 236, 23, 274, 0xDE4641, 0xFF8A36), isMirrored: true)
                if foot != (0, 0, 0) {
                    $0.move(23 + s * foot.x, 262 + foot.y)
                    $0.turn(s * foot.turn)
                    $0.move(-23, -262)
                }
                $0.box(12, 255, 21, 20, 7, Pen.linear(12, 258, 34, 274, 0x7A3C6B, 0x522565))
                $0.box(11, 255, 22, 6, 3, gold(254, 263))
                $0.box(12, 266, 32, 14, 7, Pen.linear(22, 266, 28, 279, 0x8F466E, 0x5D295F))
            }
        }
        pen.move(0, rise(pose))
        arm(pen, pose)
        tunic(pen)
        pen.saved { head(&$0, pose, f) }

        // The shield comes after the shoulder.
        pen.saved {
            let middle = shield(pose, height: 280)
            $0.move(middle.x, middle.y + 280 - rise(pose))
            $0.turn(7 + 1.3 * sin(f) - g * 9 - 13 * pose.guarding + 12 * pose.land + 8 * pose.air)
            if pose.glint > 0 { $0.scale(swell(pose), swell(pose)) }
            $0.oval(0, 2, 36, 37, Pen.color(0xA73736))
            $0.oval(0, 0, 36, 37, gold(-33, 34))
            $0.oval(0, 0, 29, 30, Pen.linear(-12, -24, 12, 24, 0xFF7151, 0xEA3041, 0xA2134C))
            $0.fill(bolt, gold(-20, 27))
            if pose.glint > 0.01 {
                $0.star(-12, -14, 24 * pose.glint, 0xFFDF87, turned: 1.2 * pose.glint)
                $0.star(-12, -14, 15 * pose.glint, 0xFFFFFF, turned: 1.2 * pose.glint)
            }
        }
    }

    /// The cape from his shoulders: straight down behind him, drawn out on
    /// the way up, and over his shoulders on the way down.
    private static func cape(_ pose: CastPose, drop: Double) -> Path {
        let falls = max(pose.air, 0), rises = max(-pose.air, 0), wide = 1 + 0.24 * pose.land
        func hem(_ x: Double, _ y: Double, _ fallX: Double, _ fallY: Double) -> CGPoint {
            CGPoint(x: along(along(x * wide, x * 0.72, rises), fallX, falls), y: along(y + 12 * rises + 8 * pose.land, fallY, falls))
        }
        return Path {
            $0.move(to: CGPoint(x: -32, y: 154 + drop))
            $0.addQuadCurve(to: hem(-53, 244, -84, 84), control: hem(-43, 216, -78, 142))
            $0.addQuadCurve(to: hem(17, 248, 12, 70), control: hem(-18, 255, -40, 98))
            $0.addQuadCurve(to: hem(66, 237, 98, 62), control: hem(46, 247, 58, 88))
            $0.addQuadCurve(to: CGPoint(x: 38, y: 158 + drop), control: hem(51, 207, 88, 132))
            $0.closeSubpath()
        }
    }
    private static let bolt = Path(cast: "M 3 -20 L -14 3 Q -16 6 -12 6 L -3 6 L -7 19 Q -8 23 -4 20 L 14 -3 Q 16 -6 11 -6 L 3 -6 L 8 -19 Q 9 -23 3 -20Z")

    /// The forearm turns about the elbow as he puts his point forward.
    private static func armJoints(_ pose: CastPose) -> (elbow: CGPoint, hand: CGPoint) {
        let g = pose.gesture
        var elbow = CGPoint(x: -57 - 7 * g, y: 195 - 12 * g)
        var hand = CGPoint(x: -44 - 34 * g, y: 207 - 48 * g + sin(pose.time * 4.1) * g * 2)
        func to(_ u: Double, _ e: CGPoint, _ h: CGPoint) {
            elbow = CGPoint(x: along(elbow.x, e.x, u), y: along(elbow.y, e.y, u))
            hand = CGPoint(x: along(hand.x, h.x, u), y: along(hand.y, h.y, u))
        }
        to(abs(pose.air), CGPoint(x: -70, y: 180), CGPoint(x: -90, y: 160 - 22 * pose.air))
        to(pose.land, CGPoint(x: -73, y: 182), CGPoint(x: -98, y: 172))
        to(pose.point, CGPoint(x: -72, y: 174), CGPoint(x: -103, y: 163))
        to(max(-pose.reach, 0), CGPoint(x: -66, y: 200), CGPoint(x: -76, y: 226))
        to(max(pose.reach, 0), CGPoint(x: -71, y: 156), CGPoint(x: -89, y: 116))
        return (elbow, hand)
    }

    private static func arm(_ pen: CastPen, _ pose: CastPose) {
        let x = -39.0, y = 172.0, joints = armJoints(pose)
        let elbowX = joints.elbow.x, elbowY = joints.elbow.y, handX = joints.hand.x, handY = joints.hand.y
        let limb = Path {
            $0.move(to: CGPoint(x: x, y: y))
            $0.addLine(to: CGPoint(x: x * 0.25 + elbowX * 0.75, y: y * 0.25 + elbowY * 0.75))
            $0.addQuadCurve(to: CGPoint(x: elbowX * 0.65 + handX * 0.35, y: elbowY * 0.65 + handY * 0.35),
                            control: CGPoint(x: elbowX, y: elbowY))
            $0.addLine(to: CGPoint(x: handX, y: handY))
        }
        pen.stroke(limb, Pen.linear(x, y, handX, handY, 0xE8473C, 0xFF7242), 21)
        pen.oval(handX, handY, 11.75, 11.5, Pen.linear(handX, handY - 10, handX, handY + 9, 0xFF9945, 0xFF6840))
    }

    private static let tunicShape = Path(cast: "M -44 182 Q -44 148 -11 147 L 11 147 Q 45 148 45 182 L 48 231 Q 49 245 31 245 L -31 245 Q -48 245 -48 231Z")
    private static let hem = Path(cast: "M-48 226 Q0 232 48 226 L48 233 Q0 239 -48 233Z")
    private static let belt = Path(cast: "M-43 198 Q-2 204 43 198 L44 211 Q0 217 -44 211Z")
    private static let collar = Path(cast: "M-37 159 Q-25 178 0 191 Q24 177 37 158 Q22 143 -12 146Z")
    private static let scarf = Path(cast: "M -54 176 Q -50 147 -26 147 Q -2 158 33 144 L45 166 Q16 185 -28 167 Q-36 177 -54 176Z")

    private static func tunic(_ pen: CastPen) {
        pen.fill(tunicShape, Pen.linear(-27, 161, 30, 242, 0x6758C8, 0x3C3386, 0x2B2161))
        pen.fill(hem, Pen.linear(-42, 228, 34, 228, 0xFFBC47, 0xFFF2AC, 0xFFAA33))
        pen.fill(belt, Pen.color(0x892D4E))
        pen.box(-12, 198, 24, 17, 5, gold(199, 216))
        pen.box(-6, 202, 12, 9, 2, Pen.color(0xC15728))
        pen.fill(collar, Pen.linear(2, 151, 2, 192, 0xEFDDFF, 0xFFF9E7))
        pen.fill(scarf, Pen.linear(0, 146, 2, 178, 0xFF7B4A, 0xFA3949, 0xCE1D55))
        pen.oval(-29, 163, 9.5, 9.5, gold(154, 173))
        pen.oval(-29, 163, 4.4, 4.4, Pen.color(0xFFB332))
    }

    private static let crest = Path(cast: "M-16 54 Q-37 23 -16 9 C6 -5 54 -1 68 35 Q71 41 65 40 L54 36 Q64 44 61 49 C59 52 29 34 10 53Z")
    private static let crestLight = Path(cast: "M-19 26 Q-13 2 27 10 Q-7 11 -19 26Z")
    private static let crestShade = Path(cast: "M14 26 Q31 18 48 28 Q30 24 14 33Z")
    private static let helmet = Path(cast: "M-55 88 C-55 52 -24 44 0 44 Q55 44 55 95 L52 143 Q49 148 38 143 L28 114 L-28 114 L-38 143 Q-49 148 -52 143Z")
    private static let helmetLight = Path(cast: "M-45 76 Q-33 51 -12 53 L-18 66 Q-32 67 -45 76Z")
    private static let faceShape = Path(cast: "M-47 89 Q-51 151 0 153 Q51 151 47 89Z")
    private static let faceShade = Path(cast: "M-47 93 L-46 104 Q-29 99 0 106 Q19 98 46 104 L47 93Z")
    private static let band = Path(cast: "M-57 85 Q-56 76 -45 77 Q-17 77 0 82 Q19 77 45 77 Q58 76 57 86 L56 93 Q25 87 0 97 Q-28 87 -56 93Z")
    private static let gem = Path(cast: "M-8 83 L0 75 L8 83 L0 92Z")
    private static let gemLight = Path(cast: "M-8 83 L0 75 L0 92Z")

    private static func head(_ pen: inout CastPen, _ pose: CastPose, _ f: Double) {
        let g = pose.gesture
        pen.move(3 * pose.lookX, 146 + 0.8 * sin(f - 0.6))
        pen.turn(pose.tilt - 2.5 * g + 0.9 * sin(f - 0.9))
        pen.move(0, -146)
        pen.saved {
            $0.move(3, 58)
            $0.turn(3.1 * sin(f - 1.1) + g * 6)
            $0.move(-3, -58)
            $0.fill(crest, Pen.linear(-6, 4, 18, 50, 0xFF6744, 0xFD3147, 0xC51A55))
            $0.fill(crestLight, Pen.color(0xFF9870))
            $0.fill(crestShade, Pen.color(0xD01B43, 0.36))
        }
        pen.box(-15, 40, 30, 18, 7, gold(36, 55))
        pen.fill(helmet, Pen.linear(-39, 44, 25, 145, 0xFFF6AA, 0xFFCA43, 0xF3951A, 0xDF5D15))
        pen.fill(helmetLight, Pen.color(0xFFF2B1))
        pen.fill(faceShape, Pen.linear(0, 88, 3, 150, 0xE84739, 0xFF8042, 0xFF9D49))
        pen.fill(faceShade, Pen.color(0xD24036, 0.37))
        pen.saved {
            $0.move(5 * pose.lookX, 3 * pose.lookY)
            face($0, pose)
        }
        pen.fill(band, Pen.linear(0, 76, 0, 97, 0xFFF5B2, 0xFFDD68, 0xFFB83D))
        pen.fill(gem, Pen.color(0xE35323))
        pen.fill(gemLight, Pen.color(0xFC8240))
    }

    private static let brow = Path(cast: "M -7 0 Q 0 -2 7 0")
    private static let mouth = Path(cast: "M-12 -1 Q-1 2 12 -1 C11 16 -10 16 -12 -1Z")
    private static let tongue = Path(cast: "M-6 9 Q-2 3 6 9 Q0 14 -6 9Z")

    private static func face(_ pen: CastPen, _ pose: CastPose) {
        for s in [-1.0, 1.0] {
            let x = 20 * s, h = 10.2 * (1 - pose.blink), y = 116 + 1.2 * pose.lookY
            pen.saved {
                $0.move(x, s < 0 ? 99 - pose.gesture * 2 : 102)
                $0.turn(radians: s < 0 ? -0.28 : -0.18)
                $0.stroke(brow, Pen.color(ink), 4.7)
            }
            if h < 1.8 {
                pen.line(x - 5.7, y, x + 5.7, y, 3.7, Pen.color(ink))
            } else {
                pen.box(x - 6.6, y - h, 13.2, 2 * h, min(6.6, h), Pen.color(ink))
                pen.oval(x + 1.55 + 1.6 * pose.lookX, y - h * 0.38, 2.2, min(2.3, h * 0.46), Pen.color(0xFFFFFF))
            }
            pen.oval(s * 28, 128, 6.25, 3.4, Pen.color(0xFF4A4A, 0.467))
        }
        pen.saved {
            $0.move(0, 135)
            $0.turn(radians: -0.14)
            if pose.open > 0.12 {
                $0.scale(0.75 + 0.23 * pose.smile, 0.39 + 0.61 * pose.open)
                $0.fill(mouth, Pen.color(ink))
                $0.stroke(mouth, Pen.color(ink), 1.6)
                $0.fill(tongue, Pen.color(0xFC7580))
            } else {
                $0.curve(-8, 0, 3, 6.5 * pose.smile, 10, -3 * pose.smile, 4, Pen.color(ink))
            }
        }
    }
}
