import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

/// Mina's way in and Sol's, which only a lesson has. What every scene has to
/// keep is in `HandoffSceneTests`.
@Suite("Handoff scenes in a lesson")
struct HandoffLessonSceneTests {
    private static let scripts: [HandoffScript] = [.toMina(.full), .toSol(.full), .toSol(beside: .mina, .full)]
    private static let seat = CGRect(x: 30, y: 420, width: 58, height: 60)

    private func moments(_ script: HandoffScript, every step: Double) -> [HandoffMoment] {
        let timing = script.timing
        return stride(from: 0, to: timing.hold, by: step).map { HandoffMoment($0) }
            + stride(from: 0, through: timing.exit, by: step).map { HandoffMoment(timing.hold + $0, left: $0) }
    }

    private func end(_ script: HandoffScript) -> HandoffMoment {
        HandoffMoment(script.timing.hold + script.timing.exit, left: script.timing.exit)
    }

    /// Every corner of the screen, and the middles of its sides.
    private func isCovered(_ stage: HandoffStage, _ area: HandoffFrame.Flood.Area?) -> Bool {
        guard let path = area?.path else { return false }
        let w = stage.size.width, h = stage.size.height
        return [0, w / 2, w].allSatisfy { x in [0, h / 2, h].allSatisfy { y in path.contains(CGPoint(x: min(max(x, 0.5), w - 0.5), y: min(max(y, 0.5), h - 0.5))) } }
    }

    @Test("They end on their place exactly, on every screen, and nothing else is left", arguments: HandoffScreen.all)
    func seats(_ screen: HandoffScreen) throws {
        for script in Self.scripts {
            let last = screen.stage(script, seats: .init(to: Self.seat)).frame(end(script)), host = try #require(last.arriver)
            #expect(host.member == script.to)
            #expect(abs(host.x - 59) < 0.25 && abs(host.feet - 480) < 0.25 && abs(host.height - 60) < 0.25, "\(script.to): \(host.x), \(host.feet), \(host.height)")
            #expect(abs(host.scaleX - 1) < 0.012 && abs(host.scaleY - 1) < 0.012 && abs(host.turn) < 0.2 && host.opacity > 0.99)
            #expect(last.page < 0.001 && last.flood == nil && last.leaver == nil && last.rings.isEmpty)
            #expect((last.title + last.line).allSatisfy { $0.opacity < 0.001 })
        }
    }

    @Test("Without a place on the page they go with the scene, and nobody stays behind")
    func noSeats() {
        for script in Self.scripts {
            #expect(HandoffScreen.kit.stage(script, seats: .init()).frame(end(script)).arriver == nil, "\(script.to)")
        }
    }

    @Test("Sol comes alone: nobody leaves and nobody speaks but him")
    func alone() {
        for host in [CastMember.merc, .mina] {
            let script = HandoffScript.toSol(beside: host, .full), stage = HandoffScreen.kit.stage(script)
            #expect(moments(script, every: 0.05).allSatisfy { stage.frame($0).leaver == nil && stage.frame($0).said.isEmpty })
        }
    }

    @Test("No pops: everything that moves goes through every place on its way", arguments: [HandoffScript.toMina(.full), .toSol(.full), .toMina(.short), .toSol(.short)])
    func continuous(_ script: HandoffScript) {
        let stage = HandoffScreen.kit.stage(script, seats: .init(to: Self.seat))
        var last: HandoffFrame?
        for moment in moments(script, every: 1 / 1920) {
            let frame = stage.frame(moment), at = String(format: "%.3f", moment.time)
            defer { last = frame }
            guard let last else { continue }
            for part in [\HandoffFrame.leaver, \.arriver] {
                guard let a = last[keyPath: part], let b = frame[keyPath: part] else { continue }
                #expect(hypot(a.x - b.x, a.feet - b.feet) < 5, "\(b.member) at \(at)")
                #expect(abs(a.scaleY - b.scaleY) < 0.024 && abs(a.scaleX - b.scaleX) < 0.024, "\(b.member) at \(at): \(a.scaleY) to \(b.scaleY)")
                #expect(abs(a.turn - b.turn) < 0.6 && abs(a.height - b.height) < 5, "\(b.member) at \(at)")
                #expect(abs(a.rig.rightArm.upper - b.rig.rightArm.upper) < 3 && abs(a.rig.leftArm.upper - b.rig.leftArm.upper) < 3, "\(at)")
                #expect(abs(a.pose.gesture - b.pose.gesture) < 0.04 && abs(a.pose.tilt - b.pose.tilt) < 1, "\(b.member) at \(at): \(a.pose.tilt) to \(b.pose.tilt)")
            }
            #expect(abs(last.page - frame.page) < 0.02 && abs(last.camera.zoom - frame.camera.zoom) < 0.006, "\(at)")
            for (a, b) in zip(last.title + last.line + last.said, frame.title + frame.line + frame.said) {
                #expect(abs(a.opacity - b.opacity) < 0.05 && abs(a.y - b.y) < 2, "\(at)")
            }
        }
    }

    @Test("The colour covers the screen before the first letter, and until it goes home", arguments: HandoffScreen.all)
    func covered(_ screen: HandoffScreen) {
        for (script, from, to) in [(HandoffScript.toMina(.full), ToMina.Beat.title, ToMina.Beat.drains), (.toSol(.full), ToSol.Beat.title + 0.05, ToSol.Beat.drains)] {
            let stage = screen.stage(script)
            for t in stride(from: from, to: to, by: 0.08) {
                #expect(isCovered(stage, stage.frame(HandoffMoment(t)).flood?.area), "\(script.to) at \(t)")
            }
        }
    }

    @Test("The colour goes home into the lens, and into the middle of the star", arguments: HandoffScreen.all)
    func home(_ screen: HandoffScreen) throws {
        for (script, at) in [(HandoffScript.toMina(.full), ToMina.Beat.home - 0.004), (.toSol(.full), ToSol.Beat.home - 0.004)] {
            let stage = screen.stage(script), frame = stage.frame(HandoffMoment(at)), host = try #require(frame.arriver)
            guard case .circle(let middle, let radius)? = frame.flood?.area else { Issue.record("no flood for \(script.to)"); continue }
            let goal = script.to == .mina ? host.prop : ToSol.middle(stage)
            #expect(hypot(middle.x - goal.x, middle.y - goal.y) < 1, "\(script.to)")
            #expect(radius < 30, "small enough to be behind them: \(radius)")
        }
    }

    // MARK: Mina

    @Test("The page only ever goes to the left, in about 0.6 s, with its three edges in front", arguments: HandoffScreen.all)
    func turnsThePage(_ screen: HandoffScreen) {
        #expect(abs(ToMina.Beat.turned - ToMina.Beat.turns - 0.6) < 0.05)
        let stage = screen.stage(.toMina(.full)), w = Double(screen.width), h = Double(screen.height)
        for y in [0, h / 2, h] {
            var last = Double.infinity
            for i in 0...60 {
                let x = ToMina.Edge(Double(i) / 60, stage).x(at: y)
                #expect(x <= last, "back to the right at \(i)")
                last = x
            }
            #expect(ToMina.Edge(0, stage).x(at: y) >= w - 40 && last < 0, "from off one side to off the other at \(y): \(last)")
        }
        // Not to be seen before it starts, and never over anything but white.
        #expect(stage.frame(HandoffMoment(ToMina.Beat.turns)).flood == nil && stage.frame(HandoffMoment(ToMina.Beat.turns)).page > 0.99)
        let turning = stage.frame(HandoffMoment(ToMina.Beat.turns + 0.25))
        #expect(turning.rings.count == 3)
        for case .shape(let path, _, _) in turning.rings {
            #expect(path.boundingRect.minX < (turning.flood?.area.path.boundingRect.minX ?? 0), "in front of the page")
        }
        #expect(stage.frame(HandoffMoment(ToMina.Beat.turned)).rings.isEmpty)
    }

    @Test("She walks in with the page and never stands on the white", arguments: HandoffScreen.all)
    func walksIn(_ screen: HandoffScreen) throws {
        let stage = screen.stage(.toMina(.full))
        for t in stride(from: ToMina.Beat.walks, to: ToMina.Beat.turned, by: 0.01) {
            let frame = stage.frame(HandoffMoment(t)), mina = try #require(frame.arriver)
            let edge = ToMina.Edge(HandoffCurve.part(t, ToMina.Beat.turns, ToMina.Beat.turned), stage)
            #expect(mina.x - mina.height * 0.3 > edge.x(at: mina.feet - mina.height * 0.5) || mina.x - mina.height * 0.42 > Double(screen.width), "at \(t)")
            #expect(frame.leaver.map { $0.x + $0.height * 0.3 < mina.x } ?? true, "Merc is out of her way at \(t)")
        }
    }

    @Test("Merc says her name with his arm out to where she comes from")
    func points() throws {
        let stage = HandoffScreen.kit.stage(.toMina(.full)), merc = try #require(stage.frame(HandoffMoment(1.8)).leaver)
        #expect(merc.rig.rightArm.upper > 80 && merc.hand.x > CGFloat(merc.x) + CGFloat(merc.height) * 0.25)
        #expect(stage.frame(HandoffMoment(1.8)).said.contains { $0.opacity > 0.99 })
        #expect(stage.frame(HandoffMoment(ToMina.Beat.turned)).said.allSatisfy { $0.opacity < 0.001 }, "no word of his on her page")
    }

    @Test("No line of the page and no loose sheet crosses a word", arguments: HandoffScreen.all)
    func clearWords(_ screen: HandoffScreen) {
        let stage = screen.stage(.toMina(.full)), title = stage.title.frame
        for t in stride(from: ToMina.Beat.title, to: ToMina.Beat.drains, by: 0.05) {
            for case .shape(let path, _, let opacity) in stage.frame(HandoffMoment(t)).behind {
                if opacity == 0.09 {
                    for y in stride(from: title.minY, through: title.maxY, by: 1) {
                        #expect(!path.contains(CGPoint(x: title.midX, y: y)), "a line through the title at \(t)")
                    }
                } else if opacity > 0.02 {
                    #expect(path.boundingRect.maxY < title.minY, "a sheet on the title at \(t)")
                }
            }
        }
    }

    @Test("Her hand is at her glasses when the teal goes home")
    func glasses() throws {
        let stage = HandoffScreen.kit.stage(.toMina(.full))
        #expect(try #require(stage.frame(HandoffMoment(ToMina.Beat.home)).arriver).pose.gesture > 0.95)
        #expect(try #require(stage.frame(HandoffMoment(ToMina.timing.hold)).arriver).pose.gesture < 0.05)
    }

    // MARK: Sol

    @Test("The star falls, bounces once on the hint and bursts where he will be", arguments: HandoffScreen.all)
    func star(_ screen: HandoffScreen) {
        let stage = screen.stage(.toSol(.full), seats: .init(to: Self.seat)), hits = ToSol.bounce(stage), end = ToSol.middle(stage)
        #expect(ToSol.starPlace(ToSol.Beat.falls, stage).y < 0, "from over the screen")
        #expect(hypot(hits.x - Self.seat.midX, hits.y - Self.seat.minY) < 5)
        #expect(ToSol.starPlace(ToSol.Beat.bursts, stage) == end)
        var turns = 0, wasFalling = true, last = ToSol.starPlace(ToSol.Beat.falls, stage)
        for t in stride(from: ToSol.Beat.falls, through: ToSol.Beat.bursts, by: 1 / 1920) {
            let p = ToSol.starPlace(t, stage)
            #expect(hypot(p.x - last.x, p.y - last.y) < 5, "a jump at \(t)")
            if p.y != last.y, (p.y > last.y) != wasFalling { turns += 1; wasFalling.toggle() }
            last = p
        }
        #expect(turns == 1 || turns == 2, "one bounce: \(turns)")
    }

    @Test("A hint out of sight still gives the star a place on the screen")
    func farHint() {
        for screen in HandoffScreen.all {
            for y in [-300.0, 2000] {
                let hits = ToSol.bounce(screen.stage(.toSol(.full), seats: .init(to: CGRect(x: 30, y: y, width: 58, height: 60))))
                #expect(screen.room.contains(hits), "\(hits) on \(screen)")
            }
        }
    }

    @Test("The page is white only once the gold covers it: no white flash")
    func noFlash() {
        for screen in HandoffScreen.all {
            let stage = screen.stage(.toSol(.full))
            for moment in moments(.toSol(.full), every: 0.01) where moment.left == nil {
                let frame = stage.frame(moment)
                if frame.page > 0, moment.time < ToSol.Beat.drains { #expect(isCovered(stage, frame.flood?.area), "\(moment.time) on \(screen)") }
            }
        }
    }

    @Test("The still page has no button here, so it stays long enough to read and then goes by itself")
    func stillPage() throws {
        for script in [HandoffScript.toMina(.still), .toSol(.still)] {
            let words = "\(script.words.title) \(script.words.line)".split(separator: " ").count, timing = script.timing
            #expect(!script.waits)
            // 200 words a minute, which is slow.
            #expect(timing.hold - HandoffStill.fade >= Double(words) * 0.3, "\(script.to): \(words) words in \(timing.hold)")
            #expect(timing.hold <= 4)
            let stage = HandoffScreen.kit.stage(script), read = stage.frame(HandoffMoment(timing.hold - 0.01))
            #expect(read.page == 1 && (read.title + read.line).allSatisfy { $0.opacity == 1 } && read.skip == 1)
        }
    }

    @Test("Low Power Mode drops the sheets and the sparks and keeps the scene")
    func lowPower() {
        for (script, t) in [(HandoffScript.toMina(.full), 3.4), (.toSol(.full), 1.1)] {
            var stage = HandoffScreen.kit.stage(script)
            let whole = stage.frame(HandoffMoment(t))
            stage.hasParticles = false
            let bare = stage.frame(HandoffMoment(t))
            #expect(bare.behind.count < whole.behind.count && bare.arriver == whole.arriver && bare.flood == whole.flood, "\(script.to)")
        }
    }
}
