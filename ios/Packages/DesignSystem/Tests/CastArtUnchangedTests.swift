#if os(macOS)
import ImageIO
import SwiftUI
import Testing
@testable import DesignSystem

/// What the cast did before the handoffs, they still look like. Every joint
/// that was added for the scenes rests at a value that draws the old picture.
/// The kept pictures are from 6f861117, before any of it: if this fails, fix
/// the art, not the pictures.
@Suite("The cast's old poses are drawn as they were")
@MainActor
struct CastArtUnchangedTests {
    @Test("Every cue of a helper", arguments: [CastMember.mina, .mars, .sol, .luna])
    func helper(_ member: CastMember) throws {
        try hold(CastArtSheet(member: member), to: "cast-\(member.rawValue)")
    }

    @Test("Merc's poses")
    func merc() throws { try hold(MercArtSheet(), to: "cast-merc") }

    private func hold(_ sheet: some View, to name: String) throws {
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let now = try Pixels(image), was = try Pixels(kept: name)
        try #require(now.width == was.width && now.height == was.height, "\(now.width) by \(now.height)")
        #expect(now.changes(from: was) == nil)
    }
}

// sheets
/// A helper's cues, two moments of each.
private struct CastArtSheet: View {
    let member: CastMember

    var body: some View {
        let cues: [CastCue] = [.ready, .act, .working, .speaking, .kind, .pleased]
        VStack(spacing: 0) {
            ForEach([0.55, 1.6], id: \.self) { t in
                HStack(spacing: 0) {
                    ForEach(0..<cues.count, id: \.self) { i in
                        CastFigureView(figure: CastFigure(member: member, x: 80, feet: 142, height: 120,
                                                          moment: CastActing.moment(member, cues[i], t: t, now: 3.7 + t)))
                            .frame(width: 160, height: 160)
                    }
                }
            }
        }
        .background(Color(red: 1, green: 1, blue: 1))
    }
}

private struct MercArtSheet: View {
    var body: some View {
        let P = MercSpec.Pose.self
        let rows: [[MercRig]] = [[.rest, P.listening, P.thinking, P.writing, P.asking, P.helping],
                                 [P.proud, P.cheering, P.guarding, P.checking, P.waving, P.flying(1)]]
        VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { Merc(state: .idle, size: 120, rig: rows[row][$0]).frame(width: 160, height: 160) }
                }
            }
        }
        .background(Color(red: 1, green: 1, blue: 1))
    }
}
// end of sheets

/// Where a hand or a prop is said to be is where it is drawn.
@Suite("The cast's hands and props")
@MainActor
struct CastAnchorTests {
    /// Poses a scene goes through, some of them together.
    private static let poses: [CastPose] = {
        func pose(_ change: (inout CastPose) -> Void) -> CastPose { var p = CastPose(); change(&p); return p }
        return [CastPose(), pose { $0.gesture = 1 }, pose { $0.point = 1 }, pose { $0.reach = -1 }, pose { $0.reach = 1 },
                pose { $0.crouch = 1 }, pose { $0.air = 1 }, pose { $0.air = -1 }, pose { $0.land = 1 }, pose { $0.step = 1 },
                pose { $0.lean = 9; $0.hop = 14; $0.squash = 0.07; $0.point = 0.6 }]
    }()
    private static let side = 480.0, height = 300.0

    private func picture(_ member: CastMember, _ pose: CastPose) throws -> Pixels {
        let renderer = ImageRenderer(content: CastFigureView(figure: CastFigure(
            member: member, x: Self.side / 2, feet: 400, height: Self.height, moment: .init(pose: pose)))
            .frame(width: Self.side, height: Self.side))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        return try Pixels(image)
    }

    private func place(_ point: UnitPoint) -> CGPoint {
        CastAnchor.place(point, soles: CGPoint(x: Self.side / 2, y: 400), height: Self.height)
    }

    @Test("Their hand is there, and it is their skin, in every pose", arguments: [CastMember.mina, .mars, .luna])
    func hands(_ member: CastMember) throws {
        for (i, pose) in Self.poses.enumerated() {
            let c = try picture(member, pose).colour(at: place(CastAnchor.hand(member, pose)))
            switch member {
            // At ease it is on his hip, behind his tunic.
            case .mars where pose.point + pose.gesture + abs(pose.reach) + abs(pose.air) + pose.land == 0: #expect(c.a == 255, "\(i)")
            case .mars: #expect(c.r > 200 && c.g > 70 && c.b < 110, "\(i): \(c)")
            case .mina: #expect(c.g > c.r + 40 && c.g > 120 && c.b > 100, "\(i): \(c)")
            default: #expect(c.b > 200 && c.g > 120 && c.r < 190, "\(i): \(c)")
            }
        }
    }

    @Test("Mars's shield is a disc of that size about that point, whatever he does")
    func shield() throws {
        for (i, pose) in (Self.poses + [{ var p = CastPose(); p.glint = 1; return p }()]).enumerated() {
            let picture = try picture(.mars, pose), middle = place(CastAnchor.prop(.mars, pose))
            let radius = CastAnchor.propRadius(.mars, pose) * Self.height
            // Its gold rim, on the side nothing of his is behind.
            let rim = CGPoint(x: middle.x + radius * 0.93, y: middle.y)
            let c = picture.colour(at: rim)
            #expect(c.r > 200 && c.g > 120 && c.b < 140 && c.a > 200, "\(i): \(c)")
            #expect(picture.colour(at: CGPoint(x: middle.x + radius * 1.12, y: middle.y)).a < 30, "\(i): the rim ends there")
        }
    }

    @Test("Luna's star is over her palm in every pose, and gone once thrown")
    func star() throws {
        for (i, pose) in Self.poses.enumerated() {
            let star = place(CastAnchor.prop(.luna, pose)), c = try picture(.luna, pose).colour(at: star)
            #expect(c.r > 220 && c.g > 190 && c.a > 240, "\(i): \(c)")
            #expect(star.y < place(CastAnchor.hand(.luna, pose)).y, "\(i)")
        }
        var thrown = CastPose()
        thrown.held = 0
        #expect(try picture(.luna, thrown).colour(at: place(CastAnchor.prop(.luna, thrown))).a < 30)
    }

    @Test("Merc's hands are where his rig says, in every beat of a scene")
    func mercsHands() throws {
        for (name, rig) in MercActingTests.beats(0.3) {
            let renderer = ImageRenderer(content: Merc(state: .idle, size: 360, rig: rig).position(x: 240, y: 240).frame(width: 480, height: 480))
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            let picture = try Pixels(image)
            for right in [true, false] where right || rig.leftArm != MercRig.rest.leftArm {
                let hand = rig.handAnchor(right: right), c = picture.colour(at: CGPoint(x: 80 + hand.x * 320, y: 60 + hand.y * 360))
                #expect(c.a > 240 && c.b > 180 && c.g < 130, "\(name), \(right ? "right" : "left"): \(c)")
            }
        }
    }
}

/// A picture in sRGB, 8 bits a channel.
private struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) throws {
        (width, height) = (image.width, image.height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try #require(context.data)
        bytes = [UInt8](UnsafeRawBufferPointer(start: data, count: image.width * image.height * 4))
    }

    init(kept name: String) throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestPictures/\(name).png")
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil), "no \(url.path)")
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        try self.init(image)
    }

    func colour(at p: CGPoint) -> (r: Int, g: Int, b: Int, a: Int) {
        guard p.x >= 0, p.y >= 0, Int(p.x) < width, Int(p.y) < height else { return (0, 0, 0, 0) }
        let at = (Int(p.y) * width + Int(p.x)) * 4
        return (Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2]), Int(bytes[at + 3]))
    }

    /// The renderer rounds a pixel by one from run to run: two levels are let
    /// go. No words are in these pictures, but another macOS may smooth an edge
    /// differently, so there it is the mean of each 8 px square.
    func changes(from was: Pixels) -> String? {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let cell = system.majorVersion == 27 && system.minorVersion == 2 ? 1 : 8, limit = cell == 1 ? 2 : 6
        var count = 0, first: (Int, Int)?
        for top in stride(from: 0, to: height, by: cell) {
            for left in stride(from: 0, to: width, by: cell) {
                var off = [0, 0, 0], n = 0
                for y in top..<min(top + cell, height) {
                    for x in left..<min(left + cell, width) {
                        let at = (y * width + x) * 4
                        n += 1
                        for k in 0..<3 { off[k] += Int(bytes[at + k]) - Int(was.bytes[at + k]) }
                    }
                }
                if off.contains(where: { abs($0) > limit * n }) { count += 1; first = first ?? (left, top) }
            }
        }
        return first.map { "\(count) places, the first at \($0.0), \($0.1)" }
    }
}
#endif
