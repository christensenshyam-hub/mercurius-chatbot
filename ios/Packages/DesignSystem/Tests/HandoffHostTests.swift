import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

/// The three who can host a chat: how each hands over, and how Luna and Merc
/// come in. What holds for every scene is in `HandoffSceneTests`.
@Suite("Handoffs between Merc, Mars and Luna")
struct HandoffHostTests {
    private static let guided = "Guide me first"
    private static func toMerc(_ from: CastMember) -> HandoffScript { .toMerc(from: from, mode: guided, isGuided: true, .full) }
    static let all = [HandoffScript.toMars(.full), .toMars(from: .luna, .full), .toLuna(.full), .toLuna(from: .mars, .full), toMerc(.mars), toMerc(.luna)]

    private func host(_ script: HandoffScript) -> HandoffLeaver {
        switch script.to {
        case .luna: return ToLuna.Beat.host
        case .merc: return ToMerc.Beat.host
        default: return ToMars.Beat.host
        }
    }

    private func spark(_ stage: HandoffStage) -> HandoffSpark {
        switch stage.script.to {
        case .luna: return ToLuna.spark(stage)
        case .merc: return ToMerc.spark(stage)
        default: return ToMars.spark(stage)
        }
    }

    // MARK: Whoever leaves

    @Test("The spark leaves from the hand that throws it, and goes all the way without a jump", arguments: all)
    func thrown(_ script: HandoffScript) {
        let stage = HandoffScreen.kit.stage(script), spark = spark(stage), host = host(script)
        var last = spark.place(host.lets - 0.0001)
        for t in stride(from: host.lets + 0.0001, through: host.gone, by: 1 / 1920) {
            let p = spark.place(t)
            #expect(hypot(p.x - last.x, p.y - last.y) < 3, "\(script.from) to \(script.to) at \(t)")
            last = p
        }
        switch script.to {
        case .luna: #expect(hypot(last.x - ToLuna.high(stage).x, last.y - ToLuna.high(stage).y) < 1, "it stops where the night begins")
        case .merc: #expect(hypot(last.x - stage.floodMiddle.x, last.y - stage.floodMiddle.y) < 2, "it comes down where the violet begins")
        default: #expect(last.y < 0, "off the top")
        }
    }

    @Test("They have said it all before it goes, and are off the page before the next one is on it", arguments: all)
    func inTurn(_ script: HandoffScript) throws {
        for screen in HandoffScreen.all {
            let stage = screen.stage(script), host = host(script)
            let speech = host.speech(stage)
            #expect(speech.starts.count == script.words.said?.split(separator: " ").count)
            // A word takes 0.07 s to be there.
            #expect((speech.starts.last ?? 9) + 0.07 + 0.4 <= host.quiet, "\(script.from) to \(script.to): the whole line is there to be read")
            // Even their widest, an arm or the wings, has left the screen.
            let gone = host.figure(host.off.lands - 0.0001, stage)
            #expect(gone.x - gone.height * 0.4 > Double(screen.width) || gone.x + gone.height * 0.4 < 0, "\(screen): \(gone.x)")
            #expect((gone.x < 0) == (script.from == .merc), "each to the side they don't throw to")
            #expect(stage.frame(HandoffMoment(host.off.lands + 0.001)).leaver == nil)
        }
    }

    @Test("Each goes in their own way: Mars gets down for his jump, Luna only lets go")
    func ownWay() {
        let stage = HandoffScreen.kit.stage(.toMars(from: .luna, .full)), mars = HandoffScreen.kit.stage(.toLuna(from: .mars, .full))
        let luna = ToMars.Beat.host, leaps = ToLuna.Beat.host
        #expect(leaps.figure(leaps.off.leaves - 0.02, mars).scaleY < 0.75)
        for t in stride(from: luna.off.dips, to: luna.off.lands, by: 0.01) { #expect(luna.figure(t, stage).scaleY > 0.97, "\(t)") }
        // It was her star.
        #expect(luna.figure(luna.lets, stage).pose.held < 0.001 && luna.figure(luna.gathers, stage).pose.held == 1)
        #expect(leaps.figure(leaps.lets, mars).pose.held == 1)
    }

    // MARK: Luna and Merc

    @Test("The colour covers the screen before the first letter and until it goes home, and closes behind them",
          arguments: HandoffScreen.all)
    func covered(_ screen: HandoffScreen) throws {
        for (script, title, drains, home) in [(HandoffScript.toLuna(.full), ToLuna.Beat.title, ToLuna.Beat.drains, ToLuna.Beat.home),
                                              (Self.toMerc(.mars), ToMerc.Beat.title, ToMerc.Beat.drains, ToMerc.Beat.home)] {
            let stage = screen.stage(script)
            for t in [title, (title + drains) / 2, drains - 0.01] {
                guard case .circle(let middle, let radius)? = stage.frame(HandoffMoment(t)).flood?.area else { Issue.record("no flood at \(t)"); continue }
                #expect(radius >= stage.reach(from: middle), "\(script.to) at \(t)")
            }
            let last = stage.frame(HandoffMoment(home - 0.004)), host = try #require(last.arriver)
            guard case .circle(let middle, let radius)? = last.flood?.area else { Issue.record("no flood"); continue }
            let goal = script.to == .luna ? host.prop : ToMerc.heart(host)
            #expect(hypot(middle.x - goal.x, middle.y - goal.y) < 1 && radius < 30, "\(script.to): \(radius)")
        }
    }

    @Test("Everything is said before the colour goes home")
    func readInTime() {
        for script in Self.all {
            let stage = HandoffScreen.kit.stage(script)
            let (line, drains) = script.to == .luna ? (ToLuna.Beat.line, ToLuna.Beat.drains) : script.to == .merc ? (ToMerc.Beat.line, ToMerc.Beat.drains) : (ToMars.Beat.line, ToMars.Beat.drains)
            #expect((HandoffSpeech(stage.line.lettering, from: line).starts.last ?? 9) + 0.2 < drains, "\(script.to)")
        }
    }

    @Test("Luna comes down softly: slower and slower, and her feet never go through the floor")
    func floats() {
        let stage = HandoffScreen.kit.stage(.toLuna(.full)), ground = Double(stage.ground.y)
        var last = ToLuna.luna(ToLuna.Beat.drops, stage).feet, speed = Double.infinity
        #expect(last < 0, "from over the page")
        for t in stride(from: ToLuna.Beat.drops + 0.01, through: ToLuna.Beat.lands, by: 0.01) {
            let feet = ToLuna.luna(t, stage).feet, now = feet - last
            #expect(now >= 0 && now <= speed + 1e-9 && feet <= ground + 1e-9, "\(t)")
            (last, speed) = (feet, now)
        }
        #expect(speed < 0.2, "she lands on nothing but her toes: \(speed)")
    }

    @Test("Nothing of the night is outside it, on its way in or home")
    func insideTheNight() {
        for screen in HandoffScreen.all {
            let stage = screen.stage(.toLuna(.full)), page = CGRect(origin: .zero, size: screen.size)
            for t in stride(from: ToLuna.Beat.falls, to: ToLuna.Beat.home, by: 0.02) {
                let frame = stage.frame(HandoffMoment(t))
                guard case .circle(let middle, let radius)? = frame.flood?.area else { continue }
                for mark in frame.behind {
                    switch mark {
                    case .star(let p, let size, _, _, _):
                        guard size > 0.01, page.contains(p) else { continue }
                        #expect(hypot(p.x - middle.x, p.y - middle.y) <= radius, "\(screen) at \(t)")
                    case .shape(let path, _, _):
                        guard radius < stage.reach(from: middle), !path.isEmpty else { continue }
                        #expect(path.boundingRect.maxX <= middle.x + radius + 1 && path.boundingRect.minX >= middle.x - radius - 1
                                && path.boundingRect.maxY <= middle.y + radius + 1 && path.boundingRect.minY >= middle.y - radius - 1, "\(screen) at \(t)")
                    default: break
                    }
                }
            }
        }
    }

    @Test("The moon and the stars keep clear of the words, of her face and of Skip", arguments: HandoffScreen.all)
    func clearSky(_ screen: HandoffScreen) {
        let stage = screen.stage(.toLuna(.full)), t = 7.06, frame = stage.frame(HandoffMoment(t))
        let words = stage.title.boxes + stage.line.boxes
        for case .star(let p, let size, _, _, _) in frame.behind {
            #expect(!words.contains { $0.insetBy(dx: -size, dy: -size).contains(p) })
        }
        // The crescent itself, the last shape there is.
        guard case .shape(let moon, let color, _)? = frame.behind.last(where: { if case .shape = $0 { return true } else { return false } }) else { Issue.record("no moon"); return }
        let box = moon.boundingRect, skip = CGRect(x: screen.room.maxX - 72, y: screen.room.minY + 9, width: 60, height: 34)
        #expect(color == 0xFFE27A && box.minX >= 0 && box.maxX <= screen.width && box.minY >= screen.room.minY)
        #expect(!box.intersects(skip), "\(box)")
        let face = CGRect(x: stage.ground.x - CGFloat(stage.arriver) * 0.2, y: stage.ground.y - CGFloat(stage.arriver) * 0.82, width: CGFloat(stage.arriver) * 0.4, height: CGFloat(stage.arriver) * 0.36)
        #expect(!box.intersects(face), "\(box) and \(face)")
    }

    @Test("White words read through a cloud too: its veil is over them and over the night", arguments: HandoffScreen.all)
    func clouds(_ screen: HandoffScreen) {
        typealias Shade = BrandContrastTests.Shade
        let flood = WhitePalette.flood[.luna], cloud = Shade(ToLuna.cloud.color)
        /// As many as lie over each other there.
        func veiled(_ shade: Shade, _ p: CGPoint, _ clouds: [CGRect]) -> Shade {
            clouds.filter { Path(ellipseIn: $0).contains(p) }.reduce(shade) { under, _ in cloud.over(under, alpha: ToLuna.cloud.opacity) }
        }
        for text in [HandoffStage.TextSizes(), .init(title: 66, line: 26, said: 29, name: 20, button: 68)] {
            let stage = screen.stage(.toLuna(.full), text: text)
            for t in stride(from: ToLuna.Beat.title, through: ToLuna.Beat.drains, by: 0.2) {
                let clouds = ToLuna.clouds(t, stage)
                for (block, least) in [(stage.title, 3.0), (stage.line, 4.5)] {
                    for box in block.boxes {
                        for p in [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.midX, y: box.maxY)] {
                            let distance = min(Double(hypot(p.x - stage.floodMiddle.x, p.y - stage.floodMiddle.y)) / stage.floodRadius, 1)
                            let ground = veiled(WhiteContrastTests.floodShade(flood, at: distance), p, clouds)
                            let ratio = BrandContrastTests.contrast(veiled(Shade(flood.text), p, clouds), ground)
                            #expect(ratio >= least, "\(BrandContrastTests.ratio(ratio)):1 at \(t)")
                        }
                    }
                }
            }
        }
    }

    @Test("Low Power Mode drops the dust and keeps the night, the moon and Merc")
    func lowPower() {
        for (script, t) in [(HandoffScript.toLuna(.full), ToLuna.Beat.home + 0.1), (Self.toMerc(.luna), ToMerc.Beat.lands + 0.2)] {
            var stage = HandoffScreen.kit.stage(script)
            let whole = stage.frame(HandoffMoment(t))
            stage.hasParticles = false
            let bare = stage.frame(HandoffMoment(t))
            #expect(bare.behind.count + bare.inFront.count < whole.behind.count + whole.inFront.count)
            #expect(bare.arriver == whole.arriver && bare.flood == whole.flood)
        }
    }
}
