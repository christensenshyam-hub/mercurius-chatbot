import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

/// The page as `FirstLightView` lays it out on a screen of this size.
private struct Phone: CustomTestStringConvertible, Sendable {
    var width: CGFloat = 390, height: CGFloat = 844, top: CGFloat = 59, bottom: CGFloat = 34
    var header: CGFloat? = 114
    var words: CGFloat = 20
    var isLarge = false

    var testDescription: String { "\(Int(width))x\(Int(height))\(header == nil ? ", no header" : "")" }
    var room: CGRect { CGRect(x: 0, y: top, width: width, height: height - top - bottom) }
    var page: FirstLightPage {
        FirstLightPage(screen: CGSize(width: width, height: height), room: room, words: words, isLarge: isLarge,
                       header: header.map { .init(soles: CGPoint(x: width / 2, y: 70 + $0), visible: $0) })
    }
    var stage: FirstLightStage { page.stage }

    static let reference = Phone()
    static let all = [Phone(width: 375, height: 667, top: 20, bottom: 0, header: 64, words: 40), reference,
                      Phone(width: 440, height: 956, top: 62), Phone(width: 1024, height: 1366, top: 24, bottom: 20),
                      Phone(width: 1194, height: 834, top: 24, bottom: 20), Phone(width: 1366, height: 1024, top: 24, bottom: 20),
                      Phone(width: 375, height: 667, top: 20, bottom: 0, header: nil, words: 40),
                      Phone(header: nil, words: 250, isLarge: true)]
}

private typealias Cue = FirstLight.Cue
private let steps = stride(from: 0.0, through: 8, by: 1.0 / 120)

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

@Suite("First Light, frame by frame")
struct FirstLightSceneTests {
    @Test("On the design's own phone the canvas is the screen")
    func reference() {
        let stage = Phone.reference.stage
        #expect(abs(stage.scale - 1) < 0.001 && abs(stage.origin.x) < 0.5 && abs(stage.origin.y) < 0.5)
        #expect(abs(stage.horizon - 633) < 0.5)
    }

    @Test("Merc comes out of the sunrise small, catches at 243 and stands with the others at 213")
    func mercSizes() throws {
        let stage = Phone.reference.stage
        #expect(FirstLight.frame(0.36, stage).merc == nil)
        let first = try #require(FirstLight.frame(0.4, stage).merc)
        #expect(abs(first.visible - 15) < 0.5 && abs(first.x - 53) < 0.5 && abs(first.feet - 639) < 0.5)
        #expect(abs(try #require(FirstLight.frame(Cue.caught, stage).merc).visible - 243) < 1.5)
        for t in stride(from: 3.74, to: Cue.leaves, by: 0.05) {
            let merc = try #require(FirstLight.frame(t, stage).merc)
            #expect(abs(merc.visible - 213) < 0.01 && merc.opacity == 1, "\(t)")
        }
    }

    @Test("Mina is 172, Mars 176 and Sol 82 while all four stand there")
    func castSizes() throws {
        let frame = FirstLight.frame(5.4, Phone.reference.stage)
        let mina = try #require(frame.mina), mars = try #require(frame.mars), sol = try #require(frame.sol)
        #expect(abs(mina.height - 172) < 0.01 && abs(mars.height - 176) < 0.01 && abs(sol.height - 82) < 0.01)
        #expect(mina.opacity == 1 && mars.opacity == 1 && sol.opacity == 1)
        #expect(mina.x == 74 && mars.x == 310)
    }

    @Test("Each comes in only on their cue, and none is left at the end", arguments: Phone.all)
    fileprivate func entrances(_ phone: Phone) {
        let stage = phone.stage
        #expect(FirstLight.frame(2, stage).sol == nil && FirstLight.frame(2.1, stage).sol != nil)
        #expect(FirstLight.frame(2.9, stage).mina == nil && FirstLight.frame(3.3, stage).mina != nil)
        #expect(FirstLight.frame(3.7, stage).mars == nil && FirstLight.frame(4.1, stage).mars != nil)
        let last = FirstLight.frame(FirstLight.duration(stage), stage)
        #expect(last.sol == nil && last.mina == nil && last.mars == nil && last.light == nil && last.air == 0)
        #expect(last.wordmark == 0 && last.tagline == 0 && last.scenery == 0 && last.cover == 0)
    }

    @Test("Nobody's feet slide while they stand")
    func pinned() throws {
        let stage = Phone.reference.stage
        for t in stride(from: 3.74, to: Cue.leaves, by: 1.0 / 60) {
            let merc = try #require(FirstLight.frame(t, stage).merc)
            #expect(abs(merc.x - 195) < 0.01 && abs(merc.feet - 458) < 0.01 && merc.spin == 0, "\(t)")
            #expect(merc.rig.leftLeg == 0 && merc.rig.rightLeg == 0 && merc.rig.lift == 0 && merc.rig.tilt == 0, "\(t)")
        }
        for t in stride(from: 4.01, to: Cue.leaves, by: 1.0 / 60) {
            let mina = FirstLight.mina(t)
            #expect(abs(mina.x - 74) < 0.01 && abs(mina.y - 442) < 0.01, "\(t)")
        }
        for t in stride(from: 4.77, to: Cue.leaves, by: 1.0 / 60) {
            // The light pushes him back a little.
            let mars = FirstLight.mars(t)
            #expect(abs(mars.x - 310) < 1.2 && abs(mars.y - 442) < 2.4, "\(t)")
        }
    }

    @Test("Nothing jumps: not the light, not one of the four", arguments: Phone.all)
    fileprivate func continuous(_ phone: Phone) {
        let stage = phone.stage, s = Double(stage.scale)
        var last: FirstLightFrame?
        for t in steps where t <= FirstLight.duration(stage) {
            let frame = FirstLight.frame(t, stage)
            if let a = last?.merc, let b = frame.merc {
                #expect(hypot(a.x - b.x, a.feet - b.feet) < 17 * s, "\(t)")
                #expect(abs(a.height - b.height) < 9 * s, "\(t)")
                #expect(abs(a.spin - b.spin) < 3, "\(t)")
                #expect(abs(a.rig.rightArm.fore - b.rig.rightArm.fore) < 8 && abs(a.rig.rightArm.upper - b.rig.rightArm.upper) < 8, "\(t)")
                #expect(abs(a.rig.head - b.rig.head) < 3 && abs(a.rig.look.width - b.rig.look.width) < 1, "\(t)")
            }
            for part in [\FirstLightFrame.mina, \.mars, \.sol] {
                guard let a = last?[keyPath: part], let b = frame[keyPath: part] else { continue }
                #expect(hypot(a.x - b.x, a.y - b.y) < 8, "\(t)")
                #expect(abs(a.height - b.height) < 3.5 && abs(a.pose.tilt - b.pose.tilt) < 4, "\(t)")
            }
            if let last {
                #expect(distance(FirstLight.place(t - 1.0 / 120, stage), FirstLight.place(t, stage)) < 21, "\(t)")
                #expect(abs(last.scenery - frame.scenery) < 0.05 && abs(last.cover - frame.cover) < 0.08, "\(t)")
                #expect(frame.scenery <= last.scenery && frame.cover <= last.cover, "\(t)")
            }
            last = frame
        }
    }

    @Test("The light is handed over exactly where the last one held it", arguments: Phone.all)
    fileprivate func handovers(_ phone: Phone) {
        for t in [Cue.caught, Cue.sent, Cue.onBook, Cue.offBook, Cue.under, Cue.onShield, Cue.offShield, Cue.dotted] {
            #expect(distance(FirstLight.place(t - 0.0001, phone.stage), FirstLight.place(t + 0.0001, phone.stage)) < 0.6, "\(t)")
        }
        // At the flick it goes from his hand to Sol's point. It is out then:
        // Sol is the light, and he goes up from where he was.
        #expect(FirstLight.frame(Cue.flicked, phone.stage).light?.radius == 0)
        let before = FirstLight.sol(Cue.flicked), after = FirstLight.sol(Cue.flicked + 0.0001)
        #expect(hypot(before.x - after.x, before.y - after.y) < 0.6)
    }

    @Test("In his hand it hangs just over the palm, wherever the wrist goes")
    func inHand() throws {
        let stage = Phone.reference.stage
        for t in stride(from: Cue.caught, through: Cue.flicked, by: 0.02) {
            let merc = try #require(FirstLight.frame(t, stage).merc), p = FirstLight.place(t, stage)
            let hand = merc.point(merc.rig.rightArm.hand)
            #expect(abs(p.x - hand.x - 6) < 0.01 && p.y < hand.y - 25 && p.y > hand.y - 29, "\(t)")
        }
    }

    @Test("It stays on Sol's point, the star of the book and the middle of the shield while they have it")
    func held() throws {
        let stage = Phone.reference.stage
        func on(_ actor: FirstLightFrame.Actor, _ anchor: CGPoint) -> CGPoint { CGPoint(x: actor.x + anchor.x, y: actor.y + anchor.y) }
        for t in stride(from: Cue.flicked + 0.01, to: Cue.sent, by: 0.02) {
            let sol = try #require(FirstLight.frame(t, stage).sol)
            #expect(distance(FirstLight.place(t, stage), on(sol, SolArt.tip(sol.pose, height: sol.height))) < 0.01, "\(t)")
        }
        for t in stride(from: Cue.onBook, to: Cue.offBook, by: 0.02) {
            let mina = try #require(FirstLight.frame(t, stage).mina)
            #expect(distance(FirstLight.place(t, stage), on(mina, MinaArt.star(mina.pose, height: mina.height))) < 0.01, "\(t)")
        }
        for t in stride(from: Cue.onShield, to: Cue.offShield, by: 0.02) {
            let mars = try #require(FirstLight.frame(t, stage).mars)
            #expect(distance(FirstLight.place(t, stage), on(mars, MarsArt.shield(mars.pose, height: mars.height))) < 0.01, "\(t)")
        }
    }

    @Test("There is always exactly one light: the spark, or Sol")
    func oneLight() throws {
        let stage = Phone.reference.stage
        for t in stride(from: 2.32, to: 3.17, by: 0.02) {
            #expect((FirstLight.frame(t, stage).light?.radius ?? 0) < 0.01 && FirstLight.frame(t, stage).sol?.opacity == 1, "\(t)")
        }
        for t in stride(from: 0.2, to: 2, by: 0.02) { #expect(FirstLight.frame(t, stage).sol == nil, "\(t)") }
        // The light he sends is his; he stays where he is.
        for t in stride(from: 3.4, to: Cue.leaves, by: 0.02) {
            #expect(try #require(FirstLight.frame(t, stage).light).radius > 4 && FirstLight.frame(t, stage).sol?.opacity == 1, "\(t)")
        }
    }

    @Test("It becomes the dot: at the measured place, and still there while the word is", arguments: Phone.all)
    fileprivate func dot(_ phone: Phone) throws {
        let page = phone.page, stage = page.stage, measured = page.wordmark.dot.boundingRect
        let drawn = CGPoint(x: page.letters.x + measured.midX, y: page.letters.y + measured.midY)
        for t in stride(from: Cue.dotted, to: 7.4, by: 0.05) {
            let light = try #require(FirstLight.frame(t, stage).light)
            #expect(distance(stage.point(light.place.x, light.place.y), drawn) < 0.05, "\(t)")
        }
        #expect(distance(FirstLight.place(Cue.dotted - 0.02, stage), stage.dot) > 0.5)
        #expect(FirstLight.frame(Cue.dotted, stage).wordmark == 1)
    }

    @Test("Everything is on the screen, and clear of Skip and the letters", arguments: Phone.all)
    fileprivate func clear(_ phone: Phone) throws {
        let page = phone.page, stage = page.stage, s = stage.scale
        let screen = CGRect(origin: .zero, size: stage.size)
        let tall: CGFloat = phone.isLarge ? 80 : 44, wide: CGFloat = phone.isLarge ? 130 : 72
        let skip = CGRect(x: stage.size.width - wide, y: phone.top, width: wide, height: tall)
        let letters = CGRect(origin: CGPoint(x: page.letters.x, y: page.letters.y + page.wordmark.dot.boundingRect.maxY + 2),
                             size: CGSize(width: page.wordmark.size.width, height: page.wordmark.size.height * 0.5))
        for t in steps where t < Cue.dotted - 0.02 {
            let place = FirstLight.place(t, stage), p = stage.point(place.x, place.y)
            #expect(screen.contains(p) && !skip.insetBy(dx: -6 * s, dy: -6 * s).contains(p), "\(t)")
            if t > 2.6 { #expect(!letters.contains(p), "\(t)") }
        }
        for t in stride(from: 3.6, to: Cue.leaves, by: 0.05) {
            let sol = try #require(FirstLight.frame(t, stage).sol), p = stage.point(sol.x, sol.y), half = sol.height * 0.5 * s
            #expect(!skip.intersects(CGRect(x: p.x - half, y: p.y - half, width: half * 2, height: half * 2)), "\(t)")
        }
        #expect(stage.point(310 + 60, 0).x < stage.size.width && stage.point(74 - 60, 0).x > 0)
        // The words end above the home indicator, and the sun is up.
        #expect(stage.point(0, FirstLightStage.words).y + page.words <= phone.room.maxY)
        #expect(stage.horizon < stage.size.height - 40 && stage.horizon > stage.point(0, FirstLightStage.words).y)
    }

    @Test("Small phones and large text make the picture smaller, never the words")
    func fits() {
        let small = Phone.all[0].stage, large = Phone(header: nil, words: 250, isLarge: true).stage
        #expect(small.scale < 0.9 && large.scale < 0.95 && large.scale > 0.6)
        #expect(Phone(width: 1024, height: 1366, top: 24, bottom: 20).stage.scale == 1.35)
    }

    @Test("One wink, at about 6.18")
    func wink() throws {
        let stage = Phone.reference.stage
        let shut = steps.filter { (FirstLight.frame($0, stage).merc?.rig.wink ?? 0) > 0.5 }
        #expect(shut.contains { abs($0 - Cue.winks) < 0.01 })
        #expect(try #require(shut.last) - #require(shut.first) < 0.35)
    }

    /// The screen under it shows him from the next frame on.
    @MainActor
    @Test("His last frame is his first one in the header", arguments: [64, 80, 96, 114] as [CGFloat])
    func handoff(_ visible: CGFloat) throws {
        let stage = Phone(header: visible).stage
        let last = try #require(FirstLight.frame(Cue.end, stage).merc)
        let now: TimeInterval = 1000.9
        let motion = MercMotion(clock: MercClock(now: { now }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }))
        let art = MercSpec.artHeight(visible: visible)
        let next = try #require(MercPerformer().frame(motion.state, map: .inline(size: art), now: now,
                                                      reduceMotion: false, lowPower: false).figure)
        #expect(abs(last.height - next.height) < 0.01)
        #expect(abs(last.feet - Double(70 + visible)) < 0.5 && abs(last.x - 195) < 0.01)
        let a = last.rig, b = next.rig
        #expect(abs(a.crouch - b.crouch) < 0.5 && abs(a.head - b.head) < 1 && abs(a.lean - b.lean) < 0.6)
        #expect(abs(a.wingLeft - b.wingLeft) < 2 && abs(a.wingRight - b.wingRight) < 2)
        #expect(abs(a.look.width - b.look.width) < 0.6 && abs(a.look.height - b.look.height) < 0.6)
        #expect(abs(a.rightArm.fore - b.rightArm.fore) < 2 && abs(a.rightArm.upper - b.rightArm.upper) < 2)
        #expect(abs(a.leftArm.fore - b.leftArm.fore) < 2 && abs(a.leftArm.upper - b.leftArm.upper) < 2)
        #expect(abs(a.leftLeg - b.leftLeg) < 0.01 && abs(a.rightLeg - b.rightLeg) < 0.01 && a.shadowOpacity == b.shadowOpacity)
        #expect(abs(a.smile - b.smile) < 0.05 && a.happy == b.happy && a.wink == 0 && abs(last.spin) < 0.01)
        #expect(last.opacity == 1)
    }

    @Test("The question comes up only once his feet are clear of it", arguments: Phone.all)
    fileprivate func questionWaits(_ phone: Phone) throws {
        let stage = phone.stage
        guard let header = stage.header else { return }
        for t in steps where t >= 7 {
            let frame = FirstLight.frame(t, stage)
            // The heading starts 24 pt under his soles.
            if let merc = frame.merc, merc.feet > Double(header.soles.y) + 24 { #expect(frame.cover > 0.9, "\(t)") }
        }
    }

    @Test("Without a place in the header he fades with the night, and it ends sooner")
    func dissolve() {
        let stage = Phone(header: nil).stage
        #expect(FirstLight.duration(stage) == 7.72 && FirstLight.duration(Phone.reference.stage) == 8)
        #expect(FirstLight.frame(7.5, stage).merc == nil && FirstLight.frame(7.2, stage).merc != nil)
        #expect(FirstLight.frame(FirstLight.duration(stage), stage).cover == 0)
    }

    /// What is really drawn, not only what was worked out.
    @MainActor
    @Test("Drawn: the dot shines on the i, and at the end only Merc is left over the screen")
    func drawn() throws {
        let page = Phone.reference.page
        let before = try Picture(page, 5.5), with = try Picture(page, 6.6), last = try Picture(page, Cue.end)
        let dot = page.stage.point(page.stage.dot.x, page.stage.dot.y)
        #expect(before.brightness(dot) < 0.4 && with.brightness(dot) > 0.85)
        for y in stride(from: 5.0, to: 844, by: 40) {
            for x in stride(from: 5.0, to: 390, by: 20) {
                let isMerc = abs(x - 195) < 75 && y < 200
                #expect(isMerc || last.alpha(CGPoint(x: x, y: y)) == 0, "\(x) \(y)")
                #expect(with.alpha(CGPoint(x: x, y: y)) > 0.99, "\(x) \(y)")
            }
        }
        #expect(last.alpha(CGPoint(x: 195, y: 184 - 114 * 0.35)) > 0.99)
    }
}

/// The pixels of a frame, one to a point.
@MainActor
private struct Picture {
    private let pixels: [UInt8]
    private let width: Int

    init(_ page: FirstLightPage, _ time: TimeInterval) throws {
        let renderer = ImageRenderer(content: FirstLightPicture(page: page, time: time) { Text("Get the answer.") }.environment(\.colorScheme, .dark))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes {
            let context = try #require(CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        self.pixels = pixels
        self.width = width
    }

    private func at(_ p: CGPoint) -> ArraySlice<UInt8> {
        let i = (Int(p.y) * width + Int(p.x)) * 4
        return pixels[i..<i + 4]
    }

    func alpha(_ p: CGPoint) -> Double { Double(at(p).last ?? 0) / 255 }
    func brightness(_ p: CGPoint) -> Double { at(p).prefix(3).reduce(0) { $0 + Double($1) } / 765 }
}

@Suite("First Light, start to end")
@MainActor
struct FirstLightRunTests {
    private final class Time { var now: TimeInterval = 50 }

    @Test("The clock starts with the first frame that is drawn")
    func clock() {
        let time = Time()
        let run = FirstLightRun(clock: MercClock(now: { time.now }, sleep: { _ in }))
        time.now = 53
        #expect(run.time(of: 8) == 0)
        time.now = 54
        #expect(run.time(of: 8) == 1)
        time.now = 99
        #expect(run.time(of: 8) == 8)
    }

    @Test("It ends once, whatever comes after", arguments: [FirstLightRun.End.played, .skipped, .interrupted])
    func once(_ first: FirstLightRun.End) {
        var ends: [FirstLightRun.End] = []
        let run = FirstLightRun { ends.append($0) }
        #expect(run.isPlaying && run.isNight)
        run.finish(first)
        run.finish(.played)
        run.finish(.skipped)
        #expect(ends == [first] && run.end == first && !run.isPlaying)
        // The frames that were still to come show nothing of it.
        #expect(run.time(of: 8) == 8)
    }

    @Test("The clock over it is light until the night fades or it ends")
    func night() {
        let faded = FirstLightRun(), skipped = FirstLightRun()
        #expect(faded.isNight)
        faded.dawn()
        #expect(!faded.isNight && faded.isPlaying)
        skipped.finish(.skipped)
        #expect(!skipped.isNight)
    }

    @Test("A picture that is never drawn, or stops, doesn't keep the student out")
    func watch() async {
        let time = Time()
        let clock = MercClock(now: { time.now }, sleep: { _ in })
        let blank = FirstLightRun(clock: clock)
        await blank.watch(every: .milliseconds(1))
        #expect(blank.end == .interrupted)

        let stuck = FirstLightRun(clock: clock)
        #expect(stuck.time(of: 8) == 0)
        let watching = Task { await stuck.watch(every: .milliseconds(1)) }
        time.now += 8
        try? await Task.sleep(for: .milliseconds(50))
        #expect(stuck.isPlaying, "it may still be drawing its last frames")
        time.now += 1
        await watching.value
        #expect(stuck.end == .played)
    }
}

@Suite("The wordmark's dot")
struct FirstLightWordmarkTests {
    @Test("The dot is its own piece, over the i and nothing else", arguments: [34, 43, 58] as [CGFloat])
    func dot(_ size: CGFloat) {
        let mark = FirstLightWordmark(fontSize: size)
        let dot = mark.dot.boundingRect
        #expect(!dot.isEmpty && dot.width < size * 0.3 && abs(dot.width - dot.height) < size * 0.05)
        // Of nine letters the i is the seventh.
        #expect(dot.midX > mark.size.width * 0.6 && dot.midX < mark.size.width * 0.8)
        #expect(!mark.letters.contains(CGPoint(x: dot.midX, y: dot.midY)))
        #expect(mark.letters.contains(CGPoint(x: dot.midX, y: mark.size.height * 0.75)))
    }

    @Test("A line that doesn't fit breaks between sentences")
    func balanced() {
        #expect(FirstLightView.balanced("Get the answer. Check it. Prove you know it.") == "Get the answer. Check it.\nProve you know it.")
        #expect(FirstLightView.balanced("One line") == "One line")
    }
}

@Suite("First Light's way out of the white launch screen")
@MainActor
struct FirstLightFadeTests {
    @Test("White on the first frame, and the whole 0.3 s of the fade after it, even when the second frame is late",
          arguments: [0.016, 0.28, 0.5])
    func late(_ second: TimeInterval) {
        let fade = FirstLightFade()
        #expect(fade.white(at: 0) == 1 && fade.white(at: 0) == 1)
        #expect(fade.white(at: second) == 1)
        #expect(abs(fade.white(at: second + 0.15) - 0.5) < 1e-9)
        #expect(fade.white(at: second + 0.31) == 0)
    }

    @Test("Never white from 0.9 s on, and a picture of a later moment has none of it")
    func ends() {
        let slow = FirstLightFade()
        _ = slow.white(at: 0)
        #expect(slow.white(at: 5) <= 1 && slow.white(at: 5.01) == 0)
        for time in [0.31, 1, 4.6] { #expect(FirstLightFade().white(at: time) == 0) }
    }
}
