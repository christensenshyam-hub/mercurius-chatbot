import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

private let step = 1.0 / 120

/// Every moment of a scene, the button pressed as soon as it is there.
private func moments(_ script: HandoffScript, every step: Double = step) -> [HandoffMoment] {
    let timing = script.timing
    return stride(from: 0, to: timing.hold, by: step).map { HandoffMoment($0) }
        + stride(from: 0, through: timing.exit, by: step).map { HandoffMoment(timing.hold + $0, left: $0) }
        + [HandoffMoment(timing.hold + timing.exit, left: timing.exit)]
}

@Suite("Handoff scenes, frame by frame")
struct HandoffSceneTests {
    @Test("A frame depends on the time alone: any order, any number of times", arguments: HandoffKind.allCases)
    func pure(_ kind: HandoffKind) {
        for script in handoffScripts(kind) {
            let stage = HandoffScreen.kit.stage(script), all = moments(script, every: 0.21)
            let forwards = all.map(stage.frame), backwards = all.reversed().map { HandoffScreen.kit.stage(script).frame($0) }
            #expect(forwards == backwards.reversed(), "\(script.from) to \(script.to)")
        }
    }

    @Test("One flood and no strobe: it comes once, goes once, and only grows and then only shrinks", arguments: [HandoffKind.full, .short])
    func oneFlood(_ kind: HandoffKind) {
        for script in handoffScripts(kind) {
            let stage = HandoffScreen.kit.stage(script)
            var starts = 0, turns = 0, wasThere = false, wasGrowing = true, last = 0.0
            for moment in moments(script) {
                let flood = stage.frame(moment).flood
                if flood != nil, !wasThere { starts += 1 }
                wasThere = flood != nil
                guard let flood, case .circle(let middle, let radius) = flood.area else { continue }
                #expect(flood.host == script.to && flood.opacity > 0)
                // What it covers: past the last corner it is all the same.
                let covered = min(radius / stage.reach(from: middle), 1)
                if covered != last {
                    if (covered > last) != wasGrowing { turns += 1; wasGrowing = covered > last }
                    last = covered
                }
            }
            #expect(starts <= 1 && turns <= 1, "\(script.from) to \(script.to): \(starts) floods, \(turns) turns")
            #expect(!wasThere, "it is gone at the end")
        }
    }

    @Test("Under Reduce Motion there is no flood, nobody leaps, and nothing moves")
    func still() {
        for script in handoffScripts(.still) {
            let stage = HandoffScreen.kit.stage(script)
            for moment in moments(script) {
                let frame = stage.frame(moment)
                #expect(frame.flood == nil && frame.leaver == nil && frame.behind.isEmpty && frame.inFront.isEmpty && frame.rings.isEmpty)
                #expect(frame.arriver?.x == Double(stage.ground.x) && frame.arriver?.feet == Double(stage.ground.y))
                #expect(frame.camera == .init())
            }
        }
    }

    @Test("Whoever leaves starts on their seat exactly, and whoever arrives ends on theirs", arguments: HandoffScreen.all)
    func seats(_ screen: HandoffScreen) throws {
        let seats = HandoffScreen.seats, from = try #require(seats.from), to = try #require(seats.to)
        for script in handoffScripts(.full) + handoffScripts(.short) {
            let stage = screen.stage(script), all = moments(script)
            if [.mars, .luna, .merc].contains(script.to) || script.kind == .short, script.words.said != nil {
                let first = try #require(stage.frame(all[0]).leaver, "\(script.to)")
                #expect(sits(first, on: from), "\(script.from) before \(script.to)")
            }
            guard [.mars, .luna, .merc].contains(script.to) || script.kind == .short else { continue }
            let last = stage.frame(all[all.count - 1])
            let host = try #require(last.arriver, "\(script.to)")
            #expect(sits(host, on: to), "\(script.to), \(script.kind)")
            #expect(last.page < 0.001 && last.flood == nil && last.title.allSatisfy { $0.opacity < 0.001 } && last.button.opacity < 0.001)
        }
    }

    private func sits(_ figure: HandoffFrame.Figure, on seat: CGRect) -> Bool {
        abs(figure.x - Double(seat.midX)) < 0.25 && abs(figure.feet - Double(seat.maxY)) < 0.25 && abs(figure.height - Double(seat.height)) < 0.25
            && abs(figure.scaleX - 1) < 0.012 && abs(figure.scaleY - 1) < 0.012 && abs(figure.turn) < 0.2 && figure.opacity > 0.99
    }

    /// From a place high on the page and one in the middle, on every screen.
    private static let places = [CGRect(x: 24, y: 70, width: 44, height: 60), CGRect(x: 24, y: 160, width: 44, height: 60), CGRect(x: 24, y: 300, width: 44, height: 60)]

    @Test("Nobody leaps behind the bars or off the top: not out of the chat, and not back into it", arguments: HandoffScreen.all)
    func headroom(_ screen: HandoffScreen) {
        for script in HandoffHostTests.all {
            for place in Self.places {
                let seat = place.offsetBy(dx: 0, dy: screen.room.minY), stage = screen.stage(script, seats: .init(from: seat, to: seat))
                let timing = script.timing, name = "\(script.from) to \(script.to) from \(place.minY)"
                func top(_ figure: HandoffFrame.Figure?) -> CGFloat {
                    guard let figure else { return .infinity }
                    // Merc's wings are a little over his cap.
                    return figure.point(UnitPoint(x: 0.5, y: figure.member == .merc ? -0.06 : 0)).y
                }
                for t in stride(from: 0, to: 1.1, by: 0.01) {
                    #expect(top(stage.frame(HandoffMoment(t)).leaver) >= screen.room.minY, "\(name) at \(t)")
                }
                for left in stride(from: 0, through: timing.exit, by: 0.01) {
                    #expect(top(stage.frame(HandoffMoment(timing.hold + left, left: left)).arriver) >= screen.room.minY, "\(name), \(left) after the button")
                }
            }
        }
    }

    @Test("Whoever leaves never moves into his own words while they can be read", arguments: HandoffScreen.all)
    func besideWords(_ screen: HandoffScreen) {
        for script in HandoffHostTests.all + [.toMina(.full)] {
            for text in [HandoffStage.TextSizes(), .init(title: 66, line: 26, said: 29, name: 20, button: 68)] {
                let stage = screen.stage(script, text: text)
                for t in stride(from: 0.8, to: script.timing.hold, by: 1.0 / 60) {
                    let frame = stage.frame(HandoffMoment(t))
                    guard let host = frame.leaver else { continue }
                    // His head, with a helmet or wings, all the way round.
                    let half = host.member == .merc ? 0.36 : 0.2, head = stride(from: 0.0, to: 2 * .pi, by: .pi / 8).map {
                        host.point(UnitPoint(x: 0.5 + half * cos($0), y: 0.2 + 0.2 * sin($0)))
                    }
                    for (box, word) in zip(stage.said.boxes, frame.said) where word.opacity > 0.3 {
                        let box = box.offsetBy(dx: word.x, dy: word.y)
                        #expect(!head.contains(where: box.contains), "\(script.from) to \(script.to) at \(t)")
                    }
                }
            }
        }
    }

    @Test("Nobody's hands are lost in a flood of their own colour, and on white there is no edge round them", arguments: [HandoffKind.full, .short])
    func setApart(_ kind: HandoffKind) {
        for script in handoffScripts(kind) {
            let stage = HandoffScreen.kit.stage(script), name = "\(script.from) to \(script.to)"
            for moment in moments(script, every: 1.0 / 60) {
                let frame = stage.frame(moment)
                #expect(frame.leaver?.rim ?? 0 == 0, "\(name)")
                guard let host = frame.arriver else { continue }
                guard let flood = frame.flood else { #expect(host.rim == 0, "\(name) at \(moment.time)"); continue }
                if case .circle(let middle, let radius) = flood.area, radius >= stage.reach(from: middle) { #expect(host.rim == flood.opacity, "\(name) at \(moment.time)") }
            }
        }
    }

    @Test("Without seats they come from under the screen and go with the page")
    func noSeats() throws {
        let stage = HandoffScreen.kit.stage(.toMars(.full), seats: .init())
        let first = try #require(stage.frame(HandoffMoment(0)).leaver)
        #expect(first.feet - first.height * 1.1 > 844 * 0.9)
        #expect(stage.frame(HandoffMoment(8.9, left: 1)).arriver == nil)
    }

    /// A fast move gets smaller with a smaller step. A pop doesn't: so these
    /// steps are sixteen to a frame, and what is allowed is a speed.
    @Test("No pops: everything that moves goes through every place on its way", arguments: handoffScripts(.full).filter { [.mars, .luna, .merc].contains($0.to) } + [.toLuna(.short), .toMerc(from: .luna, mode: "Answer first", isGuided: false, .short)])
    func continuous(_ script: HandoffScript) {
        let stage = HandoffScreen.kit.stage(script)
        var last: HandoffFrame?
        for moment in moments(script, every: 1 / 1920) {
            let frame = stage.frame(moment), at = String(format: "%.3f", moment.time)
            defer { last = frame }
            guard let last else { continue }
            for part in [\HandoffFrame.leaver, \.arriver] {
                guard let a = last[keyPath: part], let b = frame[keyPath: part] else { continue }
                #expect(hypot(a.x - b.x, a.feet - b.feet) < 5, "\(b.member) at \(at)")
                #expect(abs(a.scaleY - b.scaleY) < 0.024 && abs(a.scaleX - b.scaleX) < 0.024, "\(b.member) at \(at): \(a.scaleY) to \(b.scaleY)")
                #expect(abs(a.turn - b.turn) < 0.6 && abs(a.height - b.height) < 2, "\(b.member) at \(at)")
                #expect(abs(a.rig.rightArm.upper - b.rig.rightArm.upper) < 3 && abs(a.rig.leftArm.upper - b.rig.leftArm.upper) < 3, "\(at)")
                #expect(abs(a.rig.head - b.rig.head) < 0.6 && abs(a.rig.lean - b.rig.lean) < 0.6 && abs(a.rig.crouch - b.rig.crouch) < 0.6, "\(at)")
                #expect(hypot(a.hand.x - b.hand.x, a.hand.y - b.hand.y) < 8 && hypot(a.prop.x - b.prop.x, a.prop.y - b.prop.y) < 8, "\(b.member) at \(at)")
                #expect(abs(a.pose.air - b.pose.air) < 0.06 && abs(a.pose.hair - b.pose.hair) < 1.2 && abs(a.pose.gesture - b.pose.gesture) < 0.04, "\(at)")
            }
            #expect(abs(last.page - frame.page) < 0.02 && abs(last.camera.zoom - frame.camera.zoom) < 0.006, "\(at)")
            for (a, b) in zip(last.title + last.line + last.said, frame.title + frame.line + frame.said) {
                #expect(abs(a.opacity - b.opacity) < 0.05 && abs(a.y - b.y) < 2, "\(at)")
            }
        }
    }

    @Test("The red goes home into the shield, wherever he is")
    func home() throws {
        for screen in HandoffScreen.all {
            let stage = screen.stage(.toMars(.full)), frame = stage.frame(HandoffMoment(ToMars.Beat.home - 0.004))
            let shield = try #require(frame.arriver).prop
            guard case .circle(let middle, let radius)? = frame.flood?.area else { Issue.record("no flood on \(screen)"); continue }
            #expect(hypot(middle.x - shield.x, middle.y - shield.y) < 1)
            #expect(radius < 30, "small enough to be behind him: \(radius)")
        }
    }

    @Test("The red covers the screen before the first letter, and until it goes home", arguments: HandoffScreen.all)
    func covered(_ screen: HandoffScreen) {
        let stage = screen.stage(.toMars(.full))
        for t in [ToMars.Beat.title, 5.5, ToMars.Beat.drains - 0.01] {
            guard case .circle(let middle, let radius)? = stage.frame(HandoffMoment(t)).flood?.area else { Issue.record("no flood at \(t)"); continue }
            #expect(radius >= stage.reach(from: middle), "\(t)")
        }
    }

    @Test("Low Power Mode drops the particles and keeps the scene")
    func lowPower() {
        var stage = HandoffScreen.kit.stage(.toMars(.full))
        let whole = stage.frame(HandoffMoment(4.4))
        stage.hasParticles = false
        let bare = stage.frame(HandoffMoment(4.4))
        #expect(bare.behind.count < whole.behind.count && bare.arriver == whole.arriver && bare.flood == whole.flood)
    }
}

@Suite("Handoff layout and contrast")
struct HandoffLayoutTests {
    @Test("Words, figures, button and Skip keep clear of each other", arguments: HandoffScreen.all)
    func room(_ screen: HandoffScreen) {
        for script in handoffScripts(.full) {
            let stage = screen.stage(script), room = screen.room, name = "\(script.from) to \(script.to)"
            #expect(stage.title.frame.minY > stage.ground.y + 10, "\(name): the title is under their feet")
            #expect(stage.line.frame.minY >= stage.title.frame.maxY, "\(name)")
            #expect(stage.line.frame.maxY < stage.button.minY - 8, "\(name): \(stage.line.frame.maxY) and \(stage.button.minY)")
            #expect(stage.button.maxY <= room.maxY - 8 && stage.button.height >= 44, "\(name)")
            // Skip: 44 points at the top.
            #expect(stage.ground.y - stage.arriver >= room.minY + 44, "\(name)")
            #expect(stage.arriver > 190, "\(name): \(stage.arriver)")
            if script.words.said != nil {
                #expect(stage.said.frame.maxY < stage.ground.y - stage.leaver * 1.07, "\(name): over his wings")
                #expect(stage.name.frame.maxY <= stage.said.frame.minY, "\(name)")
                #expect(stage.name.frame.minY >= room.minY + 4, "\(name): \(stage.name.frame.minY)")
                #expect(stage.leaver > 150, "\(name): \(stage.leaver)")
            }
            for box in stage.title.boxes + stage.line.boxes + stage.said.boxes {
                #expect(box.minX >= 12 && box.maxX <= screen.width - 12, "\(name)")
            }
        }
    }

    @Test("Larger text still fits up to the accessibility sizes, which get a page that scrolls", arguments: HandoffScreen.all)
    func largerText(_ screen: HandoffScreen) {
        // xxxLarge, as `ScaledMetric` gives it.
        let text = HandoffStage.TextSizes(title: 66, line: 26, said: 29, name: 20, button: 68)
        for script in handoffScripts(.full) {
            let stage = screen.stage(script, text: text), name = "\(script.from) to \(script.to)"
            #expect(stage.line.frame.maxY < stage.button.minY - 8, "\(name)")
            #expect(stage.arriver > 120, "\(name): \(stage.arriver)")
            if script.words.said != nil { #expect(stage.leaver > 90 && stage.name.frame.minY >= screen.room.minY, "\(name): \(stage.leaver)") }
        }
    }

    @Test("White words read where they really land, on a ray of light too", arguments: HandoffScreen.all)
    func contrast(_ screen: HandoffScreen) {
        for script in handoffScripts(.full) {
            for text in [HandoffStage.TextSizes(), HandoffStage.TextSizes(title: 66, line: 26, said: 29, name: 20, button: 68)] {
                let stage = screen.stage(script, text: text)
                for (block, least) in [(stage.title, 3.0), (stage.line, 4.5)] {
                    let worst = block.boxes.map { worstContrast($0, stage) }.min() ?? 0
                    #expect(worst >= least, "\(script.to): \(BrandContrastTests.ratio(worst)):1")
                }
            }
        }
    }

    /// The palest place under a box: its nearest edge to the middle, lit.
    private func worstContrast(_ box: CGRect, _ stage: HandoffStage) -> Double {
        let host = stage.script.to, flood = WhitePalette.flood[host], words = BrandContrastTests.Shade(flood.text)
        var worst = 21.0
        for i in 0...12 {
            for j in 0...4 {
                let p = CGPoint(x: box.minX + box.width * CGFloat(i) / 12, y: box.minY + box.height * CGFloat(j) / 4)
                let distance = min(Double(hypot(p.x - stage.floodMiddle.x, p.y - stage.floodMiddle.y)) / stage.floodRadius, 1)
                let ground = WhiteContrastTests.floodShade(flood, at: distance)
                let lit = BrandContrastTests.Shade(HandoffRays.light(host)).over(ground, alpha: HandoffRays.light(at: distance))
                worst = min(worst, BrandContrastTests.contrast(words, ground), BrandContrastTests.contrast(words, lit))
            }
        }
        return worst
    }

    @Test("Under Increase Contrast the flood is flat and dark: 7 to 1")
    func increasedContrast() {
        for host in CastMember.allCases {
            let flood = WhitePalette.flood[host]
            #expect(BrandContrastTests.contrast(BrandContrastTests.Shade(flood.text), BrandContrastTests.Shade(flood.edge)) >= 7, "\(host)")
        }
    }

    /// Whatever can be behind it, as it is drawn: its white or its edge has to
    /// show where it is.
    @Test("Skip can be found on the page, anywhere on a flood, and on what comes before one")
    func skipShows() {
        typealias Shade = BrandContrastTests.Shade
        #expect(BrandContrastTests.contrast(Shade(HandoffSkip.ink), Shade(HandoffSkip.fill)) >= 7)
        #expect(BrandContrastTests.contrast(Shade(HandoffSkip.edge), Shade(HandoffSkip.fill)) >= 3)
        var grounds: [(String, Shade)] = [("the page", Shade(0xFFFFFF)), ("the bolt", Shade(0xFFE27A)), ("the bolt's edge", Shade(0xFF7A3C)), ("the moon", Shade(ToLuna.moonlight))]
        for host in CastMember.allCases {
            let flood = WhitePalette.flood[host]
            for step in 0...100 {
                let d = Double(step) / 100, ground = WhiteContrastTests.floodShade(flood, at: d)
                grounds.append(("\(host) at \(d)", ground))
                grounds.append(("\(host) at \(d), lit", Shade(HandoffRays.light(host)).over(ground, alpha: HandoffRays.light(at: d))))
            }
            grounds.append(("\(host), flat", Shade(flood.edge)))
        }
        // The rings in front of a flood, on the white page.
        for script in handoffScripts(.full) {
            let stage = HandoffScreen.kit.stage(script)
            for moment in moments(script, every: 0.05) {
                for case .disc(_, _, let hex, let opacity) in stage.frame(moment).rings { grounds.append(("a ring to \(script.to)", Shade(hex).over(Shade(0xFFFFFF), alpha: opacity))) }
                for case .shape(_, let hex, let opacity) in stage.frame(moment).rings { grounds.append(("an edge to \(script.to)", Shade(hex).over(Shade(0xFFFFFF), alpha: opacity))) }
            }
        }
        for (name, ground) in grounds {
            let shows = max(BrandContrastTests.contrast(Shade(HandoffSkip.fill), ground), BrandContrastTests.contrast(Shade(HandoffSkip.edge), ground))
            #expect(shows >= 3, "\(name): \(BrandContrastTests.ratio(shows)):1")
        }
    }

    @Test("Skip is there for all of a full scene, from its first frame")
    func skipStays() {
        for script in handoffScripts(.full) {
            let stage = HandoffScreen.kit.stage(script)
            for t in stride(from: 0, to: script.timing.hold, by: 0.02) { #expect(stage.frame(HandoffMoment(t)).skip == 1, "\(script.to) at \(t)") }
        }
    }

    @Test("Skip reads on the page, on every flood and on the bolt")
    func skip() {
        let edge = BrandContrastTests.Shade(WhitePalette.controlEdge.normal.hex), white = BrandContrastTests.Shade(0xFFFFFF)
        #expect(BrandContrastTests.contrast(BrandContrastTests.Shade(0x000000), white) >= 7, "its word, always on its own white")
        // Its edge, against white; and its white, against anything darker.
        #expect(BrandContrastTests.contrast(edge, white) >= 3)
        for hex in [0xF2364A, 0xA2134C, 0x7A4BF3, 0x43199F, 0x5A68E6, 0x1E1C6B, 0x0F9484, 0x05565F, 0xFFE27A, 0xFF7A3C, 0xFFD24A] as [UInt32] {
            let ground = BrandContrastTests.Shade(hex)
            #expect(max(BrandContrastTests.contrast(white, ground), BrandContrastTests.contrast(BrandContrastTests.Shade(0x000000), ground)) >= 3)
        }
    }
}
