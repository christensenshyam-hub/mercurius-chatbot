import CoreGraphics
import DesignSystem
import Foundation
import Testing
@testable import AppFeature

@Suite("The opening")
@MainActor
struct OpeningRunTests {
    /// SE, 16, Pro Max, and an iPad both ways up.
    nonisolated static let screens = [CGSize(width: 375, height: 667), CGSize(width: 390, height: 844), CGSize(width: 430, height: 932),
                                      CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)]

    private typealias Cue = OpeningFrame.Cue

    @MainActor
    private final class Clock {
        var now: TimeInterval = 100
    }

    private func run(_ clock: Clock, waves: Bool = true) -> OpeningRun { OpeningRun(waves: waves) { clock.now } }

    // MARK: When it plays

    @Test("On an ordinary launch in the white look")
    func plays() {
        #expect(OpeningPolicy.plays(.init()))
    }

    @Test("Never at night, over First Light, a link, a resume or the gate, nor under Reduce Motion, VoiceOver or the largest text", arguments: [
        (\.isWhite, false), (\.playsFirstLight, true), (\.isRouted, true), (\.resumes, true), (\.gateShows, true),
        (\.reducesMotion, true), (\.usesVoiceOver, true), (\.hasHugeText, true),
    ] as [(WritableKeyPath<OpeningPolicy.Facts, Bool> & Sendable, Bool)])
    func bypass(_ fact: WritableKeyPath<OpeningPolicy.Facts, Bool> & Sendable, _ value: Bool) {
        var facts = OpeningPolicy.Facts()
        facts[keyPath: fact] = value
        #expect(!OpeningPolicy.plays(facts))
    }

    // MARK: What is drawn

    @Test("It starts on the launch screen's white, with the tip and nothing else")
    func start() {
        let frame = OpeningFrame(.init(time: 0), OpeningStage(size: Self.screens[1]))
        #expect(frame.page == 1 && frame.flood == 0 && frame.tip == 1 && frame.letter(0).opacity == 0)
        #expect(frame.mercTime < Cue.drops)
    }

    @Test("The violet is past every corner before Merc has landed", arguments: screens)
    func covers(_ size: CGSize) {
        let stage = OpeningStage(size: size), frame = OpeningFrame(.init(time: Cue.flooded), stage)
        for corner in [CGPoint.zero, .init(x: size.width, y: 0), .init(x: 0, y: size.height), .init(x: size.width, y: size.height)] {
            #expect(hypot(corner.x - stage.middle.x, corner.y - stage.middle.y) < frame.flood)
        }
        #expect(Cue.flooded < Cue.touches)
        // It only ever grows on the way in, and shrinks on the way out.
        let grows = stride(from: 0, through: 1, by: 0.02).map { OpeningFrame(.init(time: $0), stage).flood }
        #expect(zip(grows, grows.dropFirst()).allSatisfy { $0 <= $1 })
        let goes = stride(from: 0, through: Cue.exit, by: 0.02).map { OpeningFrame(.init(time: 2, left: $0), stage).flood }
        #expect(zip(goes, goes.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test("He comes in from over the page and stands in his place, all of himself, by the time it is still", arguments: screens)
    func merc(_ size: CGSize) {
        let stage = OpeningStage(size: size), first = OpeningFrame(.init(time: Cue.drops), stage), last = OpeningFrame(.init(time: Cue.rests), stage)
        #expect(stage.middle.y - first.mercRise + stage.merc / 2 < 0)
        #expect(last.mercRise == 0 && last.mercTall == 1)
        let tall = stride(from: Cue.lowest - 0.001, through: 1, by: 0.01).map { OpeningFrame(.init(time: $0), stage).mercTall }
        #expect(abs((tall.min() ?? 0) - 0.88) < 0.002 && (tall.max() ?? 2) < 1.1)
    }

    @Test("He is as tall as in the design, and whole over the title on every screen", arguments: screens)
    func height(_ size: CGSize) {
        let stage = OpeningStage(size: size)
        // The kit's picture shows about 250 points of him on 390 by 844; his
        // drawing has clear edges.
        #expect(stage.merc == min(size.height / 844, 1) * 264)
        #expect(stage.middle.y - stage.merc / 2 > 0 && stage.middle.y + stage.merc * 0.483 < stage.titleTop)
    }

    @Test("From 0.95 s on every frame is the same, however slow the start is")
    func still() {
        let stage = OpeningStage(size: Self.screens[1]), title = OpeningTitle("Mercurius AI", size: 44, width: 342)
        let rest = OpeningFrame(.init(time: Cue.rests), stage)
        for time in [0.96, 1.2, 2.5, 30] { #expect(OpeningFrame(.init(time: time), stage) == rest) }
        #expect(OpeningFrame(.init(time: 0.9), stage) != rest)
        #expect(title.count == 11)
        for i in 0..<title.count { #expect(rest.letter(i) == (1, 0), "letter \(i) is there") }
    }

    @Test("Going, what is on it is gone in 0.12 s and it is in 0.35, and never does the white page come back", arguments: screens)
    func goes(_ size: CGSize) {
        let stage = OpeningStage(size: size)
        let cleared = OpeningFrame(.init(time: 2, left: Cue.clears), stage), last = OpeningFrame(.init(time: 2, left: Cue.exit), stage)
        #expect(cleared.shown == 0 && cleared.tipOnFlood == 0 && cleared.letter(3).opacity == 0 && cleared.flood > 0)
        #expect(last.flood == 0 && last.page == 0 && last.tip == 0)
        for left in stride(from: 0, through: Cue.exit, by: 0.01) { #expect(OpeningFrame(.init(time: 2, left: left), stage).page == 0) }
        // Sent away before the violet covers the page: the white goes too.
        #expect(OpeningFrame(.init(time: 0.1, left: 0), stage).page == 1)
        #expect(OpeningFrame(.init(time: 0.1 + Cue.exit, left: Cue.exit), stage).page == 0)
    }

    @Test("The title and the tip are where the violet is dark enough to read them on", arguments: screens)
    func contrast(_ size: CGSize) {
        let stage = OpeningStage(size: size), flood = BrandFlood(.merc, increasedContrast: false)
        // The largest ordinary text, and the default.
        for points in [CGFloat(44), 58] {
            let title = OpeningTitle("Mercurius AI", size: points, width: size.width - 48)
            #expect(title.ink.minX >= 0 && title.ink.maxX <= size.width - 48, "on one line")
            let top = stage.titleTop + title.ink.minY
            #expect((top - stage.middle.y) / stage.radius(flood) >= flood.titleStart)
            // Four lines of the tip at 23 points, over the bars and the gap.
            let tip = size.height - 34 - 32 - 4 * 28
            #expect((tip - stage.middle.y) / stage.radius(flood) >= flood.textStart)
            #expect(tip > stage.titleTop + title.size.height)
        }
    }

    @Test("It goes into Merc on the page that opens, or its own middle where he isn't", arguments: screens)
    func home(_ size: CGSize) {
        let stage = OpeningStage(size: size), home = CGPoint(x: size.width / 2 + 9, y: size.height * 0.25)
        #expect(OpeningFrame(.init(time: 2, home: home), stage).floodAt == stage.middle)
        #expect(OpeningFrame(.init(time: 2, left: 0.2), stage).floodAt == stage.middle)
        let way = stride(from: 0, through: Cue.exit, by: 0.02).map { OpeningFrame(.init(time: 2, left: $0, home: home), stage).floodAt.y }
        #expect(zip(way, way.dropFirst()).allSatisfy { $0 >= $1 })
        let end = OpeningFrame(.init(time: 2, left: Cue.exit, home: home), stage).floodAt
        #expect(abs(end.x - home.x) < 0.001 && abs(end.y - home.y) < 0.001)
    }

    @Test("Where he is counts from the moment it goes: a page that moves later doesn't pull it about")
    func homeIsReadOnce() {
        let clock = Clock(), run = run(clock)
        run.home = CGPoint(x: 10, y: 20)
        #expect(run.moment().home == nil)
        run.leave()
        _ = run.moment()
        run.home = CGPoint(x: 90, y: 90)
        clock.now += 0.1
        #expect(run.moment().home == CGPoint(x: 10, y: 20))
    }

    // MARK: Its clock and its way out

    @Test("The clock starts with the first frame, and the way out with the first one after leave()")
    func clock() {
        let clock = Clock(), run = run(clock)
        clock.now = 105
        #expect(run.moment() == .init(time: 0))
        clock.now = 107
        run.leave()
        clock.now = 108
        #expect(run.moment() == .init(time: 3, left: 0))
        clock.now = 108.25
        #expect(run.moment() == .init(time: 3.25, left: 0.25))
    }

    @Test("It stops drawing once it is still, starts again to go, and is over 0.35 s later")
    func life() {
        let clock = Clock(), run = run(clock)
        run.note(run.moment())
        #expect(run.isPlaying && !run.isOnFlood && !run.isAtRest)
        clock.now += 0.2
        run.note(run.moment())
        #expect(run.isOnFlood && !run.isAtRest)
        clock.now += 1
        run.note(run.moment())
        #expect(run.isAtRest)
        run.leave()
        #expect(!run.isAtRest && !run.isOnFlood && run.isLeaving && run.isPlaying)
        run.note(run.moment())
        clock.now += 0.34
        run.note(run.moment())
        #expect(run.isPlaying)
        clock.now += 0.02
        run.note(run.moment())
        #expect(!run.isPlaying)
    }

    @Test("leave() twice is once, and nothing brings it back")
    func once() {
        let clock = Clock(), run = run(clock)
        _ = run.moment()
        run.leave()
        clock.now += 0.2
        #expect(run.moment().left == 0)
        clock.now += 0.1
        run.leave()
        #expect(abs((run.moment().left ?? 0) - 0.1) < 1e-9)
        run.finish()
        run.leave()
        run.note(.init(time: 0.5))
        #expect(!run.isPlaying && !run.isOnFlood && !run.isAtRest)
    }

    @Test("The watchdog: gone if it is never drawn, sent away after 4 s, and over if the way out stops")
    func watchdog() {
        let clock = Clock()
        let unseen = run(clock)
        unseen.look(after: 7)
        #expect(unseen.isPlaying)
        unseen.look(after: 8)
        #expect(!unseen.isPlaying)

        let slow = run(clock)
        _ = slow.moment()
        clock.now += 3.9
        slow.look(after: 16)
        #expect(!slow.isLeaving)
        clock.now += 0.2
        slow.look(after: 17)
        #expect(slow.isLeaving && slow.isPlaying)
        clock.now += 0.8
        slow.look(after: 20)
        #expect(slow.isPlaying)
        clock.now += 0.1
        slow.look(after: 21)
        #expect(!slow.isPlaying)
    }

    // MARK: What it may not do

    private static func source(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test("The launch's hold is what it was, and nothing in it waits for the opening")
    func hold() throws {
        let root = try Self.source("RootView.swift")
        #expect(root.contains("minimumLaunchHold: Duration = .seconds(1.2)"))
        #expect(root.contains("launchFetchLimit: Duration = .seconds(2.5)"))
        #expect(!root.contains("await violet") && !root.contains("Cue.exit"))
    }

    @Test("RootView asks before it plays, and sends it away for the gate, for a failure and once the page is drawn")
    func wiring() throws {
        let root = try Self.source("RootView.swift")
        #expect(root.contains("facts.gateShows = gateShows\n"))
        #expect(root.contains("if gateShows { violet?.leave() }"))
        #expect(root.contains("if case .failed = result { violet?.leave() }"))
        #expect(root.contains("OutOfLaunch(isCovered: violet?.isPlaying == true) { violet?.leave() }"))
        let out = try #require(root.components(separatedBy: "struct OutOfLaunch").last)
        #expect(out.contains("onDrawn()\n"))
        // The page has to know it, to say where its Merc is.
        #expect(root.contains(".environment(\\.opening, violet)"))
    }

    @Test("No loop without an end in the white launch pages")
    func noLoops() throws {
        let screen = try Self.source("MercLaunchScreen.swift")
        let white = try #require(screen.components(separatedBy: "private var whitePage").last?.components(separatedBy: "private var classicPage").first)
        let opening = try #require(screen.components(separatedBy: "struct OpeningView").last)
        #expect(!white.contains("repeatForever") && !opening.contains("repeatForever"))
        #expect(white.contains("idleLife: false"))
        #expect(opening.contains(".animation(paused: run.isAtRest)") && opening.contains(".allowsHitTesting(false)"))
    }
}
